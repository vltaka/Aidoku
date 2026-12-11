@testable import Aidoku
import AidokuRunner
import CoreData
import Foundation
import Testing

@MainActor
struct DatabaseRegressionTests {
    @Test func clearingHistoryCanRollbackAndRestoresRegisteredObjects() throws {
        let (manager, context) = try makeStore()
        let history = makeHistory(context, chapter: "chapter", date: .now)
        try context.save()
        manager.clearHistory(context: context)
        #expect(history.isDeleted)
        context.rollback()
        #expect(!history.isDeleted)
        #expect(try context.count(for: HistoryObject.fetchRequest()) == 1)
        manager.clearHistory(context: context)
        try context.save()
        #expect(try context.count(for: HistoryObject.fetchRequest()) == 0)
    }

    @Test func mergingHistoryRetainsSessionsAndTheMostRecentProgress() throws {
        let (manager, context) = try makeStore()
        let first = makeHistory(context, chapter: "chapter", date: Date(timeIntervalSince1970: 10))
        let second = makeHistory(context, chapter: "chapter", date: Date(timeIntervalSince1970: 20))
        first.progress = 1
        second.progress = 9
        second.scrollPosition = 0.75
        for history in [first, second] {
            let session = ReadingSessionObject(context: context)
            session.history = history
            session.startDate = .now
            session.endDate = .now
        }
        try context.save()
        manager.mergeDuplicate(second, into: first, context: context)
        try context.save()
        #expect(first.progress == 9)
        #expect(first.scrollPosition?.doubleValue == 0.75)
        #expect(first.sessions?.count == 2)
        #expect(try context.count(for: ReadingSessionObject.fetchRequest()) == 2)
        #expect(try context.count(for: HistoryObject.fetchRequest()) == 1)
    }

    @Test func mangaDeduplicationRetainsLibraryMembershipAndCategories() throws {
        let (manager, context) = try makeStore()
        let first = MangaObject(context: context)
        let second = MangaObject(context: context)
        for manga in [first, second] {
            manga.sourceId = "source"
            manga.id = "manga"
        }
        let firstLibrary = LibraryMangaObject(context: context)
        firstLibrary.manga = first
        let secondLibrary = LibraryMangaObject(context: context)
        secondLibrary.manga = second
        let firstCategory = CategoryObject(context: context)
        firstCategory.title = "first"
        let secondCategory = CategoryObject(context: context)
        secondCategory.title = "second"
        firstLibrary.addToCategories(firstCategory)
        secondLibrary.addToCategories(secondCategory)
        try context.save()
        manager.deduplicate(objectId: second.objectID, context: context)
        try context.save()
        let manga = try #require(context.fetch(MangaObject.fetchRequest()).first)
        #expect(manga.libraryObject?.categories?.count == 2)
        #expect(try context.count(for: LibraryMangaObject.fetchRequest()) == 1)
    }

    @Test func ordinaryCategoryAndFilterGroupWithSameTitleStaySeparate() throws {
        let (manager, context) = try makeStore()
        let category = manager.createCategory(title: "same", context: context)
        _ = manager.createCategory(title: "same", group: true, context: context)
        try context.save()
        manager.deduplicate(objectId: category.objectID, context: context)
        try context.save()
        #expect(try context.count(for: CategoryObject.fetchRequest()) == 2)
    }

    @Test func excessivePageAndChapterNumbersDoNotTrap() throws {
        let (manager, context) = try makeStore()
        let id = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "chapter")
        manager.setProgress(Int.max, chapterId: id, totalPages: Int.max, context: context)
        let history = try #require(manager.getHistory(chapterId: id, context: context))
        #expect(history.progress == Int16.max)
        #expect(history.total == Int16.max)
        let chapter = ChapterObject(context: context)
        chapter.load(from: AidokuRunner.Chapter(key: "chapter"), mangaId: id.mangaIdentifier, sourceOrder: Int.max)
        #expect(chapter.sourceOrder == Int16.max)
        let category = manager.createCategory(title: "last", context: context)
        category.sort = Int16.max
        #expect(manager.createCategory(title: "next", context: context).sort == Int16.max)
    }

    @Test func isolatedRecentReadingDoesNotReuseAnOlderStreak() throws {
        let (manager, context) = try makeStore()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        for offset in [-10, -9, 0] {
            let day = try #require(calendar.date(byAdding: .day, value: offset, to: today))
            let session = ReadingSessionObject(context: context)
            session.startDate = day
            session.endDate = day
        }
        try context.save()
        let streak = manager.getStreakLengths(context: context)
        #expect(streak.current == 0)
        #expect(streak.longest == 2)
    }

    @Test func chapterReplacementKeepsFirstDuplicateAndSourceOrder() throws {
        let (manager, context) = try makeStore()
        let manga = MangaObject(context: context)
        manga.sourceId = "source"
        manga.id = "manga"
        try context.save()
        let identifier = MangaIdentifier(sourceKey: "source", mangaKey: "manga")
        let incoming: [AidokuRunner.Chapter] = [
            .init(key: "second", title: "First version"),
            .init(key: "first", title: "Other chapter"),
            .init(key: "second", title: "Ignored duplicate"),
            .init(key: "third")
        ]

        let created = manager.setChapters(incoming, mangaId: identifier, context: context)
        try context.save()

        #expect(created.map(\.id) == ["second", "first", "third"])
        #expect(created.map(\.sourceOrder) == [0, 1, 3])
        #expect(created.first?.title == "First version")
        #expect(manager.getChapters(mangaId: identifier, context: context).map(\.id) == ["second", "first", "third"])
        #expect(manager.setChapters(incoming, mangaId: identifier, context: context).isEmpty)
        try context.save()
        #expect(try context.count(for: ChapterObject.fetchRequest()) == 3)
    }

    @Test func unlockingChapterReplacesDuplicatesAndKeepsHistory() throws {
        let (manager, context) = try makeStore()
        let manga = MangaObject(context: context)
        manga.sourceId = "source"
        manga.id = "manga"
        let identifier = MangaIdentifier(sourceKey: "source", mangaKey: "manga")
        let history = makeHistory(context, chapter: "unlocked", date: .now)
        history.progress = 4
        for key in ["unlocked", "unlocked", "stale"] {
            let chapter = ChapterObject(context: context)
            chapter.sourceId = "source"
            chapter.mangaId = "manga"
            chapter.id = key
            chapter.locked = true
            chapter.manga = manga
        }
        try context.save()

        let created = manager.setChapters([.init(key: "unlocked")], mangaId: identifier, context: context)
        try context.save()

        #expect(created.count == 1)
        #expect(created.first?.locked == false)
        #expect(created.first?.history === history)
        #expect(history.progress == 4)
        #expect(try context.count(for: ChapterObject.fetchRequest()) == 1)
        #expect(try context.count(for: HistoryObject.fetchRequest()) == 1)
    }

    @Test func unixSecondsKeepTruncationAndRejectUnrepresentableDates() {
        for (seconds, expected) in [(12.75, 12), (-12.75, -12), (0.0, 0)] {
            #expect(Date(timeIntervalSince1970: seconds).unixTimeSeconds == expected)
        }
        for seconds in [Double(Int.max), Double.greatestFiniteMagnitude,
                        -Double.greatestFiniteMagnitude, .infinity, -.infinity, .nan] {
            #expect(Date(timeIntervalSince1970: seconds).unixTimeSeconds == nil)
        }
    }

    @Test func mangaConversionsIgnoreUnrepresentableUpdateDates() throws {
        let (_, context) = try makeStore()
        let object = MangaObject(context: context)
        object.sourceId = "source"
        object.id = "manga"
        let manga = Manga(sourceId: "source", id: "manga")
        for seconds in [12.75, -12.75, Double.greatestFiniteMagnitude, .infinity, .nan] {
            let date = Date(timeIntervalSince1970: seconds)
            object.nextUpdateTime = date
            manga.nextUpdateTime = date
            #expect(object.toNewManga().nextUpdateTime == date.unixTimeSeconds)
            #expect(manga.toNew().nextUpdateTime == date.unixTimeSeconds)
        }
        object.nextUpdateTime = nil
        manga.nextUpdateTime = nil
        #expect(object.toNewManga().nextUpdateTime == nil)
        #expect(manga.toNew().nextUpdateTime == nil)
    }

    @Test func restoredHistoryWithOutOfRangeDateRemainsReadable() async throws {
        let (manager, context) = try makeStore()
        let payload = try JSONSerialization.data(withJSONObject: [
            "date": 0, "history": [[
                "dateRead": 1e100, "sourceId": "source", "mangaId": "manga",
                "chapterId": "extreme", "completed": false, "progress": 7
            ]]
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aib")
        defer { try? FileManager.default.removeItem(at: url) }
        try payload.write(to: url)
        let backup = try #require(Backup.load(from: url)?.history?.first)
        _ = backup.toObject(context: context)
        let ordinary = makeHistory(context, chapter: "ordinary", date: Date(timeIntervalSince1970: -12.75))
        ordinary.progress = 3
        try context.save()

        let history = await manager.getReadingHistory(mangaId: .init(sourceKey: "source", mangaKey: "manga"))
        #expect(history["extreme"]?.date == -1)
        #expect(history["extreme"]?.page == 7)
        #expect(history["ordinary"]?.date == -12)
        #expect(history["ordinary"]?.page == 3)
        #expect(history.count == 2)
    }

    private func makeHistory(_ context: NSManagedObjectContext, chapter: String, date: Date) -> HistoryObject {
        let history = HistoryObject(context: context)
        history.sourceId = "source"
        history.mangaId = "manga"
        history.chapterId = chapter
        history.dateRead = date
        return history
    }

    private func makeStore() throws -> (CoreDataManager, NSManagedObjectContext) {
        let bundle = Bundle(for: MangaObject.self)
        let modelURL = try #require(bundle.url(forResource: "Aidoku", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: modelURL))
        let container = NSPersistentCloudKitContainer(name: "Aidoku", managedObjectModel: model)
        try container.persistentStoreCoordinator.addPersistentStore(
            ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil
        )
        return (CoreDataManager(container: container), container.viewContext)
    }
}
