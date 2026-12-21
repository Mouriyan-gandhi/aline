import Foundation

@main struct InterviewCatalogSmoke {
    @MainActor static func main() async throws {
        try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
            let dtos = try await AlineAPI.interviewQuestions()
            precondition(dtos.count == 124)
            precondition(dtos.allSatisfy { $0.sourceLicense == "MIT" && $0.sourceId == "kdn251/interviews" })
            let prep = InterviewPrepViewModel()
            await prep.loadBackend()
            precondition(prep.questions.count == 124)
            precondition(Set(prep.questions.map(\.id)).count == 124)
            precondition(prep.questions.allSatisfy { !$0.isCommunityReported && !$0.hasAIGeneratedSolution && $0.answer != nil })
            precondition(prep.allCompanies.contains("LinkedIn") && prep.allCompanies.contains("Bloomberg"))
            precondition(Array(prep.allCompanies.prefix(4)) == ["Google","Microsoft","Amazon","Apple"])
            prep.startWizardFromCompany("Amazon")
            prep.wizardSelectedRole = "Software Engineer"
            prep.wizardSelectedTopics = [.dsa]
            let amazon = prep.wizardFilteredQuestions
            precondition(!amazon.isEmpty)
            let shared = amazon.first { $0.id == "catalog:kdn251:twosum" }!
            precondition(shared.answer!.contains("Copyright (c) 2018 Kevin Naughton Jr."))
            prep.startWizardFromCompany("Airbnb")
            precondition(prep.wizardFilteredQuestions.contains { $0.id == shared.id })
            prep.startWizardFromTopic(.dsa)
            // Existing Skip leaves the company facet nil for general practice.
            prep.wizardSelectedRole = nil
            prep.wizardSelectedCompany = nil
            precondition(prep.wizardFilteredQuestions.count == 124)
            prep.startWizardFromCompany("Wells Fargo")
            precondition(prep.wizardFilteredQuestions.isEmpty)
            prep.resetWizard()
            prep.toggleSave(for: shared.id)
            await BackendSession.shared.waitForWrites()
            precondition(prep.savedQuestions.count == 1 && prep.savedQuestions[0].id == shared.id)
            prep.toggleUpvote(for: shared.id)
            await BackendSession.shared.waitForWrites()
            precondition(prep.questions.first { $0.id == shared.id }!.upvotesCount == 1)
            prep.revealSolution(for: shared.id)
            precondition(prep.revealedSolutions.contains(shared.id))
            precondition(prep.isGeneratingAISolution[shared.id] != true)
            print("PASS: licensed catalogue decodes into real iOS view models; company/general filters, original company order, attributed solutions, saves and votes work.")
        }
    }
}
