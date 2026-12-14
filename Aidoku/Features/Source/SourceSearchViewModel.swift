//
//  SourceSearchViewModel.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import SwiftUI
import UIKit

@MainActor
class SourceSearchViewModel: ObservableObject {
    private let source: AidokuRunner.Source

    @Published var entries: [AidokuRunner.Manga] = []
    @Published var error: Error?
    @Published var loadingInitial = true
    @Published var shouldScrollToTop = false
    @Published var bookmarkedItems: Set<String> = .init()
    @Published private(set) var canContinueLoading = false
    var waterfallContainerWidth: CGFloat = 0
    var waterfallContainerHeight: CGFloat = 0
    private(set) var preparedWaterfallCovers: PreparedWaterfallCovers?
    private var bookmarkOverrides: [String: Bool] = [:]

    private(set) var hasAppeared = false
    private(set) var hasMore = true
    private(set) var nextPage = 1

    private var currentSearch: String?
    private var searchTask: Task<(), Never>?
    private var loadMoreTask: Task<(), Never>?
    private var searchGeneration = UUID()
    private var currentFilters: [FilterValue] = []

    init(source: AidokuRunner.Source) {
        self.source = source
    }

    func onAppear(searchText: String, filters: [FilterValue]) {
        guard !hasAppeared, entries.isEmpty else { return }
        hasAppeared = true
        loadManga(searchText: searchText, filters: filters)
    }

    func waitForSearch() async {
        await searchTask?.value
    }

    func loadManga(
        searchText: String,
        filters: [FilterValue],
        delay: Bool = false,
        force: Bool = false
    ) {
        guard force || currentSearch != searchText || currentFilters != filters else { return }
        loadingInitial = true
        error = nil
        canContinueLoading = false
        preparedWaterfallCovers = AppSettings.appearance.layout.get() == .waterfall ? PreparedWaterfallCovers() : nil
        entries = []
        bookmarkedItems = []
        nextPage = 1
        hasMore = true
        currentSearch = searchText
        currentFilters = filters
        searchTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        let generation = UUID()
        searchGeneration = generation
        searchTask = Task {
            if delay {
                // delay for one second
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            do {
                // Skip a bounded number of empty opening pages so pagination
                // does not depend on displaying a cell that does not exist yet.
                for page in 1...3 {
                    let result = try await source.getSearchMangaList(
                        query: searchText,
                        page: page,
                        filters: filters
                    )
                    guard !Task.isCancelled, searchGeneration == generation else { return }
                    let bookmarks = await loadBookmarks(entries: result.entries)
                    guard !Task.isCancelled, searchGeneration == generation else { return }
                    var keys = Set<String>()
                    let firstPageEntries = result.entries.filter { keys.insert($0.key).inserted }
                    let prepared = await prepareWaterfallCovers(firstPageEntries)
                    guard !Task.isCancelled, searchGeneration == generation else { return }
                    bookmarkedItems = mergingBookmarks(bookmarkedItems.union(bookmarks))
                    hasMore = result.hasNextPage
                    preparedWaterfallCovers = prepared
                    entries = firstPageEntries
                    nextPage = page + 1
                    if !entries.isEmpty || !hasMore { break }
                }
                canContinueLoading = entries.isEmpty && hasMore
                shouldScrollToTop = true
            } catch {
                guard !Task.isCancelled, searchGeneration == generation else { return }
                self.error = error
            }
            loadingInitial = false
        }
    }

    func loadMore(searchText: String, filters: [FilterValue]) async {
        // Claim the slot before suspending, so repeated willDisplay callbacks
        // share one request instead of queueing duplicate pages.
        guard loadMoreTask == nil else {
            await loadMoreTask?.value
            return
        }
        guard currentSearch == searchText, currentFilters == filters else { return }
        canContinueLoading = false
        let generation = searchGeneration
        let initialSearch = searchTask
        let task = Task {
            var initialCount = entries.count
            defer {
                if searchGeneration == generation {
                    loadMoreTask = nil
                    canContinueLoading = hasMore && error == nil && entries.count == initialCount
                }
            }
            await initialSearch?.value
            initialCount = entries.count
            guard !Task.isCancelled, searchGeneration == generation, hasMore, error == nil else { return }
            do {
                // Some sources return an empty intermediate page. Iterate
                // rather than recursively awaiting this task itself. Bound
                // each pass so a broken hasNextPage flag cannot spin forever.
                for _ in 0..<3 {
                    let result = try await source.getSearchMangaList(
                        query: searchText,
                        page: nextPage,
                        filters: filters
                    )
                    guard !Task.isCancelled, searchGeneration == generation else { return }
                    let bookmarks = await loadBookmarks(entries: result.entries)
                    guard !Task.isCancelled, searchGeneration == generation else { return }
                    var entryKeys = Set(entries.map(\.key))
                    let newEntries = result.entries.filter { entryKeys.insert($0.key).inserted }
                    let prepared = await prepareWaterfallCovers(newEntries)
                    guard !Task.isCancelled, searchGeneration == generation else { return }
                    bookmarkedItems = mergingBookmarks(bookmarkedItems.union(bookmarks))
                    hasMore = result.hasNextPage
                    if let prepared {
                        if preparedWaterfallCovers == nil { preparedWaterfallCovers = PreparedWaterfallCovers() }
                        preparedWaterfallCovers?.merge(prepared)
                    }
                    entries += newEntries
                    nextPage += 1
                    if !newEntries.isEmpty || !hasMore { break }
                }
            } catch {
                guard !Task.isCancelled, searchGeneration == generation else { return }
                self.error = error
            }
        }
        loadMoreTask = task
        await task.value
    }

    func bookmarkDidChange(_ id: MangaIdentifier, inLibrary: Bool) {
        guard id.sourceKey == source.key else { return }
        bookmarkOverrides[id.mangaKey] = inLibrary
        if inLibrary {
            bookmarkedItems.insert(id.mangaKey)
        } else {
            bookmarkedItems.remove(id.mangaKey)
        }
    }

    func cancelLoading() {
        searchGeneration = UUID()
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
    }

    private func prepareWaterfallCovers(_ entries: [AidokuRunner.Manga]) async -> PreparedWaterfallCovers? {
        guard AppSettings.appearance.layout.get() == .waterfall else { return nil }
        let unpreparedEntries = entries.filter {
            preparedWaterfallCovers?.aspectRatio(sourceKey: source.key, url: $0.cover) == nil
        }
        let width = CoverAspectPreloader.itemWidth(
            containerWidth: waterfallContainerWidth > 0 ? waterfallContainerWidth : UIScreen.main.bounds.width,
            isLandscape: waterfallContainerHeight > 0
                ? waterfallContainerWidth > waterfallContainerHeight : CoverAspectPreloader.isLandscape
        )
        return await CoverAspectPreloader.prepare(
            urls: unpreparedEntries.map(\.cover),
            source: source,
            downsampleWidth: width
        )
    }

    private func mergingBookmarks(_ keys: Set<String>) -> Set<String> {
        var result = keys
        for (key, inLibrary) in bookmarkOverrides {
            if inLibrary {
                result.insert(key)
            } else {
                result.remove(key)
            }
        }
        return result
    }

    private func loadBookmarks(entries: [AidokuRunner.Manga]) async -> Set<String> {
        guard !entries.isEmpty else { return [] }
        let bookmarkedKeys: [String] = await CoreDataManager.shared.container.performBackgroundTask { context in
            var keys: [String] = []
            for manga in entries where CoreDataManager.shared.hasLibraryManga(
                mangaId: manga.identifier,
                context: context
            ) {
                keys.append(manga.key)
            }
            return keys
        }
        return Set(bookmarkedKeys)
    }
}
