@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

@Suite(.serialized)
@MainActor
struct DownloadQueueCancellationTests {
    @Test func cancellingOneChapterBeforeWorkerCreationRetainsOtherChapters() async throws {
        let savedQueueState = UserDefaults.standard.object(forKey: "Data.downloadQueueState")
        defer { UserDefaults.standard.set(savedQueueState, forKey: "Data.downloadQueueState") }
        let cache = DownloadCache()
        let queue = DownloadQueue(cache: cache)
        let manga = AidokuRunner.Manga(sourceKey: "test.queue-cancel", key: UUID().uuidString, title: "Test")
        defer { cache.directory(for: manga.identifier).removeItem() }
        let downloads = await queue.add(chapters: [.init(key: "one"), .init(key: "two")], manga: manga, autoStart: false)
        try #require(downloads.count == 2)

        await queue.cancelDownload(for: downloads[0].chapterIdentifier)
        let remaining = await queue.queue
        #expect(remaining[manga.sourceKey]?.map(\.chapterIdentifier) == [downloads[1].chapterIdentifier])
        #expect(!cache.tmpDirectory(for: downloads[0].chapterIdentifier).exists)
        #expect(cache.tmpDirectory(for: downloads[1].chapterIdentifier).exists)

        await queue.cancelDownloads(for: [downloads[1].chapterIdentifier, downloads[1].chapterIdentifier])
        #expect(await queue.queue.isEmpty)
    }

    @Test func staleCallbacksCannotRemoveOrOverwriteReenqueuedChapter() async throws {
        let savedQueueState = UserDefaults.standard.object(forKey: "Data.downloadQueueState")
        defer { UserDefaults.standard.set(savedQueueState, forKey: "Data.downloadQueueState") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = DownloadCache(directory: root)
        defer { root.removeItem() }
        let queue = DownloadQueue(cache: cache)
        let manga = AidokuRunner.Manga(sourceKey: "test.queue-token", key: "manga", title: "Test")
        let chapter = AidokuRunner.Chapter(key: "one")
        let firstBatch = await queue.add(chapters: [chapter], manga: manga, autoStart: false)
        let first = try #require(firstBatch.first)
        await queue.cancelDownload(for: first.chapterIdentifier)
        let secondBatch = await queue.add(chapters: [chapter], manga: manga, autoStart: false)
        let second = try #require(secondBatch.first)
        #expect(first.queueEntryID != second.queueEntryID)

        var stale = first
        stale.progress = 99
        await queue.downloadProgressChanged(download: stale)
        await queue.downloadFinished(download: stale)
        await queue.downloadFailed(download: stale)
        await queue.downloadCancelled(download: stale)
        let remaining = await queue.queue[manga.sourceKey]
        #expect(remaining?.count == 1)
        #expect(remaining?.first?.queueEntryID == second.queueEntryID)
        #expect(remaining?.first?.progress == 0)
        #expect(cache.tmpDirectory(for: second.chapterIdentifier).exists)
        await queue.cancelAll()
    }

    @Test func cancellationOvertakingAddDoesNotLeaveWorkerEntry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = DownloadCache(directory: root)
        defer { root.removeItem() }
        let manga = AidokuRunner.Manga(sourceKey: "test.queue-token", key: "manga", title: "Test")
        let first = Download.from(manga: manga, chapter: .init(key: "one"))
        let task = DownloadTask(id: manga.sourceKey, cache: cache, downloads: [])
        let recorder = DownloadCancellationRecorder()
        await task.setDelegate(delegate: recorder)
        await task.cancel(download: first)
        await task.add(download: first)
        await task.cancel(chapter: first.chapterIdentifier)
        #expect(await recorder.cancelledEntryIDs.isEmpty)

        let second = Download.from(manga: manga, chapter: .init(key: "one"))
        await task.add(download: second)
        await task.cancel(download: first)
        #expect(await recorder.cancelledEntryIDs.isEmpty)
        await task.cancel(download: second)
        #expect(await recorder.cancelledEntryIDs == [second.queueEntryID])
    }

    @Test func oldPersistedDownloadWithoutEntryTokenStillDecodes() throws {
        let manga = AidokuRunner.Manga(sourceKey: "test.queue-token", key: "manga", title: "Test")
        let download = Download.from(manga: manga, chapter: .init(key: "one"))
        let encoded = try JSONEncoder().encode(download)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "queueEntryID")
        let oldData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Download.self, from: oldData)
        #expect(decoded.chapterIdentifier == download.chapterIdentifier)
        #expect(decoded.queueEntryID == nil)
    }

    @Test func cancellingMangaBeforeWorkerCreationRetainsOtherMangaFromSameSource() async throws {
        let savedQueueState = UserDefaults.standard.object(forKey: "Data.downloadQueueState")
        defer { UserDefaults.standard.set(savedQueueState, forKey: "Data.downloadQueueState") }
        let cache = DownloadCache()
        let queue = DownloadQueue(cache: cache)
        let first = AidokuRunner.Manga(sourceKey: "test.queue-cancel", key: UUID().uuidString, title: "First")
        let second = AidokuRunner.Manga(sourceKey: first.sourceKey, key: UUID().uuidString, title: "Second")
        defer {
            cache.directory(for: first.identifier).removeItem()
            cache.directory(for: second.identifier).removeItem()
        }
        _ = await queue.add(chapters: [.init(key: "one"), .init(key: "two")], manga: first, autoStart: false)
        let retained = await queue.add(chapters: [.init(key: "one")], manga: second, autoStart: false)

        let retainedDownload = try #require(retained.first)
        #expect(retained.count == 1)
        await queue.cancelDownloads(for: first.identifier)
        let remaining = await queue.queue
        #expect(remaining[first.sourceKey]?.map(\.chapterIdentifier) == retained.map(\.chapterIdentifier))
        #expect(cache.tmpDirectory(for: retainedDownload.chapterIdentifier).exists)

        await queue.cancelDownloads(for: second.identifier)
        #expect(await queue.queue.isEmpty)
    }
}

private actor DownloadCancellationRecorder: DownloadTaskDelegate {
    private(set) var cancelledEntryIDs: [UUID?] = []
    func taskCancelled(task: DownloadTask) async {}
    func taskPaused(task: DownloadTask) async {}
    func taskFinished(task: DownloadTask) async {}
    func downloadProgressChanged(download: Download) async {}
    func downloadFinished(download: Download) async {}
    func downloadFailed(download: Download) async {}
    func downloadCancelled(download: Download) async {
        cancelledEntryIDs.append(download.queueEntryID)
    }
}
