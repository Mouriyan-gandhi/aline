import Foundation

@main
struct RequestStateSmoke {
    @MainActor
    static func main() async throws {
        let session = BackendSession.shared
        session.invalidate()
        var readAttempts = 0
        var readCommitted = false
        await session.read("Load profile") {
            readAttempts += 1
            precondition(!session.activeReads.isEmpty)
            if readAttempts == 1 { throw URLError(.notConnectedToInternet) }
            return { readCommitted = true }
        }
        precondition(session.failures["Load profile"] != nil && session.retryableLabels == ["Load profile"])
        precondition(session.activeReads.isEmpty && !readCommitted)
        await session.retryFailedReads()
        precondition(readAttempts == 2 && readCommitted && session.failures.isEmpty && session.retryableLabels.isEmpty)

        session.report("Load jobs", URLError(.timedOut))
        var writeCommitted = false
        let success = await session.write("Save profile") {
            precondition(session.pendingWrites > 0 && session.activeWriteLabel == "Save profile")
            return { writeCommitted = true }
        }.value
        precondition(success && writeCommitted && session.pendingWrites == 0)
        precondition(session.failures["Load jobs"] != nil, "An unrelated success must not hide another error")

        var failedWriteAttempts = 0
        let failed = await session.write("Publish discussion") {
            failedWriteAttempts += 1
            throw URLError(.networkConnectionLost)
        }.value
        precondition(!failed && session.failures["Publish discussion"] != nil)
        await session.retryFailedReads()
        precondition(failedWriteAttempts == 1, "Retry must never replay a mutation")
        precondition(session.pendingWrites == 0 && session.activeWriteLabel == nil)

        let cancelled = session.write("Cancelled queued save") { return {} }
        cancelled.cancel()
        _ = await cancelled.value
        precondition(session.pendingWrites == 0, "Cancelled queued writes must clear their progress count")

        let older = Task { @MainActor in
            await session.read("Load overlapping data") {
                try await Task.sleep(nanoseconds: 30_000_000)
                throw URLError(.timedOut)
            }
        }
        while session.activeReads.isEmpty { await Task.yield() }
        await session.read("Load overlapping data") { return {} }
        await older.value
        precondition(session.failures["Load overlapping data"] == nil, "An older failure must not replace a newer successful load")

        let staleRead = Task { @MainActor in
            await session.read("Load stale data") {
                try await Task.sleep(nanoseconds: 30_000_000)
                throw URLError(.cannotConnectToHost)
            }
        }
        while session.activeReads.isEmpty { await Task.yield() }
        session.invalidate()
        await staleRead.value
        precondition(session.failures.isEmpty && session.activeReads.isEmpty && session.retryableLabels.isEmpty)
        print("PASS: request progress, failed-read retry, operation-scoped errors, no mutation replay, and stale-session cleanup")
    }
}
