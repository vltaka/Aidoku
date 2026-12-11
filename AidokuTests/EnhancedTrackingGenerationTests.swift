import Foundation
import Testing
@testable import Aidoku

/// These tests exercise the production TrackerManager gate used by register
/// and Core Data/page-update commits, rather than a copy of the coordinator.
struct EnhancedTrackingGenerationTests {
    @Test
    func lateEnhancedCommitIsRejectedAfterDisable() {
        let sourceKey = "production-gate-test-\(UUID().uuidString)"
        let token = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: true)
        _ = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: false)

        var committed = false
        let result = TrackerManager.withCurrentEnhancedTrackingCommit(
            sourceKey: sourceKey,
            token: token
        ) {
            committed = true
            return true
        }

        #expect(!result)
        #expect(!committed)
    }

    @Test
    func resettingSourceSettingsInvalidatesOldGenerationAndRestoresDefault() {
        let sourceKey = "production-reset-test-\(UUID().uuidString)"
        UserDefaults.standard.set(true, forKey: "\(sourceKey).disableTracking")
        let old = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: false)

        SourceManager.shared.removeSettings(from: sourceKey)

        let current = TrackerManager.enhancedTrackingToken(sourceKey: sourceKey)
        #expect(current.enabled)
        #expect(current.generation != old.generation)
        #expect(UserDefaults.standard.object(forKey: "\(sourceKey).disableTracking") == nil)
        #expect(!TrackerManager.isEnhancedTrackingCurrent(sourceKey: sourceKey, token: old))
    }

    @Test
    func replacementGenerationCanCommitAfterDisable() {
        let sourceKey = "production-gate-test-\(UUID().uuidString)"
        _ = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: true)
        _ = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: false)
        let replacement = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: true)

        var committed = false
        let result = TrackerManager.withCurrentEnhancedTrackingCommit(
            sourceKey: sourceKey,
            token: replacement
        ) {
            committed = true
            return true
        }

        #expect(result)
        #expect(committed)
    }
}
