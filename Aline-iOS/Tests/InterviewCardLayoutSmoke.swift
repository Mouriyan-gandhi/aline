import SwiftUI
import Foundation

// This test uses SwiftUI's actual sizing engine and the exact app card extracted by the runner.
// It catches overflow that DTO/viewmodel tests cannot observe.
private enum Measurements {
    static var count = 0
    static var failures: [String] = []
}
private struct CardBoundsCheck: Layout {
    let width: CGFloat
    let id: String
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.init(width: width, height: nil))
        Measurements.count += 1
        if size.width > width + 0.5 || !size.height.isFinite || size.height <= 0 {
            Measurements.failures.append("\(id): proposed \(width), got \(size)")
        }
        return size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: .init(width: width, height: nil))
    }
}
private struct Catalog: Decodable { let entries: [Entry] }
private struct Entry: Decodable {
    let id: String
    let question: String
    let company: String
    let role: String
    let answer: String
    var model: InterviewQuestion {
        InterviewQuestion(id: id, questionText: question, topic: .dsa, companyName: company,
                          role: role, difficulty: "General", upvotesCount: 0, isUpvoted: false,
                          isSaved: false, hint: nil, approach: nil, answer: answer)
    }
}
@main struct InterviewCardLayoutSmoke {
    @MainActor static func main() throws {
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var cases = catalog.entries.map(\.model)
        cases.append(InterviewQuestion(id: "long-user-contribution", questionText: String(repeating: "VeryLongUnbrokenQuestion", count: 20), topic: .systemDesign,
            companyName: String(repeating: "VeryLongCompany", count: 20), role: "Cloud Solutions Architect",
            difficulty: "General", upvotesCount: 0, isUpvoted: false, isSaved: false, hint: nil, approach: nil, answer: nil, hasAIGeneratedSolution: true))
        cases.append(InterviewQuestion(id: "general", questionText: "A general question without company or role", topic: .dsa,
            companyName: nil, role: nil, difficulty: "General", upvotesCount: 0, isUpvoted: false, isSaved: false, hint: nil, approach: nil))
        // Phone width minus the existing 24-point margins on each side.
        for screenWidth: CGFloat in [320, 375, 390, 430] {
            for size: DynamicTypeSize in [.large, .accessibility3] {
                for q in cases {
                    let renderer = ImageRenderer(content:
                        CardBoundsCheck(width: screenWidth - 48, id: q.id) {
                            InterviewQuestionItemCard(q: q, onTap: {})
                                .environment(\.dynamicTypeSize, size)
                        }.frame(width: screenWidth - 48)
                    )
                    guard renderer.cgImage != nil else { fatalError("Cannot render actual card") }
                }
            }
        }
        precondition(Measurements.failures.isEmpty, Measurements.failures.prefix(12).joined(separator: "\n"))
        print("PASS: \(cases.count) actual cards fit 320/375/390/430-point phone widths at two text sizes (\(Measurements.count) layout measurements).")
    }
}
