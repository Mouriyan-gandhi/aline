import Foundation

@main struct OpportunityPreparationSmoke {
    @MainActor static func main() async throws {
        func scenario(delay: Double = 0, fail: Bool = false, empty: Bool = false) async throws {
            var request = URLRequest(url: APIClient.baseURL!.appendingPathComponent("__test_preparation"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["delay": delay, "fail": fail, "empty": empty])
            let (_, response) = try await URLSession.shared.data(for: request)
            precondition((response as! HTTPURLResponse).statusCode == 200)
        }
        // Old attempts and late completions must never open another session's dashboard.
        var pure = OpportunityPreparation()
        let stale = pure.begin()
        pure.complete(attempt: stale)
        precondition(pure.progress < 1 && !pure.isReady)
        pure.advance(.recommendations, attempt: stale)
        pure.fail(attempt: stale, message: "offline")
        pure.complete(attempt: stale)
        precondition(pure.progress < 1 && !pure.isReady)
        let current = pure.begin()
        pure.advance(.recommendations, attempt: stale)
        pure.complete(attempt: stale)
        precondition(pure.progress == 0.04)
        pure.advance(.jobs, attempt: current)
        pure.advance(.profile, attempt: current)
        precondition(pure.progress == 0.48, "Progress may not move backwards within an attempt")
        pure.reset()
        pure.complete(attempt: current)
        precondition(!pure.isReady)

        try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
            let session = BackendSession.shared
            session.invalidate()
            let profile = ProfileViewModel()
            let profileLoaded = await profile.loadBackend()
            precondition(profileLoaded)
            let discover = DiscoverViewModel()
            var state = OpportunityPreparation()
            try await scenario(delay: 0.3)
            let attempt = state.begin()
            state.advance(.profile, attempt: attempt)
            let loading = Task { @MainActor in
                await discover.loadBackend(profile: profile.profile, preferences: profile.preferences, achievements: [], onProgress: { state.advance($0, attempt: attempt) }, onJobsReceived: { state.receive($0, attempt: attempt) })
            }
            while state.milestone < .marks { await Task.yield() }
            precondition(!state.isReady && state.progress < 1 && discover.opportunities.isEmpty,
                         "A delayed recommendation response must keep the dashboard hidden")
            let loaded = await loading.value
            precondition(loaded && !discover.opportunities.isEmpty && !state.cards.isEmpty)
            precondition(state.progress == 0.9 && !state.isReady, "Receiving requests is not the same as committing the dashboard")
            state.complete(attempt: attempt)
            precondition(state.progress == 1 && state.isReady)

            try await scenario(fail: true)
            let failedAttempt = state.begin()
            let failed = await discover.loadBackend(profile: profile.profile, preferences: profile.preferences, achievements: [], onProgress: { state.advance($0, attempt: failedAttempt) })
            precondition(!failed)
            state.fail(attempt: failedAttempt, message: "offline")
            state.complete(attempt: failedAttempt)
            precondition(state.progress < 1 && state.error != nil && !state.isReady)

            try await scenario()
            let retry = state.begin()
            let retried = await discover.loadBackend(profile: profile.profile, preferences: profile.preferences, achievements: [], onProgress: { state.advance($0, attempt: retry) })
            precondition(retried)
            state.complete(attempt: retry)
            precondition(state.isReady)

            try await scenario(delay: 0.3)
            discover.opportunities = []
            let oldAccountAttempt = state.begin()
            let epoch = session.generation
            let oldAccount = Task { @MainActor in
                await discover.loadBackend(profile: profile.profile, preferences: profile.preferences, achievements: [], onProgress: { stage in
                    guard epoch == session.generation else { return }
                    state.advance(stage, attempt: oldAccountAttempt)
                })
            }
            while state.milestone < .marks { await Task.yield() }
            session.invalidate()
            state.reset()
            let staleCommitted = await oldAccount.value
            precondition(!staleCommitted && discover.opportunities.isEmpty && !state.isReady)

            try await scenario(empty: true)
            let emptyAttempt = state.begin()
            let emptyLoaded = await discover.loadBackend(profile: profile.profile, preferences: profile.preferences, achievements: [], onProgress: { state.advance($0, attempt: emptyAttempt) })
            precondition(emptyLoaded && discover.opportunities.isEmpty)
            state.complete(attempt: emptyAttempt)
            precondition(state.isReady, "A successful empty result must not hang forever")
            try await scenario()
        }
        print("PASS: delayed jobs stay below 100%; only committed data completes; failure/retry, stale account, monotonic stages and valid empty result")
    }
}
