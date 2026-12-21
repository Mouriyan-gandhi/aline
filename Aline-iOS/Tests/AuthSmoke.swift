import Foundation

@main
struct AuthSmoke {
    @MainActor
    static func main() async throws {
        let auth = SupabaseAuth.shared
        let store = AuthSessionStorage.shared
        store.clear()
        UserDefaults.standard.set(true, forKey: "isAuthenticated")
        UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
        UserDefaults.standard.set("legacy-plaintext", forKey: "userPassword")
        let before = AppNavigationViewModel()
        precondition(!before.isAuthenticated && !before.hasCompletedOnboarding)
        precondition(UserDefaults.standard.string(forKey: "userPassword") == nil)
        let immediate = try await auth.signUp(email: "tester@example.test", password: "fixture-password", fullName: "Auth Tester")
        precondition(!immediate && store.read() == nil, "Unconfirmed signup must not grant a session")
        do { try await auth.verify(email: "tester@example.test", code: "000000"); fatalError("Arbitrary OTP accepted") }
        catch { precondition(store.read() == nil) }
        try await auth.verify(email: "tester@example.test", code: "123456")
        let userA = store.read()!.user.id
        let isNew = try await before.completeAuthenticatedLogin()
        precondition(isNew && before.isAuthenticated && !before.hasCompletedOnboarding && !before.isPreparingOpportunities)
        precondition(before.currentUserEmail == "tester@example.test" && before.currentUserFullName == "Auth Tester")
        struct Header: Decodable { let authenticated: Bool }
        let header: Header = try await APIClient.get("__test_auth/header")
        precondition(header.authenticated, "Private requests must include a real session bearer token")
        var onboarding = ProfileUpdateRequest(deviceId: userA)
        onboarding.onboardingCompleted = true
        _ = try await AlineAPI.updateProfile(onboarding)
        UserDefaults.standard.removeObject(forKey: "pendingOpportunityPreparationAccount")
        let returning = AppNavigationViewModel()
        await returning.restoreAuthenticatedSession()
        precondition(returning.isAuthenticated && returning.hasCompletedOnboarding && returning.isPreparingOpportunities,
                     "A restored existing account must show the job loader even without a pending onboarding marker")
        returning.finishOpportunityPreparation()
        precondition(!returning.isPreparingOpportunities)
        await returning.restoreAuthenticatedSession()
        precondition(!returning.isPreparingOpportunities,
                     "An already open dashboard must not replay the loader on an ordinary restore call")
        let explicitSignIn = AppNavigationViewModel()
        let needsOnboarding = try await explicitSignIn.completeAuthenticatedLogin()
        precondition(!needsOnboarding && explicitSignIn.isPreparingOpportunities,
                     "Returning provider logins must wait for their initial jobs before exposing Discover")
        let googleEnabled = try await auth.providerEnabled("google")
        precondition(!googleEnabled)
        try await auth.recover(email: "tester@example.test")
        try await auth.verify(email: "tester@example.test", code: "123456", recovery: true)
        try await auth.updatePassword("new-fixture-password")
        before.signOut()
        precondition(store.read() == nil && !before.isAuthenticated && !before.isPreparingOpportunities)
        do { let _: Header = try await APIClient.get("__test_auth/header"); fatalError("Unsigned request sent") }
        catch SignInError.notSignedIn { }
        do { try await auth.signIn(email: "tester@example.test", password: "wrong-password"); fatalError("Wrong password accepted") }
        catch { precondition(store.read() == nil) }
        struct Scenario: Encodable { let expired: Bool; let slowRefresh: Bool }
        // Use a raw fixture request because the application correctly refuses unsigned private calls.
        func scenario(expired: Bool, slow: Bool) async throws {
            var request = URLRequest(url: SupabaseConfiguration.authURL.appendingPathComponent("scenario"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["expired": expired, "slow_refresh": slow])
            _ = try await URLSession.shared.data(for: request)
        }
        try await scenario(expired: true, slow: false)
        try await auth.signIn(email: "tester@example.test", password: "fixture-password")
        async let first = auth.accessToken(expectedUserID: userA)
        async let second = auth.accessToken(expectedUserID: userA)
        let tokens = try await (first, second)
        precondition(!tokens.0.isEmpty && tokens.0 == tokens.1)
        struct Stats: Decodable { let refreshes: Int; let passwordUpdated: Bool }
        let stats: Stats = try await APIClient.get("__test_auth/stats")
        precondition(stats.refreshes == 1 && stats.passwordUpdated, "Parallel requests should coalesce refreshes")
        try await auth.signIn(email: "other@example.test", password: "fixture-password")
        do { _ = try await auth.accessToken(expectedUserID: userA); fatalError("Previous account received a new account token") }
        catch SignInError.sessionChanged { }
        try await scenario(expired: true, slow: true)
        try await auth.signIn(email: "tester@example.test", password: "fixture-password")
        let refreshing = Task { try await auth.accessToken(expectedUserID: userA) }
        try await Task.sleep(nanoseconds: 50_000_000)
        store.clear()
        do { _ = try await refreshing.value; fatalError("Logged-out refresh succeeded") }
        catch { precondition(store.read() == nil) }
        let oldGeneration = store.generation
        store.clear()
        do {
            let fakeUser = AuthUser(id: userA, email: "tester@example.test", userMetadata: nil)
            try store.save(AuthSession(accessToken: "old", refreshToken: "old", expiresAt: 0, user: fakeUser), expectedGeneration: oldGeneration)
            fatalError("Stale session was restored")
        } catch SignInError.sessionChanged { }
        var automatic = URLRequest(url: SupabaseConfiguration.authURL.appendingPathComponent("scenario"))
        automatic.httpMethod = "POST"
        automatic.setValue("application/json", forHTTPHeaderField: "Content-Type")
        automatic.httpBody = try JSONSerialization.data(withJSONObject: ["auto_confirm": true])
        _ = try await URLSession.shared.data(for: automatic)
        let automaticSession = try await auth.signUp(email: "tester@example.test", password: "fixture-password", fullName: "Auth Tester")
        precondition(automaticSession && store.read() != nil, "Confirmation-disabled development signup must accept a real returned session")
        store.clear()
        try await auth.signInWithApple(identityToken: "fixture-apple-token", nonce: "fixture-nonce", fullName: "Apple Fixture", generation: store.generation)
        precondition(store.read()?.user.displayName == "Apple Fixture")
        store.clear()
        do {
            try await auth.signInWithApple(identityToken: "invalid-token", nonce: "fixture-nonce", fullName: nil, generation: store.generation)
            fatalError("Invalid Apple token was accepted")
        } catch { precondition(store.read() == nil) }
        print("Auth smoke passed: returning sign-in/restoration job gates, no replay on active sessions, real REST contracts, OTP/password rejection, authenticated headers, server onboarding state, refresh coalescing, account switches and logout races.")
    }
}
