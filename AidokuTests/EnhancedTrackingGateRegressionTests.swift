import CoreData
import Foundation
import Testing
@testable import Aidoku

@MainActor
struct EnhancedTrackingGateRegressionTests {
    @Test func disabledSourceDoesNotEnterCommit() throws {
        let source = "gate-disabled-\(UUID().uuidString)"
        let token = TrackerManager.setEnhancedTrackingEnabled(sourceKey: source, enabled: false)
        let context = try makeContext()
        var entered = false
        let saved = TrackerManager.withCurrentEnhancedTrackingCommit(sourceKey: source, token: token) {
            entered = true
            return insertAndSave(context)
        }
        #expect(!saved)
        #expect(!entered)
        #expect(!context.hasChanges)
        #expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Entry")) == 0)
    }

    @Test func disableThenEnableRejectsOldTokenButAcceptsNewCommit() throws {
        let source = "gate-reenabled-\(UUID().uuidString)"
        let old = TrackerManager.setEnhancedTrackingEnabled(sourceKey: source, enabled: true)
        _ = TrackerManager.setEnhancedTrackingEnabled(sourceKey: source, enabled: false)
        let current = TrackerManager.setEnhancedTrackingEnabled(sourceKey: source, enabled: true)
        let context = try makeContext()
        var oldEntered = false
        #expect(!TrackerManager.withCurrentEnhancedTrackingCommit(sourceKey: source, token: old) {
            oldEntered = true
            return insertAndSave(context)
        })
        #expect(!oldEntered)
        #expect(TrackerManager.withCurrentEnhancedTrackingCommit(sourceKey: source, token: current) {
            insertAndSave(context)
        })
        #expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Entry")) == 1)
        // A post-commit observer can read the gate after the commit returned.
        #expect(TrackerManager.isEnhancedTrackingCurrent(sourceKey: source, token: current))
    }

    @Test func commitFailureIsReturnedAndDoesNotInvalidateCurrentToken() {
        let source = "gate-failed-\(UUID().uuidString)"
        let token = TrackerManager.setEnhancedTrackingEnabled(sourceKey: source, enabled: true)
        #expect(!TrackerManager.withCurrentEnhancedTrackingCommit(sourceKey: source, token: token) { false })
        #expect(TrackerManager.isEnhancedTrackingCurrent(sourceKey: source, token: token))
        #expect(TrackerManager.withCurrentEnhancedTrackingCommit(sourceKey: source, token: token) { true })
    }

    private func makeContext() throws -> NSManagedObjectContext {
        let model = NSManagedObjectModel()
        let entity = NSEntityDescription()
        entity.name = "Entry"
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        let value = NSAttributeDescription()
        value.name = "value"
        value.attributeType = .stringAttributeType
        value.isOptional = false
        entity.properties = [value]
        model.entities = [entity]
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }

    private func insertAndSave(_ context: NSManagedObjectContext) -> Bool {
        NSEntityDescription.insertNewObject(forEntityName: "Entry", into: context).setValue("saved", forKey: "value")
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            Issue.record("Unexpected in-memory save failure: \(error)")
            return false
        }
    }
}
