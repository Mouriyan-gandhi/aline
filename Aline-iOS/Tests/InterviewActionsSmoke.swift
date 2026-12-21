import Foundation

private struct Scenario: Encodable {
    var delay = 0.15
    var fail = false
    var failAfterCommit = false
    var failReads = false
    var resetCounts = true
}
private struct Counts: Decodable { let save: Int; let upvote: Int; let reads: Int }
@main struct InterviewActionsSmoke {
    @MainActor private static func configure(_ value: Scenario = Scenario()) async throws {
        let _: EmptyResponse = try await APIClient.send("__test_question_actions", method: "POST", body: value)
    }
    @MainActor private static func counts() async throws -> Counts { try await APIClient.get("__test_question_actions") }
    @MainActor static func main() async throws {
        let id = "catalog:kdn251:androidunlockpatterns"
        let account = UUID().uuidString
        try await DeviceIdentity.identityContext.withValue(account) {
            let prep = InterviewPrepViewModel()
            await prep.loadBackend()
            @MainActor func current() -> InterviewQuestion { prep.questions.first { $0.id == id }! }
            try await configure()
            let save = prep.toggleSave(for: id)
            precondition(current().isSaved && prep.savedQuestions.contains { $0.id == id }, "Save must update before awaiting the server")
            let saved = await save.value
            let upvote = prep.toggleUpvote(for: id)
            precondition(current().isSaved && current().isUpvoted && current().upvotesCount == 1)
            let voted = await upvote.value
            precondition(saved && voted)
            var c = try await counts()
            precondition(c.save == 1 && c.upvote == 1 && c.reads == 0)
            precondition(prep.upvoteFeedback == 1)
            let reopened = InterviewPrepViewModel()
            await reopened.loadBackend()
            let persisted = reopened.questions.first { $0.id == id }!
            precondition(persisted.isSaved && persisted.isUpvoted && persisted.upvotesCount == 1)

            let ensured = await prep.ensureUpvoted(for: current()).value
            precondition(ensured && current().isUpvoted)
            c = try await counts(); precondition(c.upvote == 1, "Upvote Existing must never remove an existing vote")
            try await configure()
            let rapid = (0..<6).map { _ in prep.toggleSave(for: id) }
            precondition(current().isSaved)
            for task in rapid { let done = await task.value; precondition(done) }
            c = try await counts(); precondition(c.save == 0, "Cancelled-out intents need no server toggle")
            prep.toggleHint(for: id); precondition(prep.revealedHints.contains(id))
            prep.toggleHint(for: id); precondition(!prep.revealedHints.contains(id))
            prep.revealApproach(for: id); precondition(prep.revealedApproaches.contains(id))
            prep.toggleApproach(for: id); precondition(!prep.revealedApproaches.contains(id))
            prep.revealSolution(for: id); precondition(prep.revealedSolutions.contains(id))
            prep.toggleSolution(for: id); precondition(!prep.revealedSolutions.contains(id))

            // A second tap immediately reverses the first even during a delayed POST.
            try await configure(Scenario(delay: 0.2))
            let firstUnsave = prep.toggleSave(for: id)
            precondition(!current().isSaved)
            try await Task.sleep(nanoseconds: 60_000_000)
            let reverseSave = prep.toggleSave(for: id)
            precondition(current().isSaved)
            let a = await firstUnsave.value; let b = await reverseSave.value
            precondition(a && b && current().isSaved)
            let firstUnvote = prep.toggleUpvote(for: id)
            precondition(!current().isUpvoted && current().upvotesCount == 0)
            try await Task.sleep(nanoseconds: 60_000_000)
            let reverseVote = prep.toggleUpvote(for: id)
            precondition(current().isUpvoted && current().upvotesCount == 1)
            let d = await firstUnvote.value; let e = await reverseVote.value
            precondition(d && e)
            await reopened.loadBackend()
            precondition(reopened.questions.first { $0.id == id }!.isSaved)
            precondition(reopened.questions.first { $0.id == id }!.isUpvoted)

            // A failing unrelated catalogue read must not turn a successful write into failure.
            try await configure(Scenario(failReads: true))
            let unsave = prep.toggleSave(for: id)
            let unvote = prep.toggleUpvote(for: id)
            precondition(!current().isSaved && !current().isUpvoted && current().upvotesCount == 0)
            let unsaved = await unsave.value
            let unvoted = await unvote.value
            precondition(unsaved && unvoted)
            c = try await counts()
            precondition(c.save == 1 && c.upvote == 1 && c.reads == 0)

            // Rejected writes roll back, then reconcile with safe reads.
            try await configure(Scenario(fail: true))
            let failedSave = prep.toggleSave(for: id)
            precondition(current().isSaved)
            let failedSaveResult = await failedSave.value
            precondition(!failedSaveResult && !current().isSaved)
            let failedVote = prep.toggleUpvote(for: id)
            precondition(current().isUpvoted && current().upvotesCount == 1)
            let failedVoteResult = await failedVote.value
            precondition(!failedVoteResult && !current().isUpvoted && current().upvotesCount == 0)
            c = try await counts()
            precondition(c.save == 1 && c.upvote == 1 && c.reads == 2)

            // If the server committed but its response was lost, never replay the toggle.
            try await configure(Scenario(failAfterCommit: true))
            let lostSave = await prep.toggleSave(for: id).value
            precondition(!lostSave && current().isSaved)
            let lostVote = await prep.toggleUpvote(for: id).value
            precondition(!lostVote && current().isUpvoted && current().upvotesCount == 1)
            c = try await counts()
            precondition(c.save == 1 && c.upvote == 1 && c.reads == 2)
            try await configure()
            await reopened.loadBackend()
            let afterLoss = reopened.questions.first { $0.id == id }!
            precondition(afterLoss.isSaved && afterLoss.isUpvoted)

            // Session invalidation must not apply an old user's acknowledgement to a new user.
            try await configure(Scenario(delay: 0.3))
            let oldSave = prep.toggleSave(for: id)
            try await Task.sleep(nanoseconds: 40_000_000)
            BackendSession.shared.invalidate()
            prep.questions = []
            await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
                await prep.loadBackend()
                precondition(!current().isSaved && !current().isUpvoted)
                let newSave = prep.toggleSave(for: id)
                precondition(current().isSaved)
                let oldResult = await oldSave.value
                let newResult = await newSave.value
                precondition(!oldResult && newResult && current().isSaved && !current().isUpvoted)
                precondition(!prep.toggleIntents.hasPendingActions)
            }
            print("PASS: immediate Save/Upvote, rapid on/off intent, independent acknowledgements, persistence, rollback, lost-response reconciliation and account-switch isolation.")
        }
    }
}
