//
//  FeatureStateRegressionTests.swift
//  AidokuTests
//

@testable import Aidoku
import AidokuRunner
import Foundation
import Testing
import UIKit

@MainActor
struct FeatureStateRegressionTests {
    @Test
    func categoryMenuDoesNotKeepItsHeaderAlive() {
        weak var releasedHeader: LibraryCategorySelectionHeader?
        var retainedMenu: UIMenu?
        autoreleasepool {
            let header = LibraryCategorySelectionHeader(frame: .zero)
            releasedHeader = header
            header.options = [.init(title: "Categories", options: ["First", "Second"])]
            retainedMenu = header.subviews.compactMap { $0 as? UIButton }.first?.menu
        }
        #expect(retainedMenu?.children.count == 1)
        #expect(releasedHeader == nil)
    }

    @Test(arguments: [true, false])
    func openingPinnedMangaRespectsSortDirection(ascending: Bool) async {
        let model = LibraryViewModel()
        model.sortMethod = .lastOpened
        model.sortAscending = ascending
        model.pinType = .unread
        model.pinnedManga = [info("first"), info("opened"), info("last")]

        let reloaded = await model.mangaOpened(mangaId: model.pinnedManga[1].id)

        #expect(!reloaded)
        #expect(model.pinnedManga.map(\.id.mangaKey) == (ascending ? ["first", "last", "opened"] : ["opened", "first", "last"]))
    }

    @Test(arguments: [true, false])
    func openingUpdatedMangaUnpinsAtTheCorrectEnd(ascending: Bool) async {
        let model = LibraryViewModel()
        model.sortMethod = .lastOpened
        model.sortAscending = ascending
        model.pinType = .updatedChapters
        model.manga = [info("first"), info("last")]
        model.pinnedManga = [info("opened")]

        let reloaded = await model.mangaOpened(mangaId: model.pinnedManga[0].id)

        #expect(!reloaded)
        #expect(model.pinnedManga.isEmpty)
        #expect(model.manga.map(\.id.mangaKey) == (ascending ? ["first", "last", "opened"] : ["opened", "first", "last"]))
    }

    @Test
    func trackerStatusSelectionRejectsMissingAndOutOfRangeIndices() {
        let statuses = [TrackStatus.reading, TrackStatus.completed]

        #expect(TrackerView.status(at: 0, in: statuses) == .reading)
        #expect(TrackerView.status(at: 1, in: statuses) == .completed)
        #expect(TrackerView.status(at: nil, in: statuses) == nil)
        #expect(TrackerView.status(at: -1, in: statuses) == nil)
        #expect(TrackerView.status(at: 2, in: statuses) == nil)
        #expect(TrackerView.status(at: 0, in: []) == nil)
    }

    @Test(arguments: [Float.nan, .infinity, -.infinity, -1, 0])
    func invalidTrackerTotalsUseTheUnknownTotalFallback(total: Float) {
        for type in [NumberType.int, .float] {
            let coordinator = TrackerSettingOptionViewCoordinator(total: total, numberType: type)
            let rows = coordinator.pickerView(coordinator.pickerView, numberOfRowsInComponent: 0)
            #expect(rows == (type == .int ? 2001 : 20001))
        }
    }

    @Test(arguments: [Float.greatestFiniteMagnitude, Float(Int.max), Float(Int.max / 10)])
    func extremeTrackerTotalsDoNotOverflowTheRowCount(total: Float) {
        for type in [NumberType.int, .float] {
            let coordinator = TrackerSettingOptionViewCoordinator(total: total, numberType: type)
            let rows = coordinator.pickerView(coordinator.pickerView, numberOfRowsInComponent: 0)
            #expect(rows > 0)
        }
    }

    @Test(arguments: [Float.nan, .infinity, -.infinity, -1, .greatestFiniteMagnitude])
    func exceptionalTrackerProgressAlwaysSelectsAValidRow(count: Float) {
        for type in [NumberType.int, .float] {
            let coordinator = TrackerSettingOptionViewCoordinator(total: 10, numberType: type)
            let row = coordinator.selectedRow(for: count)
            let rows = coordinator.pickerView(coordinator.pickerView, numberOfRowsInComponent: 0)
            #expect(row >= 0 && row < rows)
        }
    }

    @Test
    func trackerProgressIsClampedWithoutTruncatingValidTotals() {
        let chapters = TrackerSettingOptionViewCoordinator(total: 2500)
        #expect(chapters.pickerView(chapters.pickerView, numberOfRowsInComponent: 0) == 2501)
        #expect(chapters.selectedRow(for: 3000) == 2500)
        #expect(chapters.selectedRow(for: -1) == 0)

        let score = TrackerSettingOptionViewCoordinator(total: 10, numberType: .float)
        #expect(score.selectedRow(for: 1.4) == 14)
        #expect(score.selectedRow(for: 7.3) == 73)
        #expect(score.selectedRow(for: 12) == 100)
    }

    @Test(arguments: [true, false])
    func anotherMangasSingleDownloadEventCannotChangeMatchingChapterKeys(differentSource: Bool) {
        let model = mangaModel()
        let chapter = AidokuRunner.Chapter(key: "shared")
        model.downloadProgress[chapter.key] = 0.5
        model.downloadStatus[chapter.key] = .downloading
        model.otherDownloadedChapters = [chapter]
        let identifier = ChapterIdentifier(
            sourceKey: differentSource ? "other-source" : model.manga.sourceKey,
            mangaKey: differentSource ? model.manga.key : "other-manga",
            chapterKey: chapter.key
        )

        model.removeDownload(Notification(name: .downloadRemoved, object: identifier))

        #expect(model.downloadProgress[chapter.key] == 0.5)
        #expect(model.downloadStatus[chapter.key] == .downloading)
        #expect(model.otherDownloadedChapters.map(\.key) == [chapter.key])
    }

    @Test
    func bulkCancellationOnlyUpdatesChaptersOfTheCurrentManga() {
        let model = mangaModel()
        model.downloadProgress = ["shared": 0.5, "own": 0.25]
        model.downloadStatus = ["shared": .downloading, "own": .queued]
        let foreign = ChapterIdentifier(sourceKey: model.manga.sourceKey, mangaKey: "other", chapterKey: "shared")
        let own = ChapterIdentifier(sourceKey: model.manga.sourceKey, mangaKey: model.manga.key, chapterKey: "own")

        model.removeDownloads(Notification(name: .downloadsCancelled, object: [foreign, own]))

        #expect(model.downloadProgress["shared"] == 0.5)
        #expect(model.downloadStatus["shared"] == .downloading)
        #expect(model.downloadProgress["own"] == nil)
        #expect(model.downloadStatus["own"] == DownloadStatus.none)
    }

    @Test
    func cancellingTheEntireQueueClearsInFlightProgress() {
        let model = mangaModel()
        model.downloadProgress = ["queued": 0.5]
        model.downloadStatus = ["queued": .downloading]
        model.otherDownloadedChapters = [.init(key: "retained")]

        model.removeDownloads(Notification(name: .downloadsCancelled, object: nil))

        #expect(model.downloadProgress.isEmpty)
        #expect(model.downloadStatus["queued"] == DownloadStatus.none)
        #expect(model.otherDownloadedChapters.map(\.key) == ["retained"])
    }

    @Test
    func switchingToOnlyLockedChaptersClearsAStaleResumeTarget() {
        let model = mangaModel()
        model.nextChapter = .init(key: "previous")
        model.readingInProgress = true
        model.allChaptersRead = true
        model.manga.chapters = [.init(key: "locked", locked: true)]

        model.chapterFilters = []

        #expect(model.nextChapter == nil)
        #expect(!model.readingInProgress)
        #expect(!model.allChaptersRead)
        #expect(model.allChaptersLocked)
    }

    @Test
    func finishingAllChaptersClearsAStaleResumeTarget() {
        let setting = AppSettings.library.resumeLastOpenedChapter
        let originalValue = setting.get()
        setting.set(false)
        defer { setting.set(originalValue) }
        let model = mangaModel()
        model.manga.chapters = [.init(key: "finished")]
        model.readingHistory["finished"] = (page: -1, date: 1)
        model.nextChapter = .init(key: "previous")
        model.readingInProgress = true

        model.chapterFilters = []

        #expect(model.nextChapter == nil)
        #expect(!model.readingInProgress)
        #expect(model.allChaptersRead)
        #expect(!model.allChaptersLocked)
    }

    private func info(_ key: String) -> MangaInfo {
        .init(id: .init(sourceKey: "feature-state-test", mangaKey: key))
    }

    private func mangaModel() -> MangaView.ViewModel {
        .init(source: nil, manga: .init(sourceKey: "feature-state-\(UUID().uuidString)", key: "manga", title: "Test"))
    }
}
