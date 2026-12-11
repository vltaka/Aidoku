//
//  CoreDataManager+Category.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/11/22.
//

import CoreData

extension CoreDataManager {
    /// Remove all category objects.
    func clearCategories(context: NSManagedObjectContext) {
        _ = clear(request: CategoryObject.fetchRequest(), context: context)
    }

    /// Get category object with title.
    func getCategory(title: String, context: NSManagedObjectContext) -> CategoryObject? {
        let request = CategoryObject.fetchRequest()
        request.predicate = NSPredicate(format: "title == %@", title)
        request.fetchLimit = 1
        return (try? context.fetch(request))?.first
    }

    /// Get all category objects.
    func getCategories(sorted: Bool = true, groupsOnly: Bool = false, context: NSManagedObjectContext) -> [CategoryObject] {
        let request = CategoryObject.fetchRequest()
        if groupsOnly {
            request.predicate = NSPredicate(format: "group == %@", NSNumber(value: true))
        }
        if sorted {
            request.sortDescriptors = [
                NSSortDescriptor(key: "group", ascending: true), // put filter groups on the bottom, if they're included
                NSSortDescriptor(key: "sort", ascending: true)
            ]
        }
        let objects = try? context.fetch(request)
        return objects ?? []
    }

    /// Get category objects for a library manga.
    func getCategories(mangaId: MangaIdentifier, context: NSManagedObjectContext) -> [CategoryObject] {
        let libraryObject = getLibraryManga(mangaId: mangaId, context: context)
        return (libraryObject?.categories?.allObjects as? [CategoryObject]) ?? []
    }

    @MainActor
    func getCategoryTitles(sorted: Bool = true, excludeFilterGroups: Bool = true) -> [String] {
        getCategoryTitles(sorted: sorted, excludeFilterGroups: excludeFilterGroups, context: context)
    }

    func getCategoryTitles(
        sorted: Bool = true,
        excludeFilterGroups: Bool = true,
        context: NSManagedObjectContext
    ) -> [String] {
        getCategories(sorted: sorted, context: context)
            .filter { excludeFilterGroups ? !$0.group : true }
            .compactMap { $0.title }
    }

    func getFilterGroups(context: NSManagedObjectContext) -> [FilterGroup] {
        let decoder = JSONDecoder()
        return CoreDataManager.shared.getCategories(groupsOnly: true, context: context)
            .compactMap { (object: CategoryObject) -> FilterGroup? in
                guard
                    let title = object.title,
                    let data = object.data as? Data,
                    let filters = try? decoder.decode([LibraryFilter].self, from: data)
                else {
                    return nil
                }
                return FilterGroup(title: title, filters: filters)
            }
    }

    /// Check if category exists.
    func hasCategory(title: String, context: NSManagedObjectContext) -> Bool {
        let request = CategoryObject.fetchRequest()
        request.predicate = NSPredicate(format: "title == %@", title)
        request.fetchLimit = 1
        return (try? context.count(for: request)) ?? 0 > 0
    }

    /// Create a category object.
    @discardableResult
    func createCategory(title: String, group: Bool = false, context: NSManagedObjectContext) -> CategoryObject {

        let request = CategoryObject.fetchRequest()
        request.predicate = NSPredicate(format: "group == %@", NSNumber(value: group))
        request.sortDescriptors = [NSSortDescriptor(key: "sort", ascending: false)]
        request.fetchLimit = 1
        let lastCategoryIndex = (try? context.fetch(request))?.first?.sort ?? -1

        let categoryObject = CategoryObject(context: context)
        categoryObject.title = title
        categoryObject.sort = Int16(clamping: Int(lastCategoryIndex) + 1)
        categoryObject.group = group
        return categoryObject
    }

    /// Removes a category with the given title.
    func removeCategory(title: String, context: NSManagedObjectContext) {
        if let object = self.getCategory(title: title, context: context) {
            context.delete(object)
        }
        // update sort fields
        let categories = getCategories(sorted: true, context: context)
        for (index, category) in categories.enumerated() where category.sort != index {
            category.sort = Int16(clamping: index)
        }
    }

    /// Sets a new title for a category object with the given title.
    func renameCategory(title: String, newTitle: String, context: NSManagedObjectContext) -> Bool {
        guard
            !hasCategory(title: newTitle, context: context),
            let object = getCategory(title: title, context: context)
        else {
            return false
        }
        object.title = newTitle
        return true
    }

    /// Moves a cateogry to a new position.
    func moveCategory(
        title: String,
        toPosition: Int,
        context: NSManagedObjectContext
    ) {

        guard let categoryObject = getCategory(title: title, context: context) else {
            return
        }

        var categories = getCategories(sorted: true, context: context).filter { $0.group == categoryObject.group }
        guard
            let fromPosition = categories.firstIndex(where: { $0.objectID == categoryObject.objectID }),
            fromPosition != toPosition,
            categories.indices.contains(toPosition)
        else { return }

        let movedCategory = categories.remove(at: fromPosition)
        categories.insert(movedCategory, at: toPosition)

        // update sort values to match new order
        for (index, category) in categories.enumerated() where category.sort != index {
            category.sort = Int16(clamping: index)
        }
    }

    /// Apply a whole visible list in a fresh context; never save or roll back viewContext.
    func updateCategoryList(snapshotTitles: [String], group: Bool, mutation: CategoryListMutation) async -> [String]? {
        await container.performBackgroundTask { context in
            do {
                return try CategoryListTransaction.commit(
                    snapshotTitles: snapshotTitles, group: group, mutation: mutation, context: context
                )
            } catch {
                LogManager.logger.error("CoreDataManager.updateCategoryList: \(error)")
                return nil
            }
        }
    }

    /// Add categories to library manga.
    func addCategoriesToManga(mangaId: MangaIdentifier, categories: [String], context: NSManagedObjectContext) {
        guard let libraryObject = getLibraryManga(mangaId: mangaId, context: context) else { return }
        for category in categories {
            guard let categoryObject = getCategory(title: category, context: context) else { continue }
            libraryObject.addToCategories(categoryObject)
        }
    }

    func addCategoriesToManga(mangaId: MangaIdentifier, categories: [CategoryObject], context: NSManagedObjectContext) {
        guard let libraryObject = getLibraryManga(mangaId: mangaId, context: context) else { return }
        for categoryObject in categories {
            libraryObject.addToCategories(categoryObject)
        }
    }

    func addCategoriesToManga(mangaId: MangaIdentifier, categories: [String]) async {
        await container.performBackgroundTask { context in
            self.addCategoriesToManga(mangaId: mangaId, categories: categories, context: context)
            do {
                try context.save()
            } catch {
                LogManager.logger.error("CoreDataManager.addCategoriesToManga: \(error.localizedDescription)")
            }
        }
    }

    /// Remove categories from library manga.
    func removeCategoriesFromManga(mangaId: MangaIdentifier, categories: [String]) async {
        await container.performBackgroundTask { context in
            guard let libraryObject = self.getLibraryManga(mangaId: mangaId, context: context) else { return }
            for category in categories {
                guard let categoryObject = self.getCategory(title: category, context: context) else { continue }
                libraryObject.removeFromCategories(categoryObject)
            }
            do {
                try context.save()
            } catch {
                LogManager.logger.error("CoreDataManager.removeCategoriesFromManga: \(error.localizedDescription)")
            }
        }
    }

    func setMangaCategories(mangaId: MangaIdentifier, categories: [String]) async {
        await container.performBackgroundTask { context in
            guard let libraryObject = self.getLibraryManga(
                mangaId: mangaId,
                context: context
            ) else { return }
            libraryObject.categories = NSSet(array: categories.compactMap {
                self.getCategory(title: $0, context: context)
            })
            do {
                try context.save()
            } catch {
                LogManager.logger.error("CoreDataManager.setMangaCategories: \(error.localizedDescription)")
            }
        }
    }
}

enum CategoryListMutation: Sendable {
    case move(source: IndexSet, destination: Int)
    case delete(IndexSet)
}

/// The UI snapshot identifies visible rows by unique title within one category kind.
/// Resolve those rows to objects before mutation; sort is never an array index.
enum CategoryListTransaction {
    enum Failure: Error {
        case invalidSnapshot
        case invalidPosition
        case tooManyCategories
    }

    static func commit(
        snapshotTitles: [String],
        group: Bool,
        mutation: CategoryListMutation,
        context: NSManagedObjectContext,
        fetch: (() throws -> [CategoryObject])? = nil,
        save: (() throws -> Void)? = nil
    ) throws -> [String] {
        do {
            let request = CategoryObject.fetchRequest()
            request.predicate = NSPredicate(format: "group == %@", NSNumber(value: group))
            request.sortDescriptors = [NSSortDescriptor(key: "sort", ascending: true)]
            let objects: [CategoryObject]
            if let fetch { objects = try fetch() } else { objects = try context.fetch(request) }
            guard objects.allSatisfy({ $0.group == group }) else { throw Failure.invalidSnapshot }
            guard objects.count <= Int(Int16.max) + 1 else { throw Failure.tooManyCategories }
            let decoder = JSONDecoder()
            let visible = objects.filter { object in
                guard object.group == group, object.title != nil else { return false }
                guard group else { return true }
                guard let data = object.data as? Data else { return false }
                return (try? decoder.decode([LibraryFilter].self, from: data)) != nil
            }
            let titles = visible.compactMap(\.title)
            guard
                Set(snapshotTitles).count == snapshotTitles.count,
                Set(titles).count == titles.count,
                titles == snapshotTitles
            else { throw Failure.invalidSnapshot }
            let byTitle = Dictionary(uniqueKeysWithValues: visible.compactMap { object in
                object.title.map { ($0, object) }
            })
            var result = snapshotTitles
            var orderedObjects: [CategoryObject]
            switch mutation {
                case let .move(source, destination):
                    guard
                        !source.isEmpty,
                        source.allSatisfy({ result.indices.contains($0) }),
                        (0...result.count).contains(destination)
                    else { throw Failure.invalidPosition }
                    let moving = source.map { result[$0] }
                    result = result.enumerated().filter { !source.contains($0.offset) }.map(\.element)
                    let insertion = destination - source.filter { $0 < destination }.count
                    result.insert(contentsOf: moving, at: insertion)
                    // Preserve slots of malformed/hidden filter groups.
                    let visibleIDs = Set(visible.map(\.objectID))
                    var next = 0
                    orderedObjects = objects.map { object in
                        guard visibleIDs.contains(object.objectID) else { return object }
                        let replacement = byTitle[result[next]]!
                        next += 1
                        return replacement
                    }
                case let .delete(source):
                    guard !source.isEmpty, source.allSatisfy({ result.indices.contains($0) }) else {
                        throw Failure.invalidPosition
                    }
                    let removed = Set(source.compactMap { byTitle[result[$0]]?.objectID })
                    for object in objects where removed.contains(object.objectID) { context.delete(object) }
                    result = result.enumerated().filter { !source.contains($0.offset) }.map(\.element)
                    orderedObjects = objects.filter { !removed.contains($0.objectID) }
            }
            for (index, object) in orderedObjects.enumerated() { object.sort = Int16(index) }
            if let save { try save() } else { try context.save() }
            return result
        } catch {
            context.rollback()
            throw error
        }
    }
}
