import SwiftUI
import Combine

// MARK: - App Navigation & Tab State
public enum AppTab: Int, CaseIterable, Identifiable {
    case discover = 0
    case resume = 1
    case community = 2
    case profile = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .discover: return "Discover"
        case .resume: return "Resume"
        case .community: return "Community"
        case .profile: return "Profile"
        }
    }

    public var iconName: String {
        switch self {
        case .discover: return "sparkles"
        case .resume: return "text.document"
        case .community: return "person.3"
        case .profile: return "person.crop.circle"
        }
    }
}

public enum NotificationCategory: String, CaseIterable {
    case opportunities = "Opportunity"
    case community = "Community"
}

@MainActor
public final class AppNavigationViewModel: ObservableObject {
    private let usesPreviewOverrides: Bool
    @Published public var currentTab: AppTab = .discover
    @Published public var isAuthenticated: Bool
    @Published var isPreparingOpportunities = false
    @Published public var hasCompletedOnboarding: Bool
    /// Counts sign-ins, new accounts and finished onboarding; the app plays a success haptic on each
    @Published public private(set) var successFeedback: Int = 0
    @Published public var currentUserFullName: String
    @Published public var currentUserEmail: String
    @Published public var currentUserPhone: String
    @Published public var showNotificationsSheet: Bool = false
    @Published public var notificationsInitialCategory: NotificationCategory = .opportunities
    @Published var communityNotifications: [CommunityNotificationItem] = []
    @Published var opportunityNotifications: [OpportunityNoticeDTO] = []
    var remainingUnreadCount: Int {
        communityNotifications.filter { $0.isUnread && !readNotificationIDs.contains($0.id) }.count + opportunityNotifications.filter { !$0.isRead && !readNotificationIDs.contains($0.id) }.count
    }
    @Published public var unreadNotificationsCount: Int = 0
    /// Notifications opened one by one; "Mark all read" clears every dot by zeroing the count
    @Published public var readNotificationIDs: Set<String> = []

    public var currentUserFirstName: String {
        currentUserFullName.components(separatedBy: " ").first ?? currentUserFullName
    }

    /// Whether a notification that arrived unread still shows its dot
    public func isNotificationUnread(_ id: String, initiallyUnread: Bool) -> Bool {
        initiallyUnread && unreadNotificationsCount > 0 && !readNotificationIDs.contains(id)
    }

    /// Marks one notification read; returns whether it was still unread
    @discardableResult
    public func markNotificationRead(_ id: String, initiallyUnread: Bool) -> Bool {
        let wasUnread = isNotificationUnread(id, initiallyUnread: initiallyUnread)
        BackendSession.shared.write("Read notifications") {
            try await AlineAPI.markNotificationsRead([id])
            return {
                self.readNotificationIDs.insert(id)
                self.unreadNotificationsCount = self.remainingUnreadCount
            }
        }
        return wasUnread
    }
    public func markAllNotificationsRead() {
        let ids = communityNotifications.map(\.id) + opportunityNotifications.map(\.id)
        BackendSession.shared.write("Read notifications") {
            try await AlineAPI.markNotificationsRead(ids)
            return {
                self.readNotificationIDs.formUnion(ids)
                self.unreadNotificationsCount = self.remainingUnreadCount
            }
        }
    }
    @Published public var targetOpportunity: Opportunity? = nil
    @Published public var targetCommunityPost: DiscussionPost? = nil
    @Published public var targetInterviewOpportunity: Opportunity? = nil

    public func openInterviewPrep(for opportunity: Opportunity) {
        self.targetInterviewOpportunity = opportunity
        self.currentTab = .community
    }

    public func returnToJob(_ opportunity: Opportunity) {
        self.targetOpportunity = opportunity
        self.currentTab = .discover
    }

    public func openNotifications(category: NotificationCategory = .opportunities) {
        self.notificationsInitialCategory = category
        self.showNotificationsSheet = true
    }

    public init(
        isAuthenticated: Bool? = nil,
        hasCompletedOnboarding: Bool? = nil
    ) {
        let defaults = UserDefaults.standard
        usesPreviewOverrides = isAuthenticated != nil || hasCompletedOnboarding != nil
        self.isAuthenticated = isAuthenticated ?? false
        self.hasCompletedOnboarding = hasCompletedOnboarding ?? false
        self.currentUserFullName = ""
        self.currentUserEmail = ""
        self.currentUserPhone = ""
        defaults.removeObject(forKey: "userPassword")

        // Automatically sync whenever user profile updates anywhere in the app
        NotificationCenter.default.addObserver(
            forName: .userProfileDidUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                if let updated = notification.object as? UserProfile {
                    let clean = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        self?.currentUserFullName = clean
                    }
                }
            }
        }
    }

    private func clearPrivateCache() {
        let defaults = UserDefaults.standard
        for key in ["isAuthenticated", "hasCompletedOnboarding", "signedInAccountID", "userFullName", "userEmail", "userPhone", "userPassword", "savedLastVisitedQuestionSession", "pendingOpportunityPreparationAccount", "appliedOpportunityTimestamps", "likedOpportunityIDs", "unlikedSampleOpportunityIDs", "savedUserProfile", "savedUserAchievements", "preferredLocations", "openToAnyLocation", "userLocation", "userBio", "userEducation", "userInstitution", "userGraduationYear", "userLinkedIn", "userGitHub", "userPortfolio"] {
            defaults.removeObject(forKey: key)
        }
        currentUserFullName = ""
        currentUserEmail = ""
        currentUserPhone = ""
    }

    /// Only a real Supabase session and the account's server profile may open the app.
    @discardableResult
    public func completeAuthenticatedLogin() async throws -> Bool {
        _ = try await SupabaseAuth.shared.accessToken()
        let generation = AuthSessionStorage.shared.generation
        guard let session = AuthSessionStorage.shared.read() else { throw SignInError.notSignedIn }
        let dto = try await DeviceIdentity.identityContext.withValue(session.user.id) { try await AlineAPI.profile() }
        guard generation == AuthSessionStorage.shared.generation,
              AuthSessionStorage.shared.read()?.user.id == session.user.id else { throw SignInError.sessionChanged }
        BackendSession.shared.invalidate()
        NotificationCenter.default.post(name: .backendSessionDidReset, object: nil)
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "signedInAccountID") != session.user.id { clearPrivateCache() }
        let profile = UserProfile(dto: dto, fallbackName: session.user.displayName)
        currentUserFullName = profile.name
        currentUserEmail = session.user.email ?? ""
        currentUserPhone = session.user.userMetadata?.phone ?? ""
        defaults.set(session.user.id, forKey: "signedInAccountID")
        defaults.set(currentUserFullName, forKey: "userFullName")
        defaults.set(currentUserEmail, forKey: "userEmail")
        defaults.set(currentUserPhone, forKey: "userPhone")
        defaults.set(profile.location, forKey: "userLocation")
        defaults.set(profile.bio, forKey: "userBio")
        defaults.set(profile.education, forKey: "userEducation")
        defaults.set(profile.institution, forKey: "userInstitution")
        defaults.set(profile.graduationYear, forKey: "userGraduationYear")
        defaults.set(profile.linkedInURL, forKey: "userLinkedIn")
        defaults.set(profile.githubURL, forKey: "userGitHub")
        defaults.set(profile.portfolioURL, forKey: "userPortfolio")
        defaults.set(try JSONEncoder().encode(profile), forKey: "savedUserProfile")
        if let preferences = dto.preferences {
            defaults.set(preferences.preferredLocations, forKey: PreferredLocations.citiesKey)
            defaults.set(preferences.isOpenToAnyLocation, forKey: PreferredLocations.anyKey)
        }
        hasCompletedOnboarding = dto.onboardingCompleted == true
        // Every authenticated entry starts with fresh view models. Keep Discover hidden
        // until its job array is ready, including returning sign-ins and app restoration.
        isPreparingOpportunities = hasCompletedOnboarding
        if isPreparingOpportunities {
            defaults.set(session.user.id, forKey: "pendingOpportunityPreparationAccount")
        }
        defaults.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding")
        defaults.set(true, forKey: "isAuthenticated")
        currentTab = .discover
        isAuthenticated = true
        successFeedback += 1
        return !hasCompletedOnboarding
    }

    public func restoreAuthenticatedSession() async {
        guard !usesPreviewOverrides, !isAuthenticated, AuthSessionStorage.shared.read() != nil else { return }
        do { try await completeAuthenticatedLogin() }
        catch { NSLog("Aline session restoration: %@", error.localizedDescription) }
    }

    public func completeOnboarding(preferredLocations: [String] = [], openToAnyLocation: Bool = false) {
        // Remember the cities picked in onboarding; Discover shows jobs there first
        UserDefaults.standard.set(preferredLocations, forKey: PreferredLocations.citiesKey)
        UserDefaults.standard.set(openToAnyLocation, forKey: PreferredLocations.anyKey)
        // Always land on the Discover dashboard, not whichever tab was open before signing out
        self.currentTab = .discover
        if let account = AuthSessionStorage.shared.read()?.user.id {
            UserDefaults.standard.set(account, forKey: "pendingOpportunityPreparationAccount")
        }
        self.isPreparingOpportunities = true
        self.hasCompletedOnboarding = true
        UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
        successFeedback += 1
    }

    func finishOpportunityPreparation() {
        isPreparingOpportunities = false
        if UserDefaults.standard.string(forKey: "pendingOpportunityPreparationAccount") == AuthSessionStorage.shared.read()?.user.id {
            UserDefaults.standard.removeObject(forKey: "pendingOpportunityPreparationAccount")
        }
    }

    public func signOut() {
        let oldSession = AuthSessionStorage.shared.read()
        let oldToken = oldSession?.accessToken
        #if canImport(UIKit)
        PushRegistration.shared.detachForSignOut(session: oldSession)
        #endif
        AuthSessionStorage.shared.clear()
        BackendSession.shared.invalidate()
        clearPrivateCache()
        NotificationCenter.default.post(name: .backendSessionDidReset, object: nil)
        self.isAuthenticated = false
        self.isPreparingOpportunities = false
        self.hasCompletedOnboarding = false
        if let oldToken { Task { await SupabaseAuth.shared.revoke(oldToken) } }
    }

    @discardableResult
    public func deleteAccount() -> Task<Bool, Never> {
        BackendSession.shared.write("Delete account") {
            try await AlineAPI.deleteAccount()
            return { [self] in
                let defaults = UserDefaults.standard
                defaults.removeObject(forKey: "isAuthenticated")
                defaults.removeObject(forKey: "hasCompletedOnboarding")
                defaults.removeObject(forKey: "userFullName")
                defaults.removeObject(forKey: "userEmail")
                defaults.removeObject(forKey: "userPhone")
                defaults.removeObject(forKey: "userPassword")
                defaults.removeObject(forKey: "savedLastVisitedQuestionSession")
                defaults.removeObject(forKey: "appliedOpportunityTimestamps")
                defaults.removeObject(forKey: "likedOpportunityIDs")
                defaults.removeObject(forKey: "unlikedSampleOpportunityIDs")
        
                AuthSessionStorage.shared.clear()
                self.currentUserFullName = ""
                self.currentUserEmail = ""
                self.currentUserPhone = ""
                for key in ["savedUserProfile", "savedUserAchievements", "preferredLocations", "openToAnyLocation", "userLocation", "userBio", "userEducation", "userInstitution", "userGraduationYear", "userLinkedIn", "userGitHub", "userPortfolio"] { defaults.removeObject(forKey: key) }
                DeviceIdentity.reset()
                BackendSession.shared.invalidate()
                NotificationCenter.default.post(name: .backendSessionDidReset, object: nil)
                self.isPreparingOpportunities = false
                self.hasCompletedOnboarding = false
                self.isAuthenticated = false
            }
        }
    }
}

// MARK: - Discover & Stacked Card ViewModel
@MainActor
public final class DiscoverViewModel: ObservableObject {
    @Published public var opportunities: [Opportunity] = []
    @Published public var searchQuery: String = ""
    @Published public var selectedFilterTab: FilterTab = .recommended
    @Published public var showFilterSheet: Bool = false
    @Published public var selectedOpportunity: Opportunity? = nil

    // Stacked Card Interaction State
    @Published public var expandedCardId: String? = "opp-google-4" // Google expanded by default like screenshot!
    
    // Filters (Matching Figma Design & Multi-Select Search Options)
    @Published public var filterJobType: String = "All"
    @Published public var filterRole: String = "All Roles"
    @Published public var filterLocation: String = "All"
    @Published public var filterWorkMode: String = "All"
    @Published public var filterSkill: String = "All Skills"
    @Published public var filterCompany: String = "All Companies"
    @Published public var filterGradYear: String = "All Years"
    @Published public var filterPostedTime: String = "All"
    @Published public var isMoreFiltersExpanded: Bool = false
    @Published public var filterMinMatch: Int = 80

    // Multi-Select Sets for Search and Select (Roles, Locations, Skills, Companies)
    @Published public var selectedRoles: Set<String> = []
    @Published public var selectedLocations: Set<String> = []
    @Published public var selectedSkills: Set<String> = []
    @Published public var selectedCompanies: Set<String> = []

    public var activeFilterCount: Int {
        var count = 0
        if filterJobType != "All" { count += 1 }
        if filterWorkMode != "All" { count += 1 }
        if filterGradYear != "All Years" { count += 1 }
        if filterPostedTime != "All" { count += 1 }
        count += selectedRoles.count
        if selectedRoles.isEmpty && filterRole != "All Roles" { count += 1 }
        count += selectedLocations.count
        if selectedLocations.isEmpty && filterLocation != "All" { count += 1 }
        count += selectedSkills.count
        if selectedSkills.isEmpty && filterSkill != "All Skills" { count += 1 }
        count += selectedCompanies.count
        if selectedCompanies.isEmpty && filterCompany != "All Companies" { count += 1 }
        return count
    }

    public enum FilterTab: String, CaseIterable {
        case recommended = "Recommended"
        case liked = "Liked"
        case applied = "Applied"
    }

    public var filteredOpportunities: [Opportunity] {
        var list = opportunities

        switch selectedFilterTab {
        case .recommended:
            break
        case .liked:
            list = list.filter { $0.isLiked }
        case .applied:
            list = list.filter { $0.isApplied }
        }

        if !searchQuery.isEmpty {
            list = list.filter {
                $0.roleTitle.localizedCaseInsensitiveContains(searchQuery) ||
                $0.companyName.localizedCaseInsensitiveContains(searchQuery) ||
                $0.skills.contains { $0.localizedCaseInsensitiveContains(searchQuery) }
            }
        }

        if filterJobType != "All" {
            let target: Opportunity.OpportunityType = filterJobType == "Full Time" ? .fullTime : .internship
            list = list.filter { $0.opportunityType == target }
        }

        if filterWorkMode != "All" {
            let mode = filterWorkMode.lowercased().replacingOccurrences(of: "-", with: "")
            list = list.filter {
                $0.workMode.rawValue.lowercased().replacingOccurrences(of: "-", with: "") == mode
            }
        }

        // Location filtering: multiple selection supported + single string fallback
        let activeLocations = selectedLocations.filter { $0 != "All" && !$0.isEmpty }
        if !activeLocations.isEmpty {
            list = list.filter { opp in
                activeLocations.contains { loc in opp.location.localizedCaseInsensitiveContains(loc) }
            }
        } else if filterLocation != "All" {
            list = list.filter { $0.location.localizedCaseInsensitiveContains(filterLocation) }
        }

        // Role filtering: multiple selection supported + single string fallback
        let activeRoles = selectedRoles.filter { $0 != "All Roles" && !$0.isEmpty }
        if !activeRoles.isEmpty {
            list = list.filter { opp in
                activeRoles.contains { role in opp.roleTitle.localizedCaseInsensitiveContains(role) }
            }
        } else if filterRole != "All Roles" {
            list = list.filter { $0.roleTitle.localizedCaseInsensitiveContains(filterRole) }
        }

        // Skill filtering: multiple selection supported + single string fallback
        let activeSkills = selectedSkills.filter { $0 != "All Skills" && !$0.isEmpty }
        if !activeSkills.isEmpty {
            list = list.filter { opp in
                opp.skills.contains { oppSkill in
                    activeSkills.contains { s in oppSkill.localizedCaseInsensitiveContains(s) }
                }
            }
        } else if filterSkill != "All Skills" {
            list = list.filter { $0.skills.contains { $0.localizedCaseInsensitiveContains(filterSkill) } }
        }

        // Company filtering: multiple selection supported + single string fallback
        let activeCompanies = selectedCompanies.filter { $0 != "All Companies" && !$0.isEmpty }
        if !activeCompanies.isEmpty {
            list = list.filter { opp in
                activeCompanies.contains { comp in opp.companyName.localizedCaseInsensitiveContains(comp) }
            }
        } else if filterCompany != "All Companies" {
            list = list.filter { $0.companyName.localizedCaseInsensitiveContains(filterCompany) }
        }

        if filterGradYear != "All Years" {
            list = list.filter { $0.eligibleGradYears.localizedCaseInsensitiveContains(filterGradYear) }
        }

        // Posted Time filter & sorting (strictly highest to lowest match score by default)
        if filterPostedTime == "Recent" {
            list = list.filter { $0.recencyInMinutes <= 7 * 1440 }
            list.sort { $0.matchScore > $1.matchScore }
        } else if filterPostedTime == "Newest to Oldest" {
            list.sort {
                if $0.recencyInMinutes != $1.recencyInMinutes {
                    return $0.recencyInMinutes < $1.recencyInMinutes
                }
                return $0.matchScore > $1.matchScore
            }
        } else if filterPostedTime == "Oldest to Newest" {
            list.sort {
                if $0.recencyInMinutes != $1.recencyInMinutes {
                    return $0.recencyInMinutes > $1.recencyInMinutes
                }
                return $0.matchScore > $1.matchScore
            }
        } else {
            list.sort { $0.matchScore > $1.matchScore }
        }

        return list
    }

    // Only opportunities with match score > 85%, strictly arranged highest to lowest match
    public var recommendedOpportunities: [Opportunity] {
        rankedByLocation(filteredOpportunities.filter { $0.matchScore > 85 })
    }

    /// Cities the user prefers (from onboarding or Career Preferences); empty means no preference
    @Published public var preferredLocations: [String] = PreferredLocations.saved()

    /// Whether a job is in one of the preferred cities ("Remote" also matches "London / Remote")
    public func isInPreferredLocation(_ opportunity: Opportunity) -> Bool {
        preferredLocations.contains { city in
            PreferredLocations.places(for: city).contains { opportunity.location.localizedCaseInsensitiveContains($0) }
        }
    }

    /// Jobs in the preferred cities first, then the rest; highest match first within each group
    private func rankedByLocation(_ list: [Opportunity]) -> [Opportunity] {
        list.sorted { a, b in
            let aPreferred = isInPreferredLocation(a), bPreferred = isInPreferredLocation(b)
            if aPreferred != bPreferred { return aPreferred }
            return a.matchScore > b.matchScore
        }
    }

    // All opportunities with match score <= 85% (showing all roles across tech regardless of onboarding choice), strictly highest to lowest match
    public var exploreMoreOpportunities: [Opportunity] {
        var list = opportunities.filter { $0.matchScore <= 85 }

        switch selectedFilterTab {
        case .recommended:
            break
        case .liked:
            list = list.filter { $0.isLiked }
        case .applied:
            list = list.filter { $0.isApplied }
        }

        if !searchQuery.isEmpty {
            list = list.filter {
                $0.roleTitle.localizedCaseInsensitiveContains(searchQuery) ||
                $0.companyName.localizedCaseInsensitiveContains(searchQuery) ||
                $0.skills.contains { $0.localizedCaseInsensitiveContains(searchQuery) }
            }
        }

        if filterJobType != "All" {
            let target = (filterJobType == "Full Time") ? "fullTime" : "internship"
            list = list.filter { $0.opportunityType.rawValue.localizedCaseInsensitiveContains(target) }
        }

        if filterWorkMode != "All" {
            let mode = filterWorkMode.lowercased().replacingOccurrences(of: "-", with: "")
            list = list.filter {
                $0.workMode.rawValue.lowercased().replacingOccurrences(of: "-", with: "") == mode
            }
        }

        let activeLocations = selectedLocations.filter { $0 != "All" && !$0.isEmpty }
        if !activeLocations.isEmpty {
            list = list.filter { opp in
                activeLocations.contains { loc in opp.location.localizedCaseInsensitiveContains(loc) }
            }
        } else if filterLocation != "All" {
            list = list.filter { $0.location.localizedCaseInsensitiveContains(filterLocation) }
        }

        if filterGradYear != "All Years" {
            list = list.filter { $0.eligibleGradYears.localizedCaseInsensitiveContains(filterGradYear) }
        }

        // Posted Time filter & sorting (strictly highest to lowest match score by default)
        if filterPostedTime == "Recent" {
            list = list.filter { $0.recencyInMinutes <= 7 * 1440 }
            return rankedByLocation(list)
        } else if filterPostedTime == "Newest to Oldest" {
            list.sort {
                if $0.recencyInMinutes != $1.recencyInMinutes {
                    return $0.recencyInMinutes < $1.recencyInMinutes
                }
                return $0.matchScore > $1.matchScore
            }
        } else if filterPostedTime == "Oldest to Newest" {
            list.sort {
                if $0.recencyInMinutes != $1.recencyInMinutes {
                    return $0.recencyInMinutes > $1.recencyInMinutes
                }
                return $0.matchScore > $1.matchScore
            }
        } else {
            // Default order: preferred cities first, then by match (an explicit date sort above wins)
            return rankedByLocation(list)
        }

        return list
    }

    public func resetFilters() {
        filterJobType = "All"
        filterRole = "All Roles"
        filterLocation = "All"
        filterWorkMode = "All"
        filterSkill = "All Skills"
        filterCompany = "All Companies"
        filterGradYear = "All Years"
        filterPostedTime = "All"
        filterMinMatch = 80
        selectedRoles.removeAll()
        selectedLocations.removeAll()
        selectedSkills.removeAll()
        selectedCompanies.removeAll()
        searchQuery = ""
    }

    /// Counts likes (not unlikes); the app plays a light tap on each
    @Published public private(set) var likeFeedback: Int = 0
    /// Counts jobs marked as applied; the app plays a success haptic on each
    @Published public private(set) var appliedFeedback: Int = 0

    private static let appliedTimestampsKey = "appliedOpportunityTimestamps"
    private static let likedIDsKey = "likedOpportunityIDs"
    private static let unlikedSampleIDsKey = "unlikedSampleOpportunityIDs"

    public func toggleLike(for id: String) {
        BackendSession.shared.write("Like job") {
            guard let current = self.opportunities.first(where: { $0.id == id }) else { return {} }
            let liked = !current.isLiked
            try await AlineAPI.markJob(id, liked: liked)
            return { [self] in
                if let index = self.opportunities.firstIndex(where: { $0.id == id }) {
                    self.opportunities[index].isLiked = liked
                    if liked { self.likeFeedback += 1 }
                }
            }
        }
    }

    public func markApplied(for id: String) {
        BackendSession.shared.write("Mark applied job") {
            try await AlineAPI.markJob(id, applied: true)
            let marks = try await AlineAPI.jobMarks()
            let mark = marks.first { $0.jobId == id }
            return { [self] in
                if let index = self.opportunities.firstIndex(where: { $0.id == id }) {
                    if !self.opportunities[index].isApplied { self.appliedFeedback += 1 }
                    self.opportunities[index].isApplied = mark?.applied ?? true
                    self.opportunities[index].applicationDate = mark?.appliedAt.map { "Applied " + RelativeTime.shortLabel(isoString: $0) }
                }
            }
        }
    }

    public init() {}

    private func hydratePersistedStates() {
        let defaults = UserDefaults.standard
        let appliedMap = defaults.dictionary(forKey: Self.appliedTimestampsKey) as? [String: Double] ?? [:]
        let likedIDs = Set(defaults.stringArray(forKey: Self.likedIDsKey) ?? [])
        let unlikedSampleIDs = Set(defaults.stringArray(forKey: Self.unlikedSampleIDsKey) ?? [])

        for index in opportunities.indices {
            let id = opportunities[index].id
            if let timestamp = appliedMap[id] {
                opportunities[index].isApplied = true
                opportunities[index].applicationDate = Self.formattedApplicationDate(from: timestamp)
            }
            if likedIDs.contains(id) {
                opportunities[index].isLiked = true
            } else if unlikedSampleIDs.contains(id) {
                opportunities[index].isLiked = false
            }
        }
    }

    private func persistAppliedTimestamp(_ timestamp: Double, for id: String) {
        let defaults = UserDefaults.standard
        var appliedMap = defaults.dictionary(forKey: Self.appliedTimestampsKey) as? [String: Double] ?? [:]
        appliedMap[id] = timestamp
        defaults.set(appliedMap, forKey: Self.appliedTimestampsKey)
    }

    private func persistLikeState(for id: String, isLiked: Bool) {
        let defaults = UserDefaults.standard
        var likedIDs = Set(defaults.stringArray(forKey: Self.likedIDsKey) ?? [])
        var unlikedSampleIDs = Set(defaults.stringArray(forKey: Self.unlikedSampleIDsKey) ?? [])
        if isLiked {
            likedIDs.insert(id)
            unlikedSampleIDs.remove(id)
        } else {
            likedIDs.remove(id)
            unlikedSampleIDs.insert(id)
        }
        defaults.set(Array(likedIDs), forKey: Self.likedIDsKey)
        defaults.set(Array(unlikedSampleIDs), forKey: Self.unlikedSampleIDsKey)
    }

    private static func formattedApplicationDate(from timestamp: Double) -> String {
        let elapsed = max(0, Date().timeIntervalSince1970 - timestamp)
        if elapsed < 60 {
            return "Applied just now"
        } else if elapsed < 3600 {
            let mins = Int(elapsed / 60)
            return "Applied \(mins)m ago"
        } else if elapsed < 86400 {
            let hours = Int(elapsed / 3600)
            return "Applied \(hours)h ago"
        } else {
            let days = Int(elapsed / 86400)
            return days == 1 ? "Applied 1 day ago" : "Applied \(days) days ago"
        }
    }
}

// MARK: - Resume & AI Tailoring ViewModel
@MainActor
public final class ResumeViewModel: ObservableObject {
    var sourceProfile: UserProfile = .empty
    var sourceAchievements: [AchievementItem] = []
    @Published public var resumes: [ResumeDocument] = []
    @Published public var activeResume: ResumeDocument = .blank()
    @Published public var selectedFilterTab: ResumeFilterTab = .all
    @Published public var searchQuery: String = ""
    @Published public var activeTargetOpportunity: Opportunity? = nil
    /// Job picked via "Tailor Resume with AI"; the dashboard asks which resume to tailor while this is set
    @Published public var tailoringJob: Opportunity? = nil
    
    @Published public var showUploadSheet: Bool = false
    
    // Step 2 & 3: Template Sheet & Full Screen Navigation
    @Published public var showTemplatePickerSheet: Bool = false
    @Published public var pendingSelectedResume: ResumeDocument? = nil
    @Published public var selectedTemplateChoice: ResumeDocument.ResumeTemplate = .standard
    @Published public var shouldNavigateToEditor: Bool = false
    /// Opens the final A4 preview straight from the dashboard's resume menu
    @Published public var shouldNavigateToDirectPreview: Bool = false
    
    // Step 4 & 5: In-Editor Text Selection & AI Session Chat History
    @Published public var selectedSnippetTargetKey: String? = nil // e.g. "proj-0-bullet-0"
    @Published public var selectedSnippetText: String = ""
    @Published public var showAIPanel: Bool = false
    @Published public var userAIInstruction: String = ""
    @Published public var isGeneratingAI: Bool = false
    private var aiTask: Task<Void, Never>?
    private var aiRequest = UUID()

    public func cancelAIWork() {
        aiTask?.cancel()
        aiTask = nil
        aiRequest = UUID()
        isGeneratingAI = false
    }
    @Published public var sessionChatMessages: [AIChatMessage] = []
    /// Counts AI changes applied, resumes saved and PDFs downloaded; the app plays a success haptic on each
    @Published public private(set) var successFeedback: Int = 0
    @Published public var showSavedBanner: Bool = false
    /// Resume point just changed by Apply to Resume; the editor scrolls to it and highlights it briefly
    @Published public var flashedTargetKey: String? = nil
    
    // Step 6: Save & Preview & PDF Download
    @Published public var shouldNavigateToPrintPreview: Bool = false
    @Published public var isDownloadingPDF: Bool = false
    @Published public var hasDownloadedPDF: Bool = false
    @Published public var showDownloadConfirmation: Bool = false

    public init() {
        // Observe profile updates
        NotificationCenter.default.addObserver(
            forName: .userProfileDidUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                if let updated = notification.object as? UserProfile {
                    self?.syncWithProfile(updated)
                }
            }
        }


    }

    public enum ResumeFilterTab: String, CaseIterable {
        case all = "All Resumes"
        case tailored = "Tailored Roles"
        case base = "Master / Default"
    }

    public var filteredResumes: [ResumeDocument] {
        var list = resumes

        switch selectedFilterTab {
        case .all:
            break
        case .tailored:
            list = list.filter { $0.targetCompany != nil && !$0.isDefault }
        case .base:
            list = list.filter { $0.isDefault }
        }

        if !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            let query = searchQuery.lowercased()
            list = list.filter {
                $0.title.lowercased().contains(query) ||
                $0.fileName.lowercased().contains(query) ||
                ($0.targetCompany?.lowercased().contains(query) ?? false) ||
                $0.skills.contains { $0.lowercased().contains(query) }
            }
        }

        return list
    }

    /// "Tailor Resume with AI" from a job: back to the dashboard root so the user picks a resume and template
    public func startTailoring(for opp: Opportunity) {
        self.activeTargetOpportunity = opp
        self.tailoringJob = opp
        self.showAIPanel = false
        self.showTemplatePickerSheet = false
        self.shouldNavigateToPrintPreview = false
        self.shouldNavigateToDirectPreview = false
        self.shouldNavigateToEditor = false
    }

    public func cancelTailoring() {
        self.tailoringJob = nil
    }

    public func setTargetOpportunity(_ opp: Opportunity) {
        self.activeTargetOpportunity = opp
        if let matching = resumes.first(where: { $0.targetCompany == opp.companyName }) {
            self.activeResume = matching
        }
    }

    // Step 2: User taps resume -> open template choice sheet with visual previews
    public func selectResumeForEditing(_ resume: ResumeDocument) {
        self.pendingSelectedResume = resume
        self.selectedTemplateChoice = resume.selectedTemplate
        self.showTemplatePickerSheet = true
    }

    // Step 3: Template confirmed -> navigate to full-screen editor
    public func confirmTemplateAndOpenEditor(template: ResumeDocument.ResumeTemplate) {
        cancelAIWork()
        guard var resume = pendingSelectedResume else { return }
        resume.selectedTemplate = template
        if let job = tailoringJob {
            var record = ResumeRecord(resume)
            record.id = UUID().uuidString
            resume = record.document
            resume.isDefault = false
            resume.sourceContentType = nil // Derived JSON/PDF copy; original bytes stay on the source document.
            resume.targetCompany = job.companyName
            resume.targetCompanySymbol = job.companySymbol
            resume.matchScore = job.matchScore
            resume.optimizationCount = 0
            resume.title = "\(resume.title) · \(job.companyName)"
        }
        self.activeResume = resume
        self.showTemplatePickerSheet = false
        // Reset selection state and start session chat
        self.selectedSnippetTargetKey = nil
        self.selectedSnippetText = ""
        self.showAIPanel = false
        self.sessionChatMessages = [
            AIChatMessage(
                sender: .ai,
                text: "AI Assistant ready for \(resume.title). Tap any text in your resume and tell me what you'd like to improve."
            )
        ]
        self.shouldNavigateToEditor = true

        if let job = tailoringJob {
            tailoringJob = nil
            beginTailoringChat(for: job)
        }
    }

    // MARK: Tailoring to a job
    /// Skills the job lists that the resume match didn't detect
    public static func missingSkills(for job: Opportunity) -> [String] {
        job.skills.filter { !job.detectedKeywords.contains($0) }
    }

    /// Hands the job description, missing skills and keywords to the AI chat, then suggests point-by-point rewrites
    private func beginTailoringChat(for job: Opportunity) {
        cancelAIWork()
        let document = activeResume
        let epoch = BackendSession.shared.generation
        let requestID = aiRequest
        sessionChatMessages = [AIChatMessage(sender: .user, text: "Tailor my resume for the \(job.roleTitle) role at \(job.companyName).")]
        isGeneratingAI = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if self.aiRequest == requestID && self.activeResume.id == document.id && BackendSession.shared.generation == epoch { self.showAIPanel = true }
        }
        aiTask = Task { @MainActor in
            defer { if aiRequest == requestID { isGeneratingAI = false } }
            do {
                let rewrites = try await OnDeviceAI.tailoring(resume: document, job: job)
                guard !Task.isCancelled, aiRequest == requestID, activeResume.id == document.id, BackendSession.shared.generation == epoch else { return }
                if rewrites.isEmpty {
                    sessionChatMessages.append(AIChatMessage(sender: .ai, text: "No justified bullet rewrite was produced. Add factual experience or select a point to work on."))
                } else {
                    sessionChatMessages += rewrites.map {
                        AIChatMessage(sender: .ai, text: $0.explanation, targetKey: $0.targetKey,
                                      originalText: document.editableSnippets[$0.targetKey], suggestedRewrite: $0.rewrite, resumeID: document.id)
                    }
                }
            } catch {
                guard !Task.isCancelled, aiRequest == requestID, BackendSession.shared.generation == epoch else { return }
                sessionChatMessages.append(AIChatMessage(sender: .ai, text: error.localizedDescription))
            }
        }
    }

    // Step 4: Text selected in editor
    public func selectTextForAI(key: String, text: String) {
        self.selectedSnippetTargetKey = key
        self.selectedSnippetText = text
    }

    public func openAIPanel() {
        self.userAIInstruction = ""
        self.showAIPanel = true
    }

    // Step 5: User gives prompt -> AI generates suggestion and appends to session chat
    public func requestAISuggestion() {
        guard !isGeneratingAI, !userAIInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !selectedSnippetText.isEmpty else { return }
        let instruction = userAIInstruction.isEmpty ? "Improve the wording without adding new facts." : userAIInstruction
        let selected = selectedSnippetText
        var key = selectedSnippetTargetKey
        let document = activeResume
        if key == "selection", !selected.isEmpty {
            let candidates = document.editableSnippets.filter { !$0.value.isEmpty && $0.value.contains(selected) }
            key = candidates.count == 1 ? candidates.first?.key : nil
        }
        let original = key.flatMap { document.editableSnippets[$0] }
        sessionChatMessages.append(AIChatMessage(sender: .user, text: instruction, targetKey: key, originalText: selected))
        userAIInstruction = ""
        selectedSnippetText = ""
        selectedSnippetTargetKey = nil
        let epoch = BackendSession.shared.generation
        aiRequest = UUID()
        let requestID = aiRequest
        isGeneratingAI = true
        aiTask = Task { @MainActor in
            defer { if aiRequest == requestID { isGeneratingAI = false } }
            do {
                let reply: AIChatMessage
                if let key, let original {
                    let useSelection = original.count > 3000 && !selected.isEmpty && selected.count <= 2500
                    let value = try await OnDeviceAI.rewrite(original: useSelection ? selected : original, key: key, instruction: instruction + (selected.isEmpty ? "" : "\nFocus on this selection within the original: " + selected))
                    var proposed = value.rewrite
                    if useSelection {
                        guard let range = original.range(of: selected), original.range(of: selected, range: range.upperBound..<original.endIndex) == nil else { throw OnDeviceAI.AIError.invalidReply }
                        proposed = original.replacingCharacters(in: range, with: value.rewrite)
                    }
                    reply = AIChatMessage(sender: .ai, text: value.explanation, targetKey: key, originalText: original, suggestedRewrite: proposed, resumeID: document.id)
                } else {
                    let text = try await OnDeviceAI.advice(resume: document, request: instruction + (selected.isEmpty ? "" : "\nSelected text: " + selected))
                    reply = AIChatMessage(sender: .ai, text: text)
                }
                guard !Task.isCancelled, aiRequest == requestID, activeResume.id == document.id, BackendSession.shared.generation == epoch else { return }
                sessionChatMessages.append(reply)
            } catch {
                guard !Task.isCancelled, aiRequest == requestID, BackendSession.shared.generation == epoch else { return }
                sessionChatMessages.append(AIChatMessage(sender: .ai, text: error.localizedDescription))
            }
        }
    }

    // Step 6: Apply specific suggestion from chat history into the resume
    public func applyChatSuggestion(messageId: String) {
        guard let index = sessionChatMessages.firstIndex(where: { $0.id == messageId }),
              let rewrite = sessionChatMessages[index].suggestedRewrite,
              let key = sessionChatMessages[index].targetKey,
              sessionChatMessages[index].resumeID == activeResume.id else { return }

        guard let expected = sessionChatMessages[index].originalText,
              activeResume.replaceEditableSnippet(key, expected: expected, with: rewrite) else { return }

        // Mark this message as applied (the Apply button itself shows the confirmation)
        sessionChatMessages[index].isApplied = true
        activeResume.optimizationCount += 1
        successFeedback += 1

        // Lower the chat so the resume is visible, then flash the point that changed
        showAIPanel = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            self.flashedTargetKey = key
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.85) {
            if self.flashedTargetKey == key { self.flashedTargetKey = nil }
        }
    }

    // Step 7: Save document changes -> commit to resumes and CLEAR THE CHAT
    public func saveDocumentChanges() {
        cancelAIWork()
        BackendSession.shared.write("Save resume") {
            let document = self.activeResume
            try await AlineAPI.saveResume(document)
            return { [self] in
                if let idx = resumes.firstIndex(where: { $0.id == document.id }) {
                    resumes[idx] = document
                    resumes[idx].lastModifiedDate = "Just now"
                } else {
                    resumes.append(document)
                }
                // Chat history isn't kept: saving clears it, leaving a single confirmation
                self.sessionChatMessages = [AIChatMessage(sender: .system, text: "Changes saved to resume")]
                self.successFeedback += 1
                self.showSavedBanner = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    self.showSavedBanner = false
                }
            }
        }
    }

    public func beginPDFExport() {
        isDownloadingPDF = true
        hasDownloadedPDF = false
        showDownloadConfirmation = false
    }

    public func finishPDFExport(saved: Bool) {
        isDownloadingPDF = false
        hasDownloadedPDF = saved
        showDownloadConfirmation = saved
        if saved { successFeedback += 1 }
    }

    public func previewResume(_ resume: ResumeDocument) {
        self.activeResume = resume
        self.shouldNavigateToDirectPreview = true
    }

    public func returnToResumeDashboard() {
        cancelAIWork()
        // Pop the whole stack in one step by closing only its first screen. Closing every
        // level at once made SwiftUI briefly show an empty white screen on the way back.
        self.shouldNavigateToDirectPreview = false
        self.shouldNavigateToEditor = false
        self.isDownloadingPDF = false
        // Reset the inner screens once they're off screen, so they don't reopen next time
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.showDownloadConfirmation = false
            self.shouldNavigateToPrintPreview = false
            self.hasDownloadedPDF = false
        }
    }

    public func syncWithProfile(_ profile: UserProfile, achievements: [AchievementItem]? = nil) {
        sourceProfile = profile
        if let achievements { sourceAchievements = achievements }
        for i in resumes.indices {
            syncResume(&resumes[i], with: profile, achievements: achievements)
        }
        syncResume(&activeResume, with: profile, achievements: achievements)
    }

    private func syncResume(_ resume: inout ResumeDocument, with profile: UserProfile, achievements: [AchievementItem]?) {
        // Persisted/imported/tailored resumes own their content. A profile refresh must
        // not silently replace edited bullets, imported facts or a saved summary.
        guard resume.sourceContentType == nil, ["res-default", "res-two-page"].contains(resume.id) else { return }
        let safeName = profile.name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_")

        // Dynamic Name Updates
        if !profile.name.isEmpty {
            if resume.id == "res-two-page" || resume.title == "Aarav Sharma" || resume.title == "Aditya Sharma" {
                resume.title = profile.name
                if !safeName.isEmpty {
                    resume.fileName = "\(safeName)_Resume.pdf"
                }
            } else if resume.id == "res-default" {
                if !safeName.isEmpty {
                    resume.fileName = "Master_\(safeName)_Resume.pdf"
                }
            }
        }

        // 1. Summary
        if !profile.bio.isEmpty {
            resume.summary = profile.bio
        }

        // 2. Education
        if !profile.institution.isEmpty || !profile.education.isEmpty {
            let primaryEdu = ResumeEducation(
                id: resume.education.first?.id ?? "edu-primary",
                institution: profile.institution.isEmpty ? (resume.education.first?.institution ?? "") : profile.institution,
                degree: profile.education.isEmpty ? (resume.education.first?.degree ?? "") : profile.education,
                period: profile.graduationYear.isEmpty ? (resume.education.first?.period ?? "") : (profile.graduationYear.contains("–") || profile.graduationYear.contains("-") ? profile.graduationYear : "Class of \(profile.graduationYear)"),
                location: profile.location.isEmpty ? (resume.education.first?.location ?? "") : profile.location,
                details: profile.titleOrStage.isEmpty ? (resume.education.first?.details ?? "") : profile.titleOrStage
            )
            if resume.education.isEmpty {
                resume.education = [primaryEdu]
            } else {
                resume.education[0] = primaryEdu
            }
        }

        // 3. Skills
        if !profile.skills.isEmpty {
            resume.skills = profile.skills
            if resume.skillLines == nil || resume.id != "res-two-page" {
                resume.skillLines = [
                    ResumeSkillLine("Core Skills", profile.skills.joined(separator: ", "))
                ]
            }
        }

        // 4. Experiences (if user has custom profile experiences, and preserve specialized two-page sample)
        if !profile.experiences.isEmpty && resume.id != "res-two-page" {
            resume.experiences = profile.experiences.map { exp in
                ResumeExperience(
                    id: exp.id,
                    company: exp.company,
                    role: exp.title,
                    period: exp.period,
                    location: exp.location,
                    bullets: exp.bullets.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                )
            }
        }

        // 5. Projects (if user has custom profile projects, and preserve specialized two-page sample)
        if !profile.projects.isEmpty && resume.id != "res-two-page" {
            resume.projects = profile.projects.map { proj in
                ResumeProject(
                    id: proj.id,
                    title: proj.title,
                    techStack: proj.techStack,
                    bullets: proj.bullets.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                )
            }
        }

        // 6. Achievements
        if let achItems = achievements, !achItems.isEmpty {
            resume.achievements = achItems.map { item in
                item.issuer.isEmpty ? item.title : "\(item.title) — \(item.issuer)"
            }
        }
    }
}

// MARK: - Community ViewModel
@MainActor
public final class CommunityViewModel: ObservableObject {
    func backendUpvoteCommitted() { upvoteFeedback += 1 }
    let toggleIntents = ToggleIntentCoordinator()
    var commentAliases: [String: String] = [:]
    var pendingShares: [String: Int] = [:]
    var shareEpoch: UUID?
    var pendingReports: [String: Task<Bool, Never>] = [:]
    @Published var followingPreviews: [String: (epoch: UUID, value: Bool)] = [:]
    public enum CommunitySubFeed: String, CaseIterable {
        case forYou = "For You"
        case following = "Following"
    }

    @Published public var posts: [DiscussionPost] = []
    @Published public var companies: [CompanyCommunity] = []
    @Published public var selectedSubFeed: CommunitySubFeed = .forYou
    @Published public var selectedCategory: DiscussionType? = nil
    @Published public var activeCompanyFilter: String? = nil
    @Published public var showCreatePostSheet: Bool = false
    @Published public var showAllTrendingSheet: Bool = false
    @Published public var showSavedPostsSheet: Bool = false
    @Published public var searchQuery: String = ""

    public var savedPosts: [DiscussionPost] {
        posts.filter { $0.isSaved }
    }

    public var trendingPosts: [DiscussionPost] {
        posts.sorted { $0.likesCount > $1.likesCount }
    }

    public var followedCompanies: [CompanyCommunity] {
        companies.filter { $0.isFollowing }
    }

    public var moreCompaniesToFollow: [CompanyCommunity] {
        companies.filter { !$0.isFollowing }
    }

    public var filteredPosts: [DiscussionPost] {
        var list = posts
        if let cat = selectedCategory {
            list = list.filter { $0.type == cat }
        }
        if let comp = activeCompanyFilter {
            list = list.filter { $0.companyName == comp }
        }
        if !searchQuery.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(searchQuery) ||
                $0.fullContent.localizedCaseInsensitiveContains(searchQuery) ||
                $0.topics.contains { $0.localizedCaseInsensitiveContains(searchQuery) } ||
                ($0.companyName?.localizedCaseInsensitiveContains(searchQuery) ?? false) ||
                $0.authorName.localizedCaseInsensitiveContains(searchQuery)
            }
        }
        return list
    }

    public var postsForFollowedCompanies: [DiscussionPost] {
        filteredPosts.filter { isFollowing(companyName: $0.companyName) }
    }

    @discardableResult
    public func toggleFollowCompany(name: String) -> Task<Bool, Never> {
        followBackendCompany(name)
    }

    public func isFollowing(companyName: String?) -> Bool {
        guard let name = companyName, !name.isEmpty else { return false }
        if let preview = followingPreviews[name.lowercased()], preview.epoch == BackendSession.shared.generation { return preview.value }
        return companies.first(where: { $0.name.lowercased() == name.lowercased() })?.isFollowing ?? false
    }

    @discardableResult
    public func toggleLike(for postId: String) -> Task<Bool, Never> { toggleBackendPost(postId, save: false) }

    /// Counts confirmed upvotes on posts, comments and replies, excluding removals.
    @Published public private(set) var upvoteFeedback: Int = 0

    @discardableResult
    public func toggleSave(for postId: String) -> Task<Bool, Never> { toggleBackendPost(postId, save: true) }

    @discardableResult
    public func addComment(to postId: String, text: String) -> Task<Bool, Never> {
        createBackendComment(postID: postId, parentID: nil, text: text)
    }

    @discardableResult
    public func addReply(to postId: String, commentId: String, text: String) -> Task<Bool, Never> {
        createBackendComment(postID: postId, parentID: commentId, text: text)
    }

    @discardableResult
    public func toggleLikeComment(postId: String, commentId: String) -> Task<Bool, Never> {
        likeBackendComment(postID: postId, commentID: commentId)
    }

    @discardableResult
    public func incrementShare(for postId: String) -> Task<Bool, Never> { shareBackendPost(postId) }

    @discardableResult
    public func deleteComment(postId: String, commentId: String) -> Task<Bool, Never> {
        deleteBackendComment(postID: postId, commentID: commentId)
    }

    @discardableResult
    public func reportComment(postID: String, commentID: String) -> Task<Bool, Never> {
        let key = BackendSession.shared.generation.uuidString + ":" + commentID
        if let pending = pendingReports[key] { return pending }
        guard let comment = localComment(postID: postID, commentID: commentID) else { return Task { false } }
        let rawMessage = "Discussion: \(postID)\nComment: \(resolvedCommentID(commentID))\nContent: \(comment.text)"
        let message = String(String.UnicodeScalarView(rawMessage.unicodeScalars.prefix(2000)))
        let write = BackendSession.shared.write("Report comment") {
            try await AlineAPI.sendFeedback(category: "Community report", message: message)
            return {}
        }
        let task = Task { @MainActor in
            let success = await write.value
            self.pendingReports.removeValue(forKey: key)
            return success
        }
        pendingReports[key] = task
        return task
    }

    public init() {}
}

// MARK: - Interview Prep ViewModel
@MainActor
public final class InterviewPrepViewModel: ObservableObject {
    func backendUpvoteCommitted() { upvoteFeedback += 1 }
    @Published public var questions: [InterviewQuestion] = []
    let toggleIntents = ToggleIntentCoordinator()

    // Multiple selection support (Items 3 & 4)
    @Published public var selectedCompanies: Set<String> = []
    @Published public var selectedRoles: Set<String> = []
    @Published public var selectedTopics: Set<QuestionTopic> = []
    
    @Published public var searchQuery: String = ""
    @Published public var isSearchActive: Bool = false
    @Published public var revealedHints: Set<String> = []
    @Published public var revealedApproaches: Set<String> = []
    @Published public var revealedSolutions: Set<String> = []
    @Published public var isGeneratingAISolution: [String: Bool] = [:]
    @Published public var generatedSolutions: [String: String] = [:]
    @Published public var aiError: String?
    
    @Published public var showContributeSheet: Bool = false
    @Published public var showAllCompaniesSheet: Bool = false
    @Published public var showAllRolesSheet: Bool = false
    @Published public var showAllTopicsSheet: Bool = false
    @Published public var showFilteredResultsScreen: Bool = false
    @Published public var showSavedQuestionsSheet: Bool = false
    @Published public var lastVisitedSession: LastVisitedQuestionSession? = nil

    public var savedQuestions: [InterviewQuestion] {
        questions.filter { $0.isSaved }
    }

    // MARK: - 3-Step Guided Drill-Down Wizard Workflows
    public enum WizardEntryFacet: String, Codable {
        case company // 1. Company -> 2. Role -> 3. Topic -> Questions
        case role    // 1. Role -> 2. Company -> 3. Topic -> Questions
        case topic   // 1. Topic -> 2. Role -> 3. Company -> Questions
    }

    @Published public var wizardActive: Bool = false
    @Published public var wizardEntry: WizardEntryFacet = .company
    @Published public var wizardStep: Int = 1 // 1: second facet, 2: third facet, 3: questions results
    @Published public var wizardSelectedCompany: String? = nil
    @Published public var wizardSelectedRole: String? = nil
    @Published public var wizardSelectedTopic: QuestionTopic? = nil
    @Published public var wizardSelectedTopics: Set<QuestionTopic> = []
    @Published public var wizardSearchQuery: String = ""
    @Published public var sourceOpportunity: Opportunity? = nil

    public func startWizardFromCompany(_ company: String) {
        sourceOpportunity = nil
        wizardEntry = .company
        wizardSelectedCompany = company
        wizardSelectedRole = nil
        wizardSelectedTopic = nil
        wizardSelectedTopics = []
        wizardStep = 1
        wizardSearchQuery = ""
        wizardActive = true
    }

    public func startWizardFromRole(_ role: String) {
        sourceOpportunity = nil
        wizardEntry = .role
        wizardSelectedRole = role
        wizardSelectedCompany = nil
        wizardSelectedTopic = nil
        wizardSelectedTopics = []
        wizardStep = 1
        wizardSearchQuery = ""
        wizardActive = true
    }

    public func startWizardFromTopic(_ topic: QuestionTopic) {
        sourceOpportunity = nil
        wizardEntry = .topic
        wizardSelectedTopic = topic
        wizardSelectedTopics = [topic]
        wizardSelectedRole = nil
        wizardSelectedCompany = nil
        wizardStep = 1
        wizardSearchQuery = ""
        wizardActive = true
    }

    /// Launches Interview Questions directly with Company, Role, and Skill/Topic filters pre-applied from a job listing
    public func startWizardFromOpportunity(_ opportunity: Opportunity) {
        let resolvedCompany = opportunity.companyName
        let resolvedRole = Self.resolveCanonicalRole(from: opportunity.roleTitle)
        let resolvedTopics = Self.resolveTopics(from: opportunity)

        sourceOpportunity = opportunity
        wizardEntry = .company
        wizardSelectedCompany = resolvedCompany
        wizardSelectedRole = resolvedRole
        wizardSelectedTopics = resolvedTopics
        wizardSelectedTopic = resolvedTopics.first
        wizardSearchQuery = ""
        wizardStep = 3
        wizardActive = true

        // Keep top-level filters in sync as well
        selectedCompanies = [resolvedCompany]
        selectedRoles = [resolvedRole]
        selectedTopics = resolvedTopics
    }

    private static func resolveCanonicalRole(from roleTitle: String) -> String {
        let lower = roleTitle.lowercased()
        if lower.contains("ios") || lower.contains("android") || lower.contains("mobile") {
            return "iOS / Mobile Engineer"
        }
        if lower.contains("frontend") || lower.contains("ui ") {
            return "Frontend Engineer"
        }
        if lower.contains("full stack") || lower.contains("fullstack") {
            return "Full Stack Engineer"
        }
        if lower.contains("backend") {
            return "Backend Engineer"
        }
        if lower.contains("ml") || lower.contains("ai") || lower.contains("machine learning") || lower.contains("research") || lower.contains("rl") {
            return "AI/ML Engineer"
        }
        if lower.contains("data analyst") {
            return "Data Analyst"
        }
        if lower.contains("data engineer") || lower.contains("big data") || lower.contains("spark") || lower.contains("lakehouse") {
            return "Data Engineer"
        }
        if lower.contains("product manager") || lower.contains("product ") {
            return "Product Manager"
        }
        if lower.contains("devops") || lower.contains("infrastructure") || lower.contains("sre") || lower.contains("site reliability") {
            return "DevOps Engineer"
        }
        if lower.contains("cloud") {
            return "Cloud Solutions Architect"
        }
        if lower.contains("security") {
            return "Cybersecurity Analyst"
        }
        if lower.contains("quant") {
            return "Quantitative Analyst"
        }
        return "Software Engineer"
    }

    private static func resolveTopics(from opportunity: Opportunity) -> Set<QuestionTopic> {
        let combined = ([opportunity.roleTitle, opportunity.aboutRole] + opportunity.skills).joined(separator: " ").lowercased()
        var topics: Set<QuestionTopic> = []

        let dsaKeywords = ["dsa", "algorithm", "data structure", "array", "java", "c++", "python", "go", "rust", "swift", "kotlin", "coding", "problem solving"]
        if dsaKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.dsa)
        }

        let sysDesignKeywords = ["system design", "distributed", "microservice", "architecture", "kafka", "redis", "scalab", "api", "kubernetes", "docker"]
        if sysDesignKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.systemDesign)
        }

        let dbKeywords = ["sql", "mysql", "postgres", "database", "dbms", "mongodb", "nosql", "spark", "lakehouse"]
        if dbKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.dbms)
        }

        let netKeywords = ["network", "tcp", "http", "grpc", "websocket", "rest"]
        if netKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.networking)
        }

        let osKeywords = ["operating system", "linux", "kernel", "concurren", "multithread", "embedded"]
        if osKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.os)
        }

        let coreKeywords = ["core cs", "oop", "object-oriented", "compiler", "llvm"]
        if coreKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.coreCS)
        }

        let aiKeywords = ["pytorch", "tensorflow", "deep learning", "machine learning", "llm", "rlhf", "nlp", "computer vision", "ai ", " ml"]
        if aiKeywords.contains(where: { combined.contains($0) }) {
            topics.insert(.aiMl)
        }

        if topics.isEmpty {
            topics = [.dsa, .coreCS]
        }
        return topics
    }

    public func toggleWizardTopic(_ topic: QuestionTopic) {
        if wizardSelectedTopics.contains(topic) {
            wizardSelectedTopics.remove(topic)
        } else {
            wizardSelectedTopics.insert(topic)
        }
        wizardSelectedTopic = wizardSelectedTopics.first
    }

    public func resetWizard() {
        sourceOpportunity = nil
        wizardActive = false
        wizardStep = 1
        wizardSelectedCompany = nil
        wizardSelectedRole = nil
        wizardSelectedTopic = nil
        wizardSelectedTopics.removeAll()
        wizardSearchQuery = ""
    }

    public var wizardFilteredQuestions: [InterviewQuestion] {
        var list = questions
        if let comp = wizardSelectedCompany {
            list = list.filter { q in
                guard let c = q.companyName else { return false }
                return c.localizedCaseInsensitiveContains(comp) || comp.localizedCaseInsensitiveContains(c)
            }
        }
        if let role = wizardSelectedRole {
            list = list.filter { q in
                guard let r = q.role else { return false }
                return r.localizedCaseInsensitiveContains(role) || role.localizedCaseInsensitiveContains(r)
            }
        }
        if !wizardSelectedTopics.isEmpty {
            list = list.filter { wizardSelectedTopics.contains($0.topic) }
        } else if let topic = wizardSelectedTopic {
            list = list.filter { $0.topic == topic }
        }
        if !wizardSearchQuery.isEmpty {
            list = list.filter {
                $0.questionText.localizedCaseInsensitiveContains(wizardSearchQuery) ||
                ($0.companyName?.localizedCaseInsensitiveContains(wizardSearchQuery) ?? false) ||
                ($0.role?.localizedCaseInsensitiveContains(wizardSearchQuery) ?? false) ||
                $0.topic.rawValue.localizedCaseInsensitiveContains(wizardSearchQuery)
            }
        }
        return list
    }

    // Compatibility accessors
    public var selectedCompany: String? {
        get { selectedCompanies.first }
        set {
            if let val = newValue {
                selectedCompanies = [val]
            } else {
                selectedCompanies.removeAll()
            }
        }
    }

    public var selectedRole: String? {
        get { selectedRoles.first }
        set {
            if let val = newValue {
                selectedRoles = [val]
            } else {
                selectedRoles.removeAll()
            }
        }
    }

    public var selectedTopic: QuestionTopic? {
        get { selectedTopics.first }
        set {
            if let val = newValue {
                selectedTopics = [val]
            } else {
                selectedTopics.removeAll()
            }
        }
    }

    public let popularCompanies: [String] = [
        "Google", "Microsoft", "Amazon",
        "Apple", "Meta", "Wells Fargo"
    ]

    private let defaultCompanies: [String] = [
        "Google", "Microsoft", "Amazon", "Apple",
        "Meta", "TCS", "Infosys", "Wells Fargo",
        "Flipkart", "Netflix", "Uber", "Spotify",
        "Airbnb", "Goldman Sachs", "JPMorgan", "Stripe",
        "Adobe", "Salesforce", "Cisco", "Intel",
        "Nvidia", "Databricks", "Snowflake", "Palantir"
    ]

    // Keep the original grid and its ordering; append companies supplied by real content.
    public var allCompanies: [String] {
        let extra = Set(questions.compactMap(\.companyName).flatMap {
            $0.components(separatedBy: " · ")
        }).subtracting(defaultCompanies)
        return defaultCompanies + extra.sorted()
    }

    public let popularRoles: [String] = [
        "Software Engineer", "Data Analyst", "AI/ML Engineer",
        "Product Manager", "DevOps Engineer"
    ]

    public let allRoles: [String] = [
        "Software Engineer", "Data Analyst", "AI/ML Engineer",
        "Product Manager", "DevOps Engineer", "Backend Engineer",
        "Frontend Engineer", "Full Stack Engineer", "iOS / Mobile Engineer",
        "Cloud Solutions Architect", "Cybersecurity Analyst", "Data Engineer",
        "Quantitative Analyst"
    ]

    public let popularTopics: [QuestionTopic] = [
        .dsa, .systemDesign, .coreCS, .dbms, .networking, .behavioral
    ]

    public var hasActiveFilters: Bool {
        !selectedCompanies.isEmpty || !selectedRoles.isEmpty || !selectedTopics.isEmpty || !searchQuery.isEmpty
    }

    public var activeFilterCount: Int {
        selectedCompanies.count + selectedRoles.count + selectedTopics.count
    }

    public var filteredQuestions: [InterviewQuestion] {
        var list = questions
        if !selectedCompanies.isEmpty {
            list = list.filter { q in
                guard let comp = q.companyName else { return false }
                return selectedCompanies.contains { sel in
                    comp.localizedCaseInsensitiveContains(sel) || sel.localizedCaseInsensitiveContains(comp)
                }
            }
        }
        if !selectedRoles.isEmpty {
            list = list.filter { q in
                guard let r = q.role else { return false }
                return selectedRoles.contains { sel in
                    r.localizedCaseInsensitiveContains(sel) || sel.localizedCaseInsensitiveContains(r)
                }
            }
        }
        if !selectedTopics.isEmpty {
            list = list.filter { selectedTopics.contains($0.topic) }
        }
        if !searchQuery.isEmpty {
            list = list.filter {
                $0.questionText.localizedCaseInsensitiveContains(searchQuery) ||
                ($0.companyName?.localizedCaseInsensitiveContains(searchQuery) ?? false) ||
                ($0.role?.localizedCaseInsensitiveContains(searchQuery) ?? false) ||
                $0.topic.rawValue.localizedCaseInsensitiveContains(searchQuery)
            }
        }
        return list
    }

    public func toggleCompany(_ company: String) {
        if selectedCompanies.contains(company) {
            selectedCompanies.remove(company)
        } else {
            selectedCompanies.insert(company)
        }
    }

    public func selectCompany(_ company: String) {
        toggleCompany(company)
    }

    public func toggleRole(_ role: String) {
        if selectedRoles.contains(role) {
            selectedRoles.remove(role)
        } else {
            selectedRoles.insert(role)
        }
    }

    public func selectRole(_ role: String) {
        toggleRole(role)
    }

    public func toggleTopic(_ topic: QuestionTopic) {
        if selectedTopics.contains(topic) {
            selectedTopics.remove(topic)
        } else {
            selectedTopics.insert(topic)
        }
    }

    public func selectTopic(_ topic: QuestionTopic) {
        toggleTopic(topic)
    }

    public func clearAllFilters() {
        selectedCompanies.removeAll()
        selectedRoles.removeAll()
        selectedTopics.removeAll()
        searchQuery = ""
    }

    /// Counts question upvotes (not removals); the app plays a medium tap on each
    @Published public private(set) var upvoteFeedback: Int = 0

    @discardableResult
    public func toggleUpvote(for questionId: String) -> Task<Bool, Never> {
        mutateBackendQuestion(questionId, save: false)
    }

    @discardableResult
    public func toggleUpvote(for question: InterviewQuestion) -> Task<Bool, Never> {
        mutateBackendQuestion(question.id, save: false)
    }

    @discardableResult
    public func toggleSave(for questionId: String) -> Task<Bool, Never> {
        mutateBackendQuestion(questionId, save: true)
    }

    @discardableResult
    public func toggleSave(for question: InterviewQuestion) -> Task<Bool, Never> {
        mutateBackendQuestion(question.id, save: true)
    }

    @discardableResult
    public func ensureUpvoted(for question: InterviewQuestion) -> Task<Bool, Never> {
        mutateBackendQuestion(question.id, save: false, target: true)
    }

    public func toggleHint(for id: String) {
        if revealedHints.contains(id) {
            revealedHints.remove(id)
        } else {
            revealedHints.insert(id)
        }
    }

    public func revealHint(for id: String) {
        revealedHints.insert(id)
    }

    public func toggleApproach(for id: String) {
        if revealedApproaches.contains(id) {
            revealedApproaches.remove(id)
        } else {
            revealedApproaches.insert(id)
        }
    }

    public func revealApproach(for id: String) {
        revealedApproaches.insert(id)
    }

    public func toggleSolution(for id: String) {
        if revealedSolutions.contains(id) {
            revealedSolutions.remove(id)
        } else {
            revealedSolutions.insert(id)
        }
    }

    public func revealSolution(for id: String) {
        revealedSolutions.insert(id)
    }

    public func generateAISolution(for id: String) {
        guard isGeneratingAISolution[id] != true, let question = questions.first(where: { $0.id == id }) else { return }
        if generatedSolutions[id] != nil { revealedSolutions.insert(id); return }
        let epoch = BackendSession.shared.generation
        isGeneratingAISolution[id] = true
        aiError = nil
        Task { @MainActor in
            defer { if BackendSession.shared.generation == epoch { isGeneratingAISolution[id] = false } }
            do {
                let solution = try await OnDeviceAI.solution(for: question)
                guard !Task.isCancelled, BackendSession.shared.generation == epoch, questions.contains(where: { $0.id == id && $0.questionText == question.questionText }) else { return }
                generatedSolutions[id] = solution
                revealedSolutions.insert(id)
                let saved = await BackendSession.shared.write("Save AI solution") {
                    try await AlineAPI.saveAISolution(questionID: id, answer: solution)
                    return {}
                }.value
                if !saved, BackendSession.shared.generation == epoch { aiError = "The answer is available here, but it couldn’t be saved to the server." }
            } catch {
                if BackendSession.shared.generation == epoch { aiError = error.localizedDescription }
            }
        }
    }

    @discardableResult
    public func addQuestion(
        questionText: String,
        topic: QuestionTopic,
        company: String,
        role: String,
        difficulty: String = "General",
        hint: String?,
        approach: String?,
        answer: String?
    ) -> Task<Bool, Never> {
        BackendSession.shared.write("Contribute interview question") {
            let request = CreateQuestionRequest(deviceId: DeviceIdentity.deviceID, question: questionText, topic: topic.rawValue, company: company.isEmpty ? nil : company, role: role.isEmpty ? nil : role, difficulty: difficulty, hint: hint, approach: approach, answer: answer)
            let dto = try await AlineAPI.createQuestion(request)
            return { self.questions.insert(InterviewQuestion(dto: dto), at: 0) }
        }
    }

    public func recordVisitedQuestion(
        question: InterviewQuestion,
        in questionsList: [InterviewQuestion],
        company: String? = nil,
        role: String? = nil,
        topic: QuestionTopic? = nil
    ) {
        let index = questionsList.firstIndex(where: { $0.id == question.id }) ?? 0
        let resolvedCompany = company ?? question.companyName ?? wizardSelectedCompany
        let resolvedRole = role ?? question.role ?? wizardSelectedRole
        let resolvedTopic = topic ?? question.topic

        let session = LastVisitedQuestionSession(
            questionId: question.id,
            questionText: question.questionText,
            companyName: resolvedCompany,
            role: resolvedRole,
            topic: resolvedTopic,
            questionsList: questionsList,
            questionIndex: index,
            totalQuestions: questionsList.count,
            timestamp: Date()
        )
        self.lastVisitedSession = session

        // Persist to UserDefaults
        if let encoded = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(encoded, forKey: "savedLastVisitedQuestionSession")
        }
    }

    public func clearLastVisitedSession() {
        self.lastVisitedSession = nil
        UserDefaults.standard.removeObject(forKey: "savedLastVisitedQuestionSession")
    }

    public init() {
        if let data = UserDefaults.standard.data(forKey: "savedLastVisitedQuestionSession"),
           let decoded = try? JSONDecoder().decode(LastVisitedQuestionSession.self, from: data) {
            self.lastVisitedSession = decoded
        }
        // No saved session means nothing viewed yet, so "Continue from where you left" stays hidden
    }
}

// MARK: - Profile Update Notification
public extension Notification.Name {
    static let userProfileDidUpdate = Notification.Name("AlineUserProfileDidUpdateNotification")
}

// MARK: - Profile & Preferences ViewModel
@MainActor
public final class ProfileViewModel: ObservableObject {
    @Published public var profile: UserProfile = .empty
    @Published public var preferences: CareerPreferences = .empty
    @Published public var achievements: [AchievementItem] = []
    @Published public var showEditProfileSheet: Bool = false
    @Published public var showPreferencesSheet: Bool = false
    @Published public var showAddAchievementSheet: Bool = false
    @Published public var selectedAchievement: AchievementItem? = nil

    public var onProfileUpdated: ((UserProfile) -> Void)? = nil

    public init() {
        profile.name = UserDefaults.standard.string(forKey: "userFullName") ?? ""
    }

    public func syncWithStoredUser() {
        if let name = UserDefaults.standard.string(forKey: "userFullName"), !name.isEmpty {
            self.profile.name = name
        }
        if let loc = UserDefaults.standard.string(forKey: "userLocation"), !loc.isEmpty {
            self.profile.location = loc
        }
        if let bio = UserDefaults.standard.string(forKey: "userBio"), !bio.isEmpty {
            self.profile.bio = bio
        }
    }

    @discardableResult
    public func deleteAchievement(id: String) -> Task<Bool, Never> {
        BackendSession.shared.write("Delete achievement") {
            let values = self.achievements.filter { $0.id != id }
            var request = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
            request.achievements = values.map(\.dto)
            _ = try await AlineAPI.updateProfile(request)
            return { self.achievements = values; self.saveAchievements() }
        }
    }

    public func achievements(in category: AchievementCategory) -> [AchievementItem] {
        achievements.filter { $0.category == category }
    }

    @discardableResult
    public func upsertAchievement(_ item: AchievementItem) -> Task<Bool, Never> {
        BackendSession.shared.write("Save achievement") {
            let upload = AttachmentStore.pending[item.id]
            if let upload { try await AttachmentStore.upload(upload, id: item.id) }
            var values = self.achievements
            if let index = values.firstIndex(where: { $0.id == item.id }) { values[index] = item }
            else { values.insert(item, at: 0) }
            var request = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
            request.achievements = values.map(\.dto)
            _ = try await AlineAPI.updateProfile(request)
            return {
                self.achievements = values
                self.saveAchievements()
                if AttachmentStore.pending[item.id]?.token == upload?.token { AttachmentStore.pending.removeValue(forKey: item.id) }
            }
        }
    }

    private func saveAchievements() {
        if let encoded = try? JSONEncoder().encode(achievements) {
            UserDefaults.standard.set(encoded, forKey: "savedUserAchievements")
        }
    }

    @discardableResult
    public func updateProfile(_ updated: UserProfile) -> Task<Bool, Never> {
        BackendSession.shared.write("Save profile") {
            _ = try await AlineAPI.updateProfile(updated.updateRequest())
            return { [self] in
                profile = updated
                // Persist key fields to UserDefaults for @AppStorage bindings
                UserDefaults.standard.set(updated.name, forKey: "userFullName")
                UserDefaults.standard.set(updated.location, forKey: "userLocation")
                UserDefaults.standard.set(updated.bio, forKey: "userBio")
                UserDefaults.standard.set(updated.education, forKey: "userEducation")
                UserDefaults.standard.set(updated.institution, forKey: "userInstitution")
                UserDefaults.standard.set(updated.graduationYear, forKey: "userGraduationYear")
                UserDefaults.standard.set(updated.linkedInURL, forKey: "userLinkedIn")
                UserDefaults.standard.set(updated.githubURL, forKey: "userGitHub")
                UserDefaults.standard.set(updated.portfolioURL, forKey: "userPortfolio")
        
                if let encoded = try? JSONEncoder().encode(updated) {
                    UserDefaults.standard.set(encoded, forKey: "savedUserProfile")
                }
        
                onProfileUpdated?(updated)
                NotificationCenter.default.post(name: .userProfileDidUpdate, object: updated)
            }
        }
    }

    @discardableResult
    public func updatePreferences(_ updated: CareerPreferences) -> Task<Bool, Never> {
        BackendSession.shared.write("Save preferences") {
            var request = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
            request.preferences = updated.dto
            _ = try await AlineAPI.updateProfile(request)
            return { [self] in
                preferences = updated
                // Discover reorders by these cities (see MainAppView)
                UserDefaults.standard.set(updated.preferredLocations, forKey: PreferredLocations.citiesKey)
                UserDefaults.standard.set(updated.isOpenToAnyLocation, forKey: PreferredLocations.anyKey)
            }
        }
    }

    /// Loads the cities saved by onboarding into Career Preferences
    public func loadSavedLocations() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: PreferredLocations.citiesKey) != nil else { return }
        preferences.preferredLocations = defaults.stringArray(forKey: PreferredLocations.citiesKey) ?? []
        preferences.isOpenToAnyLocation = defaults.bool(forKey: PreferredLocations.anyKey)
    }
}

// MARK: - Preferred locations (saved by onboarding and Career Preferences)
public enum PreferredLocations {
    static let citiesKey = "preferredLocations"
    static let anyKey = "openToAnyLocation"

    /// Place names a picked city covers, e.g. "Delhi NCR" also means jobs listed in Gurugram or Noida
    public static func places(for city: String) -> [String] {
        switch city.lowercased() {
        case "delhi ncr", "delhi": return ["Delhi", "Gurugram", "Gurgaon", "Noida", "Ghaziabad", "Faridabad"]
        case "bengaluru", "bangalore": return ["Bengaluru", "Bangalore"]
        case "mumbai": return ["Mumbai", "Navi Mumbai", "Thane"]
        default: return [city]
        }
    }

    /// Saved preferred cities; empty when none were picked or the user is open to any location
    public static func saved() -> [String] {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: anyKey) { return [] }
        return defaults.stringArray(forKey: citiesKey) ?? []
    }
}
