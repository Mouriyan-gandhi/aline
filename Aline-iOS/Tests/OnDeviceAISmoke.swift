import Foundation
import FoundationModels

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
            // Audit temporary unavailability followed by recovery using the real view model.
            vm.activeResume = document
            vm.sessionChatMessages = []
            OnDeviceAI.testGenerator = { _, _ in
                throw OnDeviceAI.AIError.unavailable("Synthetic model temporarily not ready")
            }
            vm.selectTextForAI(key: "summary", text: document.summary)
            vm.userAIInstruction = "Make the wording clearer"
            vm.requestAISuggestion()
            while vm.isGeneratingAI { try await Task.sleep(nanoseconds: 1_000_000) }
            precondition(vm.activeResume.summary == document.summary)
            precondition(vm.sessionChatMessages.last?.text.contains("Synthetic model temporarily not ready") == true)
            OnDeviceAI.testGenerator = { _, _ in
                #"{"targetKey":"summary","rewrite":"Developed an API serving 50 users.","explanation":"Clearer wording."}"#
            }
            vm.selectTextForAI(key: "summary", text: document.summary)
            vm.userAIInstruction = "Make the wording clearer"
            vm.requestAISuggestion()
            while vm.isGeneratingAI { try await Task.sleep(nanoseconds: 1_000_000) }
            precondition(vm.sessionChatMessages.last?.suggestedRewrite == "Developed an API serving 50 users.")
            precondition(vm.activeResume.summary == document.summary, "Recovery must still require explicit Apply")
            OnDeviceAI.testGenerator = { _, _ in return "malformed synthetic response" }
            vm.selectTextForAI(key: "summary", text: document.summary)
            vm.userAIInstruction = "Improve wording"
            vm.requestAISuggestion()
            while vm.isGeneratingAI { try await Task.sleep(nanoseconds: 1_000_000) }
            precondition(vm.sessionChatMessages.last?.text == OnDeviceAI.AIError.invalidReply.localizedDescription,
                         "Invalid responses must describe the unusable reply without claiming AI is unavailable")
            let busy = OnDeviceAI.generationFailure(for: LanguageModelSession.Error.concurrentRequests)
            precondition(busy.localizedDescription.contains("still running"))
            let missingAssets = OnDeviceAI.generationFailure(for: SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "Synthetic unavailable assets")))
            if case .unavailable = missingAssets {} else { fatalError("Missing model assets must remain an availability error") }
            let unknown = OnDeviceAI.generationFailure(for: NSError(domain: "SyntheticModelService", code: 99))
            if case .requestFailed = unknown {} else { fatalError("Unknown failures must not invent a model-download cause") }
            precondition(OnDeviceAI.generationFailure(for: OnDeviceAI.AIError.unsupportedFacts).localizedDescription == OnDeviceAI.AIError.unsupportedFacts.localizedDescription)
            precondition(vm.activeResume.summary == document.summary)
            print("PASS: temporary model failure recovers on the next request; failed/invalid results preserve the resume. Error messages distinguish unusable replies, busy sessions, missing assets, rejected facts and unknown failures.")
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
