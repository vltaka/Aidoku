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
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    /// Move/insert the query to the newest end; returns the updated
    /// history.
    @discardableResult
    static func record(_ query: String) -> [String] {
        var history = load()
        guard !query.isEmpty else { return history }
        if let index = history.firstIndex(of: query) {
            history.remove(at: index)
        }
        history.append(query)
        if history.count > maxEntries {
            history.remove(at: 0)
        }
        UserDefaults.standard.set(history, forKey: key)
        return history
    }

    @discardableResult
    static func remove(_ item: String) -> [String] {
        var history = load()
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

        private var searchQuery: String = ""
        private var requestedQuery: String = ""
        private var fetchInProgress = false
        private var searchTask: Task<Void, Never>?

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
        requestedQuery = query

        if !delay {
            updateHistory(query: query)
        }

        if query.isEmpty {
            searchTask?.cancel()
            searchQuery = ""
            isLoading = false
            return
        }

        guard searchQuery != query else {
            // already searched (or searching) this query; a caller may
            // have raised the loading flag expecting a fresh search
            // (e.g. jumping here via a title tap), so don't leave it
            // spinning when nothing is actually in flight
            if !fetchInProgress {
                isLoading = false
            }
            return
        }
        searchTask?.cancel()
        isLoading = true
        searchTask = Task {
            if delay {
                try? await Task.sleep(nanoseconds: 1_000_000_000) // wait 1s
            }
            guard !Task.isCancelled else { return }
            searchQuery = query
            await fetchData(query: query)
        }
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

    /// Re-run the current query from scratch (scope or per-source
    /// filters changed); the plain search() guard would skip it as
    /// already-searched.
    func forceResearch() {
        let query = requestedQuery
        guard !query.isEmpty else { return }
        searchTask?.cancel()
        searchTask = Task {
            isLoading = true
            searchQuery = query
            await fetchData(query: query)
        }
    }

    func updateFilters(_ filters: [FilterValue]) {
        self.filters = filters
        let query = requestedQuery
        guard !query.isEmpty else { return }
        searchTask?.cancel()
        if query != searchQuery {
            // the box holds a newer query whose debounced search is
            // still pending; cancelling it above would lose that
            // search entirely, so run it now with the new filters
            searchTask = Task {
                isLoading = true
                searchQuery = query
                await fetchData(query: query)
            }
            return
        }
        searchTask = Task {
            isLoading = true

            let filteredSources: [AidokuRunner.Source] = filteredSources()

            // remove filtered out sources
            results.removeAll { result in
                !filteredSources.contains(where: { $0.key == result.source.key })
            }

            // add sources that weren't included before
            let newSources = filteredSources.filter { source in
                !results.contains(where: { $0.source.key == source.key })
            }
            await appendFetchedData(query: query, sources: newSources)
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

    private func filteredSources() -> [AidokuRunner.Source] {
        sources.filter { source in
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

    private func fetchData(query: String) async {
        results = []

        guard !query.isEmpty else { return }

        let sources = filteredSources()
        await appendFetchedData(query: query, sources: sources)
    }

    private func appendFetchedData(query: String, sources: [AidokuRunner.Source]) async {
        fetchInProgress = true
        defer { fetchInProgress = false }

        // sources freeze if we run too many tasks concurrently, so we limit it
        let maxConcurrentTasks = 3
        let searchFilters = self.searchFilters

        await withTaskGroup(of: (AidokuRunner.Source, AidokuRunner.MangaPageResult?).self) { group in
            // add the initial tasks to the group
            for i in 0..<min(sources.count, maxConcurrentTasks) {
                let source = sources[i]
                group.addTask {
                    (source, try? await source.getSearchMangaList(query: query, page: 1, filters: searchFilters))
                }
            }

            var index = maxConcurrentTasks
            while let (source, result) = await group.next() {
                if index < sources.count {
                    // once a task completes, we can start a new one if there are still sources left
                    let source = sources[index]
                    group.addTask {
                        (source, try? await source.getSearchMangaList(query: query, page: 1, filters: searchFilters))
                    }
                    index += 1
                }
                if let result {
                    guard !Task.isCancelled else { return }
                    results.append(.init(source: source, result: result))
                }
            }
        }

        isLoading = false
    }
}
