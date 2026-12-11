//
//  MangaView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 4/29/25.
//

import AidokuRunner
import Combine
import SwiftUI

extension MangaView {
    @MainActor
    class ViewModel: ObservableObject {
        @Published var source: AidokuRunner.Source?

        @Published var manga: AidokuRunner.Manga
        @Published var chapters: [AidokuRunner.Chapter] = []
        @Published var otherDownloadedChapters: [AidokuRunner.Chapter] = []

        @Published var readingHistory: [String: (page: Int, date: Int)] = [:] {
            didSet {
                historyRevision = UUID()
                if readingHistory.isEmpty { historyResetRevision = UUID() }
            }
        }
        private var historyRevision = UUID()
        private var historyResetRevision = UUID()
        private var historyRequest = UUID()
        private var bookmarkRequest = UUID()

        @Published var downloadProgress: [String: Float] = [:] // chapterId: progress
        @Published var downloadStatus: [String: DownloadStatus] = [:] { // chapterId: status
            didSet {
                downloadStatusRevision = UUID()
                if downloadStatus.isEmpty { downloadStatusResetRevision = UUID() }
            }
        }
        private var downloadStatusRevision = UUID()
        private var downloadStatusResetRevision = UUID()
        private var downloadStatusRequest = UUID()
        private var downloadedChaptersRequest = UUID()

        @Published var bookmarked = false
        @Published var hasCategories = false

        @Published var nextChapter: AidokuRunner.Chapter?
        @Published var readingInProgress = false
        @Published var allChaptersLocked = false
        @Published var allChaptersRead = false
        @Published var initialDataLoaded = false

        @Published var chapterSortOption: ChapterSortOption = .sourceOrder {
            didSet { refilterChapters() }
        }
        @Published var chapterSortAscending = false {
            didSet { refilterChapters() }
        }

        @Published var chapterFilters: [ChapterFilterOption] = [] {
            didSet { refilterChapters() }
        }
        @Published var chapterLangFilter: String? {
            didSet { refilterChapters() }
        }
        @Published var chapterScanlatorFilter: [String] = [] {
            didSet { refilterChapters() }
        }

        @Published var chapterTitleDisplayMode: ChapterTitleDisplayMode

        @Published var error: Error?

        private var fetchedDetails = false
        private var dataRequest = UUID()
        private var partialDataRequest: UUID?
        private var markedOpened = false
        private var cancellables = Set<AnyCancellable>()

        init(source: AidokuRunner.Source?, manga: AidokuRunner.Manga) {
            self.source = source
            self.manga = manga

            let key = "Manga.chapterDisplayMode.\(manga.identifier)"
            self.chapterTitleDisplayMode = .init(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .default

            registerNotifications()
        }
    }
}

// MARK: Notifications
extension MangaView.ViewModel {
    private func registerNotifications() {
        registerLibraryNotifications()
        registerSourceNotifications()
        registerHistoryNotifications()
        registerTrackingNotifications()
        registerDownloadsNotifications()
        registerSettingsNotifications()
    }

    private func registerLibraryNotifications() {
        NotificationCenter.default.publisher(for: .updateLibrary)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    await self.loadBookmarked()
                    await self.checkForCategories()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .updateMangaDetails)
            .sink { [weak self] output in
                Task { @MainActor in
                    guard
                        let self,
                        let manga = output.object as? AidokuRunner.Manga,
                        manga.identifier == self.manga.identifier
                            else {
                        return
                    }
                    self.manga = manga
                }
            }
            .store(in: &cancellables)

        for name in [
            Notification.Name.addToLibrary,
            Notification.Name.removeFromLibrary
        ] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] output in
                    Task { @MainActor in
                        guard
                            let self,
                            let id = output.object as? MangaIdentifier,
                            id == self.manga.identifier
                        else {
                            return
                        }
                        await self.loadBookmarked()
                    }
                }
                .store(in: &cancellables)
        }

        NotificationCenter.default.publisher(for: .migratedManga)
            .sink { [weak self] output in
                Task { @MainActor in
                    guard
                        let self,
                        let migration = output.object as? (from: AidokuRunner.Manga, to: AidokuRunner.Manga),
                        migration.from.identifier == self.manga.identifier,
                        let newSource = SourceManager.shared.store.source(for: migration.to.sourceKey)
                    else {
                        return
                    }
                    self.source = newSource
                    self.manga = migration.to
                    await self.fetchData()
                }
            }
            .store(in: &cancellables)

            NotificationCenter.default.publisher(for: .updateCategories)
                .sink { [weak self] _ in
                    Task {
                        await self?.checkForCategories()
                    }
                }
                .store(in: &cancellables)
    }

    private func registerSourceNotifications() {
        for notification in [Notification.Name.sourceLoaded, Notification.Name.sourceUnloaded] {
            NotificationCenter.default.publisher(for: notification)
                .sink { [weak self] output in
                    Task { @MainActor in
                        guard
                            let self,
                            let sourceKey = output.object as? String,
                            self.manga.sourceKey == sourceKey
                        else {
                            return
                        }
                        self.source = SourceManager.shared.store.source(for: sourceKey)
                    }
                }
                .store(in: &cancellables)
        }
    }

    private func registerHistoryNotifications() {
        NotificationCenter.default.publisher(for: .updateHistory)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.loadHistory()
                    self.chapters = self.filteredChapters()
                    self.updateReadButton()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .historyAdded)
            .sink { [weak self] output in
                Task { @MainActor in
                    guard
                        let self,
                        let chapters = output.object as? [ChapterIdentifier]
                            else {
                        return
                    }
                    let date = Int(Date().timeIntervalSince1970)
                    for chapterId in chapters where chapterId.mangaIdentifier == self.manga.identifier {
                        self.readingHistory[chapterId.chapterKey] = (page: -1, date: date)
                    }
                    self.updateReadButton()
                    self.checkForAllReadMarkOpened()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .historyRemoved)
            .sink { [weak self] output in
                guard let self else { return }
                Task { @MainActor in
                    if let chapters = output.object as? [ChapterIdentifier] {
                        for chapterId in chapters where chapterId.mangaIdentifier == self.manga.identifier {
                            self.readingHistory.removeValue(forKey: chapterId.chapterKey)
                        }
                    } else if
                        let mangaId = output.object as? MangaIdentifier,
                        mangaId == self.manga.identifier
                            {
                        self.readingHistory = [:]
                    }
                    self.updateReadButton()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .historySet)
            .sink { [weak self] output in
                Task { @MainActor in
                    guard
                        let self,
                        let item = output.object as? (chapterId: ChapterIdentifier, page: Int),
                        item.chapterId.mangaIdentifier == self.manga.identifier,
                        self.readingHistory[item.chapterId.chapterKey]?.page != -1
                            else {
                        return
                    }
                    self.readingHistory[item.chapterId.chapterKey] = (
                        page: item.page,
                        date: Int(Date().timeIntervalSince1970)
                    )
                    self.updateReadButton()
                    self.checkForAllReadMarkOpened()
                }
            }
            .store(in: &cancellables)
    }

    private func registerTrackingNotifications() {
        NotificationCenter.default.publisher(for: .syncTrackItem)
            .sink { [weak self] output in
                guard
                    let self,
                    let item = output.object as? TrackItem,
                    item.mangaId == self.manga.identifier
                else {
                    return
                }
                Task { @MainActor in
                    await self.checkTrackerSync(item: item)
                }
            }
            .store(in: &cancellables)
    }

    private func registerDownloadsNotifications() {
        NotificationCenter.default.publisher(for: .downloadsQueued)
            .sink { [weak self] output in
                guard let self, let downloads = output.object as? [Download] else { return }
                Task { @MainActor in
                    let chapters = downloads.compactMap {
                        if $0.mangaIdentifier == self.manga.identifier {
                            $0.chapter
                        } else {
                            nil
                        }
                    }
                    for chapter in chapters {
                        self.downloadStatus[chapter.key] = .queued
                        self.downloadProgress[chapter.key] = 0
                    }
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .downloadProgressed)
            .sink { [weak self] output in
                Task { @MainActor in
                    guard
                        let self,
                        let download = output.object as? Download,
                        download.mangaIdentifier == self.manga.identifier
                    else {
                        return
                    }
                    self.downloadStatus[download.chapterIdentifier.chapterKey] = .downloading
                    self.downloadProgress[download.chapterIdentifier.chapterKey] = Float(download.progress) / Float(download.total)
                }
            }
            .store(in: &cancellables)

        for name in [
            Notification.Name.downloadFinished,
            Notification.Name.downloadFailed,
            Notification.Name.downloadRemoved,
            Notification.Name.downloadCancelled
        ] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] output in
                    Task { @MainActor in
                        self?.removeDownload(output)
                    }
                }
                .store(in: &cancellables)
        }

        for name in [
            Notification.Name.downloadsRemoved,
            Notification.Name.downloadsCancelled
        ] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] output in
                    Task { @MainActor in
                        self?.removeDownloads(output)
                    }
                }
                .store(in: &cancellables)
        }
    }

    private func registerSettingsNotifications() {
        NotificationCenter.default.publisher(for: .init(AppSettings.library.resumeLastOpenedChapter.key))
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateReadButton()
                }
            }
            .store(in: &cancellables)
    }
}

extension MangaView.ViewModel {
    func checkForCategories() async {
        let hasCategories = await CoreDataManager.shared.container.performBackgroundTask { context in
            !CoreDataManager.shared.getCategoryTitles(sorted: false, context: context).isEmpty
        }
        if self.hasCategories != hasCategories {
            self.hasCategories = hasCategories
        }
    }

    func refreshReadButtonState() {
        updateReadButton()
    }

    func markUpdatesViewed() async {
        if !AppSettings.general.incognitoMode.get() {
            await MangaUpdateManager.shared.viewAllUpdates(of: manga)
        }
    }

    private func checkForAllReadMarkOpened() {
        guard !markedOpened else { return }
        if getNextChapter() == .allRead {
            markedOpened = true
            Task {
                await CoreDataManager.shared.setOpened(mangaId: manga.identifier)
                NotificationCenter.default.post(name: .openedManga, object: manga.identifier)
            }
        }
    }

    // fetch complete info for manga, called when view appears
    func fetchDetails() async {
        guard !fetchedDetails else { return }
        fetchedDetails = true
        defer {
            if !initialDataLoaded { fetchedDetails = false }
        }

        let context = CoreDataManager.shared.context

        if let cachedManga = CoreDataManager.shared.getManga(mangaId: self.manga.identifier, context: context) {
            self.manga = self.manga.copy(from: cachedManga.toNewManga())
        }

        let filters = CoreDataManager.shared.getMangaChapterFilters(mangaId: manga.identifier, context: context)
        chapterSortOption = .init(flags: filters.flags)
        chapterSortAscending = filters.flags & ChapterFlagMask.sortAscending != 0
        chapterFilters = ChapterFilterOption.parseOptions(flags: filters.flags)
        chapterLangFilter = filters.language
        chapterScanlatorFilter = filters.scanlators ?? []

        await loadBookmarked()
        await loadHistory()
        await fetchData()
    }

    // fetches manga data, from coredata if in library or from source if not
    func fetchData() async {
        let request = UUID()
        dataRequest = request
        partialDataRequest = nil
        let mangaId = manga.identifier
        let requestedManga = manga
        let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
            CoreDataManager.shared.hasLibraryManga(mangaId: mangaId, context: context)
        }
        guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
        if inLibrary {
            // load data from db
            let chapters = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
                CoreDataManager.shared.getChapters(
                    mangaId: mangaId,
                    context: context
                ).map {
                    $0.toNewChapter()
                }
            }

            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
            var newManga = self.manga
            newManga.chapters = chapters
            withAnimation {
                self.manga = newManga
                self.chapters = filteredChapters()
            }
        } else if let source {
            // load new data from source
            partialDataRequest = request
            await source.partialMangaPublisher?.sink { @Sendable [weak self] newManga in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentDataRequest(request, mangaId: mangaId),
                          self.partialDataRequest == request else { return }
                    withAnimation {
                        self.manga = self.manga.copy(from: newManga)
                        self.chapters = self.filteredChapters()
                    }
                }
            }
            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
            do {
                let newManga = try await source.getMangaUpdate(
                    manga: requestedManga,
                    needsDetails: true,
                    needsChapters: true
                )
                guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
                partialDataRequest = nil
                error = nil
                withAnimation {
                    manga = newManga
                    chapters = filteredChapters()
                }
                // write the fresh details back to the stored manga, as
                // refresh() does; no-op when nothing is stored
                await CoreDataManager.shared.updateMangaDetails(newManga: newManga)
            } catch {
                guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
                partialDataRequest = nil
                withAnimation {
                    self.error = error
                }
            }
            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
            await source.partialMangaPublisher?.removeSink()
        }
        guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
        await fetchDownloadedChapters()
        guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
        await loadDownloadStatus()
        guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
        updateReadButton()
        initialDataLoaded = true
    }

    private func isCurrentDataRequest(_ request: UUID, mangaId: MangaIdentifier) -> Bool {
        !Task.isCancelled && dataRequest == request && manga.identifier == mangaId
    }

    func fetchDownloadedChapters() async {
        let request = UUID()
        downloadedChaptersRequest = request
        let mangaId = manga.identifier
        let snapshot = await DownloadManager.shared.getDownloadedChapters(for: mangaId)
        guard !Task.isCancelled, manga.identifier == mangaId, downloadedChaptersRequest == request else { return }
        let knownKeys = Set((manga.chapters ?? chapters).map { $0.key.directoryName })
        let downloadedChapters = Self.sortedDownloadedChapters(
            snapshot.filter { !knownKeys.contains($0.chapterId.directoryName) }.map { $0.toChapter() }
        )
        withAnimation {
            otherDownloadedChapters = downloadedChapters
        }
    }

    static func sortedDownloadedChapters(_ chapters: [AidokuRunner.Chapter]) -> [AidokuRunner.Chapter] {
        // Compare the same fields for every pair; switching between chapter and
        // volume based on missing metadata can produce cyclic comparisons.
        chapters.map { chapter in
            (
                chapter: chapter,
                number: chapter.chapterNumber.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity,
                volume: chapter.volumeNumber.flatMap { $0.isFinite ? $0 : nil } ?? -.infinity,
                title: (chapter.title ?? "").lowercased()
            )
        }.sorted { lhs, rhs in
            if lhs.number != rhs.number { return lhs.number > rhs.number }
            if lhs.volume != rhs.volume { return lhs.volume > rhs.volume }
            let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedDescending }
            return lhs.chapter.key > rhs.chapter.key
        }.map(\.chapter)
    }

    func refreshDownloadState() async {
        await fetchDownloadedChapters()
        await loadDownloadStatus()
    }

    func syncTrackerProgress() async {
        // sync progress from page trackers
        await TrackerManager.shared.syncPageTrackerHistory(
            manga: manga,
            chapters: chapters
        )

        // sync progress from regular trackers if auto sync enabled
        if AppSettings.tracking.autoSyncFromTracker.get() {
            let trackItems: [TrackItem] = await CoreDataManager.shared.container.performBackgroundTask { @Sendable [manga] context in
                CoreDataManager.shared.getTracks(
                    mangaId: manga.identifier,
                    context: context
                ).map { $0.toItem() }
            }
            for trackItem in trackItems {
                guard let tracker = TrackerManager.getTracker(id: trackItem.trackerId) else { continue }
                await TrackerManager.shared.syncProgressFromTracker(
                    tracker: tracker,
                    trackItem: trackItem,
                    manga: manga,
                    chapters: chapters
                )
            }
        }
    }

    // refresh manga and chapter data from source, updating db
    func refresh() async {
        guard Reachability.getConnectionType() != .none, let source else {
            return
        }

        let request = UUID()
        dataRequest = request
        partialDataRequest = nil
        let mangaId = manga.identifier
        let oldManga = manga

        let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
            CoreDataManager.shared.hasLibraryManga(mangaId: mangaId, context: context)
        }
        guard isCurrentDataRequest(request, mangaId: mangaId) else { return }

        do {
            var newManga = try await source.getMangaUpdate(
                manga: oldManga,
                needsDetails: true,
                needsChapters: true
            )

            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
            error = nil

            // update manga in db
            if inLibrary {
                let (resultManga, saveError): (AidokuRunner.Manga?, String?) =
                    await CoreDataManager.shared.container.performBackgroundTask { [
                        newManga,
                        chapterLangFilter,
                        chapterScanlatorFilter
                    ] context in
                        guard
                            let libraryObject = CoreDataManager.shared.getLibraryManga(
                                mangaId: mangaId,
                                context: context
                            ),
                            let mangaObject = libraryObject.manga
                        else {
                            return (nil, nil)
                        }

                        // update details
                        mangaObject.load(from: newManga)

                        if let chapters = newManga.chapters {
                            let newChapters = CoreDataManager.shared.setChapters(
                                chapters,
                                mangaId: mangaId,
                                context: context
                            )
                            if !newChapters.isEmpty {
                                // add manga updates
                                for chapter in newChapters
                                where
                                    (chapterLangFilter == nil || chapter.lang == chapterLangFilter)
                                    && (chapterScanlatorFilter.isEmpty || chapterScanlatorFilter.contains(chapter.scanlator ?? ""))
                                {
                                    CoreDataManager.shared.createMangaUpdate(
                                        mangaId: mangaId,
                                        chapterObject: chapter,
                                        context: context
                                    )
                                }
                                libraryObject.lastChapter = chapters.compactMap { $0.dateUploaded }.max()
                                libraryObject.lastUpdatedChapters = Date.now
                            }
                        }

                        let now = Date.now
                        libraryObject.lastUpdated = now

                        if !AppSettings.general.incognitoMode.get() {
                            libraryObject.lastOpened = now.addingTimeInterval(1) // ensure item isn't re-pinned, since it's already open
                        }

                        do {
                            try context.save()
                            return (mangaObject.toNewManga(), nil)
                        } catch {
                            context.rollback()
                            return (nil, error.localizedDescription)
                        }
                    }

                guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
                if let saveError {
                    throw NSError(domain: "Aidoku.MangaRefresh", code: 1, userInfo: [NSLocalizedDescriptionKey: saveError])
                }

                if newManga.chapters != nil {
                    await markUpdatesViewed()
                }

                guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
                if var resultManga {
                    resultManga.chapters = newManga.chapters
                    newManga = resultManga
                }

                NotificationCenter.default.post(name: .updateManga, object: newManga.identifier)
            } else {
                // not in the library: without this, the fetched details
                // live only in memory and surfaces that read the stored
                // manga (history above all) keep showing whatever was
                // stored when the manga was first seen — a broken cover
                // url included — forever. Write the fresh details back
                // so opening the detail page once heals them. No-op
                // when no stored manga exists.
                await CoreDataManager.shared.updateMangaDetails(newManga: newManga)
            }

            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
            await loadHistory()
            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }

            withAnimation {
                manga = newManga
                chapters = filteredChapters()
            }

            // ensure downloaded chapters are in the correct section if they were added/removed from the main list
            await fetchDownloadedChapters()
            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }

            // sync history with tracker
            await syncTrackerProgress()
        } catch {
            guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
            withAnimation {
                self.error = error
            }
        }

        guard isCurrentDataRequest(request, mangaId: mangaId) else { return }
        updateReadButton()
    }

    func loadDownloadStatus(
        fetch: (@MainActor (MangaIdentifier, [String]) async -> [String: DownloadStatus])? = nil
    ) async {
        let request = UUID()
        downloadStatusRequest = request
        let mangaId = manga.identifier
        let chapterKeys = ((manga.chapters ?? chapters) + otherDownloadedChapters).map(\.key)
        let revision = downloadStatusRevision
        let resetRevision = downloadStatusResetRevision
        let previousStatuses = downloadStatus
        var statuses: [String: DownloadStatus]
        if let fetch {
            statuses = await fetch(mangaId, chapterKeys)
        } else {
            statuses = await DownloadManager.shared.getDownloadStatuses(for: mangaId, chapterKeys: chapterKeys)
        }
        guard !Task.isCancelled, manga.identifier == mangaId, downloadStatusRequest == request,
              downloadStatusResetRevision == resetRevision else { return }
        if revision != downloadStatusRevision {
            // Keep keys changed by notifications while disk was being scanned.
            // Do not rescan on every progress event during an active download.
            for key in Set(previousStatuses.keys).union(downloadStatus.keys)
                where previousStatuses[key] != downloadStatus[key] {
                statuses[key] = downloadStatus[key]
            }
        }
        downloadStatus = statuses
        refreshDownloadedChapterFilter()
        updateReadButton()
    }

    private func refreshDownloadedChapterFilter() {
        guard chapterFilters.contains(where: { $0.type == .downloaded }) else { return }
        chapters = filteredChapters()
    }

    func loadBookmarked(fetch: (@MainActor (MangaIdentifier) async -> Bool)? = nil) async {
        let request = UUID()
        bookmarkRequest = request
        let mangaId = manga.identifier
        let inLibrary: Bool
        if let fetch {
            inLibrary = await fetch(mangaId)
        } else {
            inLibrary = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
                CoreDataManager.shared.hasLibraryManga(mangaId: mangaId, context: context)
            }
        }
        guard !Task.isCancelled, manga.identifier == mangaId, bookmarkRequest == request else { return }
        if bookmarked != inLibrary {
            bookmarked = inLibrary
        }
    }

    func loadHistory(
        fetch: (@MainActor (MangaIdentifier) async -> [String: (page: Int, date: Int)])? = nil
    ) async {
        let request = UUID()
        historyRequest = request
        let mangaId = manga.identifier
        let revision = historyRevision
        let resetRevision = historyResetRevision
        let previousHistory = readingHistory
        var history: [String: (page: Int, date: Int)]
        if let fetch {
            history = await fetch(mangaId)
        } else {
            history = await CoreDataManager.shared.getReadingHistory(mangaId: mangaId)
        }
        guard !Task.isCancelled, manga.identifier == mangaId, historyRequest == request,
              historyResetRevision == resetRevision else { return }
        if revision != historyRevision {
            for key in Set(previousHistory.keys).union(readingHistory.keys)
                where previousHistory[key]?.page != readingHistory[key]?.page
                    || previousHistory[key]?.date != readingHistory[key]?.date {
                history[key] = readingHistory[key]
            }
        }
        readingHistory = history
    }

    private func checkTrackerSync(item: TrackItem) async {
        guard let tracker = TrackerManager.getTracker(id: item.trackerId) else { return }

        if tracker is PageTracker {
            await TrackerManager.shared.syncPageTrackerHistory(
                tracker: tracker,
                manga: self.manga,
                chapters: self.chapters
            )
            return
        }

        let chaptersToMark = await TrackerManager.shared.getChaptersToSyncProgressFromTracker(
            tracker: tracker,
            trackItem: item,
            manga: self.manga,
            chapters: self.chapters
        ).filter {
            readingHistory[$0.key]?.page != -1 // filter out chapters already marked read
        }

        if !chaptersToMark.isEmpty {
            let alert = UIAlertController(
                title: NSLocalizedString("SYNC_WITH_TRACKER"),
                message: chaptersToMark.count == 1
                    ? NSLocalizedString("SYNC_WITH_TRACKER_INFO_1")
                    : String(format: NSLocalizedString("SYNC_WITH_TRACKER_INFO_%i"), chaptersToMark.count),
                preferredStyle: .alert
            )

            alert.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel) { _ in })

            alert.addAction(UIAlertAction(title: NSLocalizedString("OK"), style: .default) { [weak self] _ in
                guard let self else { return }
                Task {
                    await HistoryManager.shared.addHistory(
                        mangaId: self.manga.identifier,
                        chapters: chaptersToMark,
                        skipTracker: tracker
                    )
                }
            })

            UIApplication.shared.appDelegate?.visibleViewController?.present(alert, animated: true)
        }
    }
}

extension MangaView.ViewModel {
    // every chapter row shown in the list, across both sections
    var listedChapters: [AidokuRunner.Chapter] {
        chapters + otherDownloadedChapters
    }

    // resolve selected chapter keys, which can come from either the chapter list
    // or the separate downloaded chapters section
    func chapters(forKeys keys: Set<String>) -> [AidokuRunner.Chapter] {
        listedChapters.filter { keys.contains($0.key) }
    }

    // mark given chapters as read in coredata
    func markRead(chapters: [AidokuRunner.Chapter]) async {
        // only mark chapters that are readable as read
        let chapters = chapters.filter { !$0.locked || downloadStatus[$0.key] == .finished }

        await HistoryManager.shared.addHistory(
            mangaId: manga.identifier,
            chapters: chapters
        )
        let date = Int(Date().timeIntervalSince1970)
        for chapter in chapters {
            readingHistory[chapter.key] = (page: -1, date: date)
        }
        updateReadButton()
    }

    // remove coredata history for given chapters
    func markUnread(chapters: [AidokuRunner.Chapter]) async {
        await HistoryManager.shared.removeHistory(
            chapterIds: chapters.map {
                .init(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: $0.key)
            }
        )
        for chapter in chapters {
            readingHistory[chapter.key] = nil
        }
        updateReadButton()
    }

    private func refilterChapters() {
        withAnimation {
            chapters = filteredChapters()
        }
        updateReadButton()
        if bookmarked {
            Task {
                await saveFilters()
            }
        }
    }

    func removeDownload(_ notification: Notification) {
        var chapter: ChapterIdentifier?
        if let identifier = notification.object as? ChapterIdentifier {
            chapter = identifier
        } else if let download = notification.object as? Download {
            chapter = download.chapterIdentifier
        }
        if let chapter, chapter.mangaIdentifier == manga.identifier {
            defer {
                refreshDownloadedChapterFilter()
                updateReadButton()
            }
            downloadedChaptersRequest = UUID()
            downloadProgress.removeValue(forKey: chapter.chapterKey)
            downloadStatus[chapter.chapterKey] = DownloadManager.shared.getDownloadStatus(for: chapter)
            if let chapterIndex = otherDownloadedChapters.firstIndex(where: { $0.key == chapter.chapterKey }) {
                withAnimation {
                    _ = otherDownloadedChapters.remove(at: chapterIndex)
                }
            }
        }
    }

    func removeDownloads(_ notification: Notification) {
        defer {
            refreshDownloadedChapterFilter()
            updateReadButton()
        }
        if let chapters = notification.object as? [ChapterIdentifier] {
            if chapters.contains(where: { $0.mangaIdentifier == manga.identifier }) {
                downloadedChaptersRequest = UUID()
            }
            for chapter in chapters where chapter.mangaIdentifier == manga.identifier {
                downloadProgress.removeValue(forKey: chapter.chapterKey)
                downloadStatus[chapter.chapterKey] = DownloadStatus.none
            }
            if notification.name == .downloadsRemoved {
                let removedKeys = Set(chapters.filter { $0.mangaIdentifier == manga.identifier }.map { $0.chapterKey.directoryName })
                otherDownloadedChapters.removeAll { removedKeys.contains($0.key.directoryName) }
            }
        } else if
            let manga = notification.object as? MangaIdentifier,
            manga == self.manga.identifier
        { // all chapters
            downloadedChaptersRequest = UUID()
            downloadProgress = [:]
            downloadStatus = [:]
            if notification.name == .downloadsRemoved {
                otherDownloadedChapters = []
            }
        } else if notification.object == nil {
            downloadedChaptersRequest = UUID()
            downloadProgress = [:]
            if notification.name == .downloadsRemoved {
                downloadStatus = [:]
                otherDownloadedChapters = []
            } else if notification.name == .downloadsCancelled {
                // Cancelling the queue leaves completed downloads on disk.
                for key in Array(downloadStatus.keys) {
                    let identifier = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: key)
                    downloadStatus[key] = DownloadManager.shared.getDownloadStatus(for: identifier)
                }
            }
        }
    }

    private func sortedChapters() -> [AidokuRunner.Chapter] {
        guard let chapters = manga.chapters, !chapters.isEmpty else {
            return []
        }
        return switch chapterSortOption {
            case .sourceOrder:
                chapterSortAscending ? chapters.reversed() : chapters
            case .chapter:
                chapters.sorted {
                    let lhs = ChapterSortOption.numberForSorting($0.chapterNumber)
                    let rhs = ChapterSortOption.numberForSorting($1.chapterNumber)
                    return chapterSortAscending ? lhs < rhs : lhs > rhs
                }
            case .uploadDate:
                if chapterSortAscending {
                    chapters.sorted(by: { $0.dateUploaded ?? .distantPast < $1.dateUploaded ?? .distantPast })
                } else {
                    chapters.sorted(by: { $0.dateUploaded ?? .distantPast > $1.dateUploaded ?? .distantPast })
                }
        }
    }

    private func filteredChapters() -> [AidokuRunner.Chapter] {
        var chapters = sortedChapters()

        // filter by language and scanlators
        if chapterLangFilter != nil || !chapterScanlatorFilter.isEmpty {
            chapters = chapters.filter { chapter in
                let cond1 = if let chapterLangFilter {
                    chapter.language == chapterLangFilter
                } else {
                    true
                }
                let cond2 = if !chapterScanlatorFilter.isEmpty  {
                    if let chapterScanlators = chapter.scanlators, !chapterScanlators.isEmpty {
                        chapterScanlatorFilter.contains(where: chapterScanlators.contains)
                    } else {
                        chapterScanlatorFilter.contains("")
                    }
                } else {
                    true
                }
                return cond1 && cond2
            }
        }

        for filter in chapterFilters {
            switch filter.type {
                case .downloaded:
                    chapters = chapters.filter {
                        let downloaded = downloadStatus[$0.key] == .finished
                        return filter.exclude ? !downloaded : downloaded
                    }
                case .unread:
                    chapters = chapters.filter {
                        let isCompleted = self.readingHistory[$0.id]?.0 == -1
                        return filter.exclude ? isCompleted : !isCompleted
                    }
                case .locked:
                    chapters = chapters.filter {
                        filter.exclude ? !$0.locked : $0.locked
                    }
            }
        }

        return chapters
    }

    enum ChapterResult: Equatable {
        case none
        case allRead
        case allLocked
        case chapter(AidokuRunner.Chapter)
    }

    private func getNextChapter() -> ChapterResult {
        guard !chapters.isEmpty else { return .none }

        let chapter = MangaManager.shared.getNextChapter(
            manga: manga,
            chapters: chapters,
            readingHistory: readingHistory,
            sortAscending: chapterSortAscending,
            downloadStatuses: downloadStatus
        )

        if let chapter {
            return .chapter(chapter)
        }
        if !chapters.contains(where: { !$0.locked }) {
            return .allLocked
        }
        return .allRead
    }

    private func updateReadButton() {
        let nextChapter = getNextChapter()
        switch nextChapter {
            case .none:
                self.nextChapter = nil
                readingInProgress = false
                allChaptersRead = false
                allChaptersLocked = false
            case .allRead:
                self.nextChapter = nil
                readingInProgress = false
                allChaptersRead = true
                allChaptersLocked = false
            case .allLocked:
                self.nextChapter = nil
                readingInProgress = false
                allChaptersRead = false
                allChaptersLocked = true
            case .chapter(let nextChapter):
                allChaptersRead = false
                allChaptersLocked = false
                readingInProgress = readingHistory[nextChapter.id]?.date ?? 0 > 0
                self.nextChapter = nextChapter
        }
    }

    private func generateChapterFlags() -> Int {
        var flags: Int = 0
        if chapterSortAscending {
            flags |= ChapterFlagMask.sortAscending
        }
        flags |= chapterSortOption.rawValue << 1
        for filter in chapterFilters {
            switch filter.type {
                case .downloaded:
                    flags |= ChapterFlagMask.downloadFilterEnabled
                    if filter.exclude {
                        flags |= ChapterFlagMask.downloadFilterExcluded
                    }
                case .unread:
                    flags |= ChapterFlagMask.unreadFilterEnabled
                    if filter.exclude {
                        flags |= ChapterFlagMask.unreadFilterExcluded
                    }
                case .locked:
                    flags |= ChapterFlagMask.lockedFilterEnabled
                    if filter.exclude {
                        flags |= ChapterFlagMask.lockedFilterExcluded
                    }
            }
        }
        return flags
    }

    private func saveFilters() async {
        let manga = manga.toOld()
        manga.chapterFlags = generateChapterFlags()
        manga.langFilter = chapterLangFilter
        manga.scanlatorFilter = chapterScanlatorFilter
        await CoreDataManager.shared.updateMangaDetails(manga: manga)
        NotificationCenter.default.post(name: .filteredChapters, object: manga.identifier)
    }
}
