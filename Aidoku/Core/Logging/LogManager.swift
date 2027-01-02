//
//  LogManager.swift
//  Aidoku
//
//  Created by Skitty on 5/24/22.
//

import Foundation

class LogManager {
    static let diagnosticEnabledKey = "Logs.diagnosticEnabled"

    static var isDiagnosticEnabled: Bool {
        UserDefaults.standard.register(defaults: [diagnosticEnabledKey: true])
        return UserDefaults.standard.bool(forKey: diagnosticEnabledKey)
    }

    static let logger = Logger(streamUrl: URL(string: UserDefaults.standard.string(forKey: "Logs.logServer") ?? ""))

    static let directory = FileManager.default.documentDirectory.appendingPathComponent("Logs", isDirectory: true)

    static func export(to fileUrl: URL? = nil) async -> URL {
        Self.directory.createDirectory()
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = fileUrl ?? Self.directory.appendingPathComponent("log_\(dateFormatter.string(from: Date())).txt")
        await Self.logger.store.export(to: url)
        return url
    }

    /// Bytes used by in-memory entries plus exported log files on disk.
    static func totalSize() async -> Int64 {
        var total = await logger.store.sizeBytes()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        for file in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func deleteAll() async {
        await logger.store.clear()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
        NotificationCenter.default.post(name: Notification.Name("Logs.deleted"), object: nil)
    }
}

 func log(_ items: Any...) {
     LogManager.logger.log(items.map { String(describing: $0) }.joined(separator: " "))
 }
