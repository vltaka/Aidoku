//
//  CoreDataManager+Updates.swift
//  Aidoku
//
//  Created by axiel7 on 09/02/2024.
//

import CoreData

struct MangaUpdatesCursor: Sendable {
    let date: Date?
    let sourceId: String?
    let mangaId: String?
    let chapterId: String?

    init(_ update: MangaUpdateObject) {
        date = update.date
        sourceId = update.sourceId
        mangaId = update.mangaId
        chapterId = update.chapterId
    }

    /// Match the same lexicographic order as the fetch, including legacy nil fields.
    var followingPredicate: NSPredicate {
        let keys = ["date", "sourceId", "mangaId", "chapterId"]
        let values: [Any?] = [date, sourceId, mangaId, chapterId]
        var prefix: [NSPredicate] = []
        var alternatives: [NSPredicate] = []
        for (index, key) in keys.enumerated() {
            let following: NSPredicate
            if let value = values[index] {
                let comparison = NSPredicate(format: index == 0 ? "%K < %@" : "%K > %@", argumentArray: [key, value])
                following = index == 0
                    ? NSCompoundPredicate(orPredicateWithSubpredicates: [comparison, NSPredicate(format: "%K == nil", key)])
                    : comparison
                alternatives.append(NSCompoundPredicate(andPredicateWithSubpredicates: prefix + [following]))
                prefix.append(NSPredicate(format: "%K == %@", argumentArray: [key, value]))
            } else {
                if index != 0 {
                    following = NSPredicate(format: "%K != nil", key)
                    alternatives.append(NSCompoundPredicate(andPredicateWithSubpredicates: prefix + [following]))
                }
                prefix.append(NSPredicate(format: "%K == nil", key))
            }
        }
        return NSCompoundPredicate(orPredicateWithSubpredicates: alternatives)
    }
}

extension CoreDataManager {
    /// Remove all update objects.
    func clearUpdates(context: NSManagedObjectContext) {
        _ = clear(request: MangaUpdateObject.fetchRequest(), context: context)
    }

    /// Gets all update objects.
    func getUpdates(context: NSManagedObjectContext) -> [MangaUpdateObject] {
        (try? context.fetch(MangaUpdateObject.fetchRequest())) ?? []
    }

    /// Get a particular manga update object.
    func getMangaUpdate(
        chapterId: ChapterIdentifier,
        context: NSManagedObjectContext
    ) -> MangaUpdateObject? {
        let request = MangaUpdateObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "chapterId == %@ AND mangaId == %@ AND sourceId == %@ ",
            chapterId.chapterKey, chapterId.mangaKey, chapterId.sourceKey
        )
        request.fetchLimit = 1
        return (try? context.fetch(request))?.first
    }

    /// Gets sorted manga update objects.
    func getRecentMangaUpdates(
        limit: Int,
        after cursor: MangaUpdatesCursor? = nil,
        context: NSManagedObjectContext
    ) throws -> [MangaUpdateObject] {
        let request = MangaUpdateObject.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(key: "date", ascending: false),
            NSSortDescriptor(key: "sourceId", ascending: true),
            NSSortDescriptor(key: "mangaId", ascending: true),
            NSSortDescriptor(key: "chapterId", ascending: true)
        ]
        request.fetchLimit = max(1, limit)
        request.predicate = cursor?.followingPredicate
        return try context.fetch(request)
    }

    func hasMangaUpdate(
        chapterId: ChapterIdentifier,
        context: NSManagedObjectContext
    ) -> Bool {
        getMangaUpdate(
            chapterId: chapterId,
            context: context
        ) != nil
    }

    /// Creates a new manga update object if does not exist
    func createMangaUpdate(
        mangaId: MangaIdentifier,
        chapterObject: ChapterObject,
        context: NSManagedObjectContext
    ) {
        if hasMangaUpdate(
            chapterId: .init(
                sourceKey: mangaId.sourceKey,
                mangaKey: mangaId.mangaKey,
                chapterKey: chapterObject.id
            ),
            context: context
        ) {
            return
        }
        let mangaUpdateObject = MangaUpdateObject(context: context)
        mangaUpdateObject.sourceId = mangaId.sourceKey
        mangaUpdateObject.mangaId = mangaId.mangaKey
        mangaUpdateObject.chapterId = chapterObject.id
        mangaUpdateObject.date = Date()
        mangaUpdateObject.chapter = chapterObject
    }

    /// Removes manga update objects by their composite keys
    func removeMangaUpdates(
        updates: [ChapterIdentifier],
        context: NSManagedObjectContext
    ) throws {
        guard !updates.isEmpty else { return }
        let request = MangaUpdateObject.fetchRequest()

        var predicates: [NSPredicate] = []
        for update in updates {
            predicates.append(NSPredicate(
                format: "sourceId == %@ AND chapterId == %@ AND mangaId == %@",
                update.sourceKey, update.chapterKey, update.mangaKey
            ))
        }
        request.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: predicates)

        for update in try context.fetch(request) {
            context.delete(update)
        }
    }

    /// Gets all unviewed updates of a manga
    func getUnviewedMangaUpdates(
        mangaId: MangaIdentifier,
        context: NSManagedObjectContext
    ) -> [MangaUpdateObject] {
        let request = MangaUpdateObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "mangaId == %@ AND sourceId == %@ AND viewed == false",
            mangaId.mangaKey, mangaId.sourceKey
        )
        return (try? context.fetch(request)) ?? []
    }

    /// Mark all updates of a manga as viewed
    /// - Returns: The Manga Updates marked as read
    @discardableResult
    func setMangaUpdatesViewed(
        viewed: Bool = true,
        mangaId: MangaIdentifier,
        context: NSManagedObjectContext
    ) -> [MangaUpdateObject] {
        let unviewedUpdates = getUnviewedMangaUpdates(mangaId: mangaId, context: context)
        if unviewedUpdates.isEmpty { return [] }
        for update in unviewedUpdates {
            update.viewed = viewed
        }
        do {
            try context.save()
            return unviewedUpdates
        } catch {
            context.rollback()
            LogManager.logger.error("CoreDataManager.setMangaUpdatesViewed: \(error.localizedDescription)")
            return []
        }
    }
}
