//
//  DownloadCache.swift
//  Aidoku
//
//  Created by Skitty on 5/13/22.
//

import Foundation

// cache of downloads directory contents on the filesystem
// TODO: should probably be reloaded every once in a while so we can recheck filesystem for user modifications
actor DownloadCache {
    struct Directory {
        var url: URL
        var subdirectories: [String: Directory] = [:]
    }

    nonisolated private let downloadsDirectory: URL
    private var rootDirectory: Directory
    private var loadedManga: Set<MangaIdentifier> = []

    init(directory: URL = DownloadManager.directory) {
        downloadsDirectory = directory
        rootDirectory = Directory(url: directory)
    }

    // Load only the requested manga on this actor, keeping filesystem work off the main actor.
    private func load(_ manga: MangaIdentifier) {
        guard loadedManga.insert(manga).inserted else { return }
        let sourceKey = manga.sourceKey.directoryName
        let mangaKey = manga.mangaKey.directoryName
        let sourceURL = directory(sourceKey: manga.sourceKey)
        let mangaURL = directory(for: manga)
        var chapters: [String: Directory] = [:]
        for entry in mangaURL.contents {
            let isDirectory = entry.isDirectory
            guard isDirectory || entry.pathExtension.lowercased() == "cbz" else { continue }
            let key = isDirectory ? entry.lastPathComponent : entry.deletingPathExtension().lastPathComponent
            chapters[key] = Directory(url: entry)
        }
        if rootDirectory.subdirectories[sourceKey] == nil {
            rootDirectory.subdirectories[sourceKey] = Directory(url: sourceURL)
        }
        rootDirectory.subdirectories[sourceKey]?.subdirectories[mangaKey] = Directory(
            url: mangaURL,
            subdirectories: chapters
        )
    }

    // add chapter to directory cache
    func add(chapter: ChapterIdentifier) {
        load(chapter.mangaIdentifier)
        let sourceKey = chapter.sourceKey.directoryName
        let mangaKey = chapter.mangaKey.directoryName
        if rootDirectory.subdirectories[sourceKey]?.subdirectories[mangaKey] == nil {
            rootDirectory.subdirectories[sourceKey]?.subdirectories[mangaKey] = Directory(
                url: directory(for: chapter.mangaIdentifier)
            )
        }
        rootDirectory.subdirectories[sourceKey]?
            .subdirectories[mangaKey]?
            .subdirectories[chapter.chapterKey.directoryName] = Directory(url: directory(for: chapter))
    }

    func invalidate(manga: MangaIdentifier) {
        loadedManga.remove(manga)
        rootDirectory.subdirectories[manga.sourceKey.directoryName]?
            .subdirectories[manga.mangaKey.directoryName] = nil
    }

    func remove(manga: MangaIdentifier) {
        load(manga)
        rootDirectory.subdirectories[manga.sourceKey.directoryName]?
            .subdirectories[manga.mangaKey.directoryName] = nil
    }

    func remove(chapter: ChapterIdentifier) {
        load(chapter.mangaIdentifier)
        rootDirectory.subdirectories[chapter.sourceKey.directoryName]?
            .subdirectories[chapter.mangaKey.directoryName]?
            .subdirectories[chapter.chapterKey.directoryName] = nil
    }

    @discardableResult
    func removeAll() -> Bool {
        guard downloadsDirectory.exists else {
            rootDirectory = Directory(url: downloadsDirectory)
            loadedManga.removeAll()
            return true
        }
        do {
            try FileManager.default.removeItem(at: downloadsDirectory)
        } catch {
            rootDirectory = Directory(url: downloadsDirectory)
            loadedManga.removeAll()
            LogManager.logger.error("Failed to remove downloads directory: \(error)")
            return false
        }
        guard !downloadsDirectory.exists else {
            rootDirectory = Directory(url: downloadsDirectory)
            loadedManga.removeAll()
            return false
        }
        rootDirectory = Directory(url: downloadsDirectory)
        loadedManga.removeAll()
        return true
    }
}

extension DownloadCache {
    // check if a chapter has a download directory
    func isChapterDownloaded(identifier: ChapterIdentifier) -> Bool {
        load(identifier.mangaIdentifier)
        guard
            let sourceDirectory = rootDirectory.subdirectories[identifier.sourceKey.directoryName],
            let mangaDirectory = sourceDirectory.subdirectories[identifier.mangaKey.directoryName]
        else {
            return false
        }
        return mangaDirectory.subdirectories[identifier.chapterKey.directoryName] != nil
    }

    // check if any chapter subdirectories exist
    func hasDownloadedChapter(from identifier: MangaIdentifier) -> Bool {
        load(identifier)
        guard
            let sourceDirectory = rootDirectory.subdirectories[identifier.sourceKey.directoryName],
            let mangaDirectory = sourceDirectory.subdirectories[identifier.mangaKey.directoryName]
        else {
            return false
        }
        return mangaDirectory.subdirectories.contains { !$0.value.url.lastPathComponent.hasPrefix(".tmp") }
    }
}

// MARK: Directory Provider
extension DownloadCache {
    nonisolated func directory(sourceKey: String) -> URL {
        downloadsDirectory
            .appendingSafePathComponent(sourceKey)
    }

    nonisolated func directory(for manga: MangaIdentifier) -> URL {
        downloadsDirectory
            .appendingSafePathComponent(manga.sourceKey)
            .appendingSafePathComponent(manga.mangaKey)
    }

    nonisolated func directory(for chapter: ChapterIdentifier) -> URL {
        downloadsDirectory
            .appendingSafePathComponent(chapter.sourceKey)
            .appendingSafePathComponent(chapter.mangaKey)
            .appendingSafePathComponent(chapter.chapterKey)
    }

    /// Prefix of the directory a chapter is downloaded into before it is promoted to a chapter.
    nonisolated static let tmpDirectoryPrefix = ".tmp_"

    nonisolated func tmpDirectory(for chapter: ChapterIdentifier) -> URL {
        downloadsDirectory
            .appendingSafePathComponent(chapter.sourceKey)
            .appendingSafePathComponent(chapter.mangaKey)
            .appendingSafePathComponent("\(Self.tmpDirectoryPrefix)\(chapter.chapterKey)")
    }

    // marker file for failed downloads, which is contained inside a .tmp directory
    nonisolated static let failureMarkerName = ".failed"

    nonisolated func failureMarker(inTmpDirectory directory: URL) -> URL {
        directory.appendingPathComponent(Self.failureMarkerName)
    }

    /// Whether a staging directory holds a download that failed rather than one still running.
    nonisolated func hasFailureMarker(inTmpDirectory directory: URL) -> Bool {
        failureMarker(inTmpDirectory: directory).exists
    }
}
