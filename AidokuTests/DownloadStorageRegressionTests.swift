@testable import Aidoku
import Foundation
import Testing

@MainActor
struct DownloadStorageRegressionTests {
    @Test func metadataFilesDoNotCountAsDownloadedChapters() async throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        let cache = DownloadCache(directory: root)
        let manga = MangaIdentifier(sourceKey: "source", mangaKey: "manga")
        let directory = cache.directory(for: manga)
        directory.createDirectory()
        try Data([0]).write(to: directory.appendingPathComponent("cover.png"))
        try Data("<ComicInfo/>".utf8).write(to: directory.appendingPathComponent("ComicInfo.xml"))
        let hasDownloads = await cache.hasDownloadedChapter(from: manga)
        let hasCover = await cache.isChapterDownloaded(identifier: .init(sourceKey: "source", mangaKey: "manga", chapterKey: "cover"))
        #expect(!hasDownloads)
        #expect(!hasCover)
    }

    @Test func dottedChapterDirectoriesAndCBZFilesKeepTheirIdentifiers() async throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        let cache = DownloadCache(directory: root)
        let dotted = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "12.5")
        cache.directory(for: dotted).createDirectory()
        let archive = cache.directory(for: dotted.mangaIdentifier).appendingPathComponent("13.CBZ")
        try Data([0]).write(to: archive)
        let hasDotted = await cache.isChapterDownloaded(identifier: dotted)
        let hasArchive = await cache.isChapterDownloaded(identifier: .init(sourceKey: "source", mangaKey: "manga", chapterKey: "13"))
        let hasTruncated = await cache.isChapterDownloaded(identifier: .init(sourceKey: "source", mangaKey: "manga", chapterKey: "12"))
        #expect(hasDotted)
        #expect(hasArchive)
        #expect(!hasTruncated)
    }

    @Test func clearingThenAddingAChapterDoesNotRestoreOldCacheEntries() async throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        let cache = DownloadCache(directory: root)
        let old = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "old")
        let new = ChapterIdentifier(sourceKey: "source", mangaKey: "manga", chapterKey: "new")
        cache.directory(for: old).createDirectory()
        #expect(await cache.isChapterDownloaded(identifier: old))
        await cache.removeAll()
        #expect(await cache.isChapterDownloaded(identifier: old) == false)
        cache.directory(for: new).createDirectory()
        await cache.add(chapter: new)
        #expect(await cache.isChapterDownloaded(identifier: new))
        #expect(await cache.isChapterDownloaded(identifier: old) == false)

        try FileManager.default.removeItem(at: cache.directory(for: new))
        await cache.invalidate(manga: new.mangaIdentifier)
        #expect(await cache.isChapterDownloaded(identifier: new) == false)
    }

    @Test func oldMetadataIsRemovedOnlyAfterSuccessfulMigration() async throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        let chapter = root.appendingPathComponent("source/manga/chapter", isDirectory: true)
        chapter.createDirectory()
        let mangaMetadata = chapter.deletingLastPathComponent().appendingPathComponent(".manga_metadata.json")
        let chapterMetadata = chapter.appendingPathComponent(".metadata.json")
        try Data(#"{"title":"Series"}"#.utf8).write(to: mangaMetadata)
        try Data(#"{"title":"Chapter","chapterNumber":2.5,"volumeNumber":3.9}"#.utf8).write(to: chapterMetadata)
        await DownloadManager.shared.migrateOldMetadata(in: root)
        let xml = try String(contentsOf: chapter.appendingPathComponent("ComicInfo.xml"), encoding: .utf8)
        let metadata = try #require(ComicInfo.load(xmlString: xml))
        #expect(metadata.series == "Series")
        #expect(metadata.number == "2.5")
        #expect(metadata.volume == 3)
        #expect(!chapterMetadata.exists)
        #expect(!mangaMetadata.exists)
    }

    @Test(arguments: ["corrupt", "writeFailure", "excessiveVolume"])
    func failedMigrationPreservesOriginalMetadata(failure: String) async throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        let chapter = root.appendingPathComponent("source/manga/chapter", isDirectory: true)
        chapter.createDirectory()
        let mangaMetadata = chapter.deletingLastPathComponent().appendingPathComponent(".manga_metadata.json")
        let chapterMetadata = chapter.appendingPathComponent(".metadata.json")
        try Data(#"{"title":"Series"}"#.utf8).write(to: mangaMetadata)
        let original: Data
        switch failure {
        case "corrupt":
            original = Data("invalid JSON".utf8)
        case "excessiveVolume":
            original = Data(#"{"volumeNumber":1e30}"#.utf8)
        default:
            original = Data(#"{"title":"Chapter"}"#.utf8)
            chapter.appendingPathComponent("ComicInfo.xml", isDirectory: true).createDirectory()
        }
        try original.write(to: chapterMetadata)
        await DownloadManager.shared.migrateOldMetadata(in: root)
        #expect(mangaMetadata.exists)
        #expect(try Data(contentsOf: chapterMetadata) == original)
    }

    @Test func chapterListingPreservesDottedDirectoryIDsAndRecognizesOnlyStagedFailures() async throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        let dotted = root.appendingPathComponent("12.5", isDirectory: true)
        dotted.createDirectory()
        let ordinary = root.appendingPathComponent("20", isDirectory: true)
        ordinary.createDirectory()
        // A marker outside staging must not produce a duplicate failed row.
        try Data().write(to: ordinary.appendingPathComponent(DownloadCache.failureMarkerName))
        let failed = root.appendingPathComponent(".tmp_21.5", isDirectory: true)
        failed.createDirectory()
        try Data().write(to: failed.appendingPathComponent(DownloadCache.failureMarkerName))
        root.appendingPathComponent(".tmp_22", isDirectory: true).createDirectory()
        let archive = root.appendingPathComponent("13.CBZ")
        try Data().write(to: archive)
        #expect(DownloadManager.archiveURL(for: root.appendingPathComponent("13")) == archive)
        #expect(DownloadManager.archiveURL(for: dotted) == dotted.appendingPathExtension("cbz"))

        let chapters = await DownloadManager.shared.getDownloadedChapters(in: root)
        #expect(chapters.count == 4)
        #expect(Set(chapters.map(\.chapterId)) == Set(["12.5", "13", "20", "21.5"]))
        #expect(chapters.filter(\.failed).map(\.chapterId) == ["21.5"])
        #expect(chapters.first { $0.chapterId == "12.5" }?.toChapter().key == "12.5")
    }

    @Test func batchStatusScanHandlesArchivesStagingAndMissingChapters() throws {
        let root = try makeRoot()
        defer { root.removeItem() }
        root.appendingPathComponent("12.5", isDirectory: true).createDirectory()
        try Data().write(to: root.appendingPathComponent("13.CBZ"))
        try Data().write(to: root.appendingPathComponent("cover.png"))
        root.appendingPathComponent(".tmp_queued", isDirectory: true).createDirectory()
        let failed = root.appendingPathComponent(".tmp_failed", isDirectory: true)
        failed.createDirectory()
        try Data().write(to: failed.appendingPathComponent(DownloadCache.failureMarkerName))
        // A completed file takes precedence over an old failed staging directory.
        try Data().write(to: root.appendingPathComponent("failed.cbz"))
        let actualFailure = root.appendingPathComponent(".tmp_error", isDirectory: true)
        actualFailure.createDirectory()
        try Data().write(to: actualFailure.appendingPathComponent(DownloadCache.failureMarkerName))
        root.appendingPathComponent("cleanid", isDirectory: true).createDirectory()

        let statuses = DownloadManager.downloadStatuses(
            in: root, chapterKeys: ["12.5", "13", "queued", "failed", "error", "missing", "cover", "clean/id", "13"]
        )
        #expect(statuses["12.5"] == .finished)
        #expect(statuses["13"] == .finished)
        #expect(statuses["queued"] == .queued)
        #expect(statuses["failed"] == .finished)
        #expect(statuses["error"] == .failed)
        #expect(statuses["missing"] == DownloadStatus.none)
        #expect(statuses["cover"] == DownloadStatus.none)
        #expect(statuses["clean/id"] == .finished)
        #expect(statuses.count == 8)
        #expect(DownloadManager.downloadStatuses(in: root, chapterKeys: []).isEmpty)
        let missing = DownloadManager.downloadStatuses(in: root.appendingPathComponent("absent"), chapterKeys: ["chapter"])
        #expect(missing["chapter"] == DownloadStatus.none)
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
