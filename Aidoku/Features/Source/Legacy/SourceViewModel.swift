//
//  SourceViewModel.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 1/3/23.
//

import Foundation

actor SourceViewModel {
    weak var source: Source?

    var manga: [MangaInfo] = []
    var listings: [Listing] = []
    var filters: [FilterBase] = []

    var currentListing: Listing?
    @MainActor
    let selectedFilters = SelectedFilters() // TODO: improve filtering system
    var titleQuery: String?

    var currentPage: Int?
    var hasMore = true // indicates if there is more manga to load

    @MainActor
    private var savedSelectedFilters: [FilterBase]?
    private var searchTask: Task<(), any Error>?
    private var paginationGeneration = UUID()
    private var loadingPageGeneration: UUID?

    func loadListings() async {
        guard let source = source else { return }
        listings = source.listings
        // check for current listing
        let sourceListing = await CoreDataManager.shared.getListing(sourceKey: source.id) ?? 0
        if sourceListing > 0 && sourceListing - 1 < listings.count {
            currentListing = listings[sourceListing - 1]
        }
    }

    func loadFilters() async {
        guard let source = source else { return }
        let reset = source.needsFilterRefresh
        filters = (try? await source.getFilters()) ?? []
        if await selectedFilters.filters.isEmpty || reset {
            await resetSelectedFilters()
        }
    }

    private func invalidatePagination() {
        paginationGeneration = UUID()
        loadingPageGeneration = nil
        searchTask?.cancel()
        searchTask = nil
    }

    func loadNextMangaPage() async {
        guard let source else { return }
        if let searchTask, searchTask.isCancelled { return }
        let listing = currentListing
        let query = titleQuery
        await loadNextMangaPage { page, filters in
            if let listing {
                return try await source.getMangaListing(listing: listing, page: page)
            } else if let query {
                return try await source.fetchSearchManga(query: query, filters: filters, page: page)
            } else {
                return try await source.getMangaList(filters: filters, page: page)
            }
        }
    }

    func loadNextMangaPage(
        using fetch: (Int, [FilterBase]) async throws -> MangaPageResult
    ) async {
        let generation = paginationGeneration
        guard loadingPageGeneration != generation else { return }
        loadingPageGeneration = generation
        defer {
            if loadingPageGeneration == generation {
                loadingPageGeneration = nil
            }
        }

        if currentPage == nil {
            manga = []
        }
        let page = (currentPage ?? 0) + 1
        let filters = await selectedFilters.filters
        guard !Task.isCancelled, paginationGeneration == generation else { return }
        guard let result = try? await fetch(page, filters) else { return }
        guard !Task.isCancelled, paginationGeneration == generation else { return }
        let mangaInfo = result.manga.map { $0.toInfo() }
        currentPage = page
        hasMore = result.hasNextPage
        manga.append(contentsOf: mangaInfo)
    }

    func search(titleQuery: String?) async -> Bool {
        invalidatePagination()
        manga = []
        currentPage = nil
        hasMore = true
        self.titleQuery = titleQuery?.isEmpty ?? true ? nil : titleQuery
        let generation = paginationGeneration
        let task = Task {
            // delay search in case it's cancelled immediately
            try await Task.sleep(nanoseconds: 500_000_000) // 500ms
            await loadNextMangaPage()
        }
        searchTask = task
        try? await task.value
        if paginationGeneration == generation {
            searchTask = nil
        }
        return !task.isCancelled
    }

    nonisolated func resetFilters(filters: [FilterBase]) {
        for filter in filters {
            if let filter = filter as? CheckFilter {
                filter.value = filter.defaultValue
            } else if let filter = filter as? SortFilter {
                filter.value = filter.defaultValue
            } else if let filter = filter as? SelectFilter {
                filter.value = filter.defaultValue
            } else if let filter = filter as? GroupFilter {
                resetFilters(filters: filter.filters)
            }
        }
    }

    func resetSelectedFilters() async {
        guard let source = source else { return }
        resetFilters(filters: filters)
        let defaultFilters = source.getDefaultFilters()
        await MainActor.run {
            selectedFilters.filters = defaultFilters
        }
    }

    @MainActor
    func saveSelectedFilters() {
        // deep clone filters to prevent being saved as references
        savedSelectedFilters = selectedFilters.filters.compactMap { $0.copy() as? FilterBase }
    }

    @MainActor
    func clearSavedFilters() {
        savedSelectedFilters = nil
    }

    /// Returns a boolean indicating if saved filters differ from selected filters.
    @MainActor
    func savedFiltersDiffer() -> Bool {
        guard let savedSelectedFilters = savedSelectedFilters else { return true }
        if savedSelectedFilters.count != selectedFilters.filters.count {
            return true
        } else {
            for filter in savedSelectedFilters {
                // get matching filter
                let targetFilter = selectedFilters.filters.first { filter.type == $0.type && filter.name == $0.name }
                if let target = targetFilter {
                    if let target = target as? SortFilter, let filter = filter as? SortFilter {
                        // compare sort filters
                        if filter.value.index != target.value.index || filter.value.ascending != target.value.ascending {
                            return true
                        }
                    } else {
                        // compare filter values
                        let newValue = target.valueByPropertyName(name: "value") as? AnyHashable?
                        let oldValue = filter.valueByPropertyName(name: "value") as? AnyHashable?
                        if newValue != oldValue {
                            return true
                        }
                    }
                } else {
                    // equivalent filter doesn't exist, they differ
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - Setters
extension SourceViewModel {

    func setSource(_ source: Source?) {
        invalidatePagination()
        self.source = source
    }

    func setManga(_ manga: [MangaInfo]) {
        self.manga = manga
    }

    func uniqueManga() -> [MangaInfo] {
        manga = manga.unique()
        return manga
    }

    func setCurrentPage(_ currentPage: Int?) {
        invalidatePagination()
        self.currentPage = currentPage
    }

    func setCurrentListing(_ currentListing: Int?) {
        invalidatePagination()
        if let currentListing = currentListing {
            self.currentListing = listings[safe: currentListing]
        } else {
            self.currentListing = nil
        }
    }

    func setTitleQuery(_ titleQuery: String?) {
        invalidatePagination()
        self.titleQuery = titleQuery
    }

    func setHasMore(_ hasMore: Bool) {
        self.hasMore = hasMore
    }
}
