import Foundation
import Combine

/// Development device identity, request progress, and operation-specific failures.
@MainActor
final class BackendSession: ObservableObject {
    static let shared = BackendSession()
    @Published private(set) var lastError: String?
    @Published private(set) var pendingWrites = 0
    @Published private(set) var activeWriteLabel: String?
    @Published private(set) var activeReads: [UUID: String] = [:]
    @Published private(set) var failures: [String: String] = [:]
    private var latestReads: [String: UUID] = [:]
    private var readRetries: [String: @MainActor () async -> Void] = [:]
    var retryableLabels: [String] { readRetries.keys.sorted() }
    var failureLabels: [String] {
        failures.keys.sorted { a, b in
            let aIsRead = readRetries[a] != nil
            let bIsRead = readRetries[b] != nil
            return aIsRead == bIsRead ? a < b : !aIsRead
        }
    }

    func clearFailure(_ label: String) {
        failures.removeValue(forKey: label)
        readRetries.removeValue(forKey: label)
        lastError = failures.keys.sorted().first.flatMap { failures[$0] }
    }

    func retryFailedReads() async {
        let retries = readRetries.keys.sorted().compactMap { readRetries[$0] }
        await withTaskGroup(of: Void.self) { group in
            for retry in retries { group.addTask { await retry() } }
        }
    }
    private(set) var generation = UUID()
    private var tail: Task<Bool, Never>?
    private var writeRevision = 0

    func waitForWrites() async { _ = await tail?.value }

    func invalidate() {
        generation = UUID()
        AttachmentStore.pending.removeAll()
        tail?.cancel()
        tail = nil
        pendingWrites = 0
        lastError = nil
        failures.removeAll()
        readRetries.removeAll()
        activeReads.removeAll()
        latestReads.removeAll()
        activeWriteLabel = nil
    }

    func report(_ label: String, _ error: Error) {
        let message: String
        if let error = error as? URLError {
            switch error.code {
            case .timedOut: message = "The request timed out. Check your connection."
            case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost:
                message = "Couldn’t connect to the server. Check your connection."
            default: message = "The request couldn’t finish. Please try again."
            }
        } else if let error = error as? APIError {
            switch error {
            case .badStatus(let code) where code >= 500: message = "The server is temporarily unavailable."
            case .badStatus: message = "The server couldn’t accept this request. Check the details."
            case .badURL: message = "The backend address is missing or invalid."
            }
        } else { message = "The request couldn’t finish. Please try again." }
        failures[label] = message
        lastError = "\(label): \(message)"
        NSLog("Aline backend %@: %@", label, error.localizedDescription)
    }

    /// Capture identity when enqueuing, serialize writes, and publish only into the session
    /// that started the operation. Toggle endpoints are never automatically retried.
    @discardableResult
    func write(_ label: String, operation: @escaping @MainActor () async throws -> (() -> Void)) -> Task<Bool, Never> {
        writeRevision += 1
        let previous = tail
        let epoch = generation
        let device = DeviceIdentity.deviceID
        pendingWrites += 1
        let task = Task { @MainActor in
            _ = await previous?.value
            defer {
                if self.generation == epoch { self.pendingWrites -= 1; self.activeWriteLabel = nil }
            }
            guard self.generation == epoch, !Task.isCancelled else { return false }
            self.activeWriteLabel = label
            self.clearFailure(label)
            do {
                let commit = try await DeviceIdentity.identityContext.withValue(device) { try await operation() }
                guard self.generation == epoch, !Task.isCancelled else { return false }
                commit()
                if self.generation == epoch { self.clearFailure(label) }
                return true
            } catch {
                if self.generation == epoch { self.report(label, error) }
                return false
            }
        }
        tail = task
        return task
    }

    func read(_ label: String, operation: @escaping @MainActor () async throws -> (() -> Void)) async {
        let epoch = generation
        let device = DeviceIdentity.deviceID
        let requestID = UUID()
        activeReads[requestID] = label
        latestReads[label] = requestID
        defer { if generation == epoch { activeReads.removeValue(forKey: requestID) } }
        // Reconcile a read if a write began while its HTTP response was in flight.
        for _ in 0..<2 {
            _ = await tail?.value
            guard generation == epoch, latestReads[label] == requestID, !Task.isCancelled else { return }
            let revision = writeRevision
            do {
                let commit = try await DeviceIdentity.identityContext.withValue(device) { try await operation() }
                guard generation == epoch, latestReads[label] == requestID, !Task.isCancelled else { return }
                if revision != writeRevision { continue }
                commit()
                clearFailure(label)
                return
            } catch {
                if generation == epoch, latestReads[label] == requestID, !Task.isCancelled {
                    readRetries[label] = { [weak self] in
                        guard let self, self.generation == epoch else { return }
                        await DeviceIdentity.identityContext.withValue(device) { await self.read(label, operation: operation) }
                    }
                    report(label, error)
                }
                return
            }
        }
    }
}

/// Preserve every tap's latest intent while acknowledging successful toggles serially.
/// Failed/ambiguous POSTs are never replayed; a safe read reconciles them instead.
@MainActor
final class ToggleIntentCoordinator {
    private final class Intent {
        let epoch: UUID
        var confirmed: Bool
        var desired: Bool
        var task: Task<Bool, Never>?
        init(epoch: UUID, confirmed: Bool, target: Bool?) {
            self.epoch = epoch; self.confirmed = confirmed; self.desired = target ?? !confirmed
        }
    }
    private var intents: [String: Intent] = [:]
    var hasPendingActions: Bool { intents.values.contains { $0.epoch == BackendSession.shared.generation } }

    func toggle(key: String, label: String, current: Bool, target: Bool? = nil,
                apply: @escaping @MainActor (Bool) -> Void,
                request: @escaping @MainActor () async throws -> Bool,
                feedback: @escaping @MainActor () -> Void = {},
                reconcile: @escaping @MainActor () async -> Void) -> Task<Bool, Never> {
        let session = BackendSession.shared
        let epoch = session.generation
        if let active = intents[key], active.epoch == epoch, let task = active.task {
            active.desired = target ?? !active.desired
            apply(active.desired)
            return task
        }
        let intent = Intent(epoch: epoch, confirmed: current, target: target)
        intents[key] = intent
        apply(intent.desired)
        let write = session.write(label) {
            defer { if self.intents[key] === intent { self.intents.removeValue(forKey: key) } }
            do {
                while intent.confirmed != intent.desired {
                    intent.confirmed = try await request()
                    guard session.generation == epoch, !Task.isCancelled else { throw CancellationError() }
                }
                return {
                    apply(intent.desired)
                    if !current && intent.confirmed { feedback() }
                }
            } catch {
                if session.generation == epoch { apply(intent.confirmed) }
                throw error
            }
        }
        let task = Task { @MainActor in
            let success = await write.value
            if self.intents[key] === intent { self.intents.removeValue(forKey: key) }
            if !success, session.generation == epoch, !Task.isCancelled { await reconcile() }
            return success
        }
        intent.task = task
        return task
    }
}
