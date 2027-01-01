//
//  SearchFilterHeaderView.swift
//  Aidoku
//
//  Created by Skitty on 3/4/25.
//

import AidokuRunner
import SwiftUI

struct SearchFilterHeaderView: View {
    let source: AidokuRunner.Source

    @Binding var filters: [AidokuRunner.Filter]?
    @Binding var search: String
    @Binding var enabledFilters: [FilterValue]
    @Binding var filtersEmpty: Bool

    var onFilterButtonClick: (() -> Void)?

    @State private var error: Error?

    var body: some View {
        Group {
            if let error {
                let text = error.aidokuDescription()
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            } else if let filters {
                if filters.isEmpty {
                    EmptyView()
                } else {
                    FilterHeaderView(
                        sourceKey: source.key,
                        filters: filters,
                        search: $search,
                        enabledFilters: $enabledFilters,
                        onFilterButtonClick: onFilterButtonClick
                    )
                }
            } else {
                // filters load in the background (a source may fetch
                // them over the network); no spinner blocking the
                // search page, icon buttons appear when ready
                Color.clear.frame(height: 1)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("refresh-filters"))) { _ in
            error = nil
            Task {
                await loadFilters(force: true)
            }
        }
        .task {
            guard filters == nil else { return }
            await self.loadFilters()
        }
    }

    func loadFilters(force: Bool = false) async {
        // cached definition shows instantly on reopen
        if !force, let cached = SearchFilterCache.cached(for: source.key) {
            filters = cached
            filtersEmpty = cached.isEmpty
            return
        }
        do {
            filters = try await SearchFilterCache.load(source: source, force: force)
            filtersEmpty = filters?.isEmpty ?? true
        } catch {
            withAnimation {
                self.error = error
            }
        }
    }
}

/// In-memory cache of each source's search filter definition.
/// getSearchFilters() runs source code and may hit the network,
/// so reopening search must not wait on it again; the browse
/// home prefetches the current source's filters in the
/// background so the first open is usually instant too.
enum SearchFilterCache {
    private static let lock = NSLock()
    private static var store: [String: [AidokuRunner.Filter]] = [:]
    private static var inFlight: [String: Task<[AidokuRunner.Filter], Error>] = [:]

    static func cached(for key: String) -> [AidokuRunner.Filter]? {
        lock.lock()
        defer { lock.unlock() }
        return store[key]
    }

    static func load(source: AidokuRunner.Source, force: Bool = false) async throws -> [AidokuRunner.Filter] {
        lock.lock()
        if !force, let cached = store[source.key] {
            lock.unlock()
            return cached
        }
        if !force, let task = inFlight[source.key] {
            lock.unlock()
            return try await task.value
        }
        let task = Task { try await source.getSearchFilters() }
        inFlight[source.key] = task
        lock.unlock()
        defer {
            lock.lock()
            inFlight[source.key] = nil
            lock.unlock()
        }
        let result = try await task.value
        lock.lock()
        store[source.key] = result
        lock.unlock()
        return result
    }

    static func prefetch(source: AidokuRunner.Source) {
        lock.lock()
        let needed = store[source.key] == nil && inFlight[source.key] == nil
        lock.unlock()
        guard needed else { return }
        Task { _ = try? await load(source: source) }
    }
}
