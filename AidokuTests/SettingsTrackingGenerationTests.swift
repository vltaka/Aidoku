import Testing
@testable import Aidoku

@MainActor
struct SettingsTrackingGenerationTests {
    @Test
    func disableDuringSearchPreventsOldEnableFromRegistering() async {
        let coordinator = EnhancedTrackingStateCoordinator()
        let sourceKey = "test-source"
        let searchGate = SuspendedAction()
        let events = TrackingOperationEvents()

        coordinator.setDesiredState(sourceKey: sourceKey, enabled: true) { key, enabled, generation in
            guard enabled else { return }
            await events.record("search")
            await searchGate.suspend()
            guard coordinator.isCurrent(sourceKey: key, generation: generation) else { return }
            await events.record("registered")
        }
        await searchGate.waitUntilStarted()

        coordinator.setDesiredState(sourceKey: sourceKey, enabled: false) { _, enabled, _ in
            if !enabled {
                await events.record("removed")
            }
        }
        await searchGate.resume()
        await coordinator.waitUntilIdle(sourceKey: sourceKey)

        let result = await events.values()
        #expect(result == ["search", "removed"])
    }

    @Test
    func disableDuringRegisterRunsCleanupAfterRegistrationCompletes() async {
        let coordinator = EnhancedTrackingStateCoordinator()
        let sourceKey = "test-source"
        let registerGate = SuspendedAction()
        let events = TrackingOperationEvents()

        coordinator.setDesiredState(sourceKey: sourceKey, enabled: true) { _, enabled, _ in
            guard enabled else { return }
            await events.record("register-started")
            await registerGate.suspend()
            // Models TrackerManager.register saving after its own await.
            await events.record("registered")
        }
        await registerGate.waitUntilStarted()

        coordinator.setDesiredState(sourceKey: sourceKey, enabled: false) { _, enabled, _ in
            if !enabled {
                await events.record("removed")
            }
        }
        await registerGate.resume()
        await coordinator.waitUntilIdle(sourceKey: sourceKey)

        let result = await events.values()
        #expect(result == ["register-started", "registered", "removed"])
    }
    @Test
    func rapidDisableThenEnableCoalescesToLatestDesiredState() async {
        let coordinator = EnhancedTrackingStateCoordinator()
        let gate = SuspendedAction()
        let events = TrackingOperationEvents()
        let sourceKey = "test-source"
        coordinator.setDesiredState(sourceKey: sourceKey, enabled: true) { _, _, _ in
            await gate.suspend()
            await events.record("old-registration-finished")
        }
        await gate.waitUntilStarted()
        coordinator.setDesiredState(sourceKey: sourceKey, enabled: false) { _, _, _ in
            await events.record("obsolete-disable")
        }
        coordinator.setDesiredState(sourceKey: sourceKey, enabled: true) { _, enabled, _ in
            await events.record(enabled ? "latest-enable" : "unexpected-disable")
        }
        await gate.resume()
        await coordinator.waitUntilIdle(sourceKey: sourceKey)
        let result = await events.values()
        #expect(result == ["old-registration-finished", "latest-enable"])
    }
}

private actor SuspendedAction {
    private var didStart = false
    private var startContinuation: CheckedContinuation<Void, Never>?
    private var resumeContinuation: CheckedContinuation<Void, Never>?

    func suspend() async {
        didStart = true
        startContinuation?.resume()
        startContinuation = nil
        await withCheckedContinuation { continuation in
            resumeContinuation = continuation
        }
    }

    func waitUntilStarted() async {
        guard !didStart else { return }
        await withCheckedContinuation { continuation in
            startContinuation = continuation
        }
    }

    func resume() {
        resumeContinuation?.resume()
        resumeContinuation = nil
    }
}

private actor TrackingOperationEvents {
    private var recorded: [String] = []

    func record(_ event: String) {
        recorded.append(event)
    }

    func values() -> [String] {
        recorded
    }
}
