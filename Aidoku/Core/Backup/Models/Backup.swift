//
//  Backup.swift
//  Aidoku
//
//  Created by Skitty on 2/26/22.
//

import Foundation

struct Backup: Codable, Hashable, Identifiable, Sendable {
    var id: Int { hashValue }

    var library: [BackupLibraryManga]?
    var history: [BackupHistory]?
    var manga: [BackupManga]?
    var chapters: [BackupChapter]?
    var trackItems: [BackupTrackItem]?
    var readingSessions: [BackupReadingSession]?
    var vocabulary: [BackupVocabEntry]?
    var updates: [BackupUpdate]?
    var categories: [BackupCategory]?
    var sources: [BackupSource]?
    var sourceLists: [String]?
    var settings: [String: JSONAnyValue]?
    // New backups set this marker so an explicitly selected empty section remains
    // distinguishable from an omitted section. Older backups have no marker and
    // are normalized conservatively before restore.
    var includedSections: Set<String>?
    var date: Date
    var name: String?
    var automatic: Bool?
    var version: String?

    static func load(from url: URL) -> Backup? {
        guard let json = try? Data(contentsOf: url) else { return nil }

        let backup: Backup?
        if let decoded = try? PropertyListDecoder().decode(Backup.self, from: json) {
            backup = decoded
        } else {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            backup = try? decoder.decode(Backup.self, from: json)
        }
        guard var backup, backup.hasValidStoredIntegers else { return nil }
        backup.normalizeLegacyOmittedSections()
        return backup
    }

    private mutating func normalizeLegacyOmittedSections() {
        if let includedSections {
            if !includedSections.contains("library") { library = nil }
            if !includedSections.contains("history") { history = nil }
            if !includedSections.contains("manga") { manga = nil }
            if !includedSections.contains("chapters") { chapters = nil }
            if !includedSections.contains("tracking") { trackItems = nil }
            if !includedSections.contains("readingSessions") { readingSessions = nil }
            if !includedSections.contains("vocabulary") { vocabulary = nil }
            if !includedSections.contains("updates") { updates = nil }
            if !includedSections.contains("categories") { categories = nil }
            if !includedSections.contains("sourceLists") { sourceLists = nil }
            if !includedSections.contains("settings") { settings = nil }
            if !includedSections.contains("sources") { sources = nil }
            return
        }

        // Legacy files did not record selection. Empty arrays therefore mean
        // omitted, not “intentionally clear this section”; favor preserving data.
        if library?.isEmpty == true { library = nil }
        if history?.isEmpty == true { history = nil }
        if manga?.isEmpty == true { manga = nil }
        if chapters?.isEmpty == true { chapters = nil }
        if trackItems?.isEmpty == true { trackItems = nil }
        if readingSessions?.isEmpty == true { readingSessions = nil }
        if vocabulary?.isEmpty == true { vocabulary = nil }
        if updates?.isEmpty == true { updates = nil }
        if categories?.isEmpty == true { categories = nil }
        if sourceLists?.isEmpty == true { sourceLists = nil }
    }

    // Imported integers must fit their Core Data fields before restore starts
    // deleting existing records. Swift's narrowing initializers trap on overflow.
    private var hasValidStoredIntegers: Bool {
        func fitsInt16(_ value: Int) -> Bool { Int16(exactly: value) != nil }
        func fitsInt32(_ value: Int) -> Bool { Int32(exactly: value) != nil }

        return (manga ?? []).allSatisfy {
            fitsInt16($0.status) && fitsInt16($0.nsfw) && fitsInt16($0.viewer)
                && fitsInt16($0.chapterFlags ?? 0) && fitsInt32($0.editedKeys ?? 0)
        }
            && (chapters ?? []).allSatisfy { fitsInt16($0.sourceOrder) }
            && (history ?? []).allSatisfy { fitsInt16($0.progress ?? -1) && fitsInt16($0.total ?? 0) }
            && (readingSessions ?? []).allSatisfy { fitsInt16($0.pagesRead) }
            && (trackItems ?? []).allSatisfy { fitsInt16($0.chapterOffset ?? 0) }
            && (categories ?? []).allSatisfy { fitsInt16($0.sort ?? 0) }
            && (vocabulary ?? []).allSatisfy { fitsInt16($0.clozeOffset ?? 0) && fitsInt16($0.page) }
    }
}
