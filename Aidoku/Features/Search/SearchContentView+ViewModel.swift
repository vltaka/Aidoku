//
//  SearchContentView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 11/14/25.
//

import AidokuRunner
import SwiftUI

/// Shared search-history storage ("Search.history"), used by the
/// aggregate search and the browse page's current-source search so
/// both show and record the same recent searches.
enum SearchHistoryStore {
    static let maxEntries = 20
    private static let key = "Search.history"

    static func load() -> [String] {
        // normalise on the way out: entries recorded before
        // trimming/deduping existed (or by another writer)
        // must not show as blank/spaced rows, duplicate
        // ForEach identities, or an over-cap list
        let raw = UserDefaults.standard.stringArray(forKey: key) ?? []
        var seen = Set<String>()
        var entries: [String] = []
        for item in raw.reversed() {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            entries.append(trimmed)
        }
        return Array(entries.reversed().suffix(maxEntries))
    }

    /// Move/insert the query to the newest end; returns the updated
    /// history.
    @discardableResult
    static func record(_ query: String) -> [String] {
        var history = load()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // incognito pauses history recording, search included;
        // existing entries are left alone, just not added to
        guard !query.isEmpty, !AppSettings.general.incognitoMode.get() else {
            return history
        }
        if let index = history.firstIndex(of: query) {
            history.remove(at: index)
        }
        history.append(query)
        if history.count > maxEntries {
            history.removeFirst(history.count - maxEntries)
        }
        UserDefaults.standard.set(history, forKey: key)
        return history
    }

    @discardableResult
    static func remove(_ item: String) -> [String] {
        var history = load()
        let item = item.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = history.firstIndex(of: item) {
            history.remove(at: index)
            UserDefaults.standard.set(history, forKey: key)
        }
        return history
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

extension SearchContentView {
    @MainActor
    class ViewModel: ObservableObject {
        struct SearchResult: Identifiable, Equatable {
            let source: AidokuRunner.Source
            let result: AidokuRunner.MangaPageResult

            var id: String { source.id }

            static func == (lhs: SearchResult, rhs: SearchResult) -> Bool {
                lhs.id == rhs.id
            }
        }

        var sources: [AidokuRunner.Source] = []
        var filters: [FilterValue] = []
        // per-source search filters, applied when searching a single
        // source (aggregate search scope); empty for aggregate scope
        var searchFilters: [FilterValue] = []

        @Published var results: [SearchResult] = []
        @Published var history: [String] = []
        @Published var isLoading: Bool = false
        /// Sources that failed (error or per-source timeout) in
        /// the current search, so failure is distinguishable
        /// from a source simply returning no entries. The
        /// caller should surface this with a retry affordance
        /// (`retrySearch()`, or committing the same query again
        /// via search(query:delay:false) also re-runs).
        @Published var failedSources: [AidokuRunner.Source] = []
        /// Every attempted source failed and nothing came back:
        /// this is a failure state, not "no results".
        @Published var lastSearchAllFailed: Bool = false

        var hasSearchFailure: Bool {
            !failedSources.isEmpty
        }

        /// Query the current results/fetch belong to.
        private var searchQuery: String = ""
        /// Latest query the box asked for, including one still
        /// debouncing. Deleting back to an earlier query must
        /// invalidate a pending different query even when that
        /// earlier query is already `searchQuery`.
        private var requestedQuery: String = ""
        /// Query whose results are currently in `results` and
        /// fully fetched; deleting back to it can restore
        /// instantly instead of showing the pending query's
        /// results under the restored text.
        private var completedQuery: String?
        private var pendingQuery: String?
        /// Generation of the fetch currently running, if any.
        /// An older fetch finishing must not clear this (or
        /// isLoading) out from under a newer fetch.
        private var activeGeneration: Int?
        private var fetchInProgress: Bool {
            activeGeneration != nil
        }
        /// Bumped on every new search intent. Tasks from older
        /// generations must not append results, record failures
        /// or touch isLoading: cancellation alone is not
        /// enough because source calls queued on a source's
        /// serial queue may ignore it.
        private var generation = 0
        private var attemptedSourceKeys: Set<String> = []
        private var searchTask: Task<Void, Never>?

        private static let perSourceTimeoutSeconds: UInt64 = 20

        private enum SourceOutcome {
            case success(AidokuRunner.MangaPageResult)
            case failure
        }

        var resultsIsEmpty: Bool {
            !results.contains(where: { !$0.result.entries.isEmpty })
        }

        init() {
            history = SearchHistoryStore.load()
        }
    }
}

extension SearchContentView.ViewModel {
    func search(query: String, delay: Bool) {
        // trim the query actually searched/recorded, never
        // the search box text itself (that would eat the
        // space while typing the next word); a
        // whitespace-only box is the empty query, which
        // sends no request
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousRequestedQuery = requestedQuery
        requestedQuery = query

        if !delay {
            updateHistory(query: query)
        }

        if query.isEmpty {
            generation += 1
            searchTask?.cancel()
            pendingQuery = nil
            searchQuery = ""
            completedQuery = nil
            results = []
            failedSources = []
            attemptedSourceKeys = []
            lastSearchAllFailed = false
            isLoading = false
            return
        }

        if query == previousRequestedQuery {
            // same intent as last time: don't restart a pending
            // or running search, and don't re-run a completed
            // one — except committing (delay == false) after a
            // failure is the in-place retry, and committing a
            // still-debouncing query runs it now
            if pendingQuery == query {
                if delay {
                    return
                }
            } else if fetchInProgress && searchQuery == query {
                return
            } else if completedQuery == query && failedSources.isEmpty {
                // a caller may have raised the loading flag
                // expecting a fresh search (e.g. jumping here
                // via a title tap); don't leave it spinning
                isLoading = false
                return
            } else if delay && completedQuery == query {
                // completed with failures; only an explicit
                // commit retries, a duplicate debounced call
                // for the same text must not loop
                return
            }
            startSearch(query: query, delay: false)
            return
        }

        // The box changed. Whatever was pending/running for the
        // previous text is now stale — including when deleting
        // back to a query that is already searchQuery: the
        // pending newer query must never land under the
        // restored text.
        generation += 1
        searchTask?.cancel()
        pendingQuery = nil

        if completedQuery == query && searchQuery == query && failedSources.isEmpty {
            // results on screen already are this query's, fully
            // fetched (the pending query never replaced them)
            isLoading = false
            return
        }
        startSearch(query: query, delay: delay)
    }

    /// Start a search under a fresh generation, cancelling any
    /// previous task. isLoading is raised synchronously so an
    /// older task finishing in between cannot flash the
    /// empty state.
    private func startSearch(query: String, delay: Bool) {
        generation += 1
        let gen = generation
        searchTask?.cancel()
        pendingQuery = delay ? query : nil
        isLoading = true
        searchTask = Task {
            if delay {
                try? await Task.sleep(nanoseconds: 1_000_000_000) // wait 1s
            }
            guard !Task.isCancelled, gen == generation, requestedQuery == query else { return }
            pendingQuery = nil
            searchQuery = query
            completedQuery = nil
            await fetchData(query: query, generation: gen)
        }
    }

    /// Retry the current query after failures (all-failed or
    /// partial). Safe to call from a retry button.
    func retrySearch() {
        forceResearch()
    }

    func clearHistory() {
        SearchHistoryStore.clear()
        withAnimation {
            history = []
        }
    }

    func removeHistory(item: String) {
        withAnimation {
            history = SearchHistoryStore.remove(item)
        }
    }

    /// Re-run a query from scratch (scope or per-source filters
    /// changed); the plain search() guard would skip it as
    /// already-searched. The caller passes the search box's
    /// current text when it may have changed while this grouped
    /// search was disabled (single-source scope): requestedQuery
    /// still holds the word from before that, so re-running it
    /// would search the old word — or nothing at all when the
    /// word was first typed in single-source scope.
    func forceResearch(query overrideQuery: String? = nil) {
        let query = (overrideQuery ?? requestedQuery)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        requestedQuery = query
        guard !query.isEmpty else {
            generation += 1
            searchTask?.cancel()
            pendingQuery = nil
            searchQuery = ""
            completedQuery = nil
            results = []
            failedSources = []
            attemptedSourceKeys = []
            lastSearchAllFailed = false
            isLoading = false
            return
        }
        startSearch(query: query, delay: false)
    }

    /// Stop the in-flight (or still debouncing) search because
    /// the page is being left: bumping the generation stops the
    /// fetch loop from launching the remaining sources into
    /// their serial queues, which cancelling the task alone
    /// would not guarantee for calls already queued. Partial
    /// results stay on screen; the query is left neither
    /// completed nor in flight, so searching the same text
    /// again (or forceResearch on return) runs it afresh
    /// instead of being skipped as already-searched/running.
    /// Returns whether a search was actually interrupted, so
    /// the caller knows whether returning needs a re-run.
    @discardableResult
    func cancelSearch() -> Bool {
        let wasInFlight = isLoading || pendingQuery != nil || fetchInProgress
        generation += 1
        searchTask?.cancel()
        searchTask = nil
        pendingQuery = nil
        // the cancelled fetch's defer only clears this if it
        // still owns it; clearing now keeps fetchInProgress
        // from blocking a same-query re-search while the old
        // task is still unwinding out of a source queue
        activeGeneration = nil
        if wasInFlight {
            // partial results are not this query's full set:
            // deleting away and back must not restore them as
            // completed
            completedQuery = nil
            lastSearchAllFailed = false
        }
        isLoading = false
        return wasInFlight
    }

    /// Record a committed query in history without searching:
    /// the single-source scope runs its own grid search, but
    /// shares this history list, so its commits and history
    /// taps must still land here (and refresh the published
    /// list the history rows render from).
    func recordHistory(_ query: String) {
        updateHistory(query: query)
    }

    /// Re-read the shared history: another page (the browse
    /// search overlay) records into the same store through
    /// its own instance, so this one's list goes stale
    /// while it sits in the stack/tab
    func refreshHistory() {
        let loaded = SearchHistoryStore.load()
        if loaded != history {
            history = loaded
        }
    }

    func updateFilters(_ filters: [FilterValue]) {
        self.filters = filters
        let query = requestedQuery
        guard !query.isEmpty else {
            generation += 1
            searchTask?.cancel()
            pendingQuery = nil
            isLoading = false
            return
        }
        if query != searchQuery || pendingQuery != nil || completedQuery != query {
            // the box holds a newer query whose debounced search
            // is still pending (or the current fetch was
            // interrupted); cancelling it would lose that search
            // entirely, so run it now with the new filters
            startSearch(query: query, delay: false)
            return
        }
        generation += 1
        let gen = generation
        searchTask?.cancel()
        pendingQuery = nil
        // results are about to change under the new filters;
        // deleting away and back must not "restore" the
        // pre-filter set as if it were complete
        completedQuery = nil
        isLoading = true
        searchTask = Task {
            guard !Task.isCancelled, gen == generation, requestedQuery == query else { return }

            let filteredSources: [AidokuRunner.Source] = filteredSources(using: filters)
            let filteredKeys = Set(filteredSources.map { $0.key })

            // remove filtered out sources, including their
            // failure records
            results.removeAll { !filteredKeys.contains($0.source.key) }
            failedSources.removeAll { !filteredKeys.contains($0.key) }
            attemptedSourceKeys.formIntersection(filteredKeys)

            // add sources that weren't included before; sources
            // that failed last time have no result entry, so
            // they are retried here too, while a source that
            // succeeded with zero entries is not re-fetched
            let newSources = filteredSources.filter { source in
                !results.contains(where: { $0.source.key == source.key })
            }
            await appendFetchedData(query: query, sources: newSources, generation: gen)
        }
    }
}

extension SearchContentView.ViewModel {
    private func updateHistory(query: String) {
        guard !query.isEmpty else { return }
        withAnimation {
            history = SearchHistoryStore.record(query)
        }
    }

    private func filteredSources(using filters: [FilterValue]? = nil) -> [AidokuRunner.Source] {
        let filters = filters ?? self.filters
        return sources.filter { source in
            for filter in filters {
                switch filter {
                    case .multiselect(let id, let included, let excluded):
                        switch id {
                            case "contentRating":
                                let includedRatings = included.compactMap { SourceContentRating(string: $0) }
                                let excludedRatings = excluded.compactMap { SourceContentRating(string: $0) }
                                let sourceRating = source.contentRating
                                if !includedRatings.isEmpty && !includedRatings.contains(sourceRating) {
                                    return false
                                } else if !excludedRatings.isEmpty && excludedRatings.contains(sourceRating) {
                                    return false
                                }
                            case "languages":
                                let sourceLanguages = source.getSelectedLanguages()
                                if !included.isEmpty && !sourceLanguages.contains(where: { included.contains($0) }) {
                                    return false
                                } else if !excluded.isEmpty && sourceLanguages.contains(where: { excluded.contains($0) }) {
                                    return false
                                }
                            case "sources":
                                let sourceKey = source.key
                                if !included.isEmpty && !included.contains(sourceKey) {
                                    return false
                                } else if !excluded.isEmpty && excluded.contains(sourceKey) {
                                    return false
                                }
                            default:
                                continue
                        }
                    default:
                        continue
                }
            }
            return true
        }
    }

    private func fetchData(query: String, generation gen: Int) async {
        // an older task must not clear a newer search's results
        guard gen == generation, !Task.isCancelled, !query.isEmpty else { return }
        results = []
        failedSources = []
        attemptedSourceKeys = []
        lastSearchAllFailed = false

        let sources = filteredSources()
        await appendFetchedData(query: query, sources: sources, generation: gen)
    }

    private func appendFetchedData(
        query: String,
        sources inputSources: [AidokuRunner.Source],
        generation gen: Int
    ) async {
        guard gen == generation, !Task.isCancelled else { return }
        // never fetch (or append) the same source twice in one
        // generation, even if callers overlap
        var seenKeys = Set<String>()
        let sources = inputSources.filter { seenKeys.insert($0.key).inserted }
        attemptedSourceKeys.formUnion(sources.map { $0.key })

        activeGeneration = gen
        defer {
            if activeGeneration == gen {
                activeGeneration = nil
            }
        }

        // sources freeze if we run too many tasks concurrently, so we limit it
        let maxConcurrentTasks = 3
        let searchFilters = self.searchFilters
        let timeoutSeconds = Self.perSourceTimeoutSeconds

        await withTaskGroup(
            of: (AidokuRunner.Source, SourceOutcome).self
        ) { group in
            // add the initial tasks to the group, checking for
            // cancellation before each start
            var index = 0
            while index < min(sources.count, maxConcurrentTasks) {
                guard !Task.isCancelled, gen == generation else {
                    group.cancelAll()
                    return
                }
                let source = sources[index]
                group.addTask {
                    // per-source timeout: a source stuck in its
                    // serial queue counts as failed after 20s
                    // and frees its slot, instead of blocking
                    // every remaining source
                    do {
                        let result = try await Self.withTimeout(seconds: timeoutSeconds) {
                            try await source.getSearchMangaList(
                                query: query,
                                page: 1,
                                filters: searchFilters
                            )
                        }
                        return (source, .success(result))
                    } catch {
                        return (source, .failure)
                    }
                }
                index += 1
            }

            while let (source, outcome) = await group.next() {
                // check before starting the next source and
                // before applying this result, every round: a
                // cancelled/stale search must not keep launching
                // the remaining sources into their queues
                guard !Task.isCancelled, gen == generation else {
                    group.cancelAll()
                    return
                }
                if index < sources.count {
                    let nextSource = sources[index]
                    group.addTask {
                        do {
                            let result = try await Self.withTimeout(seconds: timeoutSeconds) {
                                try await nextSource.getSearchMangaList(
                                    query: query,
                                    page: 1,
                                    filters: searchFilters
                                )
                            }
                            return (nextSource, .success(result))
                        } catch {
                            return (nextSource, .failure)
                        }
                    }
                    index += 1
                }
                switch outcome {
                    case .success(let result):
                        failedSources.removeAll { $0.key == source.key }
                        if !results.contains(where: { $0.source.key == source.key }) {
                            results.append(.init(source: source, result: result))
                        }
                    case .failure:
                        if !failedSources.contains(where: { $0.key == source.key }) {
                            failedSources.append(source)
                        }
                }
            }
        }

        // only the current generation may finish the loading
        // state; an older task ending here must not flash
        // "no results" over a newer search
        guard gen == generation, !Task.isCancelled else { return }
        completedQuery = query
        lastSearchAllFailed = !attemptedSourceKeys.isEmpty
            && failedSources.count >= attemptedSourceKeys.count
            && resultsIsEmpty
        isLoading = false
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
