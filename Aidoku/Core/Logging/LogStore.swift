//
//  LogStore.swift
//  Aidoku
//
//  Created by Skitty on 5/24/22.
//

import Foundation

actor LogStore {
    static let maximumStoredEntries = 10_000
    private static let maximumPendingStreamEntries = 1_000
    private static let retainedPendingStreamEntries = 900

    var entries: [LogEntry] = []
    private var continuations: [UUID: AsyncStream<LogEntry>.Continuation] = [:]
    private var streamUrl: URL?
    private var pendingStreamEntries: [(entry: LogEntry, url: URL)] = []
    private var streamTask: Task<Void, Never>?

    func addEntry(level: LogType, message: String) {
        let entry = LogEntry(date: Date(), type: level, message: message)
        entries.append(entry)
        if entries.count > Self.maximumStoredEntries {
            entries.removeFirst(entries.count - Self.maximumStoredEntries * 9 / 10)
        }
        if let streamUrl {
            if pendingStreamEntries.count >= Self.maximumPendingStreamEntries {
                let retainedCount = min(Self.retainedPendingStreamEntries, Self.maximumPendingStreamEntries - 1)
                pendingStreamEntries.removeFirst(pendingStreamEntries.count - retainedCount)
            }
            pendingStreamEntries.append((entry, streamUrl))
            if streamTask == nil {
                streamTask = Task { [weak self] in
                    guard let self else { return }
                    await self.sendPendingStreamEntries()
                }
            }
        }
        for continuation in continuations.values {
            continuation.yield(entry)
        }
    }

    func clear() {
        entries = []
    }

    func export(to fileUrl: URL) -> Bool {
        let string = entries
            .map { $0.formatted() }
            .joined(separator: "\n")
        do {
            try string.write(to: fileUrl, atomically: true, encoding: .utf8)
            return true
        } catch {
            LogManager.logger.error("Failed to export log store \(error.localizedDescription)")
            return false
        }
    }

    // Clear (when requested), register, and return the snapshot without releasing the actor.
    func snapshotAndStream(clearing: Bool = false) -> (entries: [LogEntry], stream: AsyncStream<LogEntry>) {
        if clearing {
            clear()
        }
        let stream = logStream()
        return (entries, stream)
    }

    func logStream() -> AsyncStream<LogEntry> {
        AsyncStream(bufferingPolicy: .bufferingNewest(Self.maximumStoredEntries)) { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.removeContinuation(id: id)
                }
            }
        }
    }

    func setStreamUrl(_ url: URL?) {
        streamUrl = url
        if url == nil {
            pendingStreamEntries.removeAll()
        } else if streamTask == nil, !pendingStreamEntries.isEmpty {
            streamTask = Task { [weak self] in
                guard let self else { return }
                await self.sendPendingStreamEntries()
            }
        }
    }

    private func sendPendingStreamEntries() async {
        while !pendingStreamEntries.isEmpty, !Task.isCancelled {
            let queued = pendingStreamEntries.removeFirst()
            // A setting change must not send an entry to the old server.
            guard queued.url == streamUrl else { continue }
            var request = URLRequest(url: queued.url)
            request.httpBody = queued.entry.formatted().data(using: .utf8)
            request.httpMethod = "POST"
            _ = try? await URLSession.shared.data(for: request)
        }
        streamTask = nil
    }

    private func removeContinuation(id: UUID) {
        continuations.removeValue(forKey: id)
    }
}
