@testable import Aidoku
import Foundation
import Testing

@Suite(.timeLimit(.minutes(1)))
struct CloudflareRegressionTests {
    @Test func cleanupRetainsTheRealLockAndStaleCallbacksCannotFinishTheSuccessor() async {
        let driver = CloudflareDriver(pauseCleanup: true)
        let handler = CloudflareHandler(environment: driver.environment)
        let first = driver.start(handler, host: "first.test", label: "first")
        let firstID = await driver.wait(.loaded)
        let finish = Task { await handler.finishChallenge(id: firstID) }
        _ = await driver.wait(.cleanupStarted)

        let next = driver.start(handler, host: "next.test", label: "next")
        let nextID = await driver.wait(.queued)
        let joined = driver.start(handler, host: "FIRST.test", label: "joined")
        #expect(await driver.wait(.joined) == firstID)
        await handler.finishChallenge(id: firstID)
        await handler.canceled(id: firstID)
        await handler.timeoutFired(id: firstID)
        #expect(await driver.preparedIDs == [firstID])
        #expect(await driver.cleanupStartedIDs == [firstID])
        #expect(await driver.completions.isEmpty)

        await driver.cleanupGate.open()
        await finish.value
        #expect(await first.value == .success)
        #expect(await joined.value == .success)
        #expect(await driver.wait(.loaded, occurrence: 1) == nextID)

        // An old delegate, popup cancellation or timer must not remove the new view.
        await handler.finishChallenge(id: firstID)
        await handler.canceled(id: firstID)
        await handler.timeoutFired(id: firstID)
        #expect(await driver.cleanupStartedIDs == [firstID])
        #expect(await driver.completions["next"] == nil)
        await handler.finishChallenge(id: nextID)
        #expect(await next.value == .success)
        #expect(await driver.cleanupStartedIDs == [firstID, nextID])
        #expect(await driver.cleanupFinishedIDs == [firstID, nextID])
        #expect(await driver.completions.count == 3)
    }

    @Test(arguments: [false, true])
    func timeoutAndPopupCancelKeepCleanupLockedAndResumeJoinedWaitersOnce(useTimeout: Bool) async {
        let driver = CloudflareDriver(pauseCleanup: true)
        let handler = CloudflareHandler(environment: driver.environment)
        let first = driver.start(handler, host: "failed.test", label: "first")
        let id = await driver.wait(.loaded)
        let joined = driver.start(handler, host: "failed.test", label: "joined")
        #expect(await driver.wait(.joined) == id)
        let next = driver.start(handler, host: "next.test", label: "next")
        let nextID = await driver.wait(.queued)
        let cancel: Task<Void, Never>?
        if useTimeout {
            _ = await driver.wait(.timeoutWaiting)
            await driver.fireTimeout(id: id)
            cancel = nil
        } else {
            cancel = Task { await handler.canceled(id: id) }
        }
        _ = await driver.wait(.cleanupStarted)
        await handler.finishChallenge(id: id)
        await handler.canceled(id: id)
        await handler.timeoutFired(id: id)
        #expect(await driver.preparedIDs == [id])
        #expect(await driver.completions.isEmpty)
        #expect(await driver.cleanupStartedIDs == [id])
        await driver.cleanupGate.open()
        if let cancel { await cancel.value }
        let expected: CloudflareOutcome = useTimeout ? .timedOut : .canceled
        #expect(await first.value == expected)
        #expect(await joined.value == expected)
        #expect(await driver.wait(.loaded, occurrence: 1) == nextID)
        await handler.finishChallenge(id: nextID)
        #expect(await next.value == .success)

        // A failed host must leave the coalescing map and be runnable again.
        let retry = driver.start(handler, host: "failed.test", label: "retry")
        let retryID = await driver.wait(.loaded, occurrence: 2)
        #expect(retryID != id)
        await handler.finishChallenge(id: retryID)
        #expect(await retry.value == .success)
        #expect(await driver.cleanupStartedIDs == [id, nextID, retryID])
    }

    @Test func missingParentBeforeNavigationReleasesTheRealQueueWithoutAContinuation() async {
        let driver = CloudflareDriver(missingHosts: ["missing.test"], pausePreparation: true)
        let handler = CloudflareHandler(environment: driver.environment)
        let first = driver.start(handler, host: "missing.test", label: "first")
        let firstID = await driver.wait(.prepared)
        let joined = driver.start(handler, host: "missing.test", label: "joined")
        #expect(await driver.wait(.joined) == firstID)
        let next = driver.start(handler, host: "next.test", label: "next")
        let nextID = await driver.wait(.queued)
        // During preparation there is no installed completion to resume.
        await handler.finishChallenge(id: firstID)
        await handler.canceled(id: firstID)
        #expect(await driver.completions.isEmpty)
        await driver.preparationGate.open()
        #expect(await first.value == .missingParentView)
        #expect(await joined.value == .missingParentView)
        #expect(await driver.wait(.loaded) == nextID)
        #expect(await driver.cleanupStartedIDs.isEmpty)
        await handler.timeoutFired(id: firstID)
        await handler.canceled(id: firstID)
        await handler.finishChallenge(id: nextID)
        #expect(await next.value == .success)
        #expect(await driver.cleanupStartedIDs == [nextID])
    }

    @Test func missingParentAfterNavigationUsesTheSameFinishCleanupGate() async {
        let driver = CloudflareDriver(pauseCleanup: true)
        let handler = CloudflareHandler(environment: driver.environment)
        let first = driver.start(handler, host: "popup.test", label: "first")
        let id = await driver.wait(.loaded)
        // showPopup's missing-parent branch calls this exact production entry point.
        let finish = Task {
            await handler.finishChallenge(id: id, with: .failure(CloudflareHandler.HandleError.missingParentView))
        }
        _ = await driver.wait(.cleanupStarted)
        let next = driver.start(handler, host: "next.test", label: "next")
        let nextID = await driver.wait(.queued)
        #expect(await driver.preparedIDs == [id])
        #expect(await driver.completions.isEmpty)
        await driver.cleanupGate.open()
        await finish.value
        #expect(await first.value == .missingParentView)
        #expect(await driver.wait(.loaded, occurrence: 1) == nextID)
        await handler.finishChallenge(id: nextID)
        #expect(await next.value == .success)
    }

    @Test func popupDisablesTheSoftTimeoutButKeepsCancellationAvailable() async {
        let driver = CloudflareDriver()
        let handler = CloudflareHandler(environment: driver.environment)
        let first = driver.start(handler, host: "popup.test", label: "first")
        let id = await driver.wait(.loaded)
        #expect(await handler.disableTimeout(id: UUID()) == false)
        #expect(await handler.disableTimeout(id: id))
        await handler.timeoutFired(id: id)
        #expect(await driver.cleanupStartedIDs.isEmpty)
        #expect(await driver.completions.isEmpty)
        await handler.canceled(id: id)
        #expect(await first.value == .canceled)
        #expect(await handler.disableTimeout(id: id) == false)
    }

    @Test func cancelingOneCallerDoesNotCancelTheSharedChallenge() async {
        let driver = CloudflareDriver()
        let handler = CloudflareHandler(environment: driver.environment)
        let first = driver.start(handler, host: "shared.test", label: "first")
        let id = await driver.wait(.loaded)
        let joined = driver.start(handler, host: "shared.test", label: "joined")
        _ = await driver.wait(.joined)
        first.cancel()
        #expect(await driver.preparedIDs == [id])
        #expect(await driver.cleanupStartedIDs.isEmpty)
        #expect(await driver.completions.isEmpty)
        await handler.canceled(id: id)
        #expect(await first.value == .canceled)
        #expect(await joined.value == .canceled)
        #expect(await driver.cleanupStartedIDs == [id])
        // This tests awaitChallenge. Public handle separately checks caller
        // cancellation before retrying the network request; it is not invoked here.
    }
}

private enum CloudflareOutcome: Equatable, Sendable {
    case success, timedOut, canceled, missingParentView, unexpected
}

// Only synchronization/recording lives in the fixture. Challenge identity,
// coalescing, queue ownership and continuation consumption stay in production.
private actor CloudflareDriver {
    enum Event: Hashable, Sendable {
        case prepared, loaded, cleanupStarted, cleanupFinished, joined, queued, timeoutWaiting
    }
    private struct Waiter {
        let event: Event
        let occurrence: Int
        let continuation: CheckedContinuation<UUID, Never>
    }
    let preparationGate: CloudflareGate
    let cleanupGate: CloudflareGate
    private let missingHosts: Set<String>
    private var timeoutGates: [UUID: CloudflareGate] = [:]
    private var events: [Event: [UUID]] = [:]
    private var waiters: [Waiter] = []
    private(set) var preparedIDs: [UUID] = []
    private(set) var cleanupStartedIDs: [UUID] = []
    private(set) var cleanupFinishedIDs: [UUID] = []
    private(set) var completions: [String: CloudflareOutcome] = [:]

    init(missingHosts: Set<String> = [], pausePreparation: Bool = false, pauseCleanup: Bool = false) {
        self.missingHosts = missingHosts
        preparationGate = CloudflareGate(open: !pausePreparation)
        cleanupGate = CloudflareGate(open: !pauseCleanup)
    }

    nonisolated var environment: CloudflareHandler.Environment {
        .init(
            prepare: { request, id in await self.prepare(request, id: id) },
            load: { _, id in await self.record(.loaded, id: id) },
            cleanup: { id in await self.cleanup(id: id) },
            waitForTimeout: { id in try await self.waitForTimeout(id: id) },
            observe: { event in
                Task {
                    switch event {
                        case .joined(let id): await self.record(.joined, id: id)
                        case .queued(let id): await self.record(.queued, id: id)
                    }
                }
            }
        )
    }

    nonisolated func start(_ handler: CloudflareHandler, host: String, label: String) -> Task<CloudflareOutcome, Never> {
        Task {
            let outcome: CloudflareOutcome
            do {
                try await handler.awaitChallenge(for: URLRequest(url: URL(string: "https://\(host)/\(label)")!))
                outcome = .success
            } catch let error as CloudflareHandler.HandleError {
                switch error {
                    case .timedOut: outcome = .timedOut
                    case .canceled: outcome = .canceled
                    case .missingParentView: outcome = .missingParentView
                    default: outcome = .unexpected
                }
            } catch {
                outcome = .unexpected
            }
            await self.completed(label: label, outcome: outcome)
            return outcome
        }
    }

    private func completed(label: String, outcome: CloudflareOutcome) {
        completions[label] = outcome
    }

    private func prepare(_ request: URLRequest, id: UUID) async -> Bool {
        preparedIDs.append(id)
        record(.prepared, id: id)
        do { try await preparationGate.wait() } catch { return false }
        return !missingHosts.contains(request.url?.host?.lowercased() ?? "")
    }

    private func cleanup(id: UUID) async {
        cleanupStartedIDs.append(id)
        record(.cleanupStarted, id: id)
        await cleanupGate.waitIgnoringCancellation()
        cleanupFinishedIDs.append(id)
        record(.cleanupFinished, id: id)
    }

    private func waitForTimeout(id: UUID) async throws {
        let gate = CloudflareGate()
        timeoutGates[id] = gate
        record(.timeoutWaiting, id: id)
        defer { timeoutGates[id] = nil }
        try await gate.wait()
    }

    func fireTimeout(id: UUID) async {
        await timeoutGates[id]?.open()
    }

    func record(_ event: Event, id: UUID) {
        events[event, default: []].append(id)
        var pending: [Waiter] = []
        for waiter in waiters {
            if let values = events[waiter.event], values.indices.contains(waiter.occurrence) {
                waiter.continuation.resume(returning: values[waiter.occurrence])
            } else {
                pending.append(waiter)
            }
        }
        waiters = pending
    }

    func wait(_ event: Event, occurrence: Int = 0) async -> UUID {
        if let values = events[event], values.indices.contains(occurrence) {
            return values[occurrence]
        }
        return await withCheckedContinuation { continuation in
            waiters.append(.init(event: event, occurrence: occurrence, continuation: continuation))
        }
    }
}

// Cancellation-aware so canceled timeout tasks cannot leave suspended fixture work.
private actor CloudflareGate {
    private var isOpen: Bool
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var uncancelledWaiters: [CheckedContinuation<Void, Never>] = []

    init(open: Bool = false) { isOpen = open }

    func wait() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if isOpen { continuation.resume() }
                else { waiters[id] = continuation }
            }
        } onCancel: {
            Task { await self.cancel(id: id) }
        }
    }

    func waitIgnoringCancellation() async {
        guard !isOpen else { return }
        await withCheckedContinuation { uncancelledWaiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters = [:]
        let uncancelled = uncancelledWaiters
        uncancelledWaiters = []
        for continuation in pending.values { continuation.resume() }
        for continuation in uncancelled { continuation.resume() }
    }

    private func cancel(id: UUID) {
        waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}
