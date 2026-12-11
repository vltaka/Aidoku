@testable import Aidoku
import CoreData
import Foundation
import Testing

@MainActor
struct CategoryTransactionRegressionTests {
    @Test func sparseSortMovesActualObjectsWithinOneKind() throws {
        let (_, context) = try makeStore()
        let a = category("a", sort: 10, context: context)
        let b = category("b", sort: 40, context: context)
        let c = category("c", sort: 100, context: context)
        let group = category("a", group: true, sort: 70, context: context)
        try context.save()
        let ids = [a.objectID, b.objectID, c.objectID]
        let result = try CategoryListTransaction.commit(
            snapshotTitles: ["a", "b", "c"], group: false,
            mutation: .move(source: IndexSet(integer: 0), destination: 3), context: context
        )
        #expect(result == ["b", "c", "a"])
        #expect([a.sort, b.sort, c.sort] == [2, 0, 1])
        #expect([a.objectID, b.objectID, c.objectID] == ids)
        #expect(group.sort == 70 && !group.isDeleted)
    }

    @Test func multiSelectionUsesOnlyRemovedRowsBeforeDestination() throws {
        let (_, context) = try makeStore()
        for (index, title) in ["a", "b", "c", "d", "e"].enumerated() {
            _ = category(title, sort: Int16(index * 10), context: context)
        }
        try context.save()
        var indices = IndexSet(integer: 1)
        indices.insert(4)
        let result = try CategoryListTransaction.commit(
            snapshotTitles: ["a", "b", "c", "d", "e"], group: false,
            mutation: .move(source: indices, destination: 3), context: context
        )
        #expect(result == ["a", "c", "b", "e", "d"])
    }

    @Test func filterGroupDeletePreservesOrdinaryNamesAndMalformedHiddenGroups() throws {
        let (_, context) = try makeStore()
        let ordinary = category("same", sort: 55, context: context)
        let first = category("same", group: true, sort: 10, context: context)
        let second = category("second", group: true, sort: 90, context: context)
        let hidden = category("hidden", group: true, sort: 50, context: context)
        hidden.data = Data("broken".utf8) as NSData
        try context.save()
        let result = try CategoryListTransaction.commit(
            snapshotTitles: ["same", "second"], group: true,
            mutation: .delete(IndexSet(integer: 0)), context: context
        )
        #expect(result == ["second"])
        #expect(!ordinary.isDeleted && ordinary.sort == 55)
        #expect(!hidden.isDeleted && !second.isDeleted)
        #expect(first.managedObjectContext == nil || first.isDeleted)
        #expect(try context.count(for: CategoryObject.fetchRequest()) == 3)
    }

    @Test func invalidIndicesDestinationAndAmbiguousSnapshotsNeverSave() throws {
        let (_, context) = try makeStore()
        let a = category("a", sort: 20, context: context)
        let b = category("b", sort: 80, context: context)
        try context.save()
        let mutations: [CategoryListMutation] = [
            .move(source: IndexSet(integer: 0), destination: -1),
            .move(source: IndexSet(integer: 0), destination: 3),
            .move(source: IndexSet(integer: 2), destination: 0),
            .delete(IndexSet(integer: 2)), .delete(IndexSet())
        ]
        for mutation in mutations {
            var saved = false
            do {
                _ = try CategoryListTransaction.commit(
                    snapshotTitles: ["a", "b"], group: false, mutation: mutation,
                    context: context, save: { saved = true }
                )
                Issue.record("Invalid list mutation succeeded")
            } catch {}
            #expect(!saved && !context.hasChanges)
            #expect(a.sort == 20 && b.sort == 80)
        }
        for snapshot in [["a", "a"], ["a"], ["a", "missing"], ["b", "a"]] {
            do {
                _ = try CategoryListTransaction.commit(
                    snapshotTitles: snapshot, group: false, mutation: .delete(IndexSet(integer: 0)), context: context
                )
                Issue.record("Stale or ambiguous snapshot succeeded")
            } catch {}
            #expect(!context.hasChanges)
        }
    }

    @Test func fetchAndSaveFailuresRollbackWholeBatch() throws {
        enum Failure: Error { case injected }
        let (_, context) = try makeStore()
        let a = category("a", sort: 10, context: context)
        let b = category("b", sort: 90, context: context)
        try context.save()
        var attemptedSave = false
        do {
            _ = try CategoryListTransaction.commit(
                snapshotTitles: ["a", "b"], group: false, mutation: .delete(IndexSet(integer: 0)),
                context: context, fetch: { throw Failure.injected }, save: { attemptedSave = true }
            )
            Issue.record("Fetch failure succeeded")
        } catch {}
        #expect(!attemptedSave && !context.hasChanges)
        do {
            _ = try CategoryListTransaction.commit(
                snapshotTitles: ["a", "b"], group: false, mutation: .delete(IndexSet(integersIn: 0..<2)),
                context: context, save: { attemptedSave = true; throw Failure.injected }
            )
            Issue.record("Save failure succeeded")
        } catch {}
        #expect(attemptedSave && !context.hasChanges)
        #expect(!a.isDeleted && !b.isDeleted)
        #expect(try context.count(for: CategoryObject.fetchRequest()) == 2)
    }

    @Test func realValidationFailureRestoresSortAndRequiredTitle() throws {
        let (_, context) = try makeStore()
        let a = category("a", sort: 10, context: context)
        let b = category("b", sort: 80, context: context)
        try context.save()
        do {
            _ = try CategoryListTransaction.commit(
                snapshotTitles: ["a", "b"], group: false,
                mutation: .move(source: IndexSet(integer: 0), destination: 2), context: context,
                save: { a.title = nil; try context.save() }
            )
            Issue.record("Required-title validation unexpectedly succeeded")
        } catch {}
        #expect(a.title == "a" && a.sort == 10 && b.sort == 80)
        #expect(!context.hasChanges)
    }

    @Test func asyncEntryDoesNotSaveOrRollbackUnrelatedViewContextEdits() async throws {
        let (manager, context) = try makeStore()
        let a = category("a", sort: 10, context: context)
        let b = category("b", sort: 80, context: context)
        let unrelated = category("unrelated", group: true, sort: 0, context: context)
        try context.save()
        unrelated.title = "unsaved-edit"
        let result = await manager.updateCategoryList(
            snapshotTitles: ["a", "b"], group: false,
            mutation: .move(source: IndexSet(integer: 0), destination: 2)
        )
        #expect(result == ["b", "a"])
        #expect(unrelated.title == "unsaved-edit" && unrelated.hasChanges)
        let failed = await manager.updateCategoryList(
            snapshotTitles: ["missing"], group: false, mutation: .delete(IndexSet(integer: 0))
        )
        #expect(failed == nil)
        #expect(unrelated.title == "unsaved-edit" && unrelated.hasChanges)
        context.refresh(a, mergeChanges: true)
        context.refresh(b, mergeChanges: true)
        #expect(a.sort == 1 && b.sort == 0)
        context.rollback()
    }

    private func category(
        _ title: String, group: Bool = false, sort: Int16, context: NSManagedObjectContext
    ) -> CategoryObject {
        let object = CategoryObject(context: context)
        object.title = title
        object.group = group
        object.sort = sort
        if group { object.data = Data("[]".utf8) as NSData }
        return object
    }

    private func makeStore() throws -> (CoreDataManager, NSManagedObjectContext) {
        let bundle = Bundle(for: MangaObject.self)
        let url = try #require(bundle.url(forResource: "Aidoku", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: url))
        let container = NSPersistentCloudKitContainer(name: "Aidoku", managedObjectModel: model)
        try container.persistentStoreCoordinator.addPersistentStore(
            ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil
        )
        return (CoreDataManager(container: container), container.viewContext)
    }
}
