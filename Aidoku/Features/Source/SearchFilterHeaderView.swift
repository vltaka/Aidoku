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
    /// Listing bars keep listing-only options; every
    /// keyword-search bar hides them (see FilterScene)
    var scene: FilterScene = .search

    @Binding var filters: [AidokuRunner.Filter]?
    @Binding var search: String
    @Binding var enabledFilters: [FilterValue]
    @Binding var filtersEmpty: Bool

    /// Scope lock for the browse listing filter bar (see
    /// FilterHeaderView.lockedFilterValue); nil everywhere
    /// else, where every filter is freely editable
    var lockedFilterValue: FilterValue? = nil

    /// Reports whether the error label below is showing, so a
    /// host sizing this view by the button row's width can
    /// reserve `errorWidth` for it instead — a failed load
    /// leaves `filters` nil, which hosts otherwise size as
    /// zero and squeeze the label out of existence. Declared
    /// before `onFilterButtonClick` so existing trailing-
    /// closure call sites keep binding to that parameter
    var onLoadError: ((Bool) -> Void)? = nil
    var onFilterButtonClick: (() -> Void)?

    /// Width the error label needs; hosts reserve exactly
    /// this while `onLoadError` reports true
    static let errorWidth: CGFloat = 180

    @State private var error: Error?

    var body: some View {
        Group {
            if let error {
                let text = error.aidokuDescription()
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // maxWidth, not width: a host that capped
                    // this bar to protect its search field
                    // (narrow iPhone) must truncate the label
                    // instead of it overflowing over the field
                    .frame(height: 44)
                    .frame(maxWidth: Self.errorWidth, alignment: .trailing)
            } else if let filters {
                if filters.isEmpty {
                    EmptyView()
                } else {
                    FilterHeaderView(
                        sourceKey: source.key,
                        scene: scene,
                        filters: filters,
                        search: $search,
                        enabledFilters: $enabledFilters,
                        lockedFilterValue: lockedFilterValue,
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
            onLoadError?(false)
            Task {
                await loadFilters(force: true)
            }
        }
        .task {
            await self.loadFilters()
        }
    }

    /// Drop enabled entries the definition cannot account
    /// for (see FilterHeaderView.prunedFilters): a saved selection
    /// outlives the definition it was made against, and a
    /// ghost entry filters the search with no button
    /// showing it active and no way to clear it. Writing
    /// through the binding lets the caller reload and
    /// persist the pruned selection; unchanged selections
    /// are not written, so a definition landing does not
    /// reload a search that was already correct.
    private func pruneEnabledFilters(against definitions: [AidokuRunner.Filter]) {
        let pruned = FilterHeaderView.prunedFilters(enabledFilters, against: definitions, scene: scene)
        if pruned != enabledFilters {
            enabledFilters = pruned
        }
    }

    func loadFilters(force: Bool = false) async {
        // cached (memory or disk) definition shows instantly;
        // a stale one refreshes in the background and swaps in
        // when it lands, never blocking the buttons
        if !force, let cached = SearchFilterCache.cached(for: source) {
            filters = cached
            filtersEmpty = cached.isEmpty
            error = nil
            onLoadError?(false)
            pruneEnabledFilters(against: cached)
            if SearchFilterCache.isStale(for: source),
               let fresh = try? await SearchFilterCache.load(source: source, force: true) {
                if fresh != cached {
                    filters = fresh
                    filtersEmpty = fresh.isEmpty
                }
                pruneEnabledFilters(against: fresh)
            }
            return
        }
        do {
            filters = try await SearchFilterCache.load(source: source, force: force)
            filtersEmpty = filters?.isEmpty ?? true
            if let filters {
                pruneEnabledFilters(against: filters)
            }
            // a definition landing after an earlier failure
            // replaces the error label, and its reserved width
            error = nil
            onLoadError?(false)
        } catch {
            if filters == nil {
                withAnimation {
                    self.error = error
                }
                onLoadError?(true)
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
    /// Prefetch deadline, matching the 20s per-source load
    /// timeout used by search/listing loads: a source whose
    /// getSearchFilters() hangs (stuck on its serial queue,
    /// dead network) must not stall the prefetch chunks
    /// behind it forever
    private static let prefetchTimeoutSeconds: UInt64 = 20
    private static let lock = NSLock()
    private static var store: [String: Entry] = [:]
    /// In-flight fetches with their waiter count: the entry
    /// is dropped only when the last waiter leaves, or a
    /// caller arriving while earlier joiners still wait
    /// would start a duplicate fetch behind the first on
    /// the source's serial queue
    private static var inFlight: [String: (task: Task<[AidokuRunner.Filter], Error>, waiters: Int)] = [:]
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
        // a fresher definition may have landed while the
        // disk read was in flight; the disk copy must not
        // overwrite it in memory
        if let current = store[source.key] {
            lock.unlock()
            return current.sourceVersion == source.version ? current : nil
        }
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

    /// Fetch (or join the in-flight fetch of) a definition.
    /// `timeoutSeconds` bounds only this caller's wait, for
    /// prefetch: on timeout the caller throws and the
    /// in-flight entry is dropped so a later prefetch/search
    /// retries with a fresh call instead of joining the hung
    /// one forever. The abandoned fetch itself is not
    /// cancelled (a source stuck on its serial queue would
    /// not notice) and nothing is cached for the timeout —
    /// no empty definition is ever stored — but if it does
    /// eventually land, its result still warms the cache
    /// from inside the task. Callers that pass no timeout
    /// (search opening on the definition) wait as before.
    static func load(
        source: AidokuRunner.Source,
        force: Bool = false,
        timeoutSeconds: UInt64? = nil
    ) async throws -> [AidokuRunner.Filter] {
        if !force, let cached = cached(for: source), !isStale(for: source) {
            return cached
        }
        // in-flight is keyed by version too: joining the
        // previous version's fetch after an in-place update
        // handed the new version the old definition, and no
        // later trigger re-asked for the right one
        let flightKey = "\(source.key)@\(source.version)"
        lock.lock()
        let task: Task<[AidokuRunner.Filter], Error>
        if let existing = inFlight[flightKey] {
            task = existing.task
            inFlight[flightKey] = (task: task, waiters: existing.waiters + 1)
        } else {
            let startedAt = Date()
            task = Task {
                let result = try await source.getSearchFilters()
                let entry = Entry(
                    sourceKey: source.key,
                    sourceVersion: source.version,
                    updatedAt: Date(),
                    filters: result
                )
                lock.lock()
                // an abandoned fetch (a prefetch that timed
                // out and was retried) landing after the
                // retry must not overwrite the retry's newer
                // definition and mark the old one fresh; nor
                // may an older source version's fetch landing
                // late evict the new version's definition
                let superseded = store[source.key].map {
                    $0.updatedAt > startedAt || $0.sourceVersion > source.version
                } ?? false
                if !superseded {
                    store[source.key] = entry
                }
                lock.unlock()
                if !superseded {
                    persist(entry)
                }
                return result
            }
            inFlight[flightKey] = (task: task, waiters: 1)
        }
        lock.unlock()
        // Creator and joiners alike count themselves out on
        // leaving; the last one drops the entry. A timed-out
        // waiter drops it outright even with joiners left,
        // so the next prefetch/search retries with a fresh
        // call instead of joining the hung one — the other
        // waiters still hold the task itself, and their own
        // exits find the entry gone or replaced and leave
        // the replacement alone.
        var timedOut = false
        defer {
            lock.lock()
            if let existing = inFlight[flightKey], existing.task == task {
                if timedOut || existing.waiters <= 1 {
                    inFlight[flightKey] = nil
                } else {
                    inFlight[flightKey] = (task: task, waiters: existing.waiters - 1)
                }
            }
            lock.unlock()
        }
        do {
            return try await value(of: task, timeoutSeconds: timeoutSeconds)
        } catch is LoadTimeoutError {
            timedOut = true
            throw LoadTimeoutError()
        }
    }

    private struct LoadTimeoutError: Error {}

    /// Race the fetch against a deadline without a task
    /// group: a group would still wait for the losing child,
    /// and a source call stuck in its serial queue does not
    /// respond to cancellation, so the timeout would never
    /// fire (same pattern as the search/listing loads)
    private static func value(
        of task: Task<[AidokuRunner.Filter], Error>,
        timeoutSeconds: UInt64?
    ) async throws -> [AidokuRunner.Filter] {
        guard let timeoutSeconds else { return try await task.value }
        return try await withCheckedThrowingContinuation { continuation in
            let box = ResumeOnce(continuation)
            Task {
                do {
                    box.resume(.success(try await task.value))
                } catch {
                    box.resume(.failure(error))
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
                box.resume(.failure(LoadTimeoutError()))
            }
        }
    }

    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[AidokuRunner.Filter], Error>?

        init(_ continuation: CheckedContinuation<[AidokuRunner.Filter], Error>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<[AidokuRunner.Filter], Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }
    }

    private static func persist(_ entry: Entry) {
        DispatchQueue.global(qos: .utility).async {
            // writes are async and can land out of order;
            // only the entry still current in memory may
            // reach disk, or an older definition resurrects
            // on the next launch
            lock.lock()
            let current = store[entry.sourceKey]
            lock.unlock()
            guard current?.updatedAt == entry.updatedAt,
                  current?.sourceVersion == entry.sourceVersion
            else { return }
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
            // bounded wait: a hung source is skipped (and
            // retried by the next prefetch/search) instead
            // of this task — and the in-flight entry — never
            // completing; onLoaded simply never fires
            guard let filters = try? await load(
                source: source,
                timeoutSeconds: prefetchTimeoutSeconds
            ) else { return }
            if let onLoaded { await onLoaded(filters) }
        }
    }

    /// Warm every installed source in the background, a few
    /// at a time so a long source list does not flood the
    /// network. Each source waits at most
    /// `prefetchTimeoutSeconds`: a hung one delays its chunk
    /// by that much at most, never the chunks after it.
    /// Fresh definitions are skipped, so repeat calls are
    /// nearly free.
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
                        group.addTask {
                            // per-source deadline: one hung
                            // getSearchFilters() is skipped
                            // after the timeout instead of
                            // holding its whole chunk — and
                            // every chunk after it — forever.
                            // Nothing is cached for it, so the
                            // next prefetchAll retries it
                            _ = try? await load(
                                source: source,
                                timeoutSeconds: prefetchTimeoutSeconds
                            )
                        }
                    }
                }
            }
            lock.lock()
            prefetchingAll = false
            lock.unlock()
        }
    }
}
