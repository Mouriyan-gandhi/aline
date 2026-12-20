import Foundation

/// Completed request milestones, not a timer or an estimate of downloaded bytes.
struct OpportunityPreparation {
    enum Milestone: Int, Comparable {
        case starting, profile, jobs, marks, recommendations
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        var progress: Double { [0.04, 0.18, 0.48, 0.64, 0.90][rawValue] }
    }
    struct Card: Identifiable, Equatable {
        let id: String
        let company: String
        let title: String
    }
    private(set) var attempt: UUID?
    private(set) var milestone: Milestone = .starting
    private(set) var progress: Double = 0.04
    private(set) var isReady = false
    private(set) var error: String?
    private(set) var cards: [Card] = []

    mutating func begin() -> UUID {
        self = Self()
        let id = UUID()
        attempt = id
        return id
    }
    mutating func advance(_ milestone: Milestone, attempt: UUID) {
        guard self.attempt == attempt, error == nil, !isReady, milestone >= self.milestone else { return }
        self.milestone = milestone
        progress = milestone.progress
    }
    mutating func receive(_ cards: [Card], attempt: UUID) {
        guard self.attempt == attempt, error == nil, !isReady else { return }
        var companies = Set<String>()
        self.cards = Array(cards.filter { companies.insert($0.company.lowercased()).inserted }.prefix(4))
    }
    /// Call only from the successful, current-account job-array commit.
    mutating func complete(attempt: UUID) {
        guard self.attempt == attempt, error == nil, milestone == .recommendations else { return }
        progress = 1
        isReady = true
    }
    mutating func fail(attempt: UUID, message: String) {
        guard self.attempt == attempt, !isReady else { return }
        error = message
    }
    mutating func reset() { self = Self() }
    var status: String {
        if error != nil { return "Your progress is saved" }
        if isReady { return "Ready to explore" }
        switch milestone {
        case .starting: return "Preparing your opportunities"
        case .profile: return "Gathering relevant roles"
        case .jobs: return "Checking saved opportunities"
        case .marks, .recommendations: return "Matching your profile"
        }
    }
}
