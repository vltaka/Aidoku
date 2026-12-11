//
//  LocalFileDataManager.swift
//  Aidoku
//
//  Created by Skitty on 6/10/25.
//

import AidokuRunner
import CoreData
import ZIPFoundation

final actor LocalFileDataManager {
    static let shared = LocalFileDataManager()

    private let context: NSManagedObjectContext
    private let documentsDirectory: URL
    private let saveContext: @Sendable (NSManagedObjectContext) throws -> Void
    private let objectExecutor: ObjectActorSerialExecutor
    public nonisolated let unownedExecutor: UnownedSerialExecutor

    init(
        context: NSManagedObjectContext? = nil,
        documentsDirectory: URL? = nil,
        save: @escaping @Sendable (NSManagedObjectContext) throws -> Void = { try $0.save() }
    ) {
        let context = context ?? CoreDataManager.shared.container.newBackgroundContext()
        self.context = context
        self.documentsDirectory = documentsDirectory ?? FileManager.default.documentDirectory
        self.saveContext = save
        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
        self.objectExecutor = ObjectActorSerialExecutor(context: context)
        self.unownedExecutor = objectExecutor.asUnownedSerialExecutor()
    }
}

// MARK: Checking
extension LocalFileDataManager {
    // check if a series exists in the db with the given name (id)
    func hasSeries(id: String) -> Bool {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", id, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        return (try? context.count(for: request)) == 1
    }

    func hasArchive(mangaId: String, url: URL) -> Bool {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "mangaId == %@ AND sourceId == %@ AND fileInfo.path == %@",
            mangaId, LocalSourceRunner.sourceKey, removeDocumentsDirPrefix(from: url)
        )
        request.fetchLimit = 1
        // On failure defer importing to the next scan rather than risk a duplicate.
        guard let count = try? context.count(for: request) else { return true }
        return count > 0
    }

    // check if a series has a chapter with the given volume and chapter numbers
    func hasChapter(series: String, volume: Float?, chapter: Float?) -> Bool {
        let request = ChapterObject.fetchRequest()
        var predicateString = "sourceId == %@ AND mangaId == %@"
        var args: [Any] = [LocalSourceRunner.sourceKey, series]
        if let volume {
            predicateString += " AND volume == %@"
            args.append(NSNumber(value: volume))
        } else {
            predicateString += " AND (volume = nil OR volume == -1)"
        }
        if let chapter {
            predicateString += " AND chapter == %@"
            args.append(NSNumber(value: chapter))
        } else {
            predicateString += " AND (chapter = nil OR chapter == -1)"
        }
        request.predicate = NSPredicate(format: predicateString, argumentArray: args)
        request.fetchLimit = 1
        return (try? context.count(for: request)) == 1
    }

    // get the next chapter number to assign a new chapter for a series
    func getNextChapterNumber(series: String) -> Float {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@ AND mangaId == %@", LocalSourceRunner.sourceKey, series)
        guard let results = try? context.fetch(request) else { return 1}

        // get all chapter numbers
        let chapterNums = Set(results.compactMap { $0.chapter?.floatValue })

        // find lowest chapter number that doesn't exist
        var nextChapterGuess = 1
        while true {
            if chapterNums.contains(Float(nextChapterGuess)) {
                nextChapterGuess += 1
            } else {
                return Float(nextChapterGuess)
            }
        }
    }
}

// MARK: Fetching
extension LocalFileDataManager {
    // fetch list of series with some basic info from db
    func fetchLocalSeriesInfo(query: String? = nil) -> [LocalSeriesInfo] {
        let request = MangaObject.fetchRequest()
        request.predicate = if let query, !query.isEmpty {
            NSPredicate(format: "sourceId == %@ AND title CONTAINS[cd] %@", LocalSourceRunner.sourceKey, query)
        } else {
            NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
        }
        request.sortDescriptors = [NSSortDescriptor(key: "fileInfo.dateCreated", ascending: false)]
        do {
            let results = try context.fetch(request)
            return results.map {
                LocalSeriesInfo(
                    id: $0.id,
                    coverUrl: $0.cover ?? "",
                    name: $0.title,
                    chapterCount: $0.chapters?.count ?? 0
                )
            }
        } catch {
            LogManager.logger.error("Failed to fetch local manga: \(error)")
            return []
        }
    }

    // fetch all series from db that have associated local file information
    func fetchLocalSeries(query: String? = nil) -> [AidokuRunner.Manga] {
        let request = MangaObject.fetchRequest()
        request.predicate = if let query, !query.isEmpty {
            NSPredicate(format: "sourceId == %@ AND title CONTAINS[cd] %@", LocalSourceRunner.sourceKey, query)
        } else {
            NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
        }
        request.sortDescriptors = [NSSortDescriptor(key: "fileInfo.dateCreated", ascending: false)]
        do {
            let results = try context.fetch(request)
            return results.map { $0.toNewManga() }
        } catch {
            LogManager.logger.error("Failed to fetch local manga: \(error)")
            return []
        }
    }

    // fetch a series from db with specified id
    func fetchLocalSeries(id: String) -> AidokuRunner.Manga? {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", id, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        do {
            let results = try context.fetch(request)
            return results.first?.toNewManga()
        } catch {
            LogManager.logger.error("Failed to fetch local manga: \(error)")
            return nil
        }
    }

    // fetch local chapters for a series from db
    func fetchChapters(mangaId: String) -> [AidokuRunner.Chapter] {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(format: "mangaId == %@ AND sourceId == %@", mangaId, LocalSourceRunner.sourceKey)
        request.sortDescriptors = [NSSortDescriptor(key: "sourceOrder", ascending: true)]
        do {
            let results = try context.fetch(request)
            return results.map { $0.toNewChapter() }
        } catch {
            LogManager.logger.error("Failed to fetch local manga chapters: \(error)")
            return []
        }
    }

    // get the path to the zip archive for a chapter
    func fetchChapterArchivePath(mangaId: String, chapterId: String) -> String? {
        let chapterRequest = ChapterObject.fetchRequest()
        chapterRequest.predicate = NSPredicate(
            format: "mangaId == %@ AND id == %@ AND sourceId == %@",
            mangaId,
            chapterId,
            LocalSourceRunner.sourceKey
        )
        chapterRequest.fetchLimit = 1
        guard
            let chapter = (try? self.context.fetch(chapterRequest))?.first,
            let fileInfo = chapter.fileInfo,
            let cbzPath = fileInfo.path
        else {
            return nil
        }
        return cbzPath
    }
}

// MARK: Removing
extension LocalFileDataManager {
    // remove a manga object (and all associated chapters) from the db
    func removeManga(with mangaId: String) -> String? {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "id == %@ AND sourceId == %@",
            mangaId,
            LocalSourceRunner.sourceKey
        )
        // fetch all mangaobjects with this id, due to possible duplication bug
        guard let mangaObjects = try? self.context.fetch(request) else {
            return nil // nothing to remove
        }

        var mangaPath: String?
        let hasLibraryReference = mangaObjects.contains { $0.libraryObject != nil }

        for mangaObject in mangaObjects {
            guard mangaObject.libraryObject == nil else {
                // if the manga is in the library, we can't remove it from db (?)
                // todo: we should probably still remove it, just have a warning
                continue
            }

            // remove associated chapter objects
            if let chapters = mangaObject.chapters as? Set<ChapterObject> {
                for chapter in chapters {
                    // remove associated fileInfo
                    if let fileInfo = chapter.fileInfo {
                        context.delete(fileInfo)
                    }
                    context.delete(chapter)
                }
            }

            mangaPath = mangaObject.fileInfo?.path

            // remove file info
            if let fileInfo = mangaObject.fileInfo {
                context.delete(fileInfo)
            }

            // remove manga object
            context.delete(mangaObject)
        }

        guard commitChanges() else { return nil }
        // A library duplicate can still reference the same folder.
        guard !hasLibraryReference else { return nil }
        return mangaPath
    }

    // remove a chapter object from the db
    func removeChapter(mangaId: String, chapterId: String) -> String? {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "id == %@ AND mangaId == %@ AND sourceId == %@",
            chapterId,
            mangaId,
            LocalSourceRunner.sourceKey
        )
        request.fetchLimit = 1
        guard let object = (try? self.context.fetch(request))?.first else {
            return nil // nothing to remove
        }

        let filePath = object.fileInfo?.path

        // remove file info
        if let fileInfo = object.fileInfo {
            context.delete(fileInfo)
        }

        // remove chapter object
        context.delete(object)

        guard commitChanges() else { return nil }

        // only report the file for removal if no other chapters still reference it
        if let filePath {
            let request = ChapterObject.fetchRequest()
            request.predicate = NSPredicate(
                format: "mangaId == %@ AND sourceId == %@ AND fileInfo.path == %@",
                mangaId,
                LocalSourceRunner.sourceKey,
                filePath
            )
            request.fetchLimit = 1
            guard let remaining = try? context.count(for: request), remaining == 0 else {
                return nil
            }
        }

        return filePath
    }

    // removes unavailable chapters for a manga and returns a list of file names of chapters remaining in the db
    func removeMissingChapters(
        mangaId: String,
        availableChapters: Set<String>
    ) -> Set<String> {
        // fetch db chapters for the manga
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "mangaId == %@ AND sourceId == %@",
            mangaId,
            LocalSourceRunner.sourceKey
        )
        // Skip this scan on fetch failure; treating it as empty would import duplicates.
        guard let dbChapters = try? context.fetch(request) else { return availableChapters }

        // remove chapters from db that no longer exist on disk
        let chaptersToRemove = dbChapters.filter { chapter in
            guard let path = chapter.fileInfo?.path else { return false }
            let fileName = URL(fileURLWithPath: path).lastPathComponent
            return !availableChapters.contains(fileName)
        }
        for chapter in chaptersToRemove {
            self.context.delete(chapter)
        }

        guard commitChanges() else { return availableChapters }

        // get db chapters file names
        let dbChapterFileNames: Set<String> = Set(dbChapters.compactMap { chapter in
            guard !chaptersToRemove.contains(chapter) else { return nil }
            guard let path = chapter.fileInfo?.path else { return nil }
            return URL(fileURLWithPath: path).lastPathComponent
        })

        return dbChapterFileNames
    }
}

// MARK: Creating
extension LocalFileDataManager {
    @discardableResult
    func createManga(
        url: URL,
        id: String,
        title: String,
        cover: String? = nil,
        description: String? = nil,
        viewer: AidokuRunner.Viewer = .unknown,
        comicInfo: ComicInfo? = nil
    ) -> Bool {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", id, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        guard let count = try? context.count(for: request) else { return false }
        if count > 0 { return true }
        let fileInfo = LocalFileInfoObject(context: context)
        fileInfo.path = removeDocumentsDirPrefix(from: url)
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        fileInfo.dateCreated = values?.creationDate
        fileInfo.dateModified = values?.contentModificationDate

        let object = MangaObject(context: context)

        if let comicInfo {
            let basicManga = AidokuRunner.Manga(
                sourceKey: LocalSourceRunner.sourceKey,
                key: id,
                title: title,
                cover: cover,
                description: description,
                viewer: viewer
            )
            var detailedManga = comicInfo.copy(into: basicManga)
            detailedManga.title = title
            detailedManga.description = description ?? detailedManga.description
            object.load(from: detailedManga)
        } else {
            object.id = id
            object.sourceId = LocalSourceRunner.sourceKey
            object.title = title
            object.cover = cover
            object.desc = description
            object.viewer = switch viewer {
                case .unknown: 0
                case .rightToLeft: 1
                case .leftToRight: 2
                case .vertical: 3
                case .webtoon: 4
            }
        }
        object.fileInfo = fileInfo

        return commitChanges()
    }

    @discardableResult
    func createChapter(
        mangaId: String,
        url: URL,
        id: String,
        title: String? = nil,
        volume: Float? = nil,
        chapter: Float? = nil,
        comicInfo: ComicInfo? = nil
    ) -> Bool {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", mangaId, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        guard let mangaObject = (try? context.fetch(request))?.first else { return false }

        // create chapter in db
        let fileInfo = LocalFileInfoObject(context: self.context)
        fileInfo.path = removeDocumentsDirPrefix(from: url)
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        fileInfo.dateCreated = values?.creationDate
        fileInfo.dateModified = values?.contentModificationDate

        let chapterObject = ChapterObject(context: self.context)

        if let comicInfo {
            let basicChapter = AidokuRunner.Chapter(
                key: id,
                title: title,
                chapterNumber: chapter,
                volumeNumber: volume,
                dateUploaded: values?.contentModificationDate
            )
            var detailedChapter = comicInfo.copy(into: basicChapter)
            detailedChapter.title = title ?? detailedChapter.title
            chapterObject.load(
                from: detailedChapter,
                mangaId: .init(sourceKey: LocalSourceRunner.sourceKey, mangaKey: mangaId)
            )
        } else {
            chapterObject.id = id
            chapterObject.mangaId = mangaId
            chapterObject.sourceId = LocalSourceRunner.sourceKey
            chapterObject.title = title
            chapterObject.volume = volume.map { NSNumber(value: $0) }
            chapterObject.chapter = chapter.map { NSNumber(value: $0) }
            chapterObject.dateUploaded = values?.contentModificationDate
        }
        chapterObject.manga = mangaObject
        chapterObject.fileInfo = fileInfo
        // add to the top of the chapter list
        chapterObject.sourceOrder = -Int16(clamping: (mangaObject.chapters?.count ?? 0) + 1)

        mangaObject.addToChapters(chapterObject)

        return commitChanges()
    }
}

// MARK: Miscellaneous
extension LocalFileDataManager {
    // finds manga in db but not on disk and manga on disk but not in db, and fix broken manga covers
    func findMangaDiskChanges(mangaFolders: [URL]) -> (toRemove: Set<String>, toAdd: Set<String>) {
        let folderMangaIds = Set(mangaFolders.map { $0.lastPathComponent.normalized })

        // fetch all local manga objects from db
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
        guard let coreDataManga = try? context.fetch(request) else { return ([], []) }
        let dbMangaIds = Set(coreDataManga.map { $0.id })
        let toRemove = dbMangaIds.subtracting(folderMangaIds)

        // find manga with invalid covers
        let toFixCovers = coreDataManga
            .filter {
                // if we're removing it anyways, skip it
                guard !toRemove.contains($0.id) else { return false }
                // check if cover url is nil or doesn't exist on disk
                guard let coverUrl = $0.cover, let url = URL(string: coverUrl) else { return true }
                let fileURL = url.toAidokuFileUrl() ?? (url.isFileURL ? url : nil)
                guard let fileURL else { return true }
                return !fileURL.exists
            }
        for manga in toFixCovers {
            // try to find a cover image in the manga folder
            guard let mangaFolder = mangaFolders.first(where: {
                $0.lastPathComponent.normalized == manga.id
            }) else { continue }
            let coverPath = mangaFolder.contents
                .filter { url in
                    guard !url.isDirectory,
                          LocalFileManager.allowedImageExtensions.contains(url.pathExtension.lowercased())
                    else { return false }
                    let baseName = url.deletingPathExtension().lastPathComponent.lowercased()
                    return baseName == "cover" || baseName.hasPrefix("cover.")
                }
                .sorted { lhs, rhs in
                    let lhsBase = lhs.deletingPathExtension().lastPathComponent.lowercased()
                    let rhsBase = rhs.deletingPathExtension().lastPathComponent.lowercased()
                    if (lhsBase == "cover") != (rhsBase == "cover") {
                        return lhsBase == "cover"
                    }
                    return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
                }
                .first
            if let coverPath, let coverURL = coverPath.toAidokuImageUrl()?.absoluteString {
                manga.cover = coverURL
            }
        }
        if !toFixCovers.isEmpty, !commitChanges() {
            return ([], [])
        }

        return (
            // manga that no longer exist on disk
            toRemove,
            // manga that exist on disk but not in db
            folderMangaIds.subtracting(dbMangaIds)
        )
    }
}

// MARK: Helpers
extension LocalFileDataManager {
    private func commitChanges() -> Bool {
        do {
            try SourcePersistence.perform(context: context, save: saveContext) {}
            return true
        } catch {
            LogManager.logger.error("Failed to save local file changes: \(error)")
            return false
        }
    }

    private func removeDocumentsDirPrefix(from url: URL) -> String {
        let documentsDirPath = documentsDirectory.path + "/"
        let path = url.path.replacingOccurrences(of: documentsDirPath, with: "")
        let privatePrefix = "/private"
        if path.hasPrefix(privatePrefix) {
            return String(path.dropFirst(privatePrefix.count))
        }
        return path
    }
}
