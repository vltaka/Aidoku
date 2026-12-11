@testable import Aidoku
import CoreData
import Foundation
import Testing

@MainActor
struct UpdatesRegressionTests {
    @Test func cursorDoesNotSkipRowsAfterDeletionOrRepeatRowsAfterInsertion() throws {
        let (database, context) = try makeStore()
        let date = Date(timeIntervalSince1970: 1_000)
        for key in ["a", "b", "c", "d", "e"] {
            insert(key: key, date: date, context: context)
        }
        try context.save()
        let firstPage = try database.getRecentMangaUpdates(limit: 2, context: context)
        #expect(firstPage.map(\.chapterId) == ["a", "b"])
        let cursor = MangaUpdatesCursor(try #require(firstPage.last))
        context.delete(firstPage[0])
        insert(key: "0", date: date, context: context)
        insert(key: "new", date: date.addingTimeInterval(1), context: context)
        try context.save()

        let secondPage = try database.getRecentMangaUpdates(limit: 2, after: cursor, context: context)
        #expect(secondPage.map(\.chapterId) == ["c", "d"])
        let thirdPage = try database.getRecentMangaUpdates(
            limit: 2, after: MangaUpdatesCursor(try #require(secondPage.last)), context: context
        )
        #expect(thirdPage.map(\.chapterId) == ["e"])
    }

    @Test func cursorIncludesLegacyNilDatesWithoutRepeatingTheBoundary() throws {
        let (database, context) = try makeStore(allowLegacyNilFields: true)
        insert(key: "dated", date: Date(timeIntervalSince1970: 1_000), context: context)
        insert(key: "a", date: nil, context: context)
        insert(key: "b", date: nil, context: context)
        try context.save()
        let first = try database.getRecentMangaUpdates(limit: 1, context: context)
        #expect(first.first?.chapterId == "dated")
        let second = try database.getRecentMangaUpdates(
            limit: 1, after: MangaUpdatesCursor(try #require(first.last)), context: context
        )
        #expect(second.first?.chapterId == "a")
        let third = try database.getRecentMangaUpdates(
            limit: 1, after: MangaUpdatesCursor(try #require(second.last)), context: context
        )
        #expect(third.first?.chapterId == "b")
    }

    @Test func deletionUsesTheCompleteChapterIdentityAndRollbackRetainsRows() throws {
        let (database, context) = try makeStore()
        insert(key: "same", date: Date(timeIntervalSince1970: 1_000), context: context)
        insert(key: "same", date: Date(timeIntervalSince1970: 1_000), source: "other", context: context)
        try context.save()
        try database.removeMangaUpdates(
            updates: [.init(sourceKey: "source", mangaKey: "manga", chapterKey: "same")], context: context
        )
        #expect(database.getUpdates(context: context).map(\.sourceId) == ["other"])
        context.rollback()
        #expect(database.getUpdates(context: context).count == 2)
        try database.removeMangaUpdates(updates: [], context: context)
        #expect(database.getUpdates(context: context).count == 2)
    }

    @Test func everyNullableSortKeyUsesTheSameOrderAsTheCursor() throws {
        let (database, context) = try makeStore(allowLegacyNilFields: true)
        let dates: [Date?] = [Date(timeIntervalSince1970: 2_000), Date(timeIntervalSince1970: 1_000), nil]
        let sources: [String?] = [nil, "", "source"]
        let mangaIds: [String?] = [nil, "", "manga"]
        let chapterIds: [String?] = [nil, "", "chapter"]
        for date in dates {
            for source in sources {
                for manga in mangaIds {
                    for chapter in chapterIds {
                        let row = MangaUpdateObject(context: context)
                        row.date = date
                        row.sourceId = source
                        row.mangaId = manga
                        row.chapterId = chapter
                    }
                }
            }
        }
        try context.save()
        let expected = try database.getRecentMangaUpdates(limit: 100, context: context).map(\.objectID)
        #expect(expected.count == 81)
        for pageSize in [1, 7, 25] {
            var cursor: MangaUpdatesCursor?
            var actual: [NSManagedObjectID] = []
            for _ in 0...81 {
                let page = try database.getRecentMangaUpdates(limit: pageSize, after: cursor, context: context)
                if page.isEmpty { break }
                actual.append(contentsOf: page.map(\.objectID))
                cursor = MangaUpdatesCursor(try #require(page.last))
            }
            #expect(actual == expected)
        }
    }

    @Test func backgroundPageReturnsOnlyDisplayableSnapshotsButAdvancesPastOrphans() async throws {
        let (database, context) = try makeStore()
        let date = Date(timeIntervalSince1970: 1_000)
        insert(key: "orphan", date: date, source: "missing", context: context)
        insert(key: "visible", date: date, context: context)
        _ = database.createManga(.init(sourceKey: "source", key: "manga", title: "Title"), context: context)
        try context.save()

        let first = await MangaUpdatesView.fetchPage(database: database, limit: 1, after: nil)
        guard case let .success(updates, cursor, count) = first else {
            Issue.record("Expected a successful orphan page")
            return
        }
        #expect(updates.isEmpty)
        #expect(count == 1)
        #expect(cursor?.chapterId == "orphan")
        let second = await MangaUpdatesView.fetchPage(database: database, limit: 1, after: cursor)
        guard case let .success(visible, _, secondCount) = second else {
            Issue.record("Expected a successful displayable page")
            return
        }
        #expect(secondCount == 1)
        #expect(visible.map(\.chapterIdentifier.chapterKey) == ["visible"])
        #expect(visible.first?.manga.title == "Title")
    }

    @Test func waitingForDeletionRejectsAChangedGenerationAndCancellation() async {
        let generation = UpdatesGenerationProbe()
        let request = generation.value
        let deletion = Task { @MainActor in
            generation.value = UUID()
            return true
        }
        let stale = await MangaUpdatesView.waitForDeletion(
            deletion, requestGeneration: request, currentGeneration: { generation.value }
        )
        #expect(!stale)
        let current = await MangaUpdatesView.waitForDeletion(
            nil, requestGeneration: generation.value, currentGeneration: { generation.value }
        )
        #expect(current)
        let cancelled = Task { @MainActor in
            await MangaUpdatesView.waitForDeletion(
                nil, requestGeneration: generation.value, currentGeneration: { generation.value }
            )
        }
        cancelled.cancel()
        #expect(await cancelled.value == false)
    }

    @Test func viewedNotificationsOverrideAnOlderPageWithoutMarkingNewChapters() {
        let first = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "first")
        let second = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "second")
        let manga = MangaUpdatesView.UpdateInfo(
            chapterIdentifier: first, date: .distantPast,
            manga: .init(sourceKey: "source", key: "manga", title: "Title"), chapterTitle: nil, viewed: false
        )
        let newer = MangaUpdatesView.UpdateInfo(
            chapterIdentifier: second, date: .distantPast, manga: manga.manga, chapterTitle: nil, viewed: false
        )
        let updates = MangaUpdatesView.applyingViewedNotifications(to: [manga, newer], viewedChapterIds: [first])
        #expect(updates.map(\.viewed) == [true, false])
        #expect(manga.viewed == false)
        #expect(MangaUpdatesView.applyingViewedNotifications(to: updates, viewedChapterIds: []).map(\.viewed) == [true, false])
    }

    @Test func liveViewedNotificationUsesOnlyTrueCompositeChapterIdentities() {
        let old = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "old")
        let new = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "new")
        let alreadyViewed = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "viewed")
        let otherSource = ChapterIdentifier(sourceKey: "other", mangaKey: "manga", chapterKey: "old")
        let otherManga = ChapterIdentifier(sourceKey: "source", mangaKey: "other", chapterKey: "old")
        func snapshot(_ id: ChapterIdentifier, viewed: Bool = false) -> MangaUpdatesView.UpdateInfo {
            .init(
                chapterIdentifier: id, date: .distantPast,
                manga: .init(sourceKey: id.sourceKey, key: id.mangaKey, title: "Title"),
                chapterTitle: nil, viewed: viewed
            )
        }
        let stalePage = [snapshot(old), snapshot(new)]
        var entries = [
            MangaUpdatesView.UpdateSection(day: 0, items: [
                .init(mangaId: old.mangaIdentifier, updates: stalePage + [snapshot(alreadyViewed, viewed: true)]),
                .init(mangaId: otherSource.mangaIdentifier, updates: [snapshot(otherSource)])
            ]),
            MangaUpdatesView.UpdateSection(day: 1, items: [
                .init(mangaId: otherManga.mangaIdentifier, updates: [snapshot(otherManga)])
            ])
        ]
        var viewedIds: Set<ChapterIdentifier> = []
        // This is the same entry point called by onReceive, including payload filtering.
        let payload = [
            MangaUpdateItem(chapterId: old, viewed: true),
            MangaUpdateItem(chapterId: new, viewed: false),
            MangaUpdateItem(chapterId: alreadyViewed, viewed: false)
        ]
        MangaUpdatesView.applyViewedNotification(payload, to: &entries, viewedChapterIds: &viewedIds)
        #expect(entries.flatMap(\.items).flatMap(\.updates).map(\.viewed) == [true, false, true, false, false])
        #expect(viewedIds == [old])
        #expect(MangaUpdatesView.applyingViewedNotifications(to: stalePage, viewedChapterIds: viewedIds).map(\.viewed) == [true, false])
        #expect(stalePage.map(\.viewed) == [false, false])
        let afterFirstNotification = entries
        MangaUpdatesView.applyViewedNotification(payload, to: &entries, viewedChapterIds: &viewedIds)
        MangaUpdatesView.applyViewedNotification([], to: &entries, viewedChapterIds: &viewedIds)
        #expect(entries == afterFirstNotification)
    }

    @Test func viewedDatabasePayloadDoesNotIncludeChaptersInsertedAfterTheSave() throws {
        let (database, context) = try makeStore()
        let date = Date(timeIntervalSince1970: 1_000)
        insert(key: "old", date: date, context: context)
        insert(key: "old", date: date, source: "other", context: context)
        try context.save()
        let payload = database.setMangaUpdatesViewed(
            mangaId: .init(sourceKey: "source", mangaKey: "manga"), context: context
        ).map { $0.toItem() }
        #expect(payload.map(\.chapterId) == [.init(sourceKey: "source", mangaKey: "manga", chapterKey: "old")])
        #expect(payload.allSatisfy(\.viewed))
        insert(key: "new", date: date, context: context)
        try context.save()
        #expect(database.getUnviewedMangaUpdates(
            mangaId: .init(sourceKey: "source", mangaKey: "manga"), context: context
        ).map(\.chapterId) == ["new"])
        #expect(database.getUnviewedMangaUpdates(
            mangaId: .init(sourceKey: "other", mangaKey: "manga"), context: context
        ).map(\.chapterId) == ["old"])
        #expect(payload.count == 1)
    }

    @Test func viewedSaveFailureRollsBackAndReturnsNoNotificationRows() throws {
        let (database, context) = try makeStore()
        let date = Date(timeIntervalSince1970: 1_000)
        insert(key: "old", date: date, context: context)
        try context.save()
        let id = MangaIdentifier(sourceKey: "source", mangaKey: "manga")
        let row = try #require(database.getUnviewedMangaUpdates(mangaId: id, context: context).first)
        // The production model requires date. Make the pending write fail its
        // actual Core Data validation rather than replacing the save operation.
        row.date = nil
        let payload = database.setMangaUpdatesViewed(mangaId: id, context: context)
        #expect(payload.isEmpty)
        #expect(!context.hasChanges)
        #expect(row.date == date)
        #expect(!row.viewed)
        #expect(database.getUnviewedMangaUpdates(mangaId: id, context: context).count == 1)
    }

    private func insert(key: String, date: Date?, source: String = "source", context: NSManagedObjectContext) {
        let row = MangaUpdateObject(context: context)
        row.sourceId = source
        row.mangaId = "manga"
        row.chapterId = key
        row.date = date
    }

    private func makeStore(allowLegacyNilFields: Bool = false) throws -> (CoreDataManager, NSManagedObjectContext) {
        let bundle = Bundle(for: MangaObject.self)
        let modelURL = try #require(bundle.url(forResource: "Aidoku", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: modelURL))
        if allowLegacyNilFields {
            // Current production metadata requires date/source/manga. Make only
            // the legacy-data fixture nullable so its nil rows can be saved.
            let entity = try #require(model.entitiesByName["MangaUpdate"])
            for key in ["date", "sourceId", "mangaId", "chapterId"] {
                let attribute = try #require(entity.attributesByName[key])
                attribute.isOptional = true
            }
        }
        let container = NSPersistentCloudKitContainer(name: "Aidoku", managedObjectModel: model)
        try container.persistentStoreCoordinator.addPersistentStore(
            ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil
        )
        return (CoreDataManager(container: container), container.viewContext)
    }
}

@MainActor
private final class UpdatesGenerationProbe {
    var value = UUID()
}
