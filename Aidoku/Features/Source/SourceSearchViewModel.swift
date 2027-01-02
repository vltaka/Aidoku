//
//  SourceSearchViewModel.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import SwiftUI

@MainActor
class SourceSearchViewModel: ObservableObject {
    private let source: AidokuRunner.Source

    @Published var entries: [AidokuRunner.Manga] = []
    /// First-page failure. The caller shows this full-screen and
    /// clears the list, so page failures must not go here.
    @Published var error: Error?
    /// A later page failed; `entries` still holds everything
    /// loaded so far and the same page can be retried with
    /// `loadMore`/`retryLoadMore`. The caller should surface
    /// this without clearing the list.
    @Published var loadMoreError: Error?
    @Published var loadingInitial = true
    @Published var shouldScrollToTop = false
    @Published var bookmarkedItems: Set<String> = .init()

    private(set) var hasAppeared = false
    // search-overlay mode: an empty query shows nothing instead
    // of auto-searching the whole catalogue; typing starts it
    var requiresQuery = false
    private(set) var hasMore = true
    private(set) var nextPage = 1

    private var currentSearch: String = "_"
    private var currentFilters: [FilterValue] = []
    private var searchTask: Task<(), Never>?
    private var loadMoreTask: Task<(), Never>?

    /// Bumped on every accepted new search. A task from an older
    /// generation must not touch entries, errors or loading
    /// state: cancellation alone is not enough because a source
    /// call queued on the source's serial queue may ignore it
    /// and return long after a newer search started.
    private var generation = 0
    /// True once a first page has landed for the current
    /// generation; loadMore is meaningless before that (it would
    /// fetch page 1 again or append to the previous search).
    private var hasLoadedFirstPage = false
    /// In-flight loadMore token, set synchronously before any
    /// await so concurrent calls cannot fetch the same page
    /// twice or advance nextPage twice.
    private var loadMoreToken: UUID?

    /// The one source request currently queued/running, kept so
    /// a retry after a UI timeout re-waits on the same request
    /// instead of queueing a duplicate behind it on the
    /// source's serial queue (same approach as
    /// MangaListViewController). The timeout only gives up
    /// waiting; if the request lands later and its generation
    /// is still current, its result is applied then.
    private struct RequestKey: Equatable {
        let query: String
        let page: Int
        let filters: [FilterValue]
    }
    private var inFlightRequest: (id: UUID, key: RequestKey, task: Task<AidokuRunner.MangaPageResult, Error>)?
    private static let loadTimeoutSeconds: UInt64 = 20
    /// Consecutive pages with no new entries (empty, or all
    /// duplicates) to walk past in one go before giving up for
    /// now; hasMore stays set so a later loadMore continues.
    private static let maxEmptyPages = 10

    init(source: AidokuRunner.Source) {
        self.source = source
    }

    func onAppear(searchText: String, filters: [FilterValue]) {
        guard !hasAppeared, entries.isEmpty else { return }
        hasAppeared = true
        loadManga(searchText: searchText, filters: filters)
    }

    /// Stop the current search because its page is gone:
    /// bumping the generation keeps a queued source call
    /// from applying (or walking further empty pages) after
    /// the page was popped; the task itself retains this
    /// view model, so without this it ran to completion
    /// behind whatever page came next
    func cancelSearch() {
        generation += 1
        searchTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreToken = nil
        loadingInitial = false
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
        // search the trimmed query; loadMore trims the same
        // way so its stale-caller check still matches, and
        // a whitespace-only box is the empty query
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresQuery && searchText.isEmpty {
            generation += 1
            searchTask?.cancel()
            loadMoreTask?.cancel()
            loadMoreToken = nil
            currentSearch = searchText
            currentFilters = filters
            entries = []
            error = nil
            loadMoreError = nil
            hasMore = false
            hasLoadedFirstPage = false
            nextPage = 1
            loadingInitial = false
            return
        }
        guard force || currentSearch != searchText || currentFilters != filters else { return }

        // Retrying (or re-confirming) the exact search whose
        // first-page request is still queued in the source:
        // re-wait on that request under the same generation
        // instead of queueing a second one behind it.
        let firstPageKey = RequestKey(query: searchText, page: 1, filters: filters)
        let isRetryOfInFlight = force
            && searchText == currentSearch
            && filters == currentFilters
            && !hasLoadedFirstPage
            && inFlightRequest?.key == firstPageKey

        if !isRetryOfInFlight {
            generation += 1
            nextPage = 1
            hasLoadedFirstPage = false
            hasMore = true
        }
        let gen = generation
        currentSearch = searchText
        currentFilters = filters
        error = nil
        loadMoreError = nil
        if entries.isEmpty {
            loadingInitial = true
        }
        searchTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreToken = nil
        searchTask = Task {
            if delay {
                // delay for one second
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled, gen == generation else { return }
            await fetchFirstPage(searchText: searchText, filters: filters, generation: gen)
        }
    }

    /// Fetch page 1, walking past empty pages (an empty first
    /// page with hasNextPage would otherwise show nothing and
    /// never trigger loadMore, since there is no last cell to
    /// display). Duplicate entries within/across these pages
    /// are dropped: duplicates shrink the displayed row count
    /// below entries.count, so the caller's last-row trigger
    /// would never fire and pagination would stall.
    private func fetchFirstPage(searchText: String, filters: [FilterValue], generation gen: Int) async {
        var collected: [AidokuRunner.Manga] = []
        var seen = Set<Int>()
        var page = 1
        var emptyPages = 0
        while true {
            do {
                let result = try await fetchPage(
                    query: searchText,
                    page: page,
                    filters: filters,
                    generation: gen,
                    isFirstPage: true
                ) { [weak self] in
                    guard let self, gen == generation, !hasLoadedFirstPage else { return }
                    error = nil
                    loadingInitial = entries.isEmpty
                    Task {
                        await self.fetchFirstPage(searchText: searchText, filters: filters, generation: gen)
                    }
                }
                guard gen == generation, !Task.isCancelled else { return }
                let newEntries = result.entries.filter { seen.insert($0.hashValue).inserted }
                collected += newEntries
                page += 1
                if !collected.isEmpty || !result.hasNextPage {
                    await applyFirstPage(
                        entries: collected,
                        hasMore: result.hasNextPage,
                        nextPage: page,
                        generation: gen
                    )
                    return
                }
                emptyPages += 1
                if emptyPages >= Self.maxEmptyPages {
                    await applyFirstPage(
                        entries: collected,
                        hasMore: result.hasNextPage,
                        nextPage: page,
                        generation: gen
                    )
                    // collected is empty and hasMore is set, so
                    // there is no last cell to trigger loadMore
                    // and no error to retry from: the page was
                    // a dead end. Surface the load-more retry
                    // bar instead — its button continues from
                    // nextPage rather than starting over
                    if gen == generation {
                        loadMoreError = SourceError.message("连续多页没有新内容")
                    }
                    return
                }
            } catch {
                guard gen == generation, !Task.isCancelled else { return }
                // timeout: fetchPage already arranged for a late
                // landing to be applied; just stop the skeleton
                // and offer retry through `error`
                self.error = error
                loadingInitial = false
                return
            }
        }
    }

    private func applyFirstPage(
        entries newEntries: [AidokuRunner.Manga],
        hasMore newHasMore: Bool,
        nextPage newNextPage: Int,
        generation gen: Int
    ) async {
        let bookmarks = await bookmarkKeys(entries: newEntries)
        guard gen == generation else { return }
        // replace, not union: entries was just replaced, and
        // unioning kept bookmarks from the previous search
        // (including ones removed in the library since)
        bookmarkedItems = bookmarks
        hasMore = newHasMore
        entries = newEntries
        nextPage = newNextPage
        hasLoadedFirstPage = true
        error = nil
        loadMoreError = nil
        loadingInitial = false
        shouldScrollToTop = true
    }

    /// Retry the page that failed (or timed out). Same as
    /// loadMore: nextPage was not advanced on failure, so this
    /// re-fetches exactly that page, re-waiting on the queued
    /// request if it is still in flight after a timeout.
    func retryLoadMore(searchText: String, filters: [FilterValue]) async {
        await loadMore(searchText: searchText, filters: filters)
    }

    func loadMore(searchText: String, filters: [FilterValue]) async {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        // stale caller (previous query/filters) or a page fetch
        // already in flight: never fetch the same page twice
        guard searchText == currentSearch, filters == currentFilters else { return }
        guard loadMoreToken == nil else { return }
        let token = UUID()
        loadMoreToken = token
        let gen = generation
        let task = Task {
            await performLoadMore(searchText: searchText, filters: filters, generation: gen)
            if loadMoreToken == token {
                loadMoreToken = nil
            }
        }
        loadMoreTask = task
        await task.value
    }

    private func performLoadMore(searchText: String, filters: [FilterValue], generation gen: Int) async {
        // wait for the first page of this generation; a newer
        // search starting meanwhile invalidates this call
        await searchTask?.value
        guard gen == generation, !Task.isCancelled else { return }
        guard hasLoadedFirstPage, hasMore else { return }
        loadMoreError = nil

        // Walk pages iteratively until one adds new entries.
        // The old code recursed into loadMore from inside the
        // loadMore task, which first awaited that very task:
        // an empty page with hasNextPage deadlocked forever.
        // Pages that are empty or entirely duplicates are
        // walked past the same way, otherwise the last-row
        // trigger never fires again and pagination stalls.
        var emptyPages = 0
        while hasMore {
            let page = nextPage
            do {
                let result = try await fetchPage(
                    query: searchText,
                    page: page,
                    filters: filters,
                    generation: gen,
                    isFirstPage: false
                ) { [weak self] in
                    guard let self, gen == generation, hasLoadedFirstPage, nextPage == page else { return }
                    Task {
                        await self.loadMore(searchText: searchText, filters: filters)
                    }
                }
                guard gen == generation, !Task.isCancelled else { return }
                // another path (late landing) already applied
                // this page; do not append or advance again
                guard nextPage == page else { return }

                var hashValues = Set(entries.map { $0.hashValue })
                let newEntries = result.entries.filter { hashValues.insert($0.hashValue).inserted }
                let bookmarks = await bookmarkKeys(entries: newEntries)
                guard gen == generation, nextPage == page else { return }
                bookmarkedItems.formUnion(bookmarks)
                entries += newEntries
                hasMore = result.hasNextPage
                nextPage = page + 1
                loadMoreError = nil

                if !newEntries.isEmpty || !hasMore {
                    return
                }
                emptyPages += 1
                if emptyPages >= Self.maxEmptyPages {
                    // giving up for now with hasMore still set:
                    // the last cell is already on screen, so
                    // willDisplay will not fire again to
                    // continue. The retry bar is the way on —
                    // it re-enters loadMore at nextPage
                    loadMoreError = SourceError.message("连续多页没有新内容")
                    return
                }
            } catch {
                guard gen == generation, !Task.isCancelled else { return }
                // keep everything already loaded; only this page
                // failed, and nextPage still points at it so
                // loadMore/retryLoadMore retries the same page
                loadMoreError = error
                return
            }
        }
    }

    /// One source request with a 20s UI timeout. On timeout the
    /// request keeps running in the source queue; `onLateLanding`
    /// runs if it eventually succeeds while this generation is
    /// still current and nobody else consumed the request.
    private func fetchPage(
        query: String,
        page: Int,
        filters: [FilterValue],
        generation gen: Int,
        isFirstPage: Bool,
        onLateLanding: @escaping () -> Void = {}
    ) async throws -> AidokuRunner.MangaPageResult {
        let key = RequestKey(query: query, page: page, filters: filters)
        let request: (id: UUID, key: RequestKey, task: Task<AidokuRunner.MangaPageResult, Error>)
        if let inFlightRequest, inFlightRequest.key == key {
            request = inFlightRequest
        } else {
            let source = self.source
            request = (
                id: UUID(),
                key: key,
                task: Task {
                    try await source.getSearchMangaList(query: query, page: page, filters: filters)
                }
            )
            inFlightRequest = request
        }

        do {
            let result = try await Self.withTimeout(seconds: Self.loadTimeoutSeconds) {
                try await request.task.value
            }
            if inFlightRequest?.id == request.id {
                inFlightRequest = nil
            }
            return result
        } catch is LoadTimeoutError {
            Task { [weak self] in
                do {
                    _ = try await request.task.value
                    guard let self, gen == generation, inFlightRequest?.id == request.id else { return }
                    onLateLanding()
                } catch {
                    guard let self, inFlightRequest?.id == request.id else { return }
                    inFlightRequest = nil
                    guard gen == generation else { return }
                    if isFirstPage {
                        if !hasLoadedFirstPage {
                            self.error = error
                            loadingInitial = false
                        }
                    } else {
                        loadMoreError = error
                    }
                }
            }
            throw SourceError.message("请求超时，源可能还在排队")
        } catch {
            if inFlightRequest?.id == request.id {
                inFlightRequest = nil
            }
            throw error
        }
    }

    private func bookmarkKeys(entries: [AidokuRunner.Manga]) async -> Set<String> {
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

    private struct LoadTimeoutError: Error {}

    /// Race the operation against a deadline without a task
    /// group: a group would still wait for the losing child,
    /// and a source call stuck in its serial queue does not
    /// respond to cancellation, so the timeout would never fire.
    private nonisolated static func withTimeout<T>(
        seconds: UInt64,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let box = ResumeOnce(continuation)
            Task {
                do {
                    box.resume(.success(try await operation()))
                } catch {
                    box.resume(.failure(error))
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                box.resume(.failure(LoadTimeoutError()))
            }
        }
    }

    private final class ResumeOnce<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<T, Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }
    }
}
