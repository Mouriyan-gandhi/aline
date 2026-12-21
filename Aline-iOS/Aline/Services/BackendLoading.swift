import SwiftUI

extension DiscoverViewModel {
    @discardableResult
    func loadBackend(profile: UserProfile, preferences: CareerPreferences, achievements: [AchievementItem],
                     onProgress: @escaping (OpportunityPreparation.Milestone) -> Void = { _ in },
                     onJobsReceived: @escaping ([OpportunityPreparation.Card]) -> Void = { _ in }) async -> Bool {
        var committed = false
        await BackendSession.shared.read("Load jobs") {
            async let jobsRequest = AlineAPI.jobs()
            async let marksRequest = AlineAPI.jobMarks()
            async let scoresRequest = AlineAPI.recommendations()
            let jobs = try await jobsRequest
            onJobsReceived(jobs.map { .init(id: $0.id, company: $0.company, title: $0.title) })
            onProgress(.jobs)
            let marks = try await marksRequest
            onProgress(.marks)
            let response = try await scoresRequest
            onProgress(.recommendations)
            var byID = Dictionary(jobs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for mark in marks { if let job = mark.job, byID[job.id] == nil { byID[job.id] = job } }
            let marksByID = Dictionary(marks.map { ($0.jobId, $0) }, uniquingKeysWith: { a, _ in a })
            let scores = Dictionary(response.results.map { ($0.jobId, $0) }, uniquingKeysWith: { a, _ in a })
            let dismissed = Set(response.dismissedJobIds)
            let candidate = MatchEngine.Candidate(profile: profile, achievements: achievements, preferences: preferences)
            var values: [Opportunity] = []
            for job in byID.values {
                let mark: JobMarkDTO? = marksByID[job.id]
                if dismissed.contains(job.id), mark?.liked != true, mark?.applied != true { continue }
                let score: MatchResult
                if let result = scores[job.id] {
                    score = MatchResult(score: result.score, matchedSkills: result.matchedSkills, missingSkills: result.missingSkills)
                } else { score = MatchEngine.match(candidate, job: job) }
                values.append(Opportunity(job: job, match: score, isLiked: mark?.liked ?? false, isApplied: mark?.applied ?? false, appliedAt: mark?.appliedAt))
            }
            values.sort { a, b in a.matchScore == b.matchScore ? a.id < b.id : a.matchScore > b.matchScore }
            return { self.opportunities = values; committed = true }
        }
        return committed
    }
}

extension ProfileViewModel {
    @discardableResult
    func loadBackend() async -> Bool {
        var committed = false
        await BackendSession.shared.read("Load profile") {
            let dto = try await AlineAPI.profile()
            let profile = UserProfile(dto: dto, fallbackName: UserDefaults.standard.string(forKey: "userFullName") ?? "")
            return {
                self.profile = profile
                self.achievements = dto.achievements.map(AchievementItem.init(dto:))
                if let preferences = dto.preferences { self.preferences = CareerPreferences(dto: preferences) }
                NotificationCenter.default.post(name: .userProfileDidUpdate, object: profile)
                committed = true
            }
        }
        return committed
    }

    func saveBackendProfile(_ profile: UserProfile) {
        BackendSession.shared.write("Save profile") {
            let dto = try await AlineAPI.updateProfile(profile.updateRequest())
            return {
                self.profile = UserProfile(dto: dto, fallbackName: profile.name)
                NotificationCenter.default.post(name: .userProfileDidUpdate, object: self.profile)
            }
        }
    }

    func saveBackendAchievements(_ values: [AchievementItem]) {
        BackendSession.shared.write("Save achievements") {
            var request = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
            request.achievements = values.map(\.dto)
            let dto = try await AlineAPI.updateProfile(request)
            return { self.achievements = dto.achievements.map(AchievementItem.init(dto:)) }
        }
    }
}

extension ResumeViewModel {
    func buildFromBackendProfile() {
        let profile = sourceProfile
        var document = ResumeDocument.blank()
        document.title = profile.name
        var contact = ResumeContact()
        contact.name = profile.name; contact.email = AuthSessionStorage.shared.read()?.user.email ?? ""
        contact.phone = UserDefaults.standard.string(forKey: "userPhone") ?? ""
        contact.location = profile.location; contact.linkedin = profile.linkedInURL
        contact.github = profile.githubURL; contact.portfolio = profile.portfolioURL
        document.contact = contact
        var facts = ResumeAdditionalFacts()
        facts.certifications = sourceAchievements.filter { [.certificates, .courses].contains($0.category) }.map { [$0.title, $0.issuer].filter { !$0.isEmpty }.joined(separator: " — ") }
        document.additionalFacts = facts
        document.isDefault = resumes.isEmpty
        document.summary = profile.bio
        document.skills = profile.skills
        if !profile.institution.isEmpty || !profile.education.isEmpty {
            document.education = [ResumeEducation(id: UUID().uuidString, institution: profile.institution, degree: profile.education, period: profile.graduationYear, location: profile.location, details: "")]
        }
        document.experiences = profile.experiences.map { ResumeExperience(id: $0.id, company: $0.company, role: $0.title, period: $0.period, location: $0.location, bullets: $0.bullets) }
        document.projects = profile.projects.map { ResumeProject(id: $0.id, title: $0.title, techStack: $0.techStack, bullets: $0.bullets) }
        document.achievements = sourceAchievements.map { [$0.title, $0.issuer].filter { !$0.isEmpty }.joined(separator: " — ") }
        selectResumeForEditing(document)
    }

    func loadBackend() async {
        await BackendSession.shared.read("Load resumes") {
            let values = try await AlineAPI.resumes().map { $0.data.document }
            return {
                self.resumes = values
                if let first = values.first { self.activeResume = first }
                else { self.activeResume = .blank() }
            }
        }
    }

    func removeBackendResume(_ id: String) {
        BackendSession.shared.write("Delete resume") {
            try await AlineAPI.deleteResume(id)
            return { self.resumes.removeAll { $0.id == id } }
        }
    }

    func setBackendMaster(_ id: String) {
        BackendSession.shared.write("Set master resume") {
            try await AlineAPI.selectMasterResume(id)
            let values = try await AlineAPI.resumes().map { $0.data.document }
            return {
                self.resumes = values
                NotificationCenter.default.post(name: .resumeMatchingDidChange, object: nil)
            }
        }
    }

}

extension CommunityViewModel {
    func loadBackend() async {
        await BackendSession.shared.read("Load community") {
            async let postsRequest = AlineAPI.discussions()
            async let companiesRequest = AlineAPI.companies()
            let (posts, companies) = try await (postsRequest, companiesRequest)
            // Fetch details to preserve the existing views' nested comment model and counts.
            let mapped = try await withThrowingTaskGroup(of: (Int, DiscussionPost).self) { group in
                var next = 0
                var values = Array<DiscussionPost?>(repeating: nil, count: posts.count)
                while next < min(4, posts.count) {
                    let index = next; let id = posts[index].id
                    group.addTask { (index, DiscussionPost(detail: try await AlineAPI.discussion(id))) }
                    next += 1
                }
                while let (index, value) = try await group.next() {
                    values[index] = value
                    if next < posts.count {
                        let position = next; let id = posts[position].id
                        group.addTask { (position, DiscussionPost(detail: try await AlineAPI.discussion(id))) }
                        next += 1
                    }
                }
                return values.compactMap { $0 }
            }
            return { self.posts = mapped; self.companies = companies.map(CompanyCommunity.init(dto:)) }
        }
    }

    @discardableResult
    func publishBackend(_ post: DiscussionPost) -> Task<Bool, Never> {
        BackendSession.shared.write("Publish discussion") {
            let dto = try await AlineAPI.createDiscussion(category: post.type.rawValue, company: post.companyName, title: post.title, body: post.fullContent, topics: post.topics, interviewStage: post.interviewStage, applicationRoute: post.applicationRoute, currentStatus: post.currentStatus, timeAtCompany: post.timeAtCompany, experienceRole: post.role)
            return { self.posts.insert(DiscussionPost(dto: dto), at: 0) }
        }
    }

    @discardableResult
    func toggleBackendPost(_ id: String, save: Bool) -> Task<Bool, Never> {
        guard let post = posts.first(where: { $0.id == id }) else { return Task { false } }
        return toggleIntents.toggle(key: (save ? "save:" : "like:") + id,
            label: save ? "Save discussion" : "Like discussion", current: save ? post.isSaved : post.isLiked,
            apply: { value in
                guard let i = self.posts.firstIndex(where: { $0.id == id }) else { return }
                if save { self.posts[i].isSaved = value }
                else {
                    if self.posts[i].isLiked != value { self.posts[i].likesCount = max(0, self.posts[i].likesCount + (value ? 1 : -1)) }
                    self.posts[i].isLiked = value
                }
            }, request: {
                if save { return try await AlineAPI.toggleSave(discussionID: id) }
                return try await AlineAPI.toggleLike(discussionID: id)
            }, feedback: { if !save { self.backendUpvoteCommitted() } },
            reconcile: { await self.reloadBackendPost(id) })
    }

    @discardableResult
    func followBackendCompany(_ name: String) -> Task<Bool, Never> {
        let epoch = BackendSession.shared.generation
        let key = name.lowercased()
        let needsMetadata = !companies.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let task = toggleIntents.toggle(key: "follow:" + key, label: "Follow company", current: isFollowing(companyName: name),
            apply: { value in
                guard let i = self.companies.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                    self.followingPreviews[key] = (epoch, value)
                    return
                }
                self.followingPreviews.removeValue(forKey: key)
                let old = self.companies[i]
                if old.isFollowing != value {
                    let count = max(0, (Int(old.memberCount.split(separator: " ").first ?? "0") ?? 0) + (value ? 1 : -1))
                    self.companies[i] = CompanyCommunity(id: old.id, name: old.name, symbol: old.symbol,
                        memberCount: "\(count) \(count == 1 ? "member" : "members")", description: old.description, isFollowing: value)
                }
            }, request: { try await AlineAPI.toggleFollow(company: name) },
            reconcile: { await self.reloadFollowedCompanies(key: key) })
        if !needsMetadata { return task }
        return Task { @MainActor in
            let success = await task.value
            if success, BackendSession.shared.generation == epoch { await self.reloadFollowedCompanies(key: key) }
            return success
        }
    }

    private func reloadFollowedCompanies(key: String) async {
        await BackendSession.shared.read("Load followed companies") {
            let values = try await AlineAPI.companies().map(CompanyCommunity.init(dto:))
            return {
                self.companies = values
                self.followingPreviews.removeValue(forKey: key)
            }
        }
    }

    func resolvedCommentID(_ id: String) -> String { commentAliases[id] ?? id }

    func localComment(postID: String, commentID: String) -> DiscussionComment? {
        let id = resolvedCommentID(commentID)
        guard let post = posts.first(where: { $0.id == postID }) else { return nil }
        return post.comments.flatMap { [$0] + $0.replies }.first { $0.id == id || $0.id == commentID }
    }

    @discardableResult
    func updateLocalComment(postID: String, commentID: String, _ change: (inout DiscussionComment) -> Void) -> Bool {
        let id = resolvedCommentID(commentID)
        guard let p = posts.firstIndex(where: { $0.id == postID }) else { return false }
        for c in posts[p].comments.indices {
            if posts[p].comments[c].id == id || posts[p].comments[c].id == commentID {
                change(&posts[p].comments[c]); return true
            }
            if let r = posts[p].comments[c].replies.firstIndex(where: { $0.id == id || $0.id == commentID }) {
                change(&posts[p].comments[c].replies[r]); return true
            }
        }
        return false
    }

    @discardableResult
    func likeBackendComment(postID: String, commentID: String) -> Task<Bool, Never> {
        guard let comment = localComment(postID: postID, commentID: commentID) else { return Task { false } }
        let stableID = commentAliases.first { $0.value == resolvedCommentID(commentID) }?.key ?? commentID
        return toggleIntents.toggle(key: "comment-like:" + stableID, label: "Like comment", current: comment.isLiked,
            apply: { value in
                self.updateLocalComment(postID: postID, commentID: commentID) { current in
                    if current.isLiked != value { current.likesCount = max(0, current.likesCount + (value ? 1 : -1)) }
                    current.isLiked = value
                }
            }, request: { try await AlineAPI.toggleCommentLike(self.resolvedCommentID(commentID)) },
            feedback: { self.backendUpvoteCommitted() }, reconcile: { await self.reloadBackendPost(postID) })
    }

    @discardableResult
    func createBackendComment(postID: String, parentID: String?, text: String) -> Task<Bool, Never> {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let p = posts.firstIndex(where: { $0.id == postID }) else { return Task { false } }
        if let parentID, localComment(postID: postID, commentID: parentID) == nil {
            BackendSession.shared.report("Add reply", APIError.badStatus(404))
            return Task { false }
        }
        let temporaryID = "pending-comment:" + UUID().uuidString
        let pending = DiscussionComment(id: temporaryID, authorName: DiscussionPost.currentUserName,
            timeAgo: "Just now", text: text, avatarImageName: DiscussionPost.currentUserAvatar)
        if let parentID {
            updateLocalComment(postID: postID, commentID: parentID) { $0.replies.append(pending) }
        } else { posts[p].comments.insert(pending, at: 0) }
        let session = BackendSession.shared
        let epoch = session.generation
        let write = session.write(parentID == nil ? "Add comment" : "Add reply") {
            do {
                let dto = try await AlineAPI.addComment(discussionID: postID, body: text,
                    parentID: parentID.map(self.resolvedCommentID))
                return {
                    self.commentAliases[temporaryID] = dto.id
                    // Preserve local likes/replies that the user added while creation was pending.
                    self.updateLocalComment(postID: postID, commentID: temporaryID) { current in
                        var confirmed = DiscussionComment(dto: dto)
                        confirmed.replies = current.replies
                        confirmed.isLiked = current.isLiked
                        confirmed.likesCount = current.likesCount
                        current = confirmed
                    }
                }
            } catch {
                if session.generation == epoch { self.removeLocalComment(postID: postID, commentID: temporaryID) }
                throw error
            }
        }
        return reconciliationTask(write, postID: postID, epoch: epoch)
    }

    func removeLocalComment(postID: String, commentID: String) {
        guard let p = posts.firstIndex(where: { $0.id == postID }) else { return }
        let id = resolvedCommentID(commentID)
        posts[p].comments.removeAll { $0.id == id || $0.id == commentID }
        for i in posts[p].comments.indices {
            posts[p].comments[i].replies.removeAll { $0.id == id || $0.id == commentID }
        }
    }

    @discardableResult
    func deleteBackendComment(postID: String, commentID: String) -> Task<Bool, Never> {
        guard localComment(postID: postID, commentID: commentID) != nil else { return Task { false } }
        removeLocalComment(postID: postID, commentID: commentID)
        let epoch = BackendSession.shared.generation
        let write = BackendSession.shared.write("Delete comment") {
            try await AlineAPI.deleteComment(self.resolvedCommentID(commentID))
            return {}
        }
        return reconciliationTask(write, postID: postID, epoch: epoch)
    }

    @discardableResult
    func shareBackendPost(_ id: String) -> Task<Bool, Never> {
        guard let i = posts.firstIndex(where: { $0.id == id }) else { return Task { false } }
        let session = BackendSession.shared
        let epoch = session.generation
        if shareEpoch != epoch { pendingShares = [:]; shareEpoch = epoch }
        pendingShares[id, default: 0] += 1
        posts[i].sharesCount += 1
        let write = session.write("Share discussion") {
            do {
                let count = try await AlineAPI.share(discussionID: id)
                return {
                    self.pendingShares[id] = max(0, self.pendingShares[id, default: 0] - 1)
                    if let i = self.posts.firstIndex(where: { $0.id == id }) {
                        self.posts[i].sharesCount = count + self.pendingShares[id, default: 0]
                    }
                }
            } catch {
                if session.generation == epoch {
                    self.pendingShares[id] = max(0, self.pendingShares[id, default: 0] - 1)
                    if let i = self.posts.firstIndex(where: { $0.id == id }) { self.posts[i].sharesCount = max(0, self.posts[i].sharesCount - 1) }
                }
                throw error
            }
        }
        return reconciliationTask(write, postID: id, epoch: epoch)
    }

    private func reconciliationTask(_ write: Task<Bool, Never>, postID: String, epoch: UUID) -> Task<Bool, Never> {
        Task { @MainActor in
            let success = await write.value
            if !success, BackendSession.shared.generation == epoch, !Task.isCancelled { await self.reloadBackendPost(postID) }
            return success
        }
    }

    func reloadBackendPost(_ id: String) async {
        await BackendSession.shared.read("Load discussion " + id) {
            let value = DiscussionPost(detail: try await AlineAPI.discussion(id))
            return {
                if let i = self.posts.firstIndex(where: { $0.id == id }) { self.posts[i] = value }
            }
        }
    }

}

extension InterviewPrepViewModel {
    func loadBackend() async {
        await BackendSession.shared.read("Load interview questions") {
            async let questions = AlineAPI.interviewQuestions()
            async let stored = AlineAPI.aiSolutions()
            let values = try await questions.map(InterviewQuestion.init(dto:))
            let solutions = try await stored
            return {
                self.questions = values
                for solution in solutions { self.generatedSolutions[solution.questionId] = solution.answer }
            }
        }
    }

    @discardableResult
    func mutateBackendQuestion(_ id: String, save: Bool, target: Bool? = nil) -> Task<Bool, Never> {
        guard let before = questions.first(where: { $0.id == id }) else { return Task { false } }
        return toggleIntents.toggle(key: (save ? "save:" : "upvote:") + id,
            label: save ? "Save interview question" : "Upvote interview question",
            current: save ? before.isSaved : before.isUpvoted, target: target,
            apply: { value in
                guard let i = self.questions.firstIndex(where: { $0.id == id }) else { return }
                if save { self.questions[i].isSaved = value }
                else {
                    if self.questions[i].isUpvoted != value {
                        self.questions[i].upvotesCount = max(0, self.questions[i].upvotesCount + (value ? 1 : -1))
                    }
                    self.questions[i].isUpvoted = value
                }
            }, request: {
                if save { return try await AlineAPI.toggleSave(questionID: id) }
                return try await AlineAPI.toggleUpvote(questionID: id)
            }, feedback: { if !save { self.backendUpvoteCommitted() } },
            reconcile: { await self.loadBackend() })
    }

}


extension Notification.Name {
    static let resumeMatchingDidChange = Notification.Name("AlineResumeMatchingDidChange")
    static let backendSessionDidReset = Notification.Name("AlineBackendSessionDidReset")
}

extension AppNavigationViewModel {
    func loadBackendNotifications() async {
        await BackendSession.shared.read("Load notifications") {
            async let opportunityRequest = AlineAPI.opportunityNotifications()
            let values = try await AlineAPI.notifications().compactMap { dto -> CommunityNotificationItem? in
                let kind: CommunityNotificationItem.Kind
                switch dto.kind {
                case "commented_on_post": kind = .commentedOnPost
                case "replied_to_comment": kind = .repliedToComment
                case "liked_post": kind = .likedPost
                case "liked_comment": kind = .likedComment
                case "new_post": kind = .newPost
                default: return nil
                }
                return CommunityNotificationItem(id: dto.id, kind: kind, actor: dto.actor, postId: dto.postId, snippet: dto.snippet, time: RelativeTime.shortLabel(isoString: dto.createdAt), isUnread: !(dto.isRead ?? false))
            }
            let opportunities = try await opportunityRequest
            return {
                self.communityNotifications = values
                self.opportunityNotifications = opportunities
                self.readNotificationIDs = Set(values.filter { !$0.isUnread }.map(\.id) + opportunities.filter(\.isRead).map(\.id))
                self.unreadNotificationsCount = self.remainingUnreadCount
            }
        }
    }
}
