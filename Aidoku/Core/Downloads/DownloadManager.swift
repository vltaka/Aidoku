//
//  DownloadManager.swift
//  Aidoku
//
//  Created by Skitty on 5/2/22.
//

import AidokuRunner
import Foundation
import ZIPFoundation

/*
 File Structure:
   Downloads/
     sourceId/
       mangaId/
         chapterId/
           .metadata.json     Chapter info stored here     (title, chapter number, volume number, source order)
           001.png
           002.png
           ...
 */

// global class to manage downloads
actor DownloadManager {
    static let shared = DownloadManager()

    static let directory = FileManager.default.documentDirectory.appendingPathComponent("Downloads", isDirectory: true)

    private let cache: DownloadCache = .init()
    private let queue: DownloadQueue

    // for UI
    private var downloadedMangaCache: [DownloadedMangaInfo] = []
    private var lastCacheUpdate: Date = .distantPast
    private var downloadedMangaCacheRevision = UUID()
    private let cacheValidityDuration: TimeInterval = 60 // 1 minute

    init() {
        self.queue = DownloadQueue(cache: cache)
        if !Self.directory.exists {
            Self.directory.createDirectory()
        }
        Task {
            await self.queue.setOnCompletion { @Sendable in
                Task { @MainActor in
                    await self.invalidateDownloadedMangaCache()
                }
            }
        }
    }

    func loadQueueState() async {
        await queue.loadQueueState()

        // fetch loaded downloads to notify ui about
        let downloads = await queue.queue.flatMap(\.value)
        if !downloads.isEmpty {
            NotificationCenter.default.post(name: .downloadsQueued, object: downloads)
        }
    }

    nonisolated static func archiveURL(for chapterDirectory: URL) -> URL {
        let canonicalURL = chapterDirectory.appendingPathExtension("cbz")
        if canonicalURL.exists { return canonicalURL }
        return chapterDirectory.deletingLastPathComponent().contents.first {
            !$0.isDirectory && $0.pathExtension.lowercased() == "cbz"
                && $0.deletingPathExtension().lastPathComponent == chapterDirectory.lastPathComponent
        } ?? canonicalURL
    }

    func getDownloadedPages(for chapter: ChapterIdentifier) async -> [AidokuRunner.Page] {
        let directory = cache.directory(for: chapter)

        let archiveURL = Self.archiveURL(for: directory)
        if archiveURL.exists {
            return LocalFileManager.shared.readPages(from: archiveURL)
        } else {
            var descriptionFiles: [URL] = []

            var pages = directory.contents
                .sorted {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
                .compactMap { url -> AidokuRunner.Page? in
                    guard !url.lastPathComponent.hasPrefix(".") else {
                        return nil
                    }
                    if LocalFileManager.allowedTextExtensions.contains(url.pathExtension) {
                        // add description file to list
                        if url.lastPathComponent.hasSuffix("desc.txt") {
                            descriptionFiles.append(url)
                            return nil
                        }
                        // otherwise, load file as text
                        let text: String? = try? String(contentsOf: url)
                        guard let text else { return nil }
                        return AidokuRunner.Page(content: .text(text))
                    } else if LocalFileManager.allowedImageExtensions.contains(url.pathExtension) {
                        // load file as image
                        return AidokuRunner.Page(content: .url(url: url, context: nil))
                    } else {
                        return nil
                    }
                }

            // load descriptions from files
            for descriptionFile in descriptionFiles {
                guard
                    let index = descriptionFile
                        .deletingPathExtension()
                        .lastPathComponent
                        .split(separator: ".", maxSplits: 1)
                        .first
                        .flatMap({ Int($0) }),
                    index > 0,
                    index <= pages.count
                else { continue }
                pages[index - 1].hasDescription = true
                pages[index - 1].description = try? String(contentsOf: descriptionFile)
            }

            return pages
        }
    }

    func isChapterDownloaded(chapter: ChapterIdentifier) async -> Bool {
        await cache.isChapterDownloaded(identifier: chapter)
    }

    func hasDownloadedChapter(from identifier: MangaIdentifier) async -> Bool {
        await cache.hasDownloadedChapter(from: identifier)
    }

    func downloadsCount(for identifier: MangaIdentifier) -> Int {
        cache.directory(for: identifier)
            .contents
            .filter { ($0.isDirectory || $0.pathExtension.lowercased() == "cbz") && !$0.lastPathComponent.hasPrefix(".tmp") }
            .count
    }

    func hasQueuedDownloads() async -> Bool {
        await queue.hasQueuedDownloads()
    }

    nonisolated func getDownloadStatus(for chapter: ChapterIdentifier) -> DownloadStatus {
        let chapterDirectory = cache.directory(for: chapter)
        if chapterDirectory.exists || Self.archiveURL(for: chapterDirectory).exists {
            return .finished
        } else {
            let tmpDirectory = cache.tmpDirectory(for: chapter)
            if tmpDirectory.exists {
                return cache.hasFailureMarker(inTmpDirectory: tmpDirectory) ? .failed : .queued
            } else {
                return .none
            }
        }
    }

    /// Scan the manga directory once on this actor instead of querying every
    /// chapter (and repeatedly enumerating archive names) on the main actor.
    func getDownloadStatuses(for manga: MangaIdentifier, chapterKeys: [String]) -> [String: DownloadStatus] {
        Self.downloadStatuses(in: cache.directory(for: manga), chapterKeys: chapterKeys)
    }

    nonisolated static func downloadStatuses(in directory: URL, chapterKeys: [String]) -> [String: DownloadStatus] {
        guard !chapterKeys.isEmpty else { return [:] }
        var finished = Set<String>()
        var staged: [String: URL] = [:]
        for entry in directory.contentsIncludingHidden {
            if entry.isDirectory {
                let name = entry.lastPathComponent
                finished.insert(name)
                if name.hasPrefix(DownloadCache.tmpDirectoryPrefix) {
                    staged[String(name.dropFirst(DownloadCache.tmpDirectoryPrefix.count))] = entry
                }
            } else if entry.pathExtension.lowercased() == "cbz" {
                finished.insert(entry.deletingPathExtension().lastPathComponent)
            }
        }
        var statuses: [String: DownloadStatus] = [:]
        for key in chapterKeys {
            let filename = key.directoryName
            if finished.contains(filename) {
                statuses[key] = .finished
            } else if let temporaryDirectory = staged[filename] {
                let failed = temporaryDirectory.appendingPathComponent(DownloadCache.failureMarkerName).exists
                statuses[key] = failed ? .failed : .queued
            } else {
                statuses[key] = DownloadStatus.none
            }
        }
        return statuses
    }

    nonisolated func getMangaDirectoryUrl(identifier: MangaIdentifier) -> URL? {
        let path = cache.directory(for: identifier).path
        return URL(string: "shareddocuments://\(path)")
    }

    func getCompressedFile(for chapter: ChapterIdentifier) -> URL? {
        let chapterDirectory = cache.directory(for: chapter)
        let chapterFile = Self.archiveURL(for: chapterDirectory)
        if chapterFile.exists {
            return chapterFile
        }
        // otherwise we can compress it ourselves
        let exportDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tmpFile = exportDirectory.appendingPathComponent(chapterFile.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
            try FileManager.default.zipItem(at: chapterDirectory, to: tmpFile, shouldKeepParent: false)
            return tmpFile
        } catch {
            return nil
        }
    }
}

// MARK: File Management

extension DownloadManager {
    private func chapters(for manga: AidokuRunner.Manga) async -> [AidokuRunner.Chapter] {
        if let chapters = manga.chapters {
            return chapters
        }
        return await CoreDataManager.shared.getChapters(mangaId: manga.identifier).map { $0.toNew() }
    }

    /// Download all chapters for a manga.
    func downloadAll(manga: AidokuRunner.Manga) async {
        let allChapters = await chapters(for: manga)

        var chaptersToDownload: [AidokuRunner.Chapter] = []

        for chapter in allChapters {
            guard !chapter.locked else { continue }
            let identifier = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
            let downloaded = await isChapterDownloaded(chapter: identifier)
            if !downloaded {
                chaptersToDownload.append(chapter)
            }
        }

        await download(manga: manga, chapters: chaptersToDownload.reversed())
    }

    /// Download unread chapters for a manga.
    func downloadUnread(manga: AidokuRunner.Manga, limit: Int? = nil) async {
        if let limit, limit <= 0 { return }

        let readingHistory = await CoreDataManager.shared.getReadingHistory(mangaId: manga.identifier)
        let allChapters = await chapters(for: manga)
        let queuedDownloads = await queue.queue[manga.sourceKey] ?? []
        let queuedChapters = Set(queuedDownloads.map(\.chapterIdentifier))

        var chaptersToDownload: [AidokuRunner.Chapter] = []

        for chapter in allChapters.reversed() {
            guard !chapter.locked else { continue }
            let isUnread = readingHistory[chapter.key] == nil || readingHistory[chapter.key]?.page != -1
            guard isUnread else { continue }
            let identifier = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
            guard !queuedChapters.contains(identifier) else { continue }
            let downloaded = await isChapterDownloaded(chapter: identifier)
            if !downloaded {
                chaptersToDownload.append(chapter)
                if let limit, chaptersToDownload.count >= limit { break }
            }
        }

        await download(manga: manga, chapters: chaptersToDownload)
    }

    /// Download given chapters from a manga.
    func download(manga: AidokuRunner.Manga, chapters: [AidokuRunner.Chapter]) async {
        let downloads = await queue.add(chapters: chapters, manga: manga, autoStart: true)
        NotificationCenter.default.post(
            name: .downloadsQueued,
            object: downloads
        )
        // Invalidate cache since new downloads may affect the list
        invalidateDownloadedMangaCache()
    }

    /// Remove downloads for specified chapters.
    @discardableResult
    func delete(chapters: [ChapterIdentifier]) async -> Bool {
        await queue.cancelDownloads(for: chapters)
        var allRemoved = true
        for chapter in chapters {
            let directory = cache.directory(for: chapter)
            let archiveURL = Self.archiveURL(for: directory)
            let tmpDirectory = cache.tmpDirectory(for: chapter)

            if directory.exists || archiveURL.exists || tmpDirectory.exists {
                let removedDirectory = removeDownloadItem(at: directory)
                let removedArchive = removeDownloadItem(at: archiveURL)
                let removedTmpDirectory = removeDownloadItem(at: tmpDirectory)
                let removed = removedDirectory && removedArchive && removedTmpDirectory
                guard removed else {
                    allRemoved = false
                    await cache.invalidate(manga: chapter.mangaIdentifier)
                    LogManager.logger.error("Failed to remove downloaded chapter: \(chapter)")
                    continue
                }
                await cache.remove(chapter: chapter)

                // check if all chapters have been removed (then remove manga directory)
                let manga = chapter.mangaIdentifier
                let hasRemainingChapters = cache.directory(for: manga)
                    .contentsIncludingHidden
                    .contains {
                        guard $0.isDirectory || $0.pathExtension.lowercased() == "cbz" else { return false }
                        guard !$0.lastPathComponent.hasPrefix(DownloadCache.tmpDirectoryPrefix) else {
                            // a failed download counts as remaining
                            return cache.hasFailureMarker(inTmpDirectory: $0)
                        }
                        return true
                    }
                if !hasRemainingChapters {
                    if !(await deleteChapters(for: manga)) { allRemoved = false }
                } else {
                    NotificationCenter.default.post(name: .downloadRemoved, object: chapter)
                }
            }
        }
        // Invalidate cache for UI
        invalidateDownloadedMangaCache()
        return allRemoved
    }

    @discardableResult
    func deleteChapters(for manga: MangaIdentifier) async -> Bool {
        await queue.cancelDownloads(for: manga)
        let mangaDirectory = cache.directory(for: manga)
        guard removeDownloadItem(at: mangaDirectory) else {
            await cache.invalidate(manga: manga)
            LogManager.logger.error("Failed to remove downloaded manga: \(manga)")
            invalidateDownloadedMangaCache()
            return false
        }
        await cache.remove(manga: manga)

        // remove source directory if there are no more manga folders
        let sourceDirectory = cache.directory(sourceKey: manga.sourceKey)
        if sourceDirectory.exists, sourceDirectory.contents.isEmpty {
            if !removeDownloadItem(at: sourceDirectory) {
                LogManager.logger.error("Failed to remove empty download source directory: \(sourceDirectory)")
            }
        }

        NotificationCenter.default.post(name: .downloadsRemoved, object: manga)
        // Invalidate cache for UI
        invalidateDownloadedMangaCache()
        return true
    }

    private func removeDownloadItem(at url: URL) -> Bool {
        guard url.exists else { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return !url.exists
        } catch {
            LogManager.logger.error("Failed to remove download item \(url): \(error)")
            return false
        }
    }

    @discardableResult
    func deleteAll() async -> Bool {
        await queue.cancelAll()
        let removed = await cache.removeAll()
        guard removed else {
            invalidateDownloadedMangaCache()
            LogManager.logger.error("Failed to remove all downloads")
            return false
        }
        downloadedMangaCache = []
        lastCacheUpdate = .distantPast
        invalidateDownloadedMangaCache()
        NotificationCenter.default.post(name: .downloadsRemoved, object: nil)
        return true
    }
}

// MARK: Queue Control

extension DownloadManager {
    func isQueuePaused() async -> Bool {
        !(await queue.isRunning())
    }

    func getDownloadQueue() async -> [String: [Download]] {
        await queue.queue
    }

    func pauseDownloads() async {
        await queue.pause()
        NotificationCenter.default.post(name: .downloadsPaused, object: nil)
        // Invalidate cache since paused state may affect display
        invalidateDownloadedMangaCache()
    }

    func resumeDownloads() async {
        await queue.resume()
        NotificationCenter.default.post(name: .downloadsResumed, object: nil)
        // Invalidate cache since resumed state may affect display
        invalidateDownloadedMangaCache()
    }

    func cancelDownload(for chapter: ChapterIdentifier) async {
        await queue.cancelDownload(for: chapter)
        // Invalidate cache since cancelled downloads may affect display
        invalidateDownloadedMangaCache()
    }

    func cancelDownloads(for chapters: [ChapterIdentifier] = []) async {
        if chapters.isEmpty {
            await queue.cancelAll()
        } else {
            await queue.cancelDownloads(for: chapters)
        }
        // Invalidate cache since cancelled downloads may affect display
        invalidateDownloadedMangaCache()
    }

    func onProgress(for chapter: ChapterIdentifier, block: @Sendable @escaping (Int, Int) -> Void) async {
        await queue.onProgress(for: chapter, block: block)
    }

    func removeProgressBlock(for chapter: ChapterIdentifier) async {
        await queue.removeProgressBlock(for: chapter)
    }
}

// MARK: - Downloads UI Support
extension DownloadManager {
    /// Get all downloaded manga with metadata from CoreData if available
    func getAllDownloadedManga() async -> [DownloadedMangaInfo] {
        // Return cached result if still valid
        let now = Date()
        if now.timeIntervalSince(lastCacheUpdate) < cacheValidityDuration {
            return downloadedMangaCache
        }

        let cacheRevision = downloadedMangaCacheRevision
        var downloadedManga: [DownloadedMangaInfo] = []

        // Ensure downloads directory exists
        guard Self.directory.exists else {
            downloadedMangaCache = []
            lastCacheUpdate = now
            return []
        }

        // Scan source directories
        let sourceDirectories = Self.directory.contents.filter { $0.isDirectory }

        for sourceDirectory in sourceDirectories {
            let sourceId = sourceDirectory.lastPathComponent
            let mangaDirectories = sourceDirectory.contents.filter { $0.isDirectory }

            for mangaDirectory in mangaDirectories {
                let mangaId = mangaDirectory.lastPathComponent

                // Count chapters and calculate total size, including from failed downloads
                let chapterDirectories = mangaDirectory.contentsIncludingHidden.filter {
                    guard $0.isDirectory || $0.pathExtension.lowercased() == "cbz" else { return false }
                    guard $0.lastPathComponent.hasPrefix(DownloadCache.tmpDirectoryPrefix) else { return true }
                    return cache.hasFailureMarker(inTmpDirectory: $0)
                }

                guard !chapterDirectories.isEmpty else { continue }

                let totalSize = await calculateDirectorySize(mangaDirectory, includingHidden: true)
                let chapterCount = chapterDirectories.count

                // Try to load metadata from the manga directory first
                let firstComicInfo = findComicInfo(in: mangaDirectory)
                let extraData = firstComicInfo?.extraData()

                // Fallback to CoreData only if no stored metadata exists
                let mangaMetadata = if let firstComicInfo {
                    (
                        title: firstComicInfo.series,
                        coverUrl: mangaDirectory.appendingPathComponent("cover.png").absoluteString,
                        isInLibrary: await withCheckedContinuation { continuation in
                            CoreDataManager.shared.container.performBackgroundTask { context in
                                let isInLibrary = CoreDataManager.shared.hasLibraryManga(
                                    mangaId: .init(sourceKey: sourceId, mangaKey: extraData?.mangaKey ?? mangaId),
                                    context: context
                                )
                                continuation.resume(returning: isInLibrary)
                            }
                        },
                        actualMangaId: extraData?.mangaKey ?? mangaId
                    )
                } else {
                    await withCheckedContinuation { continuation in
                        CoreDataManager.shared.container.performBackgroundTask { context in
                            // First try direct lookup with the directory name
                            var mangaObject = CoreDataManager.shared.getManga(
                                mangaId: .init(sourceKey: sourceId, mangaKey: extraData?.mangaKey ?? mangaId),
                                context: context
                            )
                            var isInLibrary = CoreDataManager.shared.hasLibraryManga(
                                mangaId: .init(sourceKey: sourceId, mangaKey: extraData?.mangaKey ?? mangaId),
                                context: context
                            )

                            // If not found, try to find a manga whose sanitized ID matches the directory name
                            if mangaObject == nil {
                                let allMangaForSource = CoreDataManager.shared.getManga(context: context)
                                    .filter { $0.sourceId == sourceId }

                                for candidateManga in allMangaForSource {
                                    let candidateId = candidateManga.id
                                    if candidateId.directoryName == mangaId {
                                        mangaObject = candidateManga
                                        isInLibrary = CoreDataManager.shared.hasLibraryManga(
                                            mangaId: .init(sourceKey: sourceId, mangaKey: candidateId),
                                            context: context
                                        )
                                        break
                                    }
                                }
                            }

                            let result = (
                                title: mangaObject?.title,
                                coverUrl: mangaObject?.cover,
                                isInLibrary: isInLibrary,
                                actualMangaId: mangaObject?.id ?? mangaId
                            )
                            continuation.resume(returning: result)
                        }
                    }
                }

                let downloadedMangaInfo = DownloadedMangaInfo(
                    sourceId: sourceId,
                    mangaId: mangaMetadata.actualMangaId, // Use the actual manga ID, not directory name
                    directoryMangaId: mangaId, // Keep directory name for file access
                    title: mangaMetadata.title,
                    coverUrl: mangaMetadata.coverUrl,
                    totalSize: totalSize,
                    chapterCount: chapterCount,
                    isInLibrary: mangaMetadata.isInLibrary
                )

                downloadedManga.append(downloadedMangaInfo)
            }
        }

        // Sort by source ID, then by title/manga ID
        downloadedManga.sort { lhs, rhs in
            if lhs.sourceId != rhs.sourceId {
                return lhs.sourceId < rhs.sourceId
            }
            return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
        }

        // Mutations can invalidate the snapshot while metadata/size requests await.
        if downloadedMangaCacheRevision == cacheRevision {
            downloadedMangaCache = downloadedManga
            lastCacheUpdate = now
        }

        return downloadedManga
    }

    /// Get downloaded chapters for a specific manga
    func getDownloadedChapters(for identifier: MangaIdentifier) async -> [DownloadedChapterInfo] {
        await getDownloadedChapters(in: cache.directory(for: identifier))
    }

    func getDownloadedChapters(in mangaDirectory: URL) async -> [DownloadedChapterInfo] {
        guard mangaDirectory.exists else { return [] }

        let chapterDirectories = mangaDirectory.contents.filter {
            ($0.isDirectory || $0.pathExtension.lowercased() == "cbz")
                && !$0.lastPathComponent.hasPrefix(DownloadCache.tmpDirectoryPrefix)
        }
        let failedDirectories = mangaDirectory.contentsIncludingHidden.filter {
            $0.isDirectory && $0.lastPathComponent.hasPrefix(DownloadCache.tmpDirectoryPrefix)
                && cache.hasFailureMarker(inTmpDirectory: $0)
        }

        var chapters: [DownloadedChapterInfo] = []
        let entries = chapterDirectories.map { ($0, false) } + failedDirectories.map { ($0, true) }

        for (chapterDirectory, failed) in entries {
            let chapterId = if failed {
                String(chapterDirectory.lastPathComponent.dropFirst(DownloadCache.tmpDirectoryPrefix.count))
            } else if chapterDirectory.isDirectory {
                chapterDirectory.lastPathComponent
            } else {
                chapterDirectory.deletingPathExtension().lastPathComponent
            }
            let size = await calculateDirectorySize(chapterDirectory)

            // Get directory creation date as download date
            let attributes = try? FileManager.default.attributesOfItem(atPath: chapterDirectory.path)
            let downloadDate = attributes?[.creationDate] as? Date

            // Try to load metadata from the chapter directory
            let metadata = getComicInfo(in: chapterDirectory)

            let chapterInfo = DownloadedChapterInfo(
                chapterId: chapterId,
                title: metadata?.title,
                chapterNumber: metadata?.number.flatMap { Float($0) },
                volumeNumber: metadata?.volume.flatMap { Float($0) },
                size: size,
                downloadDate: downloadDate,
                failed: failed,
                chapter: metadata?.toChapter()
            )

            chapters.append(chapterInfo)
        }

        // Sort chapters by ID
        return chapters.sorted { lhs, rhs in
            // Try to sort numerically if possible, otherwise alphabetically
            if let lhsNum = Double(lhs.chapterId), let rhsNum = Double(rhs.chapterId) {
                return lhsNum < rhsNum
            }
            return lhs.chapterId.localizedStandardCompare(rhs.chapterId) == .orderedAscending
        }
    }

    @discardableResult
    func saveChapterMetadata(manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter, to directory: URL) -> Bool {
        let xml = ComicInfo.load(manga: manga, chapter: chapter).export()
        guard let data = xml.data(using: .utf8) else { return false }
        do {
            let metadataURL = directory.appendingPathComponent("ComicInfo.xml")
            try data.write(to: metadataURL)
            return true
        } catch {
            LogManager.logger.error("Failed to save chapter metadata: \(error)")
            return false
        }
    }

    /// Load chapter metadata from chapter directory.
    private func getComicInfo(in directory: URL) -> ComicInfo? {
        do {
            if !directory.isDirectory, directory.pathExtension.lowercased() == "cbz" {
                return ComicInfo.load(from: directory)
            }

            guard directory.isDirectory else { return nil }

            let xmlURL = directory.appendingPathComponent("ComicInfo.xml")
            if xmlURL.exists {
                let data = try Data(contentsOf: xmlURL)
                if
                    let string = String(data: data, encoding: .utf8),
                    let comicInfo = ComicInfo.load(xmlString: string)
                {
                    return comicInfo
                }
            }

            return nil
        } catch {
            LogManager.logger.error("Failed to load chapter metadata: \(error)")
            return nil
        }
    }

    /// Load metadata from manga directory.
    private func findComicInfo(in directory: URL) -> ComicInfo? {
        // check for ComicInfo.xml in any subdirectory
        for entry in directory.contents where entry.isDirectory || entry.pathExtension.lowercased() == "cbz" {
            if let comicInfo = getComicInfo(in: entry) {
                return comicInfo
            }
        }

        return nil
    }

    /// Calculate the total size of a directory in bytes.
    private func calculateDirectorySize(_ directory: URL, includingHidden: Bool = false) async -> Int64 {
        guard directory.exists else { return 0 }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var totalSize: Int64 = 0

                if directory.isDirectory {
                    if let enumerator = FileManager.default.enumerator(
                        at: directory,
                        includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                        options: includingHidden ? [] : [.skipsHiddenFiles]
                    ) {
                        for case let fileURL as URL in enumerator {
                            do {
                                let resourceValues = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                                if resourceValues.isRegularFile == true {
                                    totalSize += Int64(resourceValues.fileSize ?? 0)
                                }
                            } catch {
                                // Skip files that can't be accessed
                                continue
                            }
                        }
                    }
                } else {
                    let resourceValues = try? directory.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if let resourceValues, resourceValues.isRegularFile == true {
                        totalSize = Int64(resourceValues.fileSize ?? 0)
                    }
                }

                continuation.resume(returning: totalSize)
            }
        }
    }

    /// Get formatted total download size string
    func getFormattedTotalDownloadedSize() async -> String {
        let totalSize = if Self.directory.exists {
            await calculateDirectorySize(Self.directory, includingHidden: true)
        } else {
            Int64(0)
        }
        return ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
    }

    /// Invalidate the downloaded manga cache (call when downloads are added/removed)
    private func invalidateDownloadedMangaCache() {
        downloadedMangaCacheRevision = UUID()
        lastCacheUpdate = .distantPast
    }
}

extension DownloadManager {
    /// Check if there is any old metadata files that need migration.
    func checkForOldMetadata() -> Bool {
        for sourceDirectory in Self.directory.contents where sourceDirectory.isDirectory {
            for mangaDirectory in sourceDirectory.contents where mangaDirectory.isDirectory {
                if mangaDirectory.appendingPathComponent(".manga_metadata.json").exists {
                    return true
                }
                for chapterDirectory in mangaDirectory.contents where chapterDirectory.isDirectory {
                    if chapterDirectory.appendingPathComponent(".metadata.json").exists {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Migrate old metadata files to new format.
    func migrateOldMetadata(in directory: URL = DownloadManager.directory) {
        for sourceDirectory in directory.contents where sourceDirectory.isDirectory {
            for mangaDirectory in sourceDirectory.contents where mangaDirectory.isDirectory {
                let mangaMetadataUrl = mangaDirectory.appendingPathComponent(".manga_metadata.json")
                do {
                    var seriesTitle: String?
                    if mangaMetadataUrl.exists {
                        let data = try Data(contentsOf: mangaMetadataUrl)
                        let metadata = try JSONDecoder().decode(MangaMetadata.self, from: data)
                        seriesTitle = metadata.title
                        if let thumbnailBase64 = metadata.thumbnailBase64 {
                            guard let imageData = Data(base64Encoded: thumbnailBase64) else {
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            try imageData.write(to: mangaDirectory.appendingPathComponent("cover.png"), options: .atomic)
                        }
                    }
                    for chapterDirectory in mangaDirectory.contents where chapterDirectory.isDirectory {
                        let chapterMetadataUrl = chapterDirectory.appendingPathComponent(".metadata.json")
                        guard chapterMetadataUrl.exists else { continue }
                        let data = try Data(contentsOf: chapterMetadataUrl)
                        let metadata = try JSONDecoder().decode(ChapterMetadata.self, from: data)
                        let volume: Int?
                        if let volumeNumber = metadata.volumeNumber {
                            guard let value = Int(exactly: floor(Double(volumeNumber))) else {
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            volume = value
                        } else {
                            volume = nil
                        }
                        let xml = ComicInfo(
                            title: metadata.title,
                            series: seriesTitle,
                            number: metadata.chapterNumber.map { String($0) },
                            volume: volume
                        ).export()
                        try Data(xml.utf8).write(to: chapterDirectory.appendingPathComponent("ComicInfo.xml"), options: .atomic)
                        try FileManager.default.removeItem(at: chapterMetadataUrl)
                    }
                    if mangaMetadataUrl.exists {
                        try FileManager.default.removeItem(at: mangaMetadataUrl)
                    }
                } catch {
                    LogManager.logger.error("Unable to migrate download metadata at \(mangaDirectory.lastPathComponent): \(error)")
                }
            }
        }
        invalidateDownloadedMangaCache()
    }

    private struct ChapterMetadata: Codable {
        let title: String?
        let chapterNumber: Float?
        let volumeNumber: Float?
        var chapter: AidokuRunner.Chapter?
    }

    private struct MangaMetadata: Codable {
        let mangaId: String?
        let title: String?
        let cover: String?
        let thumbnailBase64: String?
        let description: String?
    }
}
