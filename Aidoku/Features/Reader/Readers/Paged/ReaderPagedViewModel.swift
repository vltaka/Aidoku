//
//  ReaderPagedViewModel.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/15/22.
//

import Foundation
import AidokuRunner

@MainActor
class ReaderPagedViewModel {
    let source: AidokuRunner.Source?
    let manga: AidokuRunner.Manga
    let temporaryPageStore: ReaderTemporaryPageStore?

    var chapter: AidokuRunner.Chapter?
    var pages: [Page] = []

    var preloadedChapter: AidokuRunner.Chapter?
    var preloadedPages: [Page] = []

    // bumped by every loadPages/preload so a fetch that finishes
    // after a newer chapter switch (or a newer preload) can tell
    // its result is stale instead of overwriting the current
    // chapter's pages with the previous chapter's
    private var loadGeneration = 0
    private var preloadGeneration = 0

    // page-list fetches already in flight, by chapter key, so a
    // preload and the chapter switch that consumes it (or two
    // switches to the same chapter) share one source round-trip
    // instead of queueing duplicates behind the source's serial work
    private var inFlightFetches: [String: (token: UUID, task: Task<[Page], Never>)] = [:]

    private func fetchPages(chapter: AidokuRunner.Chapter) async -> [Page] {
        if let existing = inFlightFetches[chapter.key] {
            return await existing.task.value
        }
        let token = UUID()
        let task = Task { await getPages(chapter: chapter) }
        inFlightFetches[chapter.key] = (token, task)
        let pages = await task.value
        if inFlightFetches[chapter.key]?.token == token {
            inFlightFetches[chapter.key] = nil
        }
        return pages
    }

    init(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        temporaryPageStore: ReaderTemporaryPageStore? = nil
    ) {
        self.source = source
        self.manga = manga
        self.temporaryPageStore = temporaryPageStore
    }

    func loadPages(chapter: AidokuRunner.Chapter) async {
        loadGeneration += 1
        // a preload still in flight must not stash its pages over
        // whatever this load decides (it would resurrect the chapter
        // being left, with by-then-stale page urls)
        preloadGeneration += 1
        let generation = loadGeneration
        let previousChapter = self.chapter
        self.chapter = chapter
        if preloadedChapter == chapter {
            pages = preloadedPages
            preloadedPages = []
            preloadedChapter = nil
        } else {
            // keep the previous chapter's pages in case it's opened again
            if let previousChapter, previousChapter != chapter, !pages.isEmpty {
                preloadedChapter = previousChapter
                preloadedPages = pages
            }
            let fetchedPages = await fetchPages(chapter: chapter)
            // a newer chapter switch happened while fetching; its
            // load owns `pages` now
            guard generation == loadGeneration, self.chapter == chapter else { return }
            pages = fetchedPages
        }
    }

    @discardableResult
    func preload(chapter: AidokuRunner.Chapter) async -> [Page] {
        guard preloadedChapter != chapter else { return preloadedPages }
        preloadGeneration += 1
        let generation = preloadGeneration
        preloadedChapter = nil
        let pages = await fetchPages(chapter: chapter)
        // only stash if no newer preload or chapter switch superseded
        // this one, and the chapter isn't already the loaded one
        if generation == preloadGeneration, self.chapter != chapter || self.pages.isEmpty {
            preloadedPages = pages
            // pages that failed to load are fetched again next time, e.g. after the source's captcha was solved
            preloadedChapter = pages.isEmpty ? nil : chapter
        }
        return pages
    }

    private func getPages(chapter: AidokuRunner.Chapter) async -> [Page] {
        let sourceId = source?.key ?? manga.sourceKey
        let identifier = ChapterIdentifier(
            sourceKey: sourceId,
            mangaKey: manga.key,
            chapterKey: chapter.key
        )
        let language = chapter.language ?? source?.languages.first
        let isDownloaded = DownloadManager.shared.isChapterDownloaded(chapter: identifier)
        if isDownloaded {
            return await DownloadManager.shared.getDownloadedPages(for: identifier)
                .map {
                    $0.toOld(sourceId: sourceId, chapterId: chapter.key, language: language)
                }
        } else {
            guard var sourcePages = try? await source?.getPageList(
                manga: manga,
                chapter: chapter
            ) else {
                return []
            }

            var pages: [Page] = []
            pages.reserveCapacity(sourcePages.count)

            // iterate in reverse so pages with image data are dropped
            while let sourcePage = sourcePages.popLast() {
                var page = sourcePage.toOld(
                    sourceId: sourceId,
                    chapterId: chapter.key,
                    language: language
                )
                if
                    let temporaryPageStore,
                    let image = page.image,
                    let fileURL = await temporaryPageStore.store(
                        image,
                        chapterKey: chapter.key,
                        pageIndex: sourcePages.count
                    )
                {
                    page.image = nil
                    page.imageURL = fileURL.absoluteString
                }
                pages.append(page)
            }

            return pages.reversed()
        }
    }
}
