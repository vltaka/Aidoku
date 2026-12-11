//
//  DownloadsView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 7/21/25.
//

import SwiftUI
import Combine

struct SettingsSnapshotRevision {
    private(set) var value: UInt64 = 0

    mutating func begin() -> UInt64 {
        value &+= 1
        return value
    }

    func isCurrent(_ revision: UInt64) -> Bool {
        value == revision
    }
}

extension DownloadsView {
    @MainActor
    class ViewModel: ObservableObject {
        @Published var downloadedManga: [DownloadedMangaInfo] = []
        @Published var isLoading = true
        @Published var totalSize: String = ""
        @Published var totalCount = 0
        @Published var showingDeleteAllConfirmation = false
        @Published var showingMigrateNotice = false

        // Non-reactive state for background updates
        private var backgroundUpdateInProgress = false
        private var backgroundUpdatePending = false
        private var updateRevision = SettingsSnapshotRevision()
        private var updateDebouncer: Timer?
        private var cancellables = Set<AnyCancellable>()

        init() {
            setupNotificationObservers()
        }
    }
}

extension DownloadsView.ViewModel {
    // Group manga by source for sectioned display
    var groupedManga: [(sourceId: String, source: String, manga: [DownloadedMangaInfo])] {
        let grouped = Dictionary(grouping: downloadedManga) { $0.sourceId }
        return grouped
            .sorted { $0.key < $1.key }
            .map { (sourceId: $0.key, source: getSourceDisplayName($0.key), manga: $0.value) }
    }

    func loadDownloadedManga() async {
        let revision = beginUpdate()
        withAnimation(.easeInOut(duration: 0.2)) {
            isLoading = true
        }

        let manga = await DownloadManager.shared.getAllDownloadedManga()
        let formattedSize = await DownloadManager.shared.getFormattedTotalDownloadedSize()
        let shouldMigrate = await DownloadManager.shared.checkForOldMetadata()

        guard !Task.isCancelled, updateRevision.isCurrent(revision) else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            downloadedManga = manga
            totalSize = formattedSize
            totalCount = manga.count
            isLoading = false
            showingMigrateNotice = shouldMigrate
        }
    }

    private func beginUpdate() -> UInt64 {
        updateRevision.begin()
    }

    /// Background update that preserves user navigation and minimizes UI disruption
    private func performBackgroundUpdate() async {
        _ = beginUpdate()
        if backgroundUpdateInProgress {
            backgroundUpdatePending = true
            return
        }
        backgroundUpdateInProgress = true
        defer { backgroundUpdateInProgress = false }

        repeat {
            backgroundUpdatePending = false
            let revision = updateRevision.value
            let newManga = await DownloadManager.shared.getAllDownloadedManga()
            let newFormattedSize = await DownloadManager.shared.getFormattedTotalDownloadedSize()
            guard !Task.isCancelled else { return }
            guard updateRevision.isCurrent(revision) else {
                if backgroundUpdatePending { continue }
                return
            }

            updateDataSelectively(
                newManga: newManga,
                newTotalSize: newFormattedSize
            )
            isLoading = false
        } while backgroundUpdatePending
    }

    /// Update totals and the complete display/navigation snapshot together.
    func updateDataSelectively(newManga: [DownloadedMangaInfo], newTotalSize: String) {
        totalSize = newTotalSize
        totalCount = newManga.count

        guard downloadedManga != newManga else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            downloadedManga = newManga
        }
    }

    /// Debounced update to prevent excessive refreshes
    private func scheduleBackgroundUpdate() {
        _ = beginUpdate()
        updateDebouncer?.invalidate()
        updateDebouncer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            Task {
                await self?.performBackgroundUpdate()
            }
        }
    }

    private func setupNotificationObservers() {
        // High-priority updates that need immediate response
        let immediateUpdateNotifications: [Notification.Name] = [
            .downloadRemoved,
            .downloadsRemoved
        ]

        for notification in immediateUpdateNotifications {
            NotificationCenter.default.publisher(for: notification)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        await self?.performBackgroundUpdate()
                    }
                }
                .store(in: &cancellables)
        }

        // Low-priority updates that can be debounced
        let debouncedUpdateNotifications: [Notification.Name] = [
            .downloadFinished,
            .downloadFailed,
            .downloadsCancelled,
            .downloadsQueued,
            .downloadsPaused,
            .downloadsResumed,
            .addToLibrary,
            .removeFromLibrary,
            .updateLibrary,
            .updateHistory
        ]

        for notification in debouncedUpdateNotifications {
            NotificationCenter.default.publisher(for: notification)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        self?.scheduleBackgroundUpdate()
                    }
                }
                .store(in: &cancellables)
        }
    }

    private func getSourceDisplayName(_ sourceKey: String) -> String {
        if let source = SourceManager.shared.store.source(for: sourceKey) {
            source.name
        } else {
            sourceKey
        }
    }

    func deleteAllChapters() {
        _ = beginUpdate()
        // clear manga in ui
        withAnimation(.easeOut(duration: 0.3)) {
            downloadedManga = []
        }

        Task {
            let removed = await DownloadManager.shared.deleteAll()
            if !removed {
                await loadDownloadedManga()
            }
        }
    }

    func delete(manga: DownloadedMangaInfo) {
        _ = beginUpdate()
        if let index = downloadedManga.firstIndex(of: manga) {
            downloadedManga.remove(at: index)
        }

        Task {
            let removed = await DownloadManager.shared.deleteChapters(for: manga.mangaIdentifier)
            if !removed {
                await loadDownloadedManga()
            }
        }
    }

    func confirmDeleteAll() {
        showingDeleteAllConfirmation = true
    }

    func migrate() {
        UIApplication.shared.appDelegate?.showLoadingIndicator()
        Task {
            await DownloadManager.shared.migrateOldMetadata()
            await loadDownloadedManga()
            await UIApplication.shared.appDelegate?.hideLoadingIndicator()
        }
    }
}
