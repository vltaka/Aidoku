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
                    .lineLimit(1)
                    .frame(maxWidth: 180, maxHeight: 44)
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
                // search page, icon buttons appear in the
                // navigation bar when ready
                Color.clear.frame(width: 0, height: 44)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("refresh-filters"))) { _ in
            error = nil
            Task {
                await loadFilters(force: true)
            }
        }
        .task {
            await self.loadFilters()
        }
    }

    func loadFilters(force: Bool = false) async {
        // cached (memory or disk) definition shows instantly;
        // a stale one refreshes in the background and swaps in
        // when it lands, never blocking the buttons
        if !force, let cached = SearchFilterCache.cached(for: source) {
            filters = cached
            filtersEmpty = cached.isEmpty
            if SearchFilterCache.isStale(for: source),
               let fresh = try? await SearchFilterCache.load(source: source, force: true),
               fresh != cached {
                filters = fresh
                filtersEmpty = fresh.isEmpty
            }
            return
        }
        do {
            filters = try await SearchFilterCache.load(source: source, force: force)
            filtersEmpty = filters?.isEmpty ?? true
        } catch {
            if filters == nil {
                withAnimation {
                    self.error = error
                }
            }
        }
    }
}

/// Search filter definitions, cached in memory and on disk.
///
/// getSearchFilters() runs source code, may hit the network,
/// and queues behind everything else on the source's serial
/// queue — waiting on it when search opens is why the filter
/// buttons used to appear late (or only after switching
/// scope, which re-asked). So: definitions persist to disk
/// keyed by source key + version, every installed source is
/// prefetched in the background when browse loads, and
/// opening search renders the cached definition instantly.
/// A definition older than `staleAfter` (or from an older
/// source version) refreshes in the background and swaps in.
enum SearchFilterCache {
    private struct Entry: Codable {
        var sourceKey: String
        var sourceVersion: Int
        var updatedAt: Date
        var filters: [AidokuRunner.Filter]
    }

    private static let staleAfter: TimeInterval = 6 * 60 * 60
    private static let lock = NSLock()
    private static var store: [String: Entry] = [:]
    private static var inFlight: [String: Task<[AidokuRunner.Filter], Error>] = [:]
    private static var prefetchingAll = false

    private static var directory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        return base.appendingPathComponent("SearchFilterCache", isDirectory: true)
    }

    private static func fileURL(for key: String) -> URL {
        // source keys can contain characters unfit for file
        // names; a stable hash keeps one file per source
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return directory.appendingPathComponent(String(hash, radix: 16) + ".json")
    }

    /// Memory first, then disk (loaded once into memory).
    /// A version mismatch is a miss: the source updated and
    /// its filter definition may have changed with it.
    private static func entry(for source: AidokuRunner.Source) -> Entry? {
        lock.lock()
        if let entry = store[source.key] {
            lock.unlock()
            return entry.sourceVersion == source.version ? entry : nil
        }
        lock.unlock()
        guard let data = try? Data(contentsOf: fileURL(for: source.key)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.sourceKey == source.key,
              entry.sourceVersion == source.version
        else { return nil }
        lock.lock()
        store[source.key] = entry
        lock.unlock()
        return entry
    }

    static func cached(for source: AidokuRunner.Source) -> [AidokuRunner.Filter]? {
        entry(for: source)?.filters
    }

    static func isStale(for source: AidokuRunner.Source) -> Bool {
        guard let entry = entry(for: source) else { return true }
        return Date().timeIntervalSince(entry.updatedAt) > staleAfter
    }

    static func load(source: AidokuRunner.Source, force: Bool = false) async throws -> [AidokuRunner.Filter] {
        if !force, let cached = cached(for: source), !isStale(for: source) {
            return cached
        }
        lock.lock()
        if let task = inFlight[source.key] {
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
        let entry = Entry(
            sourceKey: source.key,
            sourceVersion: source.version,
            updatedAt: Date(),
            filters: result
        )
        lock.lock()
        store[source.key] = entry
        lock.unlock()
        persist(entry)
        return result
    }

    private static func persist(_ entry: Entry) {
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? JSONEncoder().encode(entry) else { return }
            try? FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try? data.write(to: fileURL(for: entry.sourceKey), options: .atomic)
        }
    }

    /// Warm one source without blocking the caller; a fresh
    /// cached definition needs no work at all.
    static func prefetch(
        source: AidokuRunner.Source,
        priority: TaskPriority = .utility,
        onLoaded: (@MainActor ([AidokuRunner.Filter]) -> Void)? = nil
    ) {
        if let cached = cached(for: source), !isStale(for: source) {
            if let onLoaded { Task { @MainActor in onLoaded(cached) } }
            return
        }
        Task(priority: priority) {
            guard let filters = try? await load(source: source) else { return }
            if let onLoaded { await onLoaded(filters) }
        }
    }

    /// Warm every installed source in the background, a few
    /// at a time so a long source list does not flood the
    /// network (each source has its own serial queue, so a
    /// slow one only delays itself). Fresh definitions are
    /// skipped, so repeat calls are nearly free.
    static func prefetchAll(sources: [AidokuRunner.Source]) {
        lock.lock()
        guard !prefetchingAll else {
            lock.unlock()
            return
        }
        prefetchingAll = true
        lock.unlock()
        Task(priority: .utility) {
            // disk reads for the freshness check stay off the
            // caller's (usually main) thread
            let pending = sources.filter {
                cached(for: $0) == nil || isStale(for: $0)
            }
            var index = 0
            while index < pending.count {
                let chunk = Array(pending[index..<min(index + 3, pending.count)])
                index += chunk.count
                await withTaskGroup(of: Void.self) { group in
                    for source in chunk {
                        group.addTask { _ = try? await load(source: source) }
                    }
                }
            }
            lock.lock()
            prefetchingAll = false
            lock.unlock()
        }
    }
}
