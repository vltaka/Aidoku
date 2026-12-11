//
//  SearchContentView+ViewModel.swift
//  Aidoku
//
//  Created by Skitty on 11/14/25.
//

import AidokuRunner
import SwiftUI

extension SearchContentView {
    @MainActor
    class ViewModel: ObservableObject {
        struct SearchResult: Identifiable, Equatable {
            struct ID: Hashable {
                let query: String
                let sourceID: String
            }

            let query: String
            let source: AidokuRunner.Source
            let result: AidokuRunner.MangaPageResult

            var id: ID { .init(query: query, sourceID: source.id) }

            static func == (lhs: SearchResult, rhs: SearchResult) -> Bool {
                lhs.id == rhs.id
            }
        }

        var sources: [AidokuRunner.Source] = []
        var filters: [FilterValue] = []

        @Published var results: [SearchResult] = []
        @Published var history: [String] = []
        @Published var isLoading: Bool = false

        static let maxHistoryEntries = 20

        private var searchQuery: String = ""
        private var requestedQuery: String = ""
        private var fetchInProgress = false
        private var searchTask: Task<Void, Never>?
        private var searchGeneration = UUID()

        var resultsIsEmpty: Bool {
            !results.contains(where: { !$0.result.entries.isEmpty })
        }

        init() {
            history = UserDefaults.standard.stringArray(forKey: "Search.history") ?? []
        }
    }
}

extension SearchContentView.ViewModel {
    func search(query: String, delay: Bool) {
        let previousQuery = requestedQuery
        requestedQuery = query

        if !delay {
            updateHistory(query: query)
        }

        if query.isEmpty {
            searchTask?.cancel()
            searchGeneration = UUID()
            fetchInProgress = false
            searchQuery = ""
            results = []
            isLoading = false
            return
        }

        // Results belong to the query that produced them. Drop them as soon as
        // the requested query changes so they cannot be opened while the new
        // query is waiting for its debounce interval.
        if results.contains(where: { $0.query != query }) {
            results = []
        }

        guard searchQuery != query || previousQuery != query else {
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
        let generation = UUID()
        searchGeneration = generation
        fetchInProgress = false
        isLoading = true
        searchTask = Task {
            if delay {
                try? await Task.sleep(nanoseconds: 1_000_000_000) // wait 1s
            }
            guard !Task.isCancelled else { return }
            searchQuery = query
            await fetchData(query: query, generation: generation)
        }
    }

    func clearHistory() {
        UserDefaults.standard.removeObject(forKey: "Search.history")
        withAnimation {
            history = []
        }
    }

    func removeHistory(item: String) {
        if let index = history.firstIndex(of: item) {
            withAnimation {
                _ = history.remove(at: index)
            }
            UserDefaults.standard.set(history, forKey: "Search.history")
        }
    }

    @discardableResult
    func updateSources(_ sources: [AidokuRunner.Source]) -> Task<Void, Never>? {
        self.sources = sources
        searchTask?.cancel()
        let generation = UUID()
        searchGeneration = generation
        fetchInProgress = false
        results = []
        let query = requestedQuery
        guard !query.isEmpty else {
            searchQuery = ""
            isLoading = false
            return nil
        }
        isLoading = true
        searchTask = Task {
            guard !Task.isCancelled, searchGeneration == generation else { return }
            searchQuery = query
            await fetchData(query: query, generation: generation)
        }
        return searchTask
    }

    func updateFilters(_ filters: [FilterValue]) {
        self.filters = filters
        let query = requestedQuery
        guard !query.isEmpty else { return }
        searchTask?.cancel()
        let generation = UUID()
        searchGeneration = generation
        fetchInProgress = false
        if query != searchQuery {
            // the box holds a newer query whose debounced search is
            // still pending; cancelling it above would lose that
            // search entirely, so run it now with the new filters
            searchTask = Task {
                guard !Task.isCancelled, searchGeneration == generation else { return }
                isLoading = true
                searchQuery = query
                await fetchData(query: query, generation: generation)
            }
            return
        }
        searchTask = Task {
            guard !Task.isCancelled, searchGeneration == generation else { return }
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
            await appendFetchedData(query: query, sources: newSources, generation: generation)
        }
    }
}

extension SearchContentView.ViewModel {
    private func updateHistory(query: String) {
        guard !query.isEmpty else { return }

        var newHistory = history

        if let index = newHistory.firstIndex(of: query) {
            newHistory.remove(at: index)
        }
        newHistory.append(query)

        if newHistory.count > Self.maxHistoryEntries {
            newHistory.remove(at: 0)
        }

        UserDefaults.standard.set(newHistory, forKey: "Search.history")
        withAnimation {
            history = newHistory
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

    private func fetchData(query: String, generation: UUID) async {
        guard !Task.isCancelled, searchGeneration == generation else { return }
        results = []

        guard !query.isEmpty else { return }

        let sources = filteredSources()
        await appendFetchedData(query: query, sources: sources, generation: generation)
    }

    private func appendFetchedData(query: String, sources: [AidokuRunner.Source], generation: UUID) async {
        guard !Task.isCancelled, searchGeneration == generation else { return }
        fetchInProgress = true
        defer {
            if searchGeneration == generation {
                fetchInProgress = false
                isLoading = false
            }
        }

        // sources freeze if we run too many tasks concurrently, so we limit it
        let maxConcurrentTasks = 3

        await withTaskGroup(of: (AidokuRunner.Source, AidokuRunner.MangaPageResult?).self) { group in
            // add the initial tasks to the group
            for i in 0..<min(sources.count, maxConcurrentTasks) {
                guard !Task.isCancelled, searchGeneration == generation else { break }
                let source = sources[i]
                group.addTask {
                    (source, try? await source.getSearchMangaList(query: query, page: 1, filters: []))
                }
            }

            var index = maxConcurrentTasks
            while let (source, result) = await group.next() {
                guard !Task.isCancelled, searchGeneration == generation else {
                    group.cancelAll()
                    return
                }
                if index < sources.count {
                    // once a task completes, we can start a new one if there are still sources left
                    let source = sources[index]
                    group.addTask {
                        (source, try? await source.getSearchMangaList(query: query, page: 1, filters: []))
                    }
                    index += 1
                }
                if let result {
                    results.append(.init(query: query, source: source, result: result))
                }
            }
        }
    }
}
