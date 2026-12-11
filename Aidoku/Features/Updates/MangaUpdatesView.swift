//
//  MangaUpdatesView.swift
//  Aidoku (iOS)
//
//  Created by axiel7 on 09/02/2024.
//

import AidokuRunner
import Combine
import SwiftUI

@MainActor
struct MangaUpdatesView: View {
    struct UpdateSection: Hashable {
        let day: Int
        var items: [Item]
    }
    struct Item: Hashable {
        let mangaId: MangaIdentifier
        var updates: [UpdateInfo]
    }
    struct UpdateInfo: Identifiable, Hashable, Sendable {
        var id: ChapterIdentifier { chapterIdentifier }
        let chapterIdentifier: ChapterIdentifier
        let date: Date
        let manga: AidokuRunner.Manga
        let chapterTitle: String?
        var viewed: Bool
    }

    enum PageLoadResult: Sendable {
        case success(updates: [UpdateInfo], cursor: MangaUpdatesCursor?, fetchedCount: Int)
        case failure(String)
    }

    private let limit = 25

    @State private var entries: [UpdateSection] = []
    @State private var viewedChapterIds: Set<ChapterIdentifier> = []
    @State private var cursor: MangaUpdatesCursor?
    @State private var generation = UUID()
    @State private var deletionTask: Task<Bool, Never>?
    @State private var deleting = false
    @State private var errorMessage: String?
    @State private var loadingMore = false
    @State private var reachedEnd = false
    @State private var hasNoUpdates = false
    @State private var loadingTask: Task<(), Never>?

    @EnvironmentObject private var path: NavigationCoordinator

    var body: some View {
        Group {
            List {
                listItemsWithSections

                if !reachedEnd {
                    loadingView
                        .onAppear {
                            startLoading()
                        }
                } else if loadingMore {
                    loadingView
                }
            }
            .listStyle(.plain)
            .overlay {
                if hasNoUpdates {
                    VStack(alignment: .center) {
                        Spacer()
                        Text(NSLocalizedString("NO_UPDATES"))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(NSLocalizedString("MANGA_UPDATES"))
        .task {
            await reloadAfterDeletion()
        }
        .onDisappear {
            loadingTask?.cancel()
            generation = UUID()
            loadingMore = false
        }
        .refreshable {
            await reloadAfterDeletion()
            await loadingTask?.value
        }
        .alert(NSLocalizedString("ERROR"), isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button(NSLocalizedString("OK"), role: .cancel) { }
        } message: {
            Text(errorMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .mangaUpdatesViewed).receive(on: DispatchQueue.main)) { notification in
            guard let objects = notification.object as? [MangaUpdateItem] else { return }
            Self.applyViewedNotification(objects, to: &entries, viewedChapterIds: &viewedChapterIds)
        }
    }

    var listItemsWithSections: some View {
        ForEach(entries, id: \.day) { entry in
            Section {
                let items = entry.items
                ForEach(items, id: \.mangaId) { item in
                    let updates = item.updates
                    if let update = updates.first {
                        NavigationLink(
                            destination: MangaView(manga: update.manga, path: path)
                                .onAppear {
                                    setOpened(manga: update.manga)
                                }
                        ) {
                            MangaUpdateItemView(updates: updates)
                        }
                        .offsetListSeparator()
                        .id(item.mangaId)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                removeUpdateItem(item: item, day: entry.day)
                            } label: {
                                Label(NSLocalizedString("DELETE"), systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                Text(Date.makeRelativeDate(days: entry.day))
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
            }
            .listRowSeparator(.hidden)
        }
    }

    var loadingView: some View {
        HStack {
            Spacer()
            ProgressView()
                .id(UUID()) // fixes progress view being invisible
            Spacer()
        }
        .listRowSeparator(.hidden)
    }
}

extension MangaUpdatesView {
    // A refresh can resume after the deletion observer already started another
    // generation. It must not clear that generation's deletion/loading gates.
    private func reloadAfterDeletion() async {
        let requestGeneration = generation
        guard await Self.waitForDeletion(
            deletionTask, requestGeneration: requestGeneration, currentGeneration: { generation }
        ), !Task.isCancelled, generation == requestGeneration else { return }
        deletionTask = nil
        deleting = false
        reload()
    }

    static func waitForDeletion(
        _ task: Task<Bool, Never>?,
        requestGeneration: UUID,
        currentGeneration: () -> UUID
    ) async -> Bool {
        if let task { _ = await task.value }
        return !Task.isCancelled && currentGeneration() == requestGeneration
    }

    static func applyViewedNotification(
        _ objects: [MangaUpdateItem],
        to entries: inout [UpdateSection],
        viewedChapterIds: inout Set<ChapterIdentifier>
    ) {
        // A queued notification describes only the rows that were saved, not
        // chapters added to the same manga after that save.
        viewedChapterIds.formUnion(objects.filter(\.viewed).map(\.chapterId))
        for section in entries.indices {
            for item in entries[section].items.indices {
                entries[section].items[item].updates = applyingViewedNotifications(
                    to: entries[section].items[item].updates, viewedChapterIds: viewedChapterIds
                )
            }
        }
    }

    nonisolated static func applyingViewedNotifications(
        to updates: [UpdateInfo], viewedChapterIds: Set<ChapterIdentifier>
    ) -> [UpdateInfo] {
        updates.map { update in
            var update = update
            update.viewed = update.viewed || viewedChapterIds.contains(update.chapterIdentifier)
            return update
        }
    }

    nonisolated static func fetchPage(
        database: CoreDataManager,
        limit: Int,
        after cursor: MangaUpdatesCursor?
    ) async -> PageLoadResult {
        // Keep this closure nonthrowing so it uses the project's async wrapper
        // on every SDK. Only immutable, Sendable snapshots cross its queue.
        await database.container.performBackgroundTask { context -> PageLoadResult in
            do {
                let rows = try database.getRecentMangaUpdates(limit: limit, after: cursor, context: context)
                let updates = rows.compactMap { row -> UpdateInfo? in
                    guard let manga = database.getManga(
                        mangaId: row.identifier.mangaIdentifier, context: context
                    ) else { return nil }
                    return UpdateInfo(
                        chapterIdentifier: row.identifier,
                        date: row.date ?? .distantPast, manga: manga.toNewManga(),
                        chapterTitle: row.chapter?.toChapter().makeTitle(), viewed: row.viewed
                    )
                }
                return .success(updates: updates, cursor: rows.last.map(MangaUpdatesCursor.init), fetchedCount: rows.count)
            } catch {
                return .failure(error.localizedDescription)
            }
        }
    }

    private func reload() {
        loadingTask?.cancel()
        generation = UUID()
        cursor = nil
        entries = []
        reachedEnd = false
        hasNoUpdates = false
        loadingMore = false
        startLoading()
    }

    private func startLoading() {
        guard !loadingMore, !reachedEnd, !deleting else { return }
        loadingMore = true
        let requestGeneration = generation
        loadingTask = Task {
            await loadNewEntries(generation: requestGeneration)
        }
    }

    private func loadNewEntries(generation requestGeneration: UUID) async {
        // Advance by fetched rows even if an orphaned row cannot be displayed.
        // Continue past an entire orphaned page instead of ending pagination early.
        var newUpdates: [UpdateInfo] = []
        repeat {
            let page = await Self.fetchPage(database: .shared, limit: limit, after: cursor)
            guard !Task.isCancelled, generation == requestGeneration else { return }
            switch page {
                case let .success(updates, nextCursor, fetchedCount):
                    // A viewed notification may arrive while this page is in flight.
                    newUpdates = Self.applyingViewedNotifications(to: updates, viewedChapterIds: viewedChapterIds)
                    cursor = nextCursor
                    reachedEnd = fetchedCount < limit
                case let .failure(message):
                    loadingMore = false
                    reachedEnd = true
                    errorMessage = message
                    return
            }
        } while newUpdates.isEmpty && !reachedEnd

        var seen = Set(entries.flatMap(\.items).flatMap(\.updates).map(\.chapterIdentifier))
        var updatesDict: [Int: [MangaIdentifier: [UpdateInfo]]] = entries.reduce(into: [:]) { result, section in
            result[section.day] = section.items.reduce(into: [:]) { $0[$1.mangaId] = $1.updates }
        }
        for info in newUpdates where seen.insert(info.chapterIdentifier).inserted {
            let day = Calendar.autoupdatingCurrent.dateComponents(
                [.day], from: info.date, to: Date.endOfDay()
            ).day ?? 0
            updatesDict[day, default: [:]][info.manga.identifier, default: []].append(info)
        }
        let newEntries: [UpdateSection] = updatesDict.map { day, mangaUpdates in
            UpdateSection(day: day, items: mangaUpdates.map { mangaId, updates in
                Item(mangaId: mangaId, updates: updates.sorted { $0.date > $1.date })
            }.sorted { ($0.updates.first?.date ?? .distantPast) > ($1.updates.first?.date ?? .distantPast) })
        }.sorted { $0.day < $1.day }
        withAnimation {
            entries = newEntries
            loadingMore = false
            hasNoUpdates = newEntries.isEmpty && reachedEnd
        }
    }

    private func setOpened(manga: AidokuRunner.Manga) {
        if !AppSettings.general.incognitoMode.get() {
            Task {
                await CoreDataManager.shared.setOpened(mangaId: manga.identifier)
                NotificationCenter.default.post(name: .updateLibrary, object: nil)
            }
        }
    }

    private func removeUpdateItem(item: Item, day: Int) {
        guard !deleting else { return }
        loadingTask?.cancel()
        generation = UUID()
        loadingMore = false
        deleting = true
        let requestGeneration = generation
        let updates = item.updates.map(\.chapterIdentifier)
        let task = Task {
            await CoreDataManager.shared.container.performBackgroundTask { context in
                do {
                    try CoreDataManager.shared.removeMangaUpdates(updates: updates, context: context)
                    try context.save()
                    return true
                } catch {
                    context.rollback()
                    LogManager.logger.error("MangaUpdatesView.removeUpdateItem: \(error)")
                    return false
                }
            }
        }
        deletionTask = task
        Task {
            let saved = await task.value
            guard generation == requestGeneration else { return }
            deletionTask = nil
            deleting = false
            if saved {
                reload()
            } else {
                errorMessage = NSLocalizedString("ERROR")
                // Keep the committed list; allow paging to resume after the failed deletion.
                startLoading()
            }
        }
    }
}
