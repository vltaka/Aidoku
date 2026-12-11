@testable import Aidoku
import CoreData
import Foundation
import Testing
import ZIPFoundation

struct SourcePackageTransactionTests {
    private enum Failure: Error { case injected }

    @Test(arguments: ["backup", "payload", "initialize", "persist"])
    func replacementFailureKeepsOldPackage(stage: String) async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try makePackage(root, name: "Payload", marker: "new")
        let destination = try makePackage(root, name: "source", marker: "old")
        var published = false
        do {
            _ = try await SourcePackageTransaction.install(
                payload: payload, destination: destination,
                move: { from, to in
                    if (stage == "backup" && from == destination) || (stage == "payload" && from == payload) {
                        throw Failure.injected
                    }
                    try FileManager.default.moveItem(at: from, to: to)
                },
                initialize: { location in
                    if stage == "initialize" { throw Failure.injected }
                    return try String(contentsOf: location.appendingPathComponent("marker"), encoding: .utf8)
                },
                persist: { _ in if stage == "persist" { throw Failure.injected } }
            )
            published = true
            Issue.record("Injected failure unexpectedly installed the package")
        } catch Failure.injected {}
        #expect(!published)
        #expect(try marker(destination) == "old")
        #expect(try backups(root).isEmpty)
    }

    @Test func firstInstallSaveFailureRemovesUncommittedPackage() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try makePackage(root, name: "Payload", marker: "new")
        let destination = root.appendingPathComponent("source")
        do {
            _ = try await SourcePackageTransaction.install(
                payload: payload, destination: destination,
                initialize: { _ in true }, persist: { _ in throw Failure.injected }
            )
            Issue.record("Expected save failure")
        } catch Failure.injected {}
        #expect(!destination.exists)
        #expect(try backups(root).isEmpty)
    }

    @Test func successCommitsAndRemovesBackup() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try makePackage(root, name: "Payload", marker: "new")
        let destination = try makePackage(root, name: "source", marker: "old")
        var committed: String?
        let result = try await SourcePackageTransaction.install(
            payload: payload, destination: destination,
            initialize: { try marker($0) }, persist: { committed = $0 }
        )
        #expect(result == "new")
        #expect(committed == "new")
        #expect(try marker(destination) == "new")
        #expect(try backups(root).isEmpty)
    }

    @Test func cleanupFailureKeepsCommittedResultAndHiddenBackup() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try makePackage(root, name: "Payload", marker: "new")
        let destination = try makePackage(root, name: "source", marker: "old")
        let result = try await SourcePackageTransaction.install(
            payload: payload, destination: destination,
            remove: { _ in throw Failure.injected },
            initialize: { try marker($0) }, persist: { _ in }
        )
        #expect(result == "new")
        #expect(try marker(destination) == "new")
        let backup = try #require(backups(root).first)
        #expect(try marker(backup) == "old")
        // Production directory enumeration omits recovery backups.
        #expect(!root.contents.contains(backup))
    }

    @Test func failedRecoveryRetainsOnlyOldBackupAndReportsOriginalFailure() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try makePackage(root, name: "Payload", marker: "new")
        let destination = try makePackage(root, name: "source", marker: "old")
        do {
            _ = try await SourcePackageTransaction.install(
                payload: payload, destination: destination,
                move: { from, to in
                    if from.lastPathComponent.hasPrefix(".source.backup-") { throw CocoaError(.fileWriteNoPermission) }
                    try FileManager.default.moveItem(at: from, to: to)
                },
                initialize: { _ in true }, persist: { _ in throw Failure.injected }
            )
            Issue.record("Expected persistence failure")
        } catch Failure.injected {}
        #expect(!destination.exists)
        let retained = try backups(root)
        #expect(retained.count == 1)
        #expect(try marker(#require(retained.first)) == "old")
        #expect(root.contents.isEmpty)
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makePackage(_ root: URL, name: String, marker: String) throws -> URL {
        let location = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        try Data(marker.utf8).write(to: location.appendingPathComponent("marker"))
        return location
    }

    private func marker(_ url: URL) throws -> String {
        try String(contentsOf: url.appendingPathComponent("marker"), encoding: .utf8)
    }

    private func backups(_ root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(".source.backup-") }
    }
}

@MainActor
struct SourcePersistenceRegressionTests {
    private enum Failure: Error { case injected }

    @Test(arguments: ["update", "remove", "clear", "replace"])
    func failedSaveRollsBackActualSourceObjects(operation: String) throws {
        let container = try makeSourceStore()
        let context = container.viewContext
        for key in ["source", "other"] {
            let object = SourceObject(context: context)
            object.id = key
            object.path = "Sources/\(key)"
            object.customSource = Data([1]) as NSObject
        }
        try context.save()
        let original = try #require(context.fetch(SourceObject.fetchRequest()).first { $0.id == "source" })
        #expect(throws: Failure.self) {
            try SourcePersistence.perform(context: context, save: { _ in throw Failure.injected }) {
                switch operation {
                    case "update": original.customSource = Data([2]) as NSObject
                    case "remove": context.delete(original)
                    case "clear":
                        for object in try context.fetch(SourceObject.fetchRequest()) { context.delete(object) }
                    default:
                        context.delete(original)
                        let replacement = SourceObject(context: context)
                        replacement.id = "source"
                        replacement.path = "Sources/new"
                }
            }
        }
        #expect(!context.hasChanges)
        #expect(!original.isDeleted)
        #expect(original.customSource as? Data == Data([1]))
        let rows = try context.fetch(SourceObject.fetchRequest())
        #expect(rows.count == 2)
        #expect(rows.first { $0.id == "source" }?.path == "Sources/source")
    }

    @Test func packageAndDatabaseBothRecoverFromInjectedSaveFailure() async throws {
        let container = try makeSourceStore()
        let context = container.viewContext
        let original = SourceObject(context: context)
        original.id = "source"
        original.path = "Sources/source"
        try context.save()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("source")
        let payload = root.appendingPathComponent("Payload")
        for (location, value) in [(destination, "old"), (payload, "new")] {
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
            try Data(value.utf8).write(to: location.appendingPathComponent("marker"))
        }
        do {
            _ = try await SourcePackageTransaction.install(
                payload: payload, destination: destination,
                initialize: { try String(contentsOf: $0.appendingPathComponent("marker"), encoding: .utf8) },
                persist: { _ in
                    try SourcePersistence.perform(context: context, save: { _ in throw Failure.injected }) {
                        context.delete(original)
                        let replacement = SourceObject(context: context)
                        replacement.id = "source"
                        replacement.path = "Sources/replacement"
                    }
                }
            )
            Issue.record("Expected persistence failure")
        } catch Failure.injected {}
        #expect(try String(contentsOf: destination.appendingPathComponent("marker"), encoding: .utf8) == "old")
        let rows = try context.fetch(SourceObject.fetchRequest())
        #expect(rows.count == 1)
        #expect(rows.first?.path == "Sources/source")
        #expect(!context.hasChanges)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["source"])
    }

    @Test func mutationFailureAlsoRollsBackWithoutCallingSave() throws {
        let container = try makeSourceStore()
        let context = container.viewContext
        var saveCalled = false
        #expect(throws: Failure.self) {
            try SourcePersistence.perform(context: context, save: { _ in saveCalled = true }) {
                let object = SourceObject(context: context)
                object.id = "uncommitted"
                throw Failure.injected
            }
        }
        #expect(!saveCalled)
        #expect(!context.hasChanges)
        #expect(try context.count(for: SourceObject.fetchRequest()) == 0)
    }
}

struct LocalSourceTransactionTests {
    private enum Failure: Error { case injected }

    @Test func failedMangaSaveIsVisibleAndScanRetriesOnce() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let gate = SaveGate()
        gate.failNext()
        let database = LocalFileDataManager(context: fixture.context, documentsDirectory: fixture.root, save: gate.save)
        let manager = LocalFileManager(database: database, documentsDirectory: fixture.root, startListening: false)
        let archive = try makeArchive(root: fixture.root)
        do {
            try await manager.uploadFile(from: archive, mangaName: "Series")
            Issue.record("Expected manga save failure")
        } catch { #expect(error == .databaseSaveFailed) }
        #expect(!(await database.hasSeries(id: "Series".normalized)))
        await manager.scanLocalFiles()
        await manager.scanLocalFiles()
        #expect(await database.fetchLocalSeriesInfo().count == 1)
        #expect(await database.fetchChapters(mangaId: "Series".normalized).count == 1)
    }

    @Test func failedChapterSavePreservesMangaAndScanAddsOnlyMissingArchive() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let gate = SaveGate(failAt: 2)
        let database = LocalFileDataManager(context: fixture.context, documentsDirectory: fixture.root, save: gate.save)
        let manager = LocalFileManager(database: database, documentsDirectory: fixture.root, startListening: false)
        let archive = try makeArchive(root: fixture.root)
        do {
            try await manager.uploadFile(from: archive, mangaName: "Series")
            Issue.record("Expected chapter save failure")
        } catch { #expect(error == .databaseSaveFailed) }
        let id = "Series".normalized
        #expect(await database.hasSeries(id: id))
        #expect(await database.fetchChapters(mangaId: id).isEmpty)
        let copied = fixture.root.appendingPathComponent("Local/\(id)/chapter.cbz")
        #expect(copied.exists)
        await manager.scanLocalFiles()
        await manager.scanLocalFiles()
        // Replaying the same import without an explicit manga id also reuses the resolved series.
        try await manager.uploadFile(from: copied, skipUpload: true, mangaName: "Series")
        #expect(await database.fetchLocalSeriesInfo().count == 1)
        #expect(await database.fetchChapters(mangaId: id).count == 1)
        #expect(copied.exists)
    }

    @Test func failedChapterAndMangaRemovalDoNotReturnFilesForDeletion() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let gate = SaveGate()
        let database = LocalFileDataManager(context: fixture.context, documentsDirectory: fixture.root, save: gate.save)
        let folder = fixture.root.appendingPathComponent("Local/series")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(await database.createManga(url: folder, id: "series", title: "Series"))
        let archive = folder.appendingPathComponent("chapter.cbz")
        try Data([1]).write(to: archive)
        #expect(await database.createChapter(mangaId: "series", url: archive, id: "chapter"))
        gate.failNext()
        #expect(await database.removeChapter(mangaId: "series", chapterId: "chapter") == nil)
        #expect(await database.fetchChapters(mangaId: "series").count == 1)
        gate.failNext()
        #expect(await database.removeManga(with: "series") == nil)
        #expect(await database.hasSeries(id: "series"))
        #expect(await database.fetchChapters(mangaId: "series").count == 1)
        #expect(archive.exists)
    }

    @Test func failedMissingChapterCleanupSkipsAdditionsAndRestoresRows() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let gate = SaveGate()
        let database = LocalFileDataManager(context: fixture.context, documentsDirectory: fixture.root, save: gate.save)
        let folder = fixture.root.appendingPathComponent("Local/series")
        #expect(await database.createManga(url: folder, id: "series", title: "Series"))
        #expect(await database.createChapter(mangaId: "series", url: folder.appendingPathComponent("old.cbz"), id: "old"))
        gate.failNext()
        let remaining = await database.removeMissingChapters(mangaId: "series", availableChapters: ["new.cbz"])
        #expect(remaining == ["new.cbz"])
        #expect(await database.fetchChapters(mangaId: "series").count == 1)
        let retried = await database.removeMissingChapters(mangaId: "series", availableChapters: ["new.cbz"])
        #expect(retried.isEmpty)
        #expect(await database.fetchChapters(mangaId: "series").isEmpty)
    }

    @Test func failedCoverRepairRollsBackBeforeNextWrite() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let gate = SaveGate()
        let database = LocalFileDataManager(context: fixture.context, documentsDirectory: fixture.root, save: gate.save)
        let folder = FileManager.default.documentDirectory.appendingPathComponent("Local/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(await database.createManga(url: folder, id: folder.lastPathComponent.normalized, title: "Series"))
        try Data([1]).write(to: folder.appendingPathComponent("cover.png"))
        gate.failNext()
        let changes = await database.findMangaDiskChanges(mangaFolders: [folder])
        #expect(changes.toAdd.isEmpty && changes.toRemove.isEmpty)
        #expect(await database.fetchLocalSeries(id: folder.lastPathComponent.normalized)?.cover == nil)
        #expect(await database.createChapter(mangaId: folder.lastPathComponent.normalized, url: folder.appendingPathComponent("chapter.cbz"), id: "chapter"))
        #expect(await database.fetchLocalSeries(id: folder.lastPathComponent.normalized)?.cover == nil)
    }

    private func makeFixture() throws -> (root: URL, container: NSPersistentCloudKitContainer, context: NSManagedObjectContext) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try makeSourceStore()
        return (root, container, container.newBackgroundContext())
    }

    private func makeArchive(root: URL) throws -> URL {
        let url = root.appendingPathComponent("chapter.cbz")
        let archive = try Archive(url: url, accessMode: .create)
        let text = Data("Page".utf8)
        try archive.addEntry(with: "001.txt", type: .file, uncompressedSize: Int64(text.count)) { position, size in
            text.subdata(in: Int(position)..<(Int(position) + size))
        }
        return url
    }

    private final class SaveGate: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var failAt: Int?
        init(failAt: Int? = nil) { self.failAt = failAt }
        func failNext() {
            lock.lock()
            defer { lock.unlock() }
            failAt = count + 1
        }
        func save(_ context: NSManagedObjectContext) throws {
            lock.lock()
            count += 1
            let fail = count == failAt
            lock.unlock()
            if fail { throw Failure.injected }
            try context.save()
        }
    }
}

private func makeSourceStore() throws -> NSPersistentCloudKitContainer {
    let bundle = Bundle(for: MangaObject.self)
    let modelURL = try #require(bundle.url(forResource: "Aidoku", withExtension: "momd"))
    let model = try #require(NSManagedObjectModel(contentsOf: modelURL))
    let container = NSPersistentCloudKitContainer(name: "Aidoku", managedObjectModel: model)
    try container.persistentStoreCoordinator.addPersistentStore(
        ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil
    )
    return container
}
