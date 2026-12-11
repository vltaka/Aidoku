//
//  DownloadedMangaView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 7/21/25.
//

import SwiftUI
import Combine
import AidokuRunner

extension DownloadedMangaView {
    @MainActor
    class ViewModel: ObservableObject {
        @Published var manga: DownloadedMangaInfo

        @Published var chapters: [DownloadedChapterInfo] = []
        @Published var isLoading = true
        @Published var showingDeleteAllConfirmation = false
        @Published var sortAscending = true
        @Published var readingHistory: [String: (page: Int, date: Int)] = [:]

        // Non-reactive state for background management
        private var backgroundUpdateInProgress = false
        private var backgroundUpdatePending = false
        private var chapterRevision = SettingsSnapshotRevision()
        private var historyRevision = SettingsSnapshotRevision()
        private var activeHistoryLoads = 0
        private var updateDebouncer: Timer?
        private var historyUpdateDebouncer: Timer?
        private var cancellables = Set<AnyCancellable>()

        init(manga: DownloadedMangaInfo) {
            self.manga = manga
            // Load sort preference from UserDefaults
            self.sortAscending = AppSettings.flags.downloadChapterSortAscending.get()
            setupNotificationObservers()
        }
    }
}

extension DownloadedMangaView.ViewModel {
    func loadChapters() async {
        let revision = beginChapterUpdate()
        let mangaIdentifier = manga.mangaIdentifier
        isLoading = true

        let downloadedChapters = await DownloadManager.shared.getDownloadedChapters(for: mangaIdentifier)

        guard
            !Task.isCancelled,
            chapterRevision.isCurrent(revision),
            manga.mangaIdentifier == mangaIdentifier
        else { return }
        chapters = sortChapters(downloadedChapters)
        isLoading = false
    }

    func loadHistory() async {
        let revision = beginHistoryUpdate()
        let mangaIdentifier = manga.mangaIdentifier
        activeHistoryLoads += 1
        defer { activeHistoryLoads -= 1 }
        let history = await CoreDataManager.shared.getReadingHistory(mangaId: mangaIdentifier)
        guard
            !Task.isCancelled,
            historyRevision.isCurrent(revision),
            manga.mangaIdentifier == mangaIdentifier
        else { return }
        readingHistory = history
    }

    private func beginChapterUpdate() -> UInt64 {
        chapterRevision.begin()
    }

    private func beginHistoryUpdate() -> UInt64 {
        historyRevision.begin()
    }

    func toggleSortOrder() {
        sortAscending.toggle()
        AppSettings.flags.downloadChapterSortAscending.set(sortAscending)
        chapters = sortChapters(chapters)
    }

    func sortChapters(_ chapters: [DownloadedChapterInfo]) -> [DownloadedChapterInfo] {
        // Decorate once: every pair uses the same lexicographic key. Missing or
        // non-finite metadata sorts after finite values, in either operand.
        let sorted = chapters
            .map { (chapter: $0, key: Self.chapterSortKey($0)) }
            .sorted { $0.key < $1.key }
            .map { $0.chapter }
        return sortAscending ? sorted : sorted.reversed()
    }

    static func chapterSortKey(_ chapter: DownloadedChapterInfo) -> (Double, Double, Double, String, String, String) {
        let title = chapter.displayTitle
        let normalizedTitle = title.lowercased()
        return (
            chapter.chapterNumber.flatMap { $0.isFinite ? Double($0) : nil } ?? .infinity,
            chapter.volumeNumber.flatMap { $0.isFinite ? Double($0) : nil } ?? .infinity,
            extractNumberFromTitle(normalizedTitle) ?? .infinity,
            normalizedTitle,
            title,
            chapter.chapterId
        )
    }

    private static let titleNumberRegexes: [NSRegularExpression] = [
        #"(?:chapter|ch\.?|episode|ep\.?)\s*(\d+(?:\.\d+)?)"#,
        #"^(\d+(?:\.\d+)?)(?:\s|$)"#,  // Starting with number
        #"(\d+(?:\.\d+)?)$"#           // Ending with number
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    private static func extractNumberFromTitle(_ title: String) -> Double? {
        for regex in titleNumberRegexes {
            if let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
               let range = Range(match.range(at: 1), in: title) {
                let numberString = String(title[range])
                if let number = Double(numberString), number.isFinite {
                    return number
                }
            }
        }

        return nil
    }

    /// Background update that preserves scroll position and selection state
    private func performBackgroundUpdate() async {
        _ = beginChapterUpdate()
        if backgroundUpdateInProgress {
            backgroundUpdatePending = true
            return
        }
        backgroundUpdateInProgress = true
        defer { backgroundUpdateInProgress = false }

        repeat {
            backgroundUpdatePending = false
            let revision = chapterRevision.value
            let mangaIdentifier = manga.mangaIdentifier
            let newChapters = await DownloadManager.shared.getDownloadedChapters(for: mangaIdentifier)
            let updatedMangaStatus = await fetchUpdatedMangaLibraryStatus(for: mangaIdentifier)
            guard !Task.isCancelled else { return }
            guard
                chapterRevision.isCurrent(revision),
                manga.mangaIdentifier == mangaIdentifier
            else {
                if backgroundUpdatePending { continue }
                return
            }

            if updatedMangaStatus != manga.isInLibrary {
                updateMangaLibraryStatus(to: updatedMangaStatus)
            }
            updateChaptersSelectively(newChapters: newChapters)
            isLoading = false
        } while backgroundUpdatePending
    }

    /// Compare the sorted, complete snapshot, including retry state and metadata.
    func updateChaptersSelectively(newChapters: [DownloadedChapterInfo]) {
        let sortedChapters = sortChapters(newChapters)
        guard chapters != sortedChapters else { return }

        withAnimation(.easeInOut(duration: 0.25)) {
            chapters = sortedChapters
        }
    }

    /// Immediate update for user-initiated deletions
    func deleteChapter(_ chapter: DownloadedChapterInfo) {
        _ = beginChapterUpdate()
        // Optimistically update UI immediately
        withAnimation(.easeOut(duration: 0.2)) {
            chapters.removeAll { $0.id == chapter.id }
        }

        // Perform actual deletion
        Task {
            let removed = await DownloadManager.shared.delete(chapters: [
                .init(
                    sourceKey: manga.sourceId,
                    mangaKey: manga.mangaId,
                    chapterKey: chapter.chapterId
                )
            ])
            if !removed {
                await loadChapters()
            }
        }
    }

    func deleteAllChapters() {
        _ = beginChapterUpdate()
        // Optimistically clear UI immediately
        withAnimation(.easeOut(duration: 0.3)) {
            chapters.removeAll()
        }

        // Perform actual deletion
        Task {
            let removed = await DownloadManager.shared.deleteChapters(for: manga.mangaIdentifier)
            if !removed {
                await loadChapters()
            }
        }
    }

    func confirmDeleteAll() {
        showingDeleteAllConfirmation = true
    }

    /// Fetch updated library status without affecting the view
    private func fetchUpdatedMangaLibraryStatus(for mangaIdentifier: MangaIdentifier) async -> Bool {
        await withCheckedContinuation { continuation in
            CoreDataManager.shared.container.performBackgroundTask { context in
                let hasLibraryManga = CoreDataManager.shared.hasLibraryManga(
                    mangaId: mangaIdentifier,
                    context: context
                )
                continuation.resume(returning: hasLibraryManga)
            }
        }
    }

    /// Update manga library status without recreating the object
    private func updateMangaLibraryStatus(to newStatus: Bool) {
        manga = DownloadedMangaInfo(
            sourceId: manga.sourceId,
            mangaId: manga.mangaId,
            directoryMangaId: manga.directoryMangaId,
            title: manga.title,
            coverUrl: manga.coverUrl,
            totalSize: manga.totalSize,
            chapterCount: manga.chapterCount,
            isInLibrary: newStatus
        )
    }

    /// Schedule debounced background updates
    private func scheduleBackgroundUpdate() {
        _ = beginChapterUpdate()
        updateDebouncer?.invalidate()
        updateDebouncer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            Task {
                await self?.performBackgroundUpdate()
            }
        }
    }

    private func reloadHistoryIfQueryWasInvalidated() {
        guard activeHistoryLoads > 0 else { return }
        historyUpdateDebouncer?.invalidate()
        historyUpdateDebouncer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.loadHistory()
            }
        }
    }

    private func setupNotificationObservers() {
        // Immediate updates for relevant manga operations
        let immediateNotifications: [(Notification.Name, (Notification) -> Bool)] = [
            (.downloadRemoved, { [weak self] notification in
                guard
                    let id = notification.object as? ChapterIdentifier,
                    id.mangaIdentifier == self?.manga.mangaIdentifier
                else { return false }
                return true
            }),
            (.downloadsRemoved, { [weak self] notification in
                guard
                    let id = notification.object as? MangaIdentifier,
                    id == self?.manga.mangaIdentifier
                else { return false }
                return true
            })
        ]

        for (notificationName, filter) in immediateNotifications {
            NotificationCenter.default.publisher(for: notificationName)
                .sink { [weak self] notification in
                    Task { @MainActor in
                        if filter(notification) {
                            await self?.performBackgroundUpdate()
                        }
                    }
                }
                .store(in: &cancellables)
        }

        // Debounced updates for general events
        let debouncedNotifications: [(Notification.Name, (Notification) -> Bool)] = [
            (.downloadFinished, { [weak self] notification in
                guard let download = notification.object as? Download,
                      download.mangaIdentifier == self?.manga.mangaIdentifier
                else { return false }
                return true
            }),
            (.downloadFailed, { [weak self] notification in
                guard let download = notification.object as? Download,
                      download.mangaIdentifier == self?.manga.mangaIdentifier
                else { return false }
                return true
            }),
            (.downloadsQueued, { [weak self] notification in
                guard let downloads = notification.object as? [Download] else { return false }
                return downloads.contains { $0.mangaIdentifier == self?.manga.mangaIdentifier }
            }),
            (.addToLibrary, { [weak self] notification in
                guard
                    let addedMangaId = notification.object as? MangaIdentifier,
                    addedMangaId == self?.manga.mangaIdentifier
                else { return false }
                return true
            }),
            (.removeFromLibrary, { [weak self] notification in
                guard
                    let removedMangaId = notification.object as? MangaIdentifier,
                    removedMangaId == self?.manga.mangaIdentifier
                else { return false }
                return true
            })
        ]

        for (notificationName, filter) in debouncedNotifications {
            NotificationCenter.default.publisher(for: notificationName)
                .sink { [weak self] notification in
                    Task { @MainActor in
                        if filter(notification) {
                            self?.scheduleBackgroundUpdate()
                        }
                    }
                }
                .store(in: &cancellables)
        }

        // General updates that might affect this manga
        let generalNotifications: [Notification.Name] = [
            .updateLibrary, .updateHistory
        ]

        for notification in generalNotifications {
            NotificationCenter.default.publisher(for: notification)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        self?.scheduleBackgroundUpdate()
                        await self?.loadHistory()
                    }
                }
                .store(in: &cancellables)
        }

        // Decode payloads on the posting thread, but access model state only
        // after entering the main actor. Queued work must not retain the model.
        NotificationCenter.default.publisher(for: .historyAdded)
            .sink { [weak self] output in
                guard let chapters = output.object as? [ChapterIdentifier] else { return }
                Task { @MainActor [weak self] in
                    guard
                        let self,
                        chapters.contains(where: { $0.mangaIdentifier == self.manga.mangaIdentifier })
                    else { return }
                    _ = self.beginHistoryUpdate()
                    let date = Int(Date().timeIntervalSince1970)
                    for chapterId in chapters where chapterId.mangaIdentifier == self.manga.mangaIdentifier {
                        self.readingHistory[chapterId.chapterKey] = (page: -1, date: date)
                    }
                    self.reloadHistoryIfQueryWasInvalidated()
                }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .historyRemoved)
            .sink { [weak self] output in
                let chapters = output.object as? [ChapterIdentifier]
                let mangaId = output.object as? MangaIdentifier
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let chapters {
                        let matchingChapters = chapters.filter { $0.mangaIdentifier == self.manga.mangaIdentifier }
                        guard !matchingChapters.isEmpty else { return }
                        _ = self.beginHistoryUpdate()
                        for chapterId in matchingChapters {
                            self.readingHistory.removeValue(forKey: chapterId.chapterKey)
                        }
                        self.reloadHistoryIfQueryWasInvalidated()
                    } else if let mangaId, mangaId == self.manga.mangaIdentifier {
                        _ = self.beginHistoryUpdate()
                        self.readingHistory = [:]
                        self.reloadHistoryIfQueryWasInvalidated()
                    }
                }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .historySet)
            .sink { [weak self] output in
                guard let item = output.object as? (chapterId: ChapterIdentifier, page: Int) else { return }
                Task { @MainActor [weak self] in
                    guard
                        let self,
                        item.chapterId.mangaIdentifier == self.manga.mangaIdentifier
                    else { return }
                    _ = self.beginHistoryUpdate()
                    if self.readingHistory[item.chapterId.chapterKey]?.page != -1 {
                        self.readingHistory[item.chapterId.chapterKey] = (
                            page: item.page,
                            date: Int(Date().timeIntervalSince1970)
                        )
                    }
                    self.reloadHistoryIfQueryWasInvalidated()
                }
            }
            .store(in: &cancellables)
    }
}
