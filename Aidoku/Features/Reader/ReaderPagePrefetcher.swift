//
//  ReaderPagePrefetcher.swift
//  Aidoku
//
//  Created by Amqx on 8/26/26.
//

import AidokuRunner
import Foundation
import Nuke

/// Fetches page image data into the disk cache before a page view exists to display them.
@MainActor
final class ReaderPagePrefetcher {
    private let prefetcher = ImagePrefetcher(pipeline: .shared, destination: .diskCache)

    /// The number of pages already handed to the prefetcher, per chapter key.
    private var prefetchedCounts: [String: Int] = [:]
    /// Incremented on reset, to drop fetches that were being prepared at the time.
    private var generation = 0

    /// Fetch the first `count` pages of a chapter, skipping any that were already requested.
    func prefetch(pages: [Page], count: Int, chapterKey: String, sourceKey: String) async {
        let target = min(count, pages.count)
        let start = prefetchedCounts[chapterKey] ?? 0
        guard !Task.isCancelled, target > start else { return }
        // Commit the count only after preparation succeeds. Cancellation must
        // leave these pages eligible for a later prefetch.
        let generation = generation
        let source = await SourceManager.shared.source(for: sourceKey)

        var requests: [(index: Int, request: ImageRequest)] = []
        for index in start..<target {
            guard !Task.isCancelled, generation == self.generation else { return }
            let page = pages[index]
            guard
                page.image == nil,
                page.zipURL == nil,
                let imageURL = page.imageURL,
                let url = URL(string: imageURL),
                !url.isFileURL
            else { continue }
            let request = await ReaderPageView.imageRequest(url: url, context: page.context, source: source)
            requests.append((index, request))
        }

        guard !Task.isCancelled, generation == self.generation else { return }
        // Another preparation may have completed while this one suspended.
        let committed = prefetchedCounts[chapterKey] ?? 0
        let pending = requests.filter { $0.index >= committed }.map(\.request)
        prefetchedCounts[chapterKey] = max(committed, target)
        if !pending.isEmpty { prefetcher.startPrefetching(with: pending) }
    }

    /// Cancel outstanding fetches and forget what's been requested.
    func reset() {
        generation += 1
        prefetcher.stopPrefetching()
        prefetchedCounts.removeAll()
    }
}
