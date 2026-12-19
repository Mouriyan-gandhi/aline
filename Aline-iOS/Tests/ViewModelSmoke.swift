import Foundation

@main
struct ViewModelSmoke {
    @MainActor
    static func main() async throws {
        // Never reuse a person's app identity for this disposable-server test.
        let testIdentity = UUID().uuidString
        try await DeviceIdentity.identityContext.withValue(testIdentity) {
            let profile = ProfileViewModel()
            await profile.loadBackend()
            precondition(profile.profile.username != "" && profile.profile.skills.isEmpty)
            var updated = profile.profile
            updated.name = "Integration Tester"
            updated.skills = ["Python"]
            profile.updateProfile(updated)
            await BackendSession.shared.waitForWrites()
            precondition(profile.profile.name == updated.name)
            updated.graduationYear = "2028"
            profile.updateProfile(updated)
            await BackendSession.shared.waitForWrites()
            updated.graduationYear = ""
            profile.updateProfile(updated)
            await BackendSession.shared.waitForWrites()
            let cleared = try await AlineAPI.profile()
            precondition(cleared.graduationYear == nil)
            let discover = DiscoverViewModel()
            await discover.loadBackend(profile: profile.profile, preferences: profile.preferences, achievements: [])
            precondition(discover.opportunities.count == 1 && discover.opportunities[0].salaryRange == "INR 30,000/month")
            let filtering = DiscoverViewModel()
            var filterJob = JobDTO(id: "full-time-filter", company: "Filter Company", platform: "test", title: "Engineer", location: "Bengaluru", applyUrl: "https://example.com")
            filterJob.jobType = "full_time"
            let fullTime = Opportunity(job: filterJob, match: MatchResult(score: 90, matchedSkills: [], missingSkills: []), isLiked: false, isApplied: false, appliedAt: nil)
            filterJob.jobType = "internship"
            let internship = Opportunity(job: filterJob, match: MatchResult(score: 90, matchedSkills: [], missingSkills: []), isLiked: false, isApplied: false, appliedAt: nil)
            filtering.opportunities = [fullTime, internship]
            filtering.filterJobType = "Full Time"
            precondition(filtering.filteredOpportunities.count == 1 && filtering.filteredOpportunities[0].opportunityType == .fullTime)
            filtering.filterJobType = "Internship"
            precondition(filtering.filteredOpportunities.count == 1 && filtering.filteredOpportunities[0].opportunityType == .internship)
            let jobID = discover.opportunities[0].id
            discover.toggleLike(for: jobID)
            discover.markApplied(for: jobID)
            await BackendSession.shared.waitForWrites()
            precondition(discover.opportunities[0].isLiked && discover.opportunities[0].isApplied)
            let resumes = ResumeViewModel()
            resumes.sourceProfile = updated
            resumes.buildFromBackendProfile()
            precondition(resumes.pendingSelectedResume?.skills == ["Python"])
            resumes.confirmTemplateAndOpenEditor(template: .standard)
            resumes.saveDocumentChanges()
            await BackendSession.shared.waitForWrites()
            await resumes.loadBackend()
            precondition(resumes.resumes.count == 1 && resumes.resumes[0].summary == updated.bio)
            let community = CommunityViewModel()
            let post = DiscussionPost(id: UUID().uuidString, type: .generalDiscussion, authorName: "You", role: "Software Engineer", timeAgo: "Just now", title: "View-model test", excerpt: "A post", fullContent: "A post", interviewStage: "Technical", applicationRoute: "Referral", currentStatus: "Offer", timeAtCompany: "Summer")
            let published = await community.publishBackend(post).value
            precondition(published)
            await community.loadBackend()
            precondition(community.posts[0].role == "Software Engineer")
            precondition(community.posts[0].interviewStage == "Technical" && community.posts[0].applicationRoute == "Referral")
            precondition(community.posts[0].currentStatus == "Offer" && community.posts[0].timeAtCompany == "Summer")
            let postID = community.posts[0].id
            community.addComment(to: postID, text: "Comment")
            await BackendSession.shared.waitForWrites()
            precondition(community.posts[0].comments.count == 1)
            let commentID = community.posts[0].comments[0].id
            community.addReply(to: postID, commentId: commentID, text: "Reply")
            await BackendSession.shared.waitForWrites()
            precondition(community.posts[0].comments[0].replies.count == 1)
            let count = community.posts[0].comments.count
            community.addReply(to: postID, commentId: "missing-comment", text: "Must fail")
            await BackendSession.shared.waitForWrites()
            precondition(BackendSession.shared.lastError != nil && community.posts[0].comments.count == count)
            community.toggleLike(for: postID)
            await BackendSession.shared.waitForWrites()
            precondition(community.posts[0].isLiked)
            let prep = InterviewPrepViewModel()
            prep.addQuestion(questionText: "Explain indexing", topic: .dbms, company: "", role: "", hint: nil, approach: nil, answer: nil)
            await BackendSession.shared.waitForWrites()
            precondition(prep.questions.count == 1)
            prep.startWizardFromCompany("No matching employer")
            precondition(prep.wizardFilteredQuestions.isEmpty, "No synthetic unsaveable questions may be inserted into the server feed")
            prep.resetWizard()
            _ = try await AlineAPI.toggleFollow(company: "Test Company")
            let companies = try await AlineAPI.companies()
            precondition(companies.contains { $0.name == "Test Company" && $0.following })
            prep.toggleSave(for: prep.questions[0].id)
            await BackendSession.shared.waitForWrites()
            precondition(prep.questions[0].isSaved)
            var staleCommit = false
            let late = BackendSession.shared.write("Stale response check") {
                try await Task.sleep(nanoseconds: 50_000_000)
                return { staleCommit = true }
            }
            await Task.yield()
            BackendSession.shared.invalidate()
            _ = await late.value
            precondition(!staleCommit)
            try await AlineAPI.deleteAccount()
            print("PASS: actual Swift view models → local backend, including mappings, job actions, resume build/save/reload, nested comments, interview save, stale-session suppression")
        }
    }
}
