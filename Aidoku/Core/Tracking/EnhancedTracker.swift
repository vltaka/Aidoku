//
//  EnhancedTracker.swift
//  Aidoku
//
//  Created by Skitty on 9/15/25.
//

import AidokuRunner
import CoreData

/// A tracker that automatically registers and tracks supported series.
protocol EnhancedTracker: Tracker {
    func removeTrackItems(sourceKey: String) async throws
}

extension EnhancedTracker {
    func search(title: String, includeNsfw: Bool) async throws -> [TrackSearchItem] {
        fatalError("search by title not implemented for enhanced tracker")
    }
}

/// Shared deletion transaction; malformed unrelated identifiers cannot block cleanup.
enum EnhancedTrackingStore {
    static func removeTrackItems(
        trackerId: String,
        sourceKey: String,
        context: NSManagedObjectContext,
        save: (NSManagedObjectContext) throws -> Void = { try $0.save() }
    ) throws {
        do {
            let request = TrackObject.fetchRequest()
            request.predicate = NSPredicate(format: "trackerId == %@", trackerId)
            for item in try context.fetch(request) {
                guard let id = item.id else { continue }
                let parts = id.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, !parts[1].isEmpty, parts[0] == sourceKey else { continue }
                context.delete(item)
            }
            try save(context)
        } catch {
            context.rollback()
            throw error
        }
    }
}
