//
//  MangaManager.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/14/22.
//

import AidokuRunner
import BackgroundTasks
import CoreData
import Nuke
import UIKit

private final class LibraryRefreshBackgroundTaskCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    var isCompleted: Bool {
        lock.withLock { completed }
    }

    func claim() -> Bool {
        lock.withLock {
            guard !completed else { return false }
            completed = true
            return true
        }
    }
}

actor MangaManager {
    static let shared = MangaManager()

    private static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "") + ".libraryRefresh"

    private var libraryRefreshTask: Task<(), Never>?
    private var libraryRefreshBackgroundCompletion: LibraryRefreshBackgroundTaskCompletion?
    private var automaticRefreshNotBefore = Date.distantPast
    private var libraryRefreshProgressTask: Task<(), Never>?
    private var onLibraryRefreshProgress: (@MainActor (Progress) -> Void)?

    private var targetCategory: String?
    private var skipReachabilityCheck: Bool = false

    private static let maxConcurrentLibraryUpdateTasks = 10

    nonisolated func getNextChapter(
        manga: AidokuRunner.Manga,
        chapters: [AidokuRunner.Chapter],
        readingHistory: [String: (page: Int, date: Int)],
        sortAscending: Bool,
        downloadStatuses: [String: DownloadStatus]? = nil
    ) -> AidokuRunner.Chapter? {
        func isDownloaded(_ chapter: AidokuRunner.Chapter) -> Bool {
            if let downloadStatuses {
                return downloadStatuses[chapter.key] == .finished
            }
            let identifier = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
            return DownloadManager.shared.getDownloadStatus(for: identifier) == .finished
        }
        let resumeLastOpened = AppSettings.library.resumeLastOpenedChapter.get()

        // 1. Resume Reading: Find the most recently read chapter that isn't
        // completed, unless the "resume last opened" option is enabled.
        var selectedChapter: AidokuRunner.Chapter?
        var selectedDate: Int = -1

        for chapter in chapters {
            guard
                let history = readingHistory[chapter.id],
                resumeLastOpened || history.page != -1,
                history.date > selectedDate
            else { continue }

            if chapter.locked {
                guard isDownloaded(chapter) else { continue }
            }

            selectedDate = history.date
            selectedChapter = chapter
        }

        if let selectedChapter {
            return selectedChapter
        }

        // 2. Fallback: Find first uncompleted chapter in sort order (Start Reading)
        let sorted = sortAscending ? chapters : chapters.reversed()

        return sorted.first(where: { chapter in
            if readingHistory[chapter.id]?.page == -1 {
                return false
            }
            guard chapter.locked else { return true }
            return isDownloaded(chapter)
        })
    }

    /// Fetches the stored chapters for a manga in the user's sort order, along with the next chapter to read.
    nonisolated func getNextChapter(
        mangaId: MangaIdentifier,
        fallbackChapters: [AidokuRunner.Chapter]? = nil,
        fetchIfNeeded: Bool = false
    ) async -> (chapters: [AidokuRunner.Chapter], nextChapter: AidokuRunner.Chapter?) {
        let readingHistory = await CoreDataManager.shared.getReadingHistory(mangaId: mangaId)
        var chapters = await CoreDataManager.shared.getChapters(mangaId: mangaId)
            .map { $0.toNew() }

        // chapters are only stored for manga in the library, so fall back to the ones we have loaded
        if chapters.isEmpty {
            if let fallbackChapters, !fallbackChapters.isEmpty {
                chapters = fallbackChapters
            } else if fetchIfNeeded, let source = await SourceManager.shared.source(for: mangaId.sourceKey) {
                let manga = AidokuRunner.Manga(sourceKey: mangaId.sourceKey, key: mangaId.mangaKey, title: "")
                let updatedManga = try? await source.getMangaUpdate(
                    manga: manga,
                    needsDetails: false,
                    needsChapters: true
                )
                chapters = updatedManga?.chapters ?? []
            }
        }

        let filters = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getMangaChapterFilters(
                mangaId: mangaId,
                context: context
            )
        }
        let sortOption = ChapterSortOption(flags: filters.flags)
        let sortAscending = filters.flags & ChapterFlagMask.sortAscending != 0

        let sortedChapters: [AidokuRunner.Chapter] = switch sortOption {
            case .sourceOrder:
                sortAscending ? chapters.reversed() : chapters
            case .chapter:
                chapters.sorted {
                    let lhs = ChapterSortOption.numberForSorting($0.chapterNumber)
                    let rhs = ChapterSortOption.numberForSorting($1.chapterNumber)
                    return sortAscending ? lhs < rhs : lhs > rhs
                }
            case .uploadDate:
                chapters.sorted {
                    let lhs = $0.dateUploaded ?? .distantPast
                    let rhs = $1.dateUploaded ?? .distantPast
                    return sortAscending ? lhs < rhs : lhs > rhs
                }
        }

        let manga = AidokuRunner.Manga(sourceKey: mangaId.sourceKey, key: mangaId.mangaKey, title: "")
        let nextChapter = getNextChapter(
            manga: manga,
            chapters: sortedChapters,
            readingHistory: readingHistory,
            sortAscending: sortAscending
        )

        return (sortedChapters, nextChapter)
    }
}

// MARK: - Library Managing
extension MangaManager {
    func addToLibrary(
        manga: AidokuRunner.Manga,
        chapters: [AidokuRunner.Chapter] = [],
        fetchMangaDetails: Bool = false
    ) async {
        var manga = manga
        var chapters = chapters
        // update manga or chapters
        if fetchMangaDetails || chapters.isEmpty {
            if let source = await SourceManager.shared.source(for: manga.sourceKey) {
                manga = (try? await source.getMangaUpdate(manga: manga, needsDetails: fetchMangaDetails, needsChapters: chapters.isEmpty)) ?? manga
                chapters = manga.chapters ?? chapters
            }
        }
        let saved = await CoreDataManager.shared.container.performBackgroundTask { [manga, chapters] context in
            CoreDataManager.shared.addToLibrary(
                manga: manga,
                chapters: chapters,
                context: context
            )
            // add to default category
            let defaultCategory = AppSettings.library.defaultCategory.get()
            if let defaultCategory {
                let hasCategory = CoreDataManager.shared.hasCategory(title: defaultCategory, context: context)
                if hasCategory {
                    CoreDataManager.shared.addCategoriesToManga(
                        mangaId: manga.identifier,
                        categories: [defaultCategory],
                        context: context
                    )
                }
            }
            do {
                try context.save()
                return true
            } catch {
                context.rollback()
                LogManager.logger.error("MangaManager.addToLibrary: \(error.localizedDescription)")
                return false
            }
        }
        guard saved else { return }
        // add enhanced trackers
        await TrackerManager.shared.bindEnhancedTrackers(manga: manga)

        let mangaId = manga.identifier
        await MainActor.run {
            NotificationCenter.default.post(name: .addToLibrary, object: mangaId)
            NotificationCenter.default.post(name: .updateLibrary, object: nil)
        }
    }

    func removeFromLibrary(mangaId: MangaIdentifier) async {
        let saved = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.removeManga(mangaId: mangaId, context: context)
            CoreDataManager.shared.removeChapters(mangaId: mangaId, context: context)
            CoreDataManager.shared.removeTracks(mangaId: mangaId, context: context)
            do {
                try context.save()
                return true
            } catch {
                context.rollback()
                LogManager.logger.error("Failed to remove manga: \(error)")
                return false
            }
        }
        guard saved else { return }
        await MainActor.run {
            NotificationCenter.default.post(name: .removeFromLibrary, object: mangaId)
            NotificationCenter.default.post(name: .updateLibrary, object: nil)
            NotificationCenter.default.post(name: .updateTrackers, object: nil)
        }
    }

    func removeFromLibrary(mangaIds: [MangaIdentifier]) async {
        if mangaIds.count > 100 {
            await UIApplication.shared.appDelegate?.showLoadingIndicator()
        }
        let saved = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.removeFromLibrary(ids: mangaIds, context: context)
            do {
                try context.save()
                return true
            } catch {
                context.rollback()
                LogManager.logger.error("Failed to remove multiple manga: \(error)")
                return false
            }
        }
        await UIApplication.shared.appDelegate?.hideLoadingIndicator()
        guard saved else { return }
        await MainActor.run {
            for id in mangaIds {
                NotificationCenter.default.post(name: .removeFromLibrary, object: id)
            }
            NotificationCenter.default.post(name: .updateLibrary, object: nil)
            NotificationCenter.default.post(name: .updateTrackers, object: nil)
        }
    }

    func restoreToLibrary(
        manga: Manga,
        chapters: [Chapter],
        trackItems: [TrackItem],
        categories: [String]
    ) async {
        let newManga = manga.toNew()
        let newChapters = chapters.map { $0.toNew() }
        let lastOpened = manga.lastOpened
        let lastUpdated = manga.lastUpdated
        let lastUpdatedChapters = manga.lastUpdatedChapters
        let lastChapter = manga.lastChapter
        let lastRead = manga.lastRead
        let dateAdded = manga.dateAdded

        await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.addToLibrary(
                manga: newManga,
                chapters: newChapters,
                context: context
            )

            if let libraryObject = CoreDataManager.shared.getLibraryManga(
                mangaId: newManga.identifier,
                context: context
            ) {
                if
                    let lastOpened,
                    let lastUpdated,
                    let lastUpdatedChapters,
                    let dateAdded
                {
                    libraryObject.lastOpened = lastOpened
                    libraryObject.lastUpdated = lastUpdated
                    libraryObject.lastUpdatedChapters = lastUpdatedChapters
                    libraryObject.lastChapter = lastChapter
                    libraryObject.lastRead = lastRead
                    libraryObject.dateAdded = dateAdded
                }
            }

            for item in trackItems {
                CoreDataManager.shared.createTrack(
                    id: item.id,
                    trackerId: item.trackerId,
                    mangaId: item.mangaId,
                    title: item.title,
                    context: context
                )
            }

            for category in categories {
                let hasCategory = CoreDataManager.shared.hasCategory(title: category, context: context)
                if !hasCategory {
                    CoreDataManager.shared.createCategory(title: category, context: context)
                }
            }
            CoreDataManager.shared.addCategoriesToManga(
                mangaId: newManga.identifier,
                categories: categories,
                context: context
            )

            do {
                try context.save()
            } catch {
                LogManager.logger.error(
                    "MangaManager.restoreToLibrary: \(error.localizedDescription)")
            }
        }
    }

    static func shouldAskForCategories() async -> Bool {
        let categories = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getCategoryTitles(sorted: false, context: context)
        }
        guard !categories.isEmpty else { return false }
        if
            let defaultCategory = AppSettings.library.defaultCategory.get(),
            defaultCategory == "none" || categories.contains(defaultCategory)
        {
            return false
        }
        return true
    }
}

// MARK: - Category Managing
extension MangaManager {
    func setCategories(mangaId: MangaIdentifier, categories: [String]) async {
        await CoreDataManager.shared.setMangaCategories(
            mangaId: mangaId,
            categories: categories
        )
        NotificationCenter.default.post(name: .updateMangaCategories, object: MangaInfo(id: mangaId))
    }
}

// MARK: - Library Updating
extension MangaManager {
    nonisolated func register() {
#if !targetEnvironment(simulator)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { @Sendable [weak self] task in
            guard let self else { return }

            let completion = LibraryRefreshBackgroundTaskCompletion()
            task.expirationHandler = {
                guard completion.claim() else { return }
                task.setTaskCompleted(success: false)
                Task {
                    await self.cancelLibraryRefresh(ifOwnedBy: completion)
                }
            }

            Task { @Sendable in
                guard !completion.isCompleted else { return }
                await self.runBackgroundLibraryRefresh(
                    task: task,
                    completion: completion
                )

                if completion.claim() { task.setTaskCompleted(success: true) }
            }
        }
#endif
    }

    private func runBackgroundLibraryRefresh(
        task: BGTask,
        completion: LibraryRefreshBackgroundTaskCompletion
    ) async {
        guard !completion.isCompleted else { return }
        // Set ownership before the first await in refreshLibrary so an
        // expiration callback cannot cancel a newer refresh by mistake.
        if libraryRefreshTask == nil {
            libraryRefreshBackgroundCompletion = completion
        }
        await refreshLibrary(category: targetCategory, task: task)
    }

    private func cancelLibraryRefresh(ifOwnedBy completion: LibraryRefreshBackgroundTaskCompletion) {
        guard libraryRefreshBackgroundCompletion === completion else { return }
        libraryRefreshTask?.cancel()
    }

    func scheduleLibraryRefresh() {
        let lastUpdated = AppSettings.library.lastUpdated.get()
        let interval: Double = switch AppSettings.library.updateInterval.get() {
            case "12hours": 43200
            case "daily": 86400
            case "2days": 172800
            case "weekly": 604800
            default: 0
        }
        guard interval > 0 else {
#if !targetEnvironment(simulator)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
#endif
            return
        }
        let nextUpdateTime = max(lastUpdated + interval, automaticRefreshNotBefore)

        if nextUpdateTime < Date.now {
            guard !AppSettings.flags.libraryRefreshInProgress.get() else { return }
            automaticRefreshNotBefore = Date.now.addingTimeInterval(15 * 60)
            // interval time has passed, refresh now
            Task {
                await refreshLibrary()
            }
        } else {
#if !targetEnvironment(simulator)
            // schedule task for the future
            let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
            request.earliestBeginDate = nextUpdateTime
            request.requiresExternalPower = false
            request.requiresNetworkConnectivity = true

            Task {
                do {
                    try await BGTaskScheduler.shared.submit(request: request)
                } catch {
                    LogManager.logger.error("Could not schedule library refresh: \(error)")
                }
            }
#endif
        }
    }

    func backgroundRefreshLibrary(category: String? = nil, skipReachabilityCheck: Bool = false) async {
        if let existingTask = libraryRefreshTask {
            await existingTask.value
            return
        }
        targetCategory = category
        self.skipReachabilityCheck = skipReachabilityCheck

#if !targetEnvironment(simulator)
        if #available(iOS 26.0, *), AppSettings.library.backgroundRefresh.get(), !ProcessInfo.processInfo.isMacCatalystApp {
            let request = BGContinuedProcessingTaskRequest(
                identifier: Self.taskIdentifier,
                title: NSLocalizedString("REFRESHING_LIBRARY"),
                subtitle: NSLocalizedString("PROCESSING_ENTRIES")
            )
            do {
                try await BGTaskScheduler.shared.submit(request: request)
                return
            } catch {
                LogManager.logger.error("Failed to start background library refresh: \(error)")
            }
        }
#endif

        await refreshLibrary(category: category)
    }

    /// Refresh manga objects in library.
    func refreshLibrary(
        category: String? = nil,
        forceAll: Bool = false,
        task: BGTask? = nil
    ) async {
        if let existingTask = libraryRefreshTask {
            // wait for already running library refresh
            await existingTask.value
        } else {
            // Install the task before the first await. This closes the window
            // where an expiration callback could cancel a later refresh.
            let refreshSkipReachabilityCheck = skipReachabilityCheck
            let ownedCompletion = libraryRefreshBackgroundCompletion
            targetCategory = nil
            skipReachabilityCheck = false
            AppSettings.flags.libraryRefreshInProgress.set(true)
            let refreshTask = Task { [weak self] in
                guard let self else { return }
                await self.performLibraryRefresh(
                    category: category,
                    skipReachabilityCheck: refreshSkipReachabilityCheck,
                    forceAll: forceAll,
                    task: task,
                    ownedCompletion: ownedCompletion
                )
            }
            libraryRefreshTask = refreshTask
            await refreshTask.value
        }
    }

    /// Keep refresh ownership and cleanup on MangaManager across UI actor hops.
    private func performLibraryRefresh(
        category: String?,
        skipReachabilityCheck: Bool,
        forceAll: Bool,
        task: BGTask?,
        ownedCompletion: LibraryRefreshBackgroundTaskCompletion?
    ) async {
        let tabController = await MainActor.run {
            UIApplication.shared.firstKeyWindow?.rootViewController as? TabBarController
        }
        await doLibraryRefresh(
            category: category,
            skipReachabilityCheck: skipReachabilityCheck,
            forceAll: forceAll,
            refreshStarted: {
                await self.startLibraryRefreshProgress(tabController: tabController, task: task)
            }
        )
        // Keep ownership through UI cleanup so a joining caller cannot
        // hide the accessory belonging to a subsequent refresh.
        try? await Task.sleep(nanoseconds: 500_000_000)
        libraryRefreshProgressTask?.cancel()
        libraryRefreshProgressTask = nil
        onLibraryRefreshProgress = nil
        await MainActor.run {
            tabController?.hideAccessoryView()
            NotificationCenter.default.post(name: .updateLibrary, object: nil)
        }
        if libraryRefreshBackgroundCompletion === ownedCompletion {
            libraryRefreshBackgroundCompletion = nil
        }
        libraryRefreshTask = nil
        AppSettings.flags.libraryRefreshInProgress.reset()
        scheduleLibraryRefresh()
    }

    private func startLibraryRefreshProgress(tabController: TabBarController?, task: BGTask?) async {
        await tabController?.showLibraryRefreshView()
        onLibraryRefreshProgress = { @MainActor progress in
            tabController?.setLibraryRefreshProgress(Float(progress.fractionCompleted))
            let progressTask = task as? ProgressReporting
            progressTask?.progress.totalUnitCount = progress.totalUnitCount
            progressTask?.progress.completedUnitCount = progress.completedUnitCount
            if #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask {
                task.updateTitle(
                    NSLocalizedString("REFRESHING_LIBRARY"),
                    subtitle: String(format: NSLocalizedString("%i_OF_%i"), progress.completedUnitCount, progress.totalUnitCount)
                )
            }
        }
    }

    /// Check if a manga should skip updating based on skip options.
    private nonisolated func shouldSkip(
        manga: Manga,
        options: [String],
        excludedCategories: [String] = [],
        loadedSourceKeys: Set<String>,
        context: NSManagedObjectContext
    ) -> Bool {
        // update strategy is never
        if manga.updateStrategy == .never {
            return true
        }
        // next update time hasn't been reached
        if let nextUpdateTime = manga.nextUpdateTime {
            if nextUpdateTime > Date() {
                return true
            }
        }
        // source is missing
        if !loadedSourceKeys.contains(manga.sourceId) {
            return true
        }
        // completed
        if options.contains("completed") && manga.status == .completed {
            return true
        }
        // has unread chapters
        if options.contains("hasUnread") && CoreDataManager.shared.unreadCount(
            mangaId: manga.identifier,
            lang: manga.langFilter,
            scanlators: manga.scanlatorFilter,
            context: context
        ) > 0 {
            return true
        }
        // has no read chapters
        if options.contains("notStarted") && CoreDataManager.shared.readCount(
            mangaId: manga.identifier,
            lang: manga.langFilter,
            scanlators: manga.scanlatorFilter,
            context: context
        ) == 0 {
            return true
        }

        if !excludedCategories.isEmpty {
            // check if excluded via category
            let categories = CoreDataManager.shared.getCategories(
                mangaId: manga.identifier,
                context: context
            ).compactMap { $0.title }

            if !categories.isEmpty {
                if excludedCategories.contains(where: categories.contains) {
                    return true
                }
            }
        }

        return false
    }

    private func doLibraryRefresh(
        category: String?,
        skipReachabilityCheck: Bool,
        forceAll: Bool,
        refreshStarted: (() async -> Void)? = nil
    ) async {
        // make sure user agent and sources have loaded before doing library refresh
        _ = await UserAgentProvider.shared.getUserAgent()
        guard !Task.isCancelled else { return }
        await SourceManager.shared.waitForSourcesLoad()
        guard !Task.isCancelled else { return }

        // process failed tracker updates first
        await TrackerManager.shared.processPendingUpdates()
        guard !Task.isCancelled else { return }

        // fetch all library items from db
        let allManga = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getLibraryManga(category: category, context: context).compactMap { $0.manga?.toManga() }
        }

        // ensure there are manga to update
        guard !allManga.isEmpty else {
            return
        }

        // check if connected to wi-fi
        if
            !skipReachabilityCheck,
            AppSettings.library.updateOnlyOnWifi.get(),
            Reachability.getConnectionType() != .wifi
        {
            return
        }

        let skipOptions = forceAll ? [] : AppSettings.library.skipTitles.get()
        let excludedCategories = forceAll ? [] : AppSettings.library.excludedUpdateCategories.get().filter { $0 != category }
        let updateMetadata = forceAll || AppSettings.library.refreshMetadata.get()

        await refreshStarted?()

        let allLoadedSourceKeys = await Set(SourceManager.shared.getLoadedSources().map { $0.key })

        // filter items that we should skip
        let filteredManga = await CoreDataManager.shared.container.performBackgroundTask { context in
            allManga.filter { manga in
                !self.shouldSkip(
                    manga: manga,
                    options: skipOptions,
                    excludedCategories: excludedCategories,
                    loadedSourceKeys: allLoadedSourceKeys,
                    context: context
                )
            }
        }

        let total = filteredManga.count
        var completed = 0

        let isBackground = await UIApplication.shared.applicationState != .active
        let notificationsEnabled = isBackground && NotificationManager.shared.isEnabled()
        var pendingNotifications: [NotificationManager.NewChaptersSummary] = []

        let newDetails = await {
            var results: [MangaIdentifier: AidokuRunner.Manga] = [:]
            let progress = Progress(totalUnitCount: Int64(total))

            for manga in filteredManga {
                guard !Task.isCancelled else { return results }

                guard
                    let newManga = try? await SourceManager.shared.source(for: manga.sourceId)?
                        .getMangaUpdate(manga: manga.toNew(), needsDetails: updateMetadata, needsChapters: true)
                else {
                    completed += 1
                    progress.completedUnitCount = Int64(completed)
                    updateLibraryRefreshProgress(progress)
                    continue
                }

                guard !Task.isCancelled else { return results }
                let mangaId = manga.identifier
                let mangaTitle = manga.title

                let refreshResult = await CoreDataManager.shared.container.performBackgroundTask { context -> (saved: Bool, summary: NotificationManager.NewChaptersSummary?) in
                    guard
                        let libraryObject = CoreDataManager.shared.getLibraryManga(
                            mangaId: mangaId,
                            context: context
                        ),
                        let mangaObject = libraryObject.manga
                    else {
                        return (false, nil)
                    }

                    // update details
                    if updateMetadata {
                        mangaObject.load(from: newManga)
                    }

                    // update chapters
                    guard let chapters = newManga.chapters, !chapters.isEmpty else {
                        if updateMetadata {
                            libraryObject.lastUpdated = Date.now
                            do {
                                try context.save()
                            } catch {
                                context.rollback()
                                LogManager.logger.error("Failed to save refreshed manga metadata: \(error)")
                                return (false, nil)
                            }
                        }
                        return (true, nil)
                    }

                    let newChapters = CoreDataManager.shared.setChapters(
                        chapters,
                        mangaId: mangaId,
                        context: context
                    )
                    var notifiableCount = 0
                    if !newChapters.isEmpty {
                        // add manga updates
                        let scanlatorFilter = mangaObject.scanlatorFilter ?? []
                        for chapter in newChapters
                        where
                            (mangaObject.langFilter == nil || chapter.lang == mangaObject.langFilter)
                            && (scanlatorFilter.isEmpty || scanlatorFilter.contains(chapter.scanlator ?? ""))
                        {
                            CoreDataManager.shared.createMangaUpdate(
                                mangaId: mangaId,
                                chapterObject: chapter,
                                context: context
                            )
                            notifiableCount += 1
                        }
                        libraryObject.lastChapter = chapters.compactMap { $0.dateUploaded }.max()
                        libraryObject.lastUpdatedChapters = Date.now
                    }

                    if updateMetadata || !newChapters.isEmpty {
                        libraryObject.lastUpdated = Date.now
                    }

                    if context.hasChanges {
                        do {
                            try context.save()
                        } catch {
                            context.rollback()
                            LogManager.logger.error("Failed to save library refresh: \(error)")
                            return (false, nil)
                        }
                    }

                    guard notifiableCount > 0 else { return (true, nil) }
                    let title = mangaObject.title.isEmpty ? (mangaTitle ?? "") : mangaObject.title
                    return (true, NotificationManager.NewChaptersSummary(
                        mangaIdentifier: mangaId,
                        mangaTitle: title,
                        chapterCount: notifiableCount
                    ))
                }

                if updateMetadata, refreshResult.saved {
                    results[manga.identifier] = newManga
                }
                if notificationsEnabled, let summary = refreshResult.summary {
                    pendingNotifications.append(summary)
                }

                completed += 1
                progress.completedUnitCount = Int64(completed)
                updateLibraryRefreshProgress(progress)
            }

            return results
        }()

        guard !Task.isCancelled else { return }
        if notificationsEnabled, !pendingNotifications.isEmpty {
            await NotificationManager.shared.notifyNewChapters(pendingNotifications)
        }
        guard !Task.isCancelled else { return }

        if updateMetadata {
            for mangaItem in filteredManga {
                guard let newInfo = newDetails[mangaItem.identifier] else { continue }
                mangaItem.load(from: newInfo.toOld())
            }
        }

        AppSettings.library.lastUpdated.set(Date.now)
    }

    private func updateLibraryRefreshProgress(_ progress: Progress) {
        libraryRefreshProgressTask?.cancel()
        libraryRefreshProgressTask = Task {
            // buffer progress updates by 100ms
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            await onLibraryRefreshProgress?(progress)
        }
    }
}

// MARK: - Detail Editing
enum MangaCoverResetResult: Sendable {
    case saved(cover: String?)
    case failed
}

extension MangaManager {
    private func removeManagedCoverFile(_ cover: String?, preserving newCover: String? = nil) {
        guard
            let cover,
            let url = URL(string: cover)?.toAidokuFileUrl()
        else { return }

        let coversDirectory = FileManager.default.documentDirectory
            .appendingPathComponent("Covers", isDirectory: true)
            .standardizedFileURL
        guard
            url.deletingLastPathComponent().standardizedFileURL == coversDirectory,
            ["heic", "png"].contains(url.pathExtension.lowercased())
        else { return }

        if let newCoverURL = newCover.flatMap({ URL(string: $0)?.toAidokuFileUrl() }),
           newCoverURL.standardizedFileURL == url.standardizedFileURL {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }

    // sets uploaded cover image and returns the new cover url
    func setCover(manga: AidokuRunner.Manga, cover: PlatformImage) async -> String? {
        if manga.isLocal() {
            return await LocalFileManager.shared.setCover(for: manga.key, image: cover)
        }

        // upload cover image to Documents/Covers/id.png
        let documentsDirectory = FileManager.default.documentDirectory
        let targetDirectory = documentsDirectory.appendingPathComponent("Covers")
        let ext = if #available(iOS 17.0, *) {
            "heic"
        } else {
            "png"
        }
        var targetUrl = targetDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        while targetUrl.exists {
            targetUrl = targetDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        }
        targetDirectory.createDirectory()
        do {
            let data = if #available(iOS 17.0, *) {
                cover.heicData()
            } else {
                cover.pngData()
            }
            guard let data else { return nil }
            try data.write(to: targetUrl, options: .atomic)
        } catch {
            LogManager.logger.error("MangaManager.setMangaCover: \(error.localizedDescription)")
            return nil
        }

        // set cover in coredata
        let coverUrl = "aidoku-image:///Covers/\(targetUrl.lastPathComponent)"
        switch await CoreDataManager.shared.setCover(
            mangaId: manga.identifier,
            coverUrl: coverUrl
        ) {
            case let .saved(previousCover):
                removeManagedCoverFile(previousCover, preserving: coverUrl)
                return coverUrl
            case .failed:
                try? FileManager.default.removeItem(at: targetUrl)
                return nil
        }
    }

    /// Persist an alternate cover before removing the previous managed image.
    func setCover(manga: AidokuRunner.Manga, coverUrl: String) async -> Bool {
        let result = await CoreDataManager.shared.setCover(mangaId: manga.identifier, coverUrl: coverUrl)
        guard case let .saved(previousCover) = result else { return false }
        removeManagedCoverFile(previousCover, preserving: coverUrl)
        return true
    }

    // Cover recovery only consumes nonempty URLs; the editor needs the explicit result
    // so successfully resetting to no cover is distinguishable from a failed save.
    func resetCover(manga: AidokuRunner.Manga) async -> String? {
        guard case let .saved(cover) = await resetCoverResult(manga: manga) else { return nil }
        return cover
    }

    func resetCoverResult(manga: AidokuRunner.Manga) async -> MangaCoverResetResult {
        guard let source = await SourceManager.shared.source(for: manga.sourceKey),
              let newManga = try? await source.getMangaUpdate(
                  manga: manga,
                  needsDetails: true,
                  needsChapters: false
              ),
              !Task.isCancelled
        else { return .failed }

        let cover = newManga.cover
        let result = await CoreDataManager.shared.setCover(
            mangaId: manga.identifier,
            coverUrl: cover,
            original: true
        )
        guard case let .saved(originalCover) = result else { return .failed }
        removeManagedCoverFile(originalCover, preserving: cover)
        return .saved(cover: cover)
    }
}

// MARK: Migration
extension MangaManager {
    func migrate(
        copy: Bool,
        forceRemoveFromLibrary: Bool = false,
        fromSeries: [AidokuRunner.Manga],
        toSeries: [MangaIdentifier: AidokuRunner.Manga?],
        withChapters: [MangaIdentifier: [AidokuRunner.Chapter]] = [:],
        progressReport: (@Sendable (Float) -> Void)? = nil
    ) async {
        let newDetails = await fetchNewDetails(
            fromSeries: fromSeries,
            toSeries: toSeries,
            withChapters: withChapters,
            progressReport: { counter in
                if let progressReport {
                    progressReport(Float(counter) / Float(fromSeries.count * 2))
                }
            }
        )
        guard !Task.isCancelled else { return }

        await withTaskGroup(of: (from: AidokuRunner.Manga, to: AidokuRunner.Manga)?.self) { group in
            let batchSize = 10
            var counter = fromSeries.count

            for i in stride(from: 0, to: fromSeries.count, by: batchSize) {
                let batch = Array(fromSeries[i..<min(i + batchSize, fromSeries.count)])

                for oldManga in batch {
                    group.addTask {
                        guard
                            !Task.isCancelled,
                            let details = newDetails[oldManga.identifier]
                        else { return nil }

                        let newManga = details.0
                        let newChapters = details.1

                        return await Self.migrate(
                            copy: copy,
                            forceRemoveFromLibrary: forceRemoveFromLibrary,
                            from: oldManga,
                            to: newManga,
                            withChapters: newChapters
                        )
                    }
                }

                for await result in group {
                    counter += 1
                    if let progressReport {
                        progressReport(Float(counter) / Float(fromSeries.count * 2))
                    }
                    if let result {
                        if !copy {
                            await TrackerManager.shared.bindEnhancedTrackers(manga: result.to)
                            NotificationCenter.default.post(name: .migratedManga, object: result)
                        }
                    }
                }
            }
        }
    }

    private static func migrate(
        copy: Bool,
        forceRemoveFromLibrary: Bool,
        from oldManga: AidokuRunner.Manga,
        to newManga: AidokuRunner.Manga,
        withChapters newChapters: [AidokuRunner.Chapter],
    ) async -> (AidokuRunner.Manga, AidokuRunner.Manga)? {
        // Create/update the destination in the same transaction as its history,
        // categories and trackers so failure cannot leave a partial copy.
        let result: (from: AidokuRunner.Manga, to: AidokuRunner.Manga, addedToLibrary: Bool)? =
            await CoreDataManager.shared.container.performBackgroundTask { context in
            do {
                let addedToLibrary = try Self.migrateData(
                    copy: copy, from: oldManga, to: newManga, withChapters: newChapters,
                    database: CoreDataManager.shared, context: context
                )
                return (from: oldManga, to: newManga, addedToLibrary: addedToLibrary)
            } catch {
                context.rollback()
                LogManager.logger.error("Error migrating manga \(oldManga.key): \(error)")
                return nil
            }
        }

        guard let result else { return nil }
        if oldManga.identifier != newManga.identifier,
           let readingMode = UserDefaults.standard.string(forKey: "Reader.readingMode.\(oldManga.identifier)") {
            UserDefaults.standard.set(readingMode, forKey: "Reader.readingMode.\(newManga.identifier)")
            if !copy {
                UserDefaults.standard.removeObject(forKey: "Reader.readingMode.\(oldManga.identifier)")
            }
        }
        if copy {
            await TrackerManager.shared.bindEnhancedTrackers(manga: newManga)
            if result.addedToLibrary {
                await MainActor.run {
                    NotificationCenter.default.post(name: .addToLibrary, object: newManga.identifier)
                }
            }
            // remove old item from library
            if forceRemoveFromLibrary, oldManga.identifier != newManga.identifier {
                await shared.removeFromLibrary(mangaId: oldManga.identifier)
            } else {
                await MainActor.run {
                    NotificationCenter.default.post(name: .updateLibrary, object: nil)
                }
            }
        }

        return (result.from, result.to)
    }

    // Runs on the supplied context queue; exposed internally for isolated persistence regressions.
    static func migrateData(
        copy: Bool,
        from oldManga: AidokuRunner.Manga,
        to newManga: AidokuRunner.Manga,
        withChapters newChapters: [AidokuRunner.Chapter],
        database: CoreDataManager,
        context: NSManagedObjectContext
    ) throws -> Bool {
        // Snapshot read progress before replacing chapters or manga relationships.
        let completedProgress = database.getHistoryForManga(
            mangaId: oldManga.identifier,
            context: context
        ).filter(\.completed).map { history in
            (chapter: history.chapter?.chapter, volume: history.chapter?.volume)
        }

        var maxChapterRead = completedProgress
            .compactMap { $0.chapter }
            .max { $0.decimalValue < $1.decimalValue }?
            .floatValue

        if maxChapterRead == nil || maxChapterRead == -1 {
            // try finding max volume read instead, in case of no chapters
            maxChapterRead = completedProgress
                .compactMap { $0.volume }
                .max { $0.decimalValue < $1.decimalValue }?
                .floatValue
        }

        var addedToLibrary = false
        if copy {
            if let storedNewManga = database.getLibraryManga(
                mangaId: newManga.identifier,
                context: context
            )?.manga {
                storedNewManga.load(from: newManga)
                database.setChapters(newChapters, mangaId: newManga.identifier, context: context)
            } else {
                database.getManga(mangaId: newManga.identifier, context: context)?.load(from: newManga)
                database.addToLibrary(manga: newManga, chapters: newChapters, context: context)
                if let defaultCategory = AppSettings.library.defaultCategory.get(),
                   database.hasCategory(title: defaultCategory, context: context) {
                    database.addCategoriesToManga(
                        mangaId: newManga.identifier,
                        categories: [defaultCategory],
                        context: context
                    )
                }
                addedToLibrary = true
            }
        }
        // update manga object in library with new data
        // remove old entry if the new one already exists in library
        if !copy {
            var mangaObjectToUpdate: MangaObject?

            // new is already in library
            if newManga.identifier != oldManga.identifier, let storedNewManga = database.getManga(
                mangaId: newManga.identifier,
                context: context
            ) {
                // update the object in the library with the new details we fetched already
                mangaObjectToUpdate = storedNewManga
                if storedNewManga.libraryObject == nil,
                   let oldLibrary = database.getLibraryManga(
                       mangaId: oldManga.identifier,
                       context: context
                   ) {
                    oldLibrary.manga = storedNewManga
                }
                // remove old entry
                database.removeManga(
                    mangaId: oldManga.identifier,
                    context: context
                )
            } else {
                // get existing old object to replace data with new details
                mangaObjectToUpdate = database.getManga(
                    mangaId: oldManga.identifier,
                    context: context
                )
            }

            mangaObjectToUpdate?.load(from: newManga)
        }

        // copy categories
        if copy {
            let categories = database.getCategories(
                mangaId: oldManga.identifier,
                context: context
            )
            database.addCategoriesToManga(
                mangaId: newManga.identifier,
                categories: categories,
                context: context
            )
        }

        // remove old chapters and history
        if !copy {
            database.removeChapters(
                mangaId: oldManga.identifier,
                context: context
            )

            database.removeHistory(
                mangaId: oldManga.identifier,
                context: context
            )

            // store new chapters
            database.setChapters(
                newChapters,
                mangaId: newManga.identifier,
                context: context
            )
        }

        // mark new chapters as read
        if let maxChapterRead {
            var chaptersToMark = newChapters.filter({ $0.chapterNumber ?? Float.greatestFiniteMagnitude <= maxChapterRead })
            if chaptersToMark.isEmpty {
                // fall back to using volume numbers instead, in case the source we're migrating to uses volumes
                chaptersToMark = newChapters.filter({ $0.volumeNumber ?? Float.greatestFiniteMagnitude <= maxChapterRead })
            }
            if !chaptersToMark.isEmpty {
                database.setCompleted(
                    chapterIds: chaptersToMark.map {
                        .init(sourceKey: newManga.sourceKey, mangaKey: newManga.key, chapterKey: $0.key)
                    },
                    context: context
                )
            }
        }

        // migrate trackers
        let trackItems = database.getTracks(
            mangaId: oldManga.identifier,
            context: context
        )

        for item in trackItems {
            guard
                let trackId = item.id,
                let trackerId = item.trackerId,
                !database.hasTrack(
                    trackerId: trackerId,
                    mangaId: newManga.identifier,
                    context: context
                ),
                let tracker = TrackerManager.getTracker(id: trackerId),
                tracker.canRegister(mangaId: newManga.identifier)
            else {
                if !copy && newManga.identifier != oldManga.identifier {
                    context.delete(item)
                }
                continue
            }

            if copy {
                database.createTrack(
                    id: trackId,
                    trackerId: trackerId,
                    mangaId: newManga.identifier,
                    title: item.title,
                    context: context
                )
            } else {
                item.sourceId = newManga.sourceKey
                item.mangaId = newManga.key
            }
        }

        try context.save()

        return addedToLibrary
    }

    private func fetchNewDetails(
        fromSeries: [AidokuRunner.Manga],
        toSeries: [MangaIdentifier: AidokuRunner.Manga?],
        withChapters: [MangaIdentifier: [AidokuRunner.Chapter]],
        progressReport: (Int) -> Void
    ) async -> [MangaIdentifier: (AidokuRunner.Manga, [AidokuRunner.Chapter])] {
        await withTaskGroup(
            of: (MangaIdentifier, AidokuRunner.Manga, [AidokuRunner.Chapter])?.self,
            returning: [MangaIdentifier: (AidokuRunner.Manga, [AidokuRunner.Chapter])].self
        ) { group in
            let batchSize = 5
            var ret: [MangaIdentifier: (AidokuRunner.Manga, [AidokuRunner.Chapter])] = [:]
            var counter = 0

            for i in stride(from: 0, to: fromSeries.count, by: batchSize) {
                let batch = Array(fromSeries[i..<min(i + batchSize, fromSeries.count)])

                for oldManga in batch {
                    group.addTask {
                        guard
                            let newManga = toSeries[oldManga.identifier],
                            let newManga,
                            let source = await SourceManager.shared.source(for: newManga.sourceKey)
                        else { return nil }

                        let newChapters = withChapters[oldManga.identifier]

                        let updatedManga = try? await source.getMangaUpdate(
                            manga: newManga,
                            needsDetails: true,
                            needsChapters: newChapters == nil
                        )
                        guard !Task.isCancelled else { return nil }

                        // A caller-supplied chapter snapshot is authoritative. Otherwise a
                        // failed details request, or a response without a chapter payload,
                        // must not be converted into an empty list: migration would delete
                        // the old chapters and history. A real empty array remains valid.
                        guard newChapters != nil || updatedManga?.chapters != nil else { return nil }
                        let mangaDetails = updatedManga ?? newManga
                        let chapters = newChapters ?? updatedManga?.chapters ?? []

                        return (oldManga.identifier, mangaDetails, chapters)
                    }
                }

                // wait for all results in batch to finish before continuing
                for await result in group {
                    counter += 1
                    progressReport(counter)
                    if let result {
                        ret[result.0] = (result.1, result.2)
                    }
                }
            }

            return ret
        }
    }
}
