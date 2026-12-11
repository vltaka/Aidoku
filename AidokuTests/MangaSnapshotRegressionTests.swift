@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

@MainActor
struct MangaSnapshotRegressionTests {
    @Test func historySnapshotPreservesInterveningEditsAndLoadsUnchangedKeys() async {
        let model = makeModel()
        model.readingHistory = ["changed": (page: 2, date: 1), "removed": (page: 1, date: 1)]
        let gate = MangaSnapshotGate<[String: (page: Int, date: Int)]>()
        let task = Task { await model.loadHistory { _ in await gate.load() } }
        await gate.waitUntilStarted()
        model.readingHistory["changed"] = (page: 9, date: 2)
        model.readingHistory["removed"] = nil
        model.readingHistory["new"] = (page: -1, date: 3)
        gate.complete(["changed": (page: 2, date: 1), "removed": (page: 1, date: 1), "unchanged": (page: 7, date: 1)])
        await task.value
        #expect(model.readingHistory["changed"]?.page == 9)
        #expect(model.readingHistory["removed"] == nil)
        #expect(model.readingHistory["new"]?.page == -1)
        #expect(model.readingHistory["unchanged"]?.page == 7)
    }

    @Test func clearingHistoryBeforeInitialLoadReturnsDoesNotRestoreOldRows() async {
        let model = makeModel()
        let gate = MangaSnapshotGate<[String: (page: Int, date: Int)]>()
        let task = Task { await model.loadHistory { _ in await gate.load() } }
        await gate.waitUntilStarted()
        // A whole-manga clear can occur before any history has reached the UI.
        model.readingHistory = [:]
        gate.complete(["old": (page: -1, date: 1)])
        await task.value
        #expect(model.readingHistory.isEmpty)
    }

    @Test func olderHistoryLoadCannotReplaceANewerLoad() async {
        let model = makeModel()
        let gate = MangaSnapshotGate<[String: (page: Int, date: Int)]>()
        let old = Task { await model.loadHistory { _ in await gate.load() } }
        await gate.waitUntilStarted()
        await model.loadHistory { _ in ["latest": (page: 3, date: 2)] }
        gate.complete(["old": (page: 1, date: 1)])
        await old.value
        #expect(model.readingHistory["latest"]?.page == 3)
        #expect(model.readingHistory["old"] == nil)
    }

    @Test func downloadSnapshotPreservesProgressWithoutRepeatingTheScan() async {
        let model = makeModel()
        model.manga.chapters = [.init(key: "active"), .init(key: "finished")]
        model.downloadStatus = ["active": .queued]
        let gate = MangaSnapshotGate<[String: DownloadStatus]>()
        var scans = 0
        let task = Task {
            await model.loadDownloadStatus { _, keys in
                scans += 1
                #expect(Set(keys) == ["active", "finished"])
                return await gate.load()
            }
        }
        await gate.waitUntilStarted()
        model.downloadStatus["active"] = .downloading
        gate.complete(["active": .queued, "finished": .finished])
        await task.value
        #expect(scans == 1)
        #expect(model.downloadStatus["active"] == .downloading)
        #expect(model.downloadStatus["finished"] == .finished)
    }

    @Test func clearingDownloadsBeforeInitialScanReturnsDoesNotRestoreOldRows() async {
        let model = makeModel()
        let gate = MangaSnapshotGate<[String: DownloadStatus]>()
        let task = Task { await model.loadDownloadStatus { _, _ in await gate.load() } }
        await gate.waitUntilStarted()
        model.downloadStatus = [:]
        gate.complete(["deleted": .finished])
        await task.value
        #expect(model.downloadStatus.isEmpty)
    }

    @Test func olderBookmarkLoadCannotReplaceANewerLibraryResult() async {
        let model = makeModel()
        let gate = MangaSnapshotGate<Bool>()
        let old = Task { await model.loadBookmarked { _ in await gate.load() } }
        await gate.waitUntilStarted()
        await model.loadBookmarked { _ in true }
        gate.complete(false)
        await old.value
        #expect(model.bookmarked)
    }

    @Test func migrationAndCancellationRejectOldSnapshots() async {
        let model = makeModel()
        let history = MangaSnapshotGate<[String: (page: Int, date: Int)]>()
        let historyTask = Task { await model.loadHistory { _ in await history.load() } }
        await history.waitUntilStarted()
        model.manga = .init(sourceKey: "destination", key: "other", title: "Migrated")
        history.complete(["old": (page: -1, date: 1)])
        await historyTask.value
        #expect(model.readingHistory.isEmpty)

        let downloads = MangaSnapshotGate<[String: DownloadStatus]>()
        let downloadTask = Task { await model.loadDownloadStatus { _, _ in await downloads.load() } }
        await downloads.waitUntilStarted()
        downloadTask.cancel()
        downloads.complete(["cancelled": .finished])
        await downloadTask.value
        #expect(model.downloadStatus.isEmpty)
    }

    @Test func downloadedChapterOrderIsStableWithMixedAndNonfiniteMetadata() {
        let chapters: [AidokuRunner.Chapter] = [
            .init(key: "A", chapterNumber: 1, volumeNumber: 3),
            .init(key: "B", chapterNumber: 2, volumeNumber: 1),
            .init(key: "C", volumeNumber: 2),
            .init(key: "D", title: "Chapter 2", chapterNumber: .nan),
            .init(key: "E", title: "Chapter 10", chapterNumber: .infinity),
            .init(key: "F", title: "Chapter 10", chapterNumber: -.infinity)
        ]
        let sorted = MangaView.ViewModel.sortedDownloadedChapters(chapters).map(\.key)
        #expect(Array(sorted.prefix(3)) == ["B", "A", "C"])
        #expect(Array(sorted.suffix(3)) == ["F", "E", "D"])
        for offset in chapters.indices {
            let rotated = Array(chapters[offset...]) + Array(chapters[..<offset])
            #expect(MangaView.ViewModel.sortedDownloadedChapters(rotated).map(\.key) == sorted)
            #expect(MangaView.ViewModel.sortedDownloadedChapters(Array(rotated.reversed())).map(\.key) == sorted)
        }
    }

    @Test func downloadedFilterUsesTheLoadedSnapshotAndUpdatesAfterDeletion() async {
        let model = makeModel()
        model.manga.chapters = [.init(key: "offline"), .init(key: "online")]
        model.chapterFilters = [.init(type: .downloaded, exclude: false)]
        #expect(model.chapters.isEmpty)
        await model.loadDownloadStatus { _, _ in ["offline": .finished, "online": DownloadStatus.none] }
        #expect(model.chapters.map(\.key) == ["offline"])
        model.chapterFilters = [.init(type: .downloaded, exclude: true)]
        #expect(model.chapters.map(\.key) == ["online"])
        model.chapterFilters = [.init(type: .downloaded, exclude: false)]
        let chapter = ChapterIdentifier(sourceKey: model.manga.sourceKey, mangaKey: model.manga.key, chapterKey: "offline")
        model.removeDownloads(.init(name: .downloadsRemoved, object: [chapter]))
        #expect(model.chapters.isEmpty)
    }

    @Test func readButtonUsesLoadedDownloadStatusForLockedChapters() async {
        let model = makeModel()
        model.manga.chapters = [.init(key: "locked", locked: true)]
        model.chapterSortAscending = false
        model.refreshReadButtonState()
        #expect(model.nextChapter == nil)
        await model.loadDownloadStatus { _, _ in ["locked": .finished] }
        #expect(model.nextChapter?.key == "locked")
        let chapter = ChapterIdentifier(sourceKey: model.manga.sourceKey, mangaKey: model.manga.key, chapterKey: "locked")
        model.removeDownloads(.init(name: .downloadsRemoved, object: [chapter]))
        #expect(model.nextChapter == nil)
        #expect(model.allChaptersLocked)
    }

    @Test func chapterNumberSortTreatsNonfiniteNumbersLikeMissingValuesInBothDirections() {
        let model = makeModel()
        model.manga.chapters = [
            .init(key: "two", chapterNumber: 2),
            .init(key: "nan", chapterNumber: .nan),
            .init(key: "one", chapterNumber: 1),
            .init(key: "missing"),
            .init(key: "positive-infinity", chapterNumber: .infinity),
            .init(key: "negative-infinity", chapterNumber: -.infinity)
        ]
        model.chapterSortOption = .chapter
        model.chapterSortAscending = true
        #expect(model.chapters.map(\.key) == ["nan", "missing", "positive-infinity", "negative-infinity", "one", "two"])
        model.chapterSortAscending = false
        #expect(model.chapters.map(\.key) == ["two", "one", "nan", "missing", "positive-infinity", "negative-infinity"])
    }

    private func makeModel() -> MangaView.ViewModel {
        .init(source: nil, manga: .init(sourceKey: "snapshot-\(UUID().uuidString)", key: "manga", title: "Test"))
    }
}

@MainActor
private final class MangaSnapshotGate<Value: Sendable> {
    private var didStart = false
    private var startContinuation: CheckedContinuation<Void, Never>?
    private var resultContinuation: CheckedContinuation<Value, Never>?

    func load() async -> Value {
        didStart = true
        startContinuation?.resume()
        startContinuation = nil
        return await withCheckedContinuation { resultContinuation = $0 }
    }

    func waitUntilStarted() async {
        guard !didStart else { return }
        await withCheckedContinuation { startContinuation = $0 }
    }

    func complete(_ value: Value) {
        resultContinuation?.resume(returning: value)
        resultContinuation = nil
    }
}
