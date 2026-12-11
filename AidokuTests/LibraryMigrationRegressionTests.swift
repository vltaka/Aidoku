@testable import Aidoku
import AidokuRunner
import CoreData
import Foundation
import Testing

@MainActor
struct LibraryMigrationRegressionTests {
    @Test func copyingIntoAnExistingNonLibraryMangaPersistsDetailsAndMembership() throws {
        let (database, context) = try makeStore()
        let old = AidokuRunner.Manga(sourceKey: "old.source", key: "same", title: "Original")
        let stale = AidokuRunner.Manga(sourceKey: "new.source", key: "same", title: "Stale")
        let destination = AidokuRunner.Manga(sourceKey: "new.source", key: "same", title: "Updated")
        database.addToLibrary(manga: old, chapters: [], context: context)
        database.createManga(stale, context: context)
        try context.save()

        let added = try MangaManager.migrateData(
            copy: true, from: old, to: destination,
            withChapters: [.init(key: "new", chapterNumber: 1)], database: database, context: context
        )
        #expect(added)
        #expect(!context.hasChanges)
        context.reset()
        #expect(database.getLibraryManga(mangaId: old.identifier, context: context) != nil)
        let persisted = try #require(database.getLibraryManga(mangaId: destination.identifier, context: context)?.manga)
        #expect(persisted.title == "Updated")
        #expect(database.getChapters(mangaId: destination.identifier, context: context).map(\.id) == ["new"])
    }

    @Test func movingAcrossSourcesWithTheSameKeyMergesAnExistingLibraryDestination() throws {
        let (database, context) = try makeStore()
        let old = AidokuRunner.Manga(sourceKey: "old.source", key: "same", title: "Original")
        let destination = AidokuRunner.Manga(sourceKey: "new.source", key: "same", title: "Destination")
        database.addToLibrary(manga: old, chapters: [], context: context)
        database.addToLibrary(manga: destination, chapters: [], context: context)
        try context.save()

        let added = try MangaManager.migrateData(
            copy: false, from: old, to: destination,
            withChapters: [.init(key: "new")], database: database, context: context
        )
        #expect(!added)
        context.reset()
        #expect(database.getLibraryManga(mangaId: old.identifier, context: context) == nil)
        #expect(database.getLibraryManga(mangaId: destination.identifier, context: context) != nil)
        #expect(database.getManga(context: context).filter { $0.identifier == destination.identifier }.count == 1)
        #expect(database.getChapters(mangaId: destination.identifier, context: context).map(\.id) == ["new"])
    }

    @Test func movingIntoAnExistingNonLibraryMangaRetainsLibraryMembership() throws {
        let (database, context) = try makeStore()
        let old = AidokuRunner.Manga(sourceKey: "old.source", key: "old", title: "Original")
        let destination = AidokuRunner.Manga(sourceKey: "new.source", key: "new", title: "Destination")
        database.addToLibrary(manga: old, chapters: [], context: context)
        database.createManga(destination, context: context)
        try context.save()

        _ = try MangaManager.migrateData(
            copy: false, from: old, to: destination,
            withChapters: [.init(key: "new")], database: database, context: context
        )
        context.reset()
        #expect(database.getLibraryManga(mangaId: old.identifier, context: context) == nil)
        #expect(database.getLibraryManga(mangaId: destination.identifier, context: context) != nil)
    }

    @Test func unfinishedVolumesDoNotExtendMigratedReadProgress() throws {
        let (database, context) = try makeStore()
        let old = AidokuRunner.Manga(sourceKey: "old.source", key: "old", title: "Original")
        let destination = AidokuRunner.Manga(sourceKey: "new.source", key: "new", title: "Destination")
        database.addToLibrary(
            manga: old,
            chapters: [.init(key: "read", volumeNumber: 2), .init(key: "unfinished", volumeNumber: 10)],
            context: context
        )
        database.setCompleted(
            chapterIds: [.init(sourceKey: old.sourceKey, mangaKey: old.key, chapterKey: "read")], context: context
        )
        _ = database.getOrCreateHistory(
            chapterId: .init(sourceKey: old.sourceKey, mangaKey: old.key, chapterKey: "unfinished"), context: context
        )
        try context.save()

        _ = try MangaManager.migrateData(
            copy: false, from: old, to: destination,
            withChapters: [
                .init(key: "one", volumeNumber: 1),
                .init(key: "two", volumeNumber: 2),
                .init(key: "three", volumeNumber: 3)
            ],
            database: database, context: context
        )
        context.reset()
        let completed = database.getHistoryForManga(mangaId: destination.identifier, context: context)
            .filter(\.completed).map(\.chapterId)
        #expect(Set(completed) == Set(["one", "two"]))
        #expect(database.getHistoryForManga(mangaId: old.identifier, context: context).isEmpty)
    }

    @Test func coverUpdatesReportSuccessfulFirstSaveAndPreviousCover() async throws {
        let (database, context) = try makeStore()
        let manga = AidokuRunner.Manga(sourceKey: "cover.source", key: "cover", title: "Cover")
        database.createManga(manga, context: context)
        try context.save()

        let firstURL = "aidoku-image:///Covers/first.png"
        let firstResult = await database.setCover(
            mangaId: manga.identifier,
            coverUrl: firstURL
        )
        switch firstResult {
        case let .saved(previousCover):
            #expect(previousCover == nil)
        case .failed:
            #expect(false)
        }

        let secondURL = "aidoku-image:///Covers/second.png"
        let secondResult = await database.setCover(
            mangaId: manga.identifier,
            coverUrl: secondURL
        )
        switch secondResult {
        case let .saved(previousCover):
            #expect(previousCover == firstURL)
        case .failed:
            #expect(false)
        }

        let clearedResult = await database.setCover(
            mangaId: manga.identifier, coverUrl: nil, original: true
        )
        switch clearedResult {
        case let .saved(previousCover):
            #expect(previousCover == secondURL)
        case .failed:
            #expect(false)
        }
        context.reset()
        let persisted = try #require(database.getManga(mangaId: manga.identifier, context: context))
        #expect(persisted.cover == nil)

        let missingResult = await database.setCover(
            mangaId: .init(sourceKey: "cover.source", mangaKey: "missing"),
            coverUrl: secondURL
        )
        switch missingResult {
        case .saved:
            #expect(false)
        case .failed:
            #expect(true)
        }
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
