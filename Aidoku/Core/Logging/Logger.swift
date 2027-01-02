//
//  Logger.swift
//  Aidoku
//
//  Created by Skitty on 5/24/22.
//

import Foundation

final class Logger: @unchecked Sendable {
    let store: LogStore
    let printLogs: Bool

    // Bumped synchronously by clear() before the store is
    // touched. Every entry captures the generation at log
    // time, so an entry whose async store write lands after
    // a delete is recognised as pre-delete and dropped
    // instead of resurrecting in the cleared log. Guarded
    // by the lock; log() is called from any thread.
    private let generationLock = NSLock()
    private var generation = 0

    var currentGeneration: Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generation
    }

    init(store: LogStore = LogStore(), printLogs: Bool = true, streamUrl: URL? = nil) {
        self.store = store
        self.printLogs = printLogs
        Task {
            await store.setStreamUrl(streamUrl)
        }
    }

    func log(level: LogType = .default, _ message: String) {
        // the diagnostic toggle silences routine recording
        // only; errors are always recorded, or turning the
        // toggle off would also erase the failures the log
        // exists to explain
        guard level == .error || LogManager.isDiagnosticEnabled else { return }
        if printLogs {
            let prefix = level != .default ? "[\(level.toString())] " : ""
            print("\(prefix)\(message)")
        }
        let entryGeneration = currentGeneration
        Task {
            await store.addEntry(level: level, message: message, generation: entryGeneration)
        }
    }

    /// Clear the store. The generation bump is the first
    /// statement, so it happens on the caller's executor
    /// before any suspension: entries logged before this
    /// call carry the old generation and are dropped by
    /// the store whenever their write lands, entries
    /// logged after it carry the new one and survive.
    func clear() async {
        generationLock.lock()
        generation += 1
        let clearGeneration = generation
        generationLock.unlock()
        await store.clear(generation: clearGeneration)
    }

    func debug(_ message: String) {
        log(level: .debug, message)
    }

    func info(_ message: String) {
        log(level: .info, message)
    }

    func warn(_ message: String) {
        log(level: .warning, message)
    }

    func error(_ message: String) {
        log(level: .error, message)
    }
}
