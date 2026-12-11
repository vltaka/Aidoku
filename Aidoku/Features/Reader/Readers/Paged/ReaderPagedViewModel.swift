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

    init(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        temporaryPageStore: ReaderTemporaryPageStore? = nil
    ) {
        self.source = source
        self.manga = manga
        self.temporaryPageStore = temporaryPageStore
    }

    private var loadGeneration = 0
    private var preloadGeneration = 0

    func loadPages(chapter: AidokuRunner.Chapter) async {
        loadGeneration += 1
        let generation = loadGeneration
        let previousChapter = self.chapter
        let previousPages = pages
        let loadedPages: [Page]
        if preloadedChapter == chapter {
            loadedPages = preloadedPages
        } else {
            loadedPages = await getPages(chapter: chapter)
        }
        guard generation == loadGeneration, !Task.isCancelled else { return }

        self.chapter = chapter
        pages = loadedPages
        // Keep the old pages under their own chapter so going back can reuse them.
        let canReusePrevious = previousChapter != chapter && !previousPages.isEmpty
        preloadedChapter = canReusePrevious ? previousChapter : nil
        preloadedPages = canReusePrevious && previousChapter != nil ? previousPages : []
        preloadGeneration += 1
    }

    @discardableResult
    func preload(chapter: AidokuRunner.Chapter) async -> [Page] {
        guard preloadedChapter != chapter else { return preloadedPages }
        preloadGeneration += 1
        let generation = preloadGeneration
        let pages = await getPages(chapter: chapter)
        guard generation == preloadGeneration, !Task.isCancelled else { return pages }
        preloadedPages = pages
        preloadedChapter = chapter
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
        let isDownloaded = await DownloadManager.shared.isChapterDownloaded(chapter: identifier)
        guard !Task.isCancelled else { return [] }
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
                guard !Task.isCancelled else { return [] }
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
