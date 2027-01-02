//
//  LogStore.swift
//  Aidoku
//
//  Created by Skitty on 5/24/22.
//

import Foundation

actor LogStore {
    // Hard bounds so a chatty source (or an error loop)
    // cannot grow the in-memory log without limit: oldest
    // entries are dropped once either bound is passed.
    static let maxEntries = 5000
    static let maxBytes: Int64 = 8 * 1024 * 1024
    // a single entry is truncated to this many characters
    // so one huge message cannot blow the byte bound alone
    static let maxMessageCharacters = 32768

    private struct StoredEntry {
        let entry: LogEntry
        let generation: Int
        // formatted line size including the trailing newline,
        // measured once at insert so sizeBytes() stays O(1)
        let byteCount: Int64
    }

    private var stored: [StoredEntry] = []
    private var storedBytes: Int64 = 0
    // entries from an older generation than this were
    // logged before a clear and must never (re)appear
    private var currentGeneration = 0
    private var continuations: [UUID: AsyncStream<LogEntry>.Continuation] = [:]
    private var streamUrl: URL?

    var entries: [LogEntry] {
        stored.map(\.entry)
    }

    func addEntry(level: LogType, message: String, generation: Int) {
        guard generation >= currentGeneration else { return }
        // an entry logged after a clear can reach the store
        // before that clear does; adopting its generation
        // here lets the late clear keep it (it only removes
        // strictly older generations)
        currentGeneration = generation

        let truncated = message.count > Self.maxMessageCharacters
            ? String(message.prefix(Self.maxMessageCharacters)) + "…[truncated]"
            : message
        let entry = LogEntry(date: Date(), type: level, message: truncated)
        let byteCount = Int64(entry.formatted().utf8.count + 1)
        stored.append(StoredEntry(entry: entry, generation: generation, byteCount: byteCount))
        storedBytes += byteCount
        trimToLimits()

        if let streamUrl {
            Task {
                var request = URLRequest(url: streamUrl)
                request.httpBody = entry.formatted().data(using: .utf8)
                request.httpMethod = "POST"
                _ = try? await URLSession.shared.data(for: request)
            }
        }
        for continuation in continuations.values {
            continuation.yield(entry)
        }
    }

    /// Remove everything logged before `generation`.
    /// Entries of that generation or newer were logged
    /// after the clear was issued and are kept, whichever
    /// order the actor happened to process them in.
    func clear(generation: Int) {
        currentGeneration = max(currentGeneration, generation)
        var removedBytes: Int64 = 0
        stored.removeAll { item in
            guard item.generation < generation else { return false }
            removedBytes += item.byteCount
            return true
        }
        storedBytes -= removedBytes
    }

    /// O(1): maintained incrementally on insert/trim/clear
    /// instead of re-formatting every entry per query.
    func sizeBytes() -> Int64 {
        storedBytes
    }

    private func trimToLimits() {
        guard stored.count > Self.maxEntries || storedBytes > Self.maxBytes else { return }
        // drop in a batch (down to 90% of the entry cap, and
        // far enough for the byte cap) so trimming is
        // amortised instead of shifting the array per insert
        var dropCount = max(0, stored.count - Self.maxEntries * 9 / 10)
        var bytesAfterDrop = storedBytes
        for item in stored.prefix(dropCount) {
            bytesAfterDrop -= item.byteCount
        }
        while bytesAfterDrop > Self.maxBytes, dropCount < stored.count {
            bytesAfterDrop -= stored[dropCount].byteCount
            dropCount += 1
        }
        guard dropCount > 0 else { return }
        stored.removeFirst(dropCount)
        storedBytes = bytesAfterDrop
    }

    func export(to fileUrl: URL, generation: Int) {
        // a delete issued after this export started must not
        // be undone by the export file landing afterwards
        guard generation >= currentGeneration else { return }
        let string = stored
            .map { $0.entry.formatted() }
            .joined(separator: "\n")
        do {
            try string.write(to: fileUrl, atomically: true, encoding: .utf8)
        } catch {
            LogManager.logger.error("Failed to export log store \(error.localizedDescription)")
        }
    }

    /// Snapshot plus live stream registered in the same
    /// actor turn: no entry can fall between the snapshot
    /// and the stream, and none is delivered twice.
    func snapshotAndStream() -> (entries: [LogEntry], stream: AsyncStream<LogEntry>) {
        let stream = AsyncStream<LogEntry> { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.removeContinuation(id: id)
                }
            }
        }
        return (entries, stream)
    }

    func setStreamUrl(_ url: URL?) {
        streamUrl = url
    }

    private func removeContinuation(id: UUID) {
        continuations.removeValue(forKey: id)
    }
}
