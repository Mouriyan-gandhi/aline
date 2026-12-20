import Foundation

@main
struct OnDeviceAISmoke {
    @MainActor
    static func main() async throws {
        defer { OnDeviceAI.testGenerator = nil }
        let identity = UUID().uuidString
        try await DeviceIdentity.identityContext.withValue(identity) {
            let vm = ResumeViewModel()
            var document = ResumeDocument.blank()
            document.summary = "Built an API serving 50 users."
            document.achievements = ["Won a campus award."]
            vm.activeResume = document
            OnDeviceAI.testGenerator = { _, _ in
                #"{"targetKey":"summary","rewrite":"Developed an API serving 50 users.","explanation":"Clearer wording."}"#
            }
            vm.selectTextForAI(key: "summary", text: "Built an API")
            vm.userAIInstruction = "Make this clearer"
            vm.requestAISuggestion()
            let deadline = Date().addingTimeInterval(10)
            while vm.isGeneratingAI && Date() < deadline { try await Task.sleep(nanoseconds: 1_000_000) }
            precondition(!vm.isGeneratingAI && vm.activeResume.summary == document.summary, "Generation must not auto-apply changes")
            let reply = vm.sessionChatMessages.last!
            precondition(reply.suggestedRewrite == "Developed an API serving 50 users.")
            vm.applyChatSuggestion(messageId: reply.id)
            precondition(vm.activeResume.summary == "Developed an API serving 50 users.")
            var other = ResumeDocument.blank()
            other.summary = document.summary
            vm.activeResume = other
            vm.applyChatSuggestion(messageId: reply.id)
            precondition(vm.activeResume.summary == other.summary, "A suggestion must not apply to a different document")
            do {
                _ = try OnDeviceAI.validated(.init(targetKey: "summary", rewrite: "Served 500 users.", explanation: ""), original: document.summary, key: "summary")
                fatalError("Invented number accepted")
            } catch OnDeviceAI.AIError.unsupportedFacts { }
            do {
                _ = try OnDeviceAI.validated(.init(targetKey: "summary", rewrite: "Built a Kubernetes API serving 50 users.", explanation: ""), original: document.summary, key: "summary")
                fatalError("Unsupported skill accepted")
            } catch OnDeviceAI.AIError.unsupportedFacts { }
            var modified = document
            precondition(!modified.replaceEditableSnippet("summary", expected: "outdated text", with: "Wrong"))
            precondition(modified.replaceEditableSnippet("ach-0", expected: "Won a campus award.", with: "Received a campus award."))
            // A canceled generation must not append its result to the new conversation.
            vm.activeResume = document
            OnDeviceAI.testGenerator = { _, _ in
                try await Task.sleep(nanoseconds: 50_000_000)
                return "Advice"
            }
            vm.userAIInstruction = "Review this"
            vm.requestAISuggestion()
            vm.cancelAIWork()
            vm.sessionChatMessages = []
            try await Task.sleep(nanoseconds: 70_000_000)
            precondition(vm.sessionChatMessages.isEmpty && !vm.isGeneratingAI)
            let prep = InterviewPrepViewModel()
            let saved = await prep.addQuestion(questionText: "Explain indexing", topic: .dbms, company: "", role: "", hint: nil, approach: nil, answer: nil).value
            precondition(saved)
            OnDeviceAI.testGenerator = { _, _ in "An index speeds matching lookups at a storage and write cost." }
            let id = prep.questions[0].id
            prep.generateAISolution(for: id)
            let solutionDeadline = Date().addingTimeInterval(10)
            while prep.isGeneratingAISolution[id] == true && Date() < solutionDeadline { try await Task.sleep(nanoseconds: 1_000_000) }
            precondition(prep.generatedSolutions[id]?.contains("index") == true && prep.revealedSolutions.contains(id))
            let reloaded = InterviewPrepViewModel()
            await reloaded.loadBackend()
            precondition(reloaded.generatedSolutions[id] == prep.generatedSolutions[id])
            try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
                let separate = try await AlineAPI.aiSolutions()
                precondition(separate.isEmpty, "AI answers must be private per account")
            }
        }
        print("On-device AI flow smoke passed with an injected generator: explicit apply, stale-source/document guards, unsupported-number rejection, cancellation and private answer persistence. Real model execution still needs a compatible device.")
    }
}
