//
//  LogManager.swift
//  Aidoku
//
//  Created by Skitty on 5/24/22.
//

import Foundation

class LogManager {
    static let diagnosticEnabledKey = "Logs.diagnosticEnabled"

    /// Posted after deleteAll() has cleared the store and
    /// removed the exported files, so size displays can
    /// refresh against the post-delete state.
    static let deletedNotification = Notification.Name("Logs.deleted")

    /// The default (on) is registered once at launch in
    /// AppDelegate; reading it here must stay a plain
    /// lookup, not a register(defaults:) per log entry.
    static var isDiagnosticEnabled: Bool {
        UserDefaults.standard.bool(forKey: diagnosticEnabledKey)
    }

    static let logger = Logger(streamUrl: URL(string: UserDefaults.standard.string(forKey: "Logs.logServer") ?? ""))

    static let directory = FileManager.default.documentDirectory.appendingPathComponent("Logs", isDirectory: true)

    static func export(to fileUrl: URL? = nil) async -> URL {
        Self.directory.createDirectory()
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = fileUrl ?? Self.directory.appendingPathComponent("log_\(dateFormatter.string(from: Date())).txt")
        // capture the generation before suspending: if the
        // user deletes the logs while this export is in
        // flight, the store refuses the stale write instead
        // of recreating a deleted log file
        let generation = Self.logger.currentGeneration
        await Self.logger.store.export(to: url, generation: generation)
        return url
    }

    /// Exported log files on disk: only the log_*.txt files
    /// export() creates. Size accounting and deletion share
    /// this exact set, so the displayed usage is precisely
    /// what deleting reclaims and nothing else in the
    /// directory is ever counted or removed.
    private static func exportedLogFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        )) ?? []
        return files.filter { file in
            file.lastPathComponent.hasPrefix("log_")
                && file.pathExtension == "txt"
                && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    /// Bytes used by in-memory entries plus exported log
    /// files on disk.
    static func totalSize() async -> Int64 {
        var total = await logger.store.sizeBytes()
        for file in exportedLogFiles() {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func deleteAll() async {
        await logger.clear()
        for file in exportedLogFiles() {
            try? FileManager.default.removeItem(at: file)
        }
        NotificationCenter.default.post(name: deletedNotification, object: nil)
    }
}

 func log(_ items: Any...) {
     LogManager.logger.log(items.map { String(describing: $0) }.joined(separator: " "))
 }
