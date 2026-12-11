@testable import Aidoku
import AidokuRunner
import Combine
import Foundation
import XCTest

@MainActor
final class SettingsDownloadRegressionTests: XCTestCase {
    func testChapterSnapshotPublishesSameSizeRetryStateAndMetadata() {
        let model = makeModel()
        model.sortAscending = true
        let old = DownloadedChapterInfo(chapterId: "same", title: "Old", chapterNumber: 1, size: 10, failed: true)
        model.chapters = [old]
        let updated = DownloadedChapterInfo(
            chapterId: "same", title: "Updated", chapterNumber: 2, volumeNumber: 3,
            size: 10, downloadDate: Date(timeIntervalSince1970: 123), failed: false
        )
        model.updateChaptersSelectively(newChapters: [updated])
        XCTAssertEqual(model.chapters, [updated])
        XCTAssertFalse(model.chapters[0].failed)

        let first = DownloadedChapterInfo(chapterId: "first", chapterNumber: 1, size: 10)
        model.updateChaptersSelectively(newChapters: [updated, first])
        XCTAssertEqual(model.chapters.map(\.chapterId), ["first", "same"])
        var publications = 0
        let subscription = model.$chapters.dropFirst().sink { _ in publications += 1 }
        model.updateChaptersSelectively(newChapters: [updated, first])
        XCTAssertEqual(publications, 0)
        withExtendedLifetime(subscription) {}
    }

    func testMangaSnapshotPublishesSameSizeTitleAndCoverChanges() {
        let model = DownloadsView.ViewModel()
        let old = DownloadedMangaInfo(
            sourceId: "source", mangaId: "manga", title: "Old", coverUrl: "old-cover",
            totalSize: 10, chapterCount: 1, isInLibrary: true
        )
        let updated = DownloadedMangaInfo(
            sourceId: "source", mangaId: "manga", title: "Updated", coverUrl: "new-cover",
            totalSize: 10, chapterCount: 1, isInLibrary: true
        )
        model.downloadedManga = [old]
        model.updateDataSelectively(newManga: [updated], newTotalSize: "10 B")
        XCTAssertEqual(model.downloadedManga, [updated])
        XCTAssertEqual(model.totalSize, "10 B")
        XCTAssertEqual(model.totalCount, 1)
        var publications = 0
        let subscription = model.$downloadedManga.dropFirst().sink { _ in publications += 1 }
        model.updateDataSelectively(newManga: [updated], newTotalSize: "same total")
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(model.totalSize, "same total")
        withExtendedLifetime(subscription) {}
    }

    func testSnapshotRevisionRejectsOlderLoadsAndKeepsDomainsIndependent() {
        var chapterRevision = SettingsSnapshotRevision()
        var historyRevision = SettingsSnapshotRevision()
        let oldChapterLoad = chapterRevision.begin()
        let oldHistoryLoad = historyRevision.begin()

        let newestChapterLoad = chapterRevision.begin()
        XCTAssertFalse(chapterRevision.isCurrent(oldChapterLoad))
        XCTAssertTrue(chapterRevision.isCurrent(newestChapterLoad))
        XCTAssertTrue(historyRevision.isCurrent(oldHistoryLoad))

        let newestHistoryLoad = historyRevision.begin()
        XCTAssertFalse(historyRevision.isCurrent(oldHistoryLoad))
        XCTAssertTrue(historyRevision.isCurrent(newestHistoryLoad))
        XCTAssertTrue(chapterRevision.isCurrent(newestChapterLoad))
    }

    func testSettingsClearTransactionStopsAndRollsBackOnFailure() {
        enum SaveError: Error { case failed }
        var saveCount = 0
        var rollbackCount = 0

        let clearFailed = SettingsView.commitClearTransaction(
            clear: { false },
            save: { saveCount += 1 },
            rollback: { rollbackCount += 1 }
        )
        XCTAssertFalse(clearFailed)
        XCTAssertEqual(saveCount, 0)
        XCTAssertEqual(rollbackCount, 1)

        let saveFailed = SettingsView.commitClearTransaction(
            clear: { true },
            save: { throw SaveError.failed },
            rollback: { rollbackCount += 1 }
        )
        XCTAssertFalse(saveFailed)
        XCTAssertEqual(saveCount, 0)
        XCTAssertEqual(rollbackCount, 2)

        let succeeded = SettingsView.commitClearTransaction(
            clear: { true },
            save: { saveCount += 1 },
            rollback: { rollbackCount += 1 }
        )
        XCTAssertTrue(succeeded)
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(rollbackCount, 2)
    }

    func testFilterGroupEditorDismissesOnlyAfterSuccessfulCommit() async {
        var dismissCount = 0
        let failed = await FilterGroupCreateView.dismissAfterSuccessfulCommit(
            commit: { false },
            dismiss: { dismissCount += 1 }
        )
        XCTAssertFalse(failed)
        XCTAssertEqual(dismissCount, 0)

        let succeeded = await FilterGroupCreateView.dismissAfterSuccessfulCommit(
            commit: { true },
            dismiss: { dismissCount += 1 }
        )
        XCTAssertTrue(succeeded)
        XCTAssertEqual(dismissCount, 1)
    }

    func testFilterGroupLockMovesOnlyAfterSuccessfulSave() async throws {
        let suite = "SettingsDownloadRegressionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = AppSettings.library.lockedCategories.key
        defaults.set(["old", "other"], forKey: key)

        let saved = await FilterGroupCreateView.saveGroupEdit(from: "old", to: "new", defaults: defaults) {
            XCTAssertEqual(defaults.stringArray(forKey: key), ["old", "other"])
            await Task.yield()
            XCTAssertEqual(defaults.stringArray(forKey: key), ["old", "other"])
            return true
        }
        XCTAssertTrue(saved)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["new", "other"])

        let missing = await FilterGroupCreateView.saveGroupEdit(from: "new", to: "missing", defaults: defaults) { false }
        XCTAssertFalse(missing)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["new", "other"])

        enum SaveError: Error { case rejected }
        do {
            _ = try await FilterGroupCreateView.saveGroupEdit(from: "new", to: "failed", defaults: defaults) {
                throw SaveError.rejected
            }
            XCTFail("Save failure must propagate")
        } catch SaveError.rejected {
            XCTAssertEqual(defaults.stringArray(forKey: key), ["new", "other"])
        }

        _ = await FilterGroupCreateView.saveGroupEdit(from: "unlocked", to: "renamed", defaults: defaults) { true }
        XCTAssertEqual(defaults.stringArray(forKey: key), ["new", "other"])
    }

    func testMixedMetadataHasOneDeterministicOrderInBothDirections() {
        let model = makeModel()
        let chapters: [DownloadedChapterInfo] = [
            .init(chapterId: "C", volumeNumber: 2, size: 0),
            .init(chapterId: "B", chapterNumber: 2, volumeNumber: 1, size: 0),
            .init(chapterId: "A", chapterNumber: 1, volumeNumber: 3, size: 0)
        ]
        model.sortAscending = true
        XCTAssertEqual(model.sortChapters(chapters).map(\.id), ["A", "B", "C"])
        XCTAssertEqual(model.sortChapters(Array(chapters.reversed())).map(\.id), ["A", "B", "C"])
        model.sortAscending = false
        XCTAssertEqual(model.sortChapters(chapters).map(\.id), ["C", "B", "A"])
    }

    func testSortKeyIsStrictWeakOrderWithMissingNonfiniteAndEqualMetadata() {
        let chapters: [DownloadedChapterInfo] = [
            .init(chapterId: "A", chapterNumber: 1, volumeNumber: 3, size: 0),
            .init(chapterId: "B", chapterNumber: 2, volumeNumber: 1, size: 0),
            .init(chapterId: "C", volumeNumber: 2, size: 0),
            .init(chapterId: "D", title: "Chapter 2", size: 0),
            .init(chapterId: "E", title: "Chapter 10", size: 0),
            .init(chapterId: "F", title: "Extra", chapterNumber: .nan, volumeNumber: .infinity, size: 0),
            .init(chapterId: "G", title: "Extra", chapterNumber: -.infinity, size: 0),
            .init(chapterId: "H", title: "Extra", size: 0),
            .init(chapterId: "I", title: "Extra", size: 0)
        ]
        let keys = chapters.map(DownloadedMangaView.ViewModel.chapterSortKey)
        for a in keys {
            XCTAssertFalse(a < a)
            for b in keys {
                if a < b { XCTAssertFalse(b < a) }
                for c in keys {
                    if a < b && b < c { XCTAssertTrue(a < c) }
                    if !(a < b) && !(b < a) && !(b < c) && !(c < b) {
                        XCTAssertFalse(a < c)
                        XCTAssertFalse(c < a)
                    }
                }
            }
        }
        let model = makeModel()
        model.sortAscending = true
        let expected = model.sortChapters(chapters).map(\.id)
        for offset in chapters.indices {
            let rotated = Array(chapters[offset...]) + Array(chapters[..<offset])
            XCTAssertEqual(model.sortChapters(rotated).map(\.id), expected)
        }
        let ties = model.sortChapters(Array(chapters.suffix(2))).map(\.id)
        XCTAssertEqual(ties, ["H", "I"])
    }

    func testBackgroundHistoryNotificationsPublishOnMainAndFilterMangaIdentity() async {
        let model = makeModel()
        let own = ChapterIdentifier(sourceKey: model.manga.sourceId, mangaKey: model.manga.mangaId, chapterKey: "own")
        let foreign = ChapterIdentifier(sourceKey: "other", mangaKey: model.manga.mangaId, chapterKey: "foreign")
        let added = expectation(description: "history added on main")
        var observer = model.$readingHistory.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            added.fulfill()
        }
        await Task.detached {
            NotificationCenter.default.post(name: .historyAdded, object: [foreign, own])
        }.value
        await fulfillment(of: [added], timeout: 2)
        observer.cancel()
        XCTAssertEqual(model.readingHistory["own"]?.page, -1)
        XCTAssertNil(model.readingHistory["foreign"])

        let ignored = expectation(description: "foreign progress and completed progress ignored")
        ignored.isInverted = true
        observer = model.$readingHistory.dropFirst().sink { _ in ignored.fulfill() }
        await Task.detached {
            NotificationCenter.default.post(name: .historySet, object: (chapterId: foreign, page: 3))
            NotificationCenter.default.post(name: .historySet, object: (chapterId: own, page: 3))
        }.value
        await fulfillment(of: [ignored], timeout: 0.1)
        observer.cancel()
        XCTAssertEqual(model.readingHistory["own"]?.page, -1)
        XCTAssertNil(model.readingHistory["foreign"])

        model.readingHistory = [:]
        let set = expectation(description: "progress set on main")
        observer = model.$readingHistory.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            set.fulfill()
        }
        await Task.detached {
            NotificationCenter.default.post(name: .historySet, object: (chapterId: own, page: 4))
        }.value
        await fulfillment(of: [set], timeout: 2)
        observer.cancel()
        XCTAssertEqual(model.readingHistory["own"]?.page, 4)

        let removed = expectation(description: "history removed on main")
        observer = model.$readingHistory.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            removed.fulfill()
        }
        await Task.detached {
            NotificationCenter.default.post(name: .historyRemoved, object: [foreign, own])
        }.value
        await fulfillment(of: [removed], timeout: 2)
        observer.cancel()
        XCTAssertTrue(model.readingHistory.isEmpty)

        model.readingHistory = ["completed": (page: -1, date: 1)]
        let cleared = expectation(description: "manga history cleared on main")
        observer = model.$readingHistory.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            cleared.fulfill()
        }
        await Task.detached {
            NotificationCenter.default.post(name: .historyRemoved, object: own.mangaIdentifier)
        }.value
        await fulfillment(of: [cleared], timeout: 2)
        observer.cancel()
        XCTAssertTrue(model.readingHistory.isEmpty)
    }

    func testQueuedHistoryWorkDoesNotRetainModel() {
        var model: DownloadedMangaView.ViewModel? = makeModel()
        weak var released = model
        let own = ChapterIdentifier(sourceKey: model!.manga.sourceId, mangaKey: model!.manga.mangaId, chapterKey: "own")
        // No actor suspension before releasing: all three updates are still queued.
        NotificationCenter.default.post(name: .historyAdded, object: [own])
        NotificationCenter.default.post(name: .historySet, object: (chapterId: own, page: 1))
        NotificationCenter.default.post(name: .historyRemoved, object: [own])
        model = nil
        XCTAssertNil(released)
    }

    private func makeModel() -> DownloadedMangaView.ViewModel {
        .init(manga: .init(
            sourceId: "test.\(UUID().uuidString)", mangaId: "manga", totalSize: 0, chapterCount: 0, isInLibrary: false
        ))
    }
}
