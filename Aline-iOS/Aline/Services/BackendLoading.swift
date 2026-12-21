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
            var mapped: [DiscussionPost] = []
            for post in posts { mapped.append(DiscussionPost(detail: try await AlineAPI.discussion(post.id))) }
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
    func mutateBackendPost(_ id: String, label: String, operation: @escaping () async throws -> Void) -> Task<Bool, Never> {
        BackendSession.shared.write(label) {
            try await operation()
            let post = DiscussionPost(detail: try await AlineAPI.discussion(id))
            return {
                if let i = self.posts.firstIndex(where: { $0.id == id }) {
                    let old = self.posts[i]
                    let oldLikedComments = Set(old.comments.flatMap { [$0] + $0.replies }.filter(\.isLiked).map(\.id))
                    let newLikedComments = Set(post.comments.flatMap { [$0] + $0.replies }.filter(\.isLiked).map(\.id))
                    if (!old.isLiked && post.isLiked) || !newLikedComments.subtracting(oldLikedComments).isEmpty { self.backendUpvoteCommitted() }
                    self.posts[i] = post
                }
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
    func mutateBackendQuestion(_ id: String, save: Bool) -> Task<Bool, Never> {
        let session = BackendSession.shared
        let epoch = session.generation
        let key = (save ? "save:" : "upvote:") + id
        pendingQuestionMutations = pendingQuestionMutations.filter { $0.value.generation == epoch }
        guard pendingQuestionMutations[key] == nil,
              let index = questions.firstIndex(where: { $0.id == id }) else { return Task { false } }
        let before = questions[index]
        let token = UUID()
        pendingQuestionMutations[key] = (epoch, token)

        // Publish inside the tap's animation transaction, before any network wait.
        if save {
            questions[index].isSaved.toggle()
        } else {
            questions[index].isUpvoted.toggle()
            questions[index].upvotesCount = max(0, before.upvotesCount + (before.isUpvoted ? -1 : 1))
        }

        let write = session.write(save ? "Save interview question" : "Upvote interview question") {
            defer {
                if self.pendingQuestionMutations[key]?.token == token {
                    self.pendingQuestionMutations.removeValue(forKey: key)
                }
            }
            do {
                let confirmed = save ? try await AlineAPI.toggleSave(questionID: id)
                                     : try await AlineAPI.toggleUpvote(questionID: id)
                return {
                    guard let current = self.questions.firstIndex(where: { $0.id == id }) else { return }
                    // Commit only this action. A Save acknowledgement must not overwrite
                    // a pending Upvote (or replace the entire catalogue with a stale read).
                    if save {
                        self.questions[current].isSaved = confirmed
                    } else {
                        let optimistic = self.questions[current].isUpvoted
                        if optimistic != confirmed {
                            self.questions[current].upvotesCount = max(0,
                                self.questions[current].upvotesCount + (confirmed ? 1 : -1))
                        }
                        self.questions[current].isUpvoted = confirmed
                        if confirmed && !before.isUpvoted { self.backendUpvoteCommitted() }
                    }
                }
            } catch {
                if session.generation == epoch,
                   let current = self.questions.firstIndex(where: { $0.id == id }) {
                    if save { self.questions[current].isSaved = before.isSaved }
                    else {
                        self.questions[current].isUpvoted = before.isUpvoted
                        self.questions[current].upvotesCount = before.upvotesCount
                    }
                }
                throw error
            }
        }
        return Task { @MainActor [weak self] in
            let succeeded = await write.value
            // A lost response can follow a committed toggle. Reconcile with a safe GET;
            // never replay a toggle POST, which could undo the user's original action.
            if !succeeded, session.generation == epoch, !Task.isCancelled {
                await self?.loadBackend()
            }
            return succeeded
        }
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
