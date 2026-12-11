//
//  SearchPaginationTests.swift
//  AidokuTests
//

@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

@MainActor
struct SearchPaginationTests {
    @Test(.timeLimit(.minutes(1)))
    func emptyIntermediatePagesCompleteWithoutAwaitingThemselves() async {
        let requests = SearchRequestLog()
        let runner = TestableSourceRunner { _, page, _ in
            await requests.append(page)
            return .init(entries: [], hasNextPage: page < 4)
        }
        let model = SourceSearchViewModel(source: .test(runner: runner))
        model.loadManga(searchText: "test", filters: [])
        await model.waitForSearch()
        await model.loadMore(searchText: "test", filters: [])

        let pages = await requests.pages
        #expect(pages == [1, 2, 3, 4])
        #expect(model.nextPage == 5)
        #expect(!model.hasMore)
        #expect(model.error == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func endlessEmptySourceIsBoundedPerLoad() async {
        let requests = SearchRequestLog()
        let runner = TestableSourceRunner { _, page, _ in
            await requests.append(page)
            return .init(entries: [], hasNextPage: true)
        }
        let model = SourceSearchViewModel(source: .test(runner: runner))
        model.loadManga(searchText: "test", filters: [])
        await model.waitForSearch()
        await model.loadMore(searchText: "test", filters: [])

        let pages = await requests.pages
        #expect(pages == [1, 2, 3, 4, 5, 6])
        #expect(model.hasMore)
        #expect(model.canContinueLoading)
        // A later explicit request can continue; the slot was released.
        await model.loadMore(searchText: "test", filters: [])
        #expect(model.nextPage == 10)
    }

    @Test(.timeLimit(.minutes(1)))
    func anEmptyFirstPageContinuesToTheFirstVisibleEntry() async {
        let requests = SearchRequestLog()
        let runner = TestableSourceRunner(searchHandler: { _, page, _ in
            await requests.append(page)
            return .init(
                entries: page == 1 ? [] : [.init(sourceKey: "test", key: "visible", title: "Visible")],
                hasNextPage: page == 1
            )
        })
        let model = SourceSearchViewModel(source: .test(runner: runner))
        model.loadManga(searchText: "test", filters: [])
        await model.waitForSearch()

        let pages = await requests.pages
        #expect(pages == [1, 2])
        #expect(model.entries.map(\.key) == ["visible"])
        #expect(model.nextPage == 3)
        #expect(!model.loadingInitial)
        #expect(!model.hasMore)
    }

    @Test(.timeLimit(.minutes(1)))
    func manualContinuationReachesAResultAfterTheInitialEmptyPageLimit() async {
        let requests = SearchRequestLog()
        let runner = TestableSourceRunner(searchHandler: { _, page, _ in
            await requests.append(page)
            return .init(
                entries: page < 4 ? [] : [.init(sourceKey: "test", key: "visible", title: "Visible")],
                hasNextPage: page < 4
            )
        })
        let model = SourceSearchViewModel(source: .test(runner: runner))
        model.loadManga(searchText: "test", filters: [])
        await model.waitForSearch()
        #expect(model.entries.isEmpty)
        #expect(model.canContinueLoading)
        await model.loadMore(searchText: "test", filters: [])
        let pages = await requests.pages
        #expect(pages == [1, 2, 3, 4])
        #expect(model.entries.map(\.key) == ["visible"])
        #expect(!model.canContinueLoading)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func libraryNotificationWinsOverAnInFlightSearch(inLibrary: Bool) async {
        let gate = SearchBookmarkGate()
        let runner = TestableSourceRunner(searchHandler: { _, _, _ in
            await gate.suspend()
            return .init(entries: [.init(sourceKey: "test", key: "visible", title: "Visible")], hasNextPage: false)
        })
        let model = SourceSearchViewModel(source: .test(runner: runner))
        model.loadManga(searchText: "test", filters: [])
        await gate.waitUntilSuspended()
        model.bookmarkDidChange(.init(sourceKey: "test", mangaKey: "visible"), inLibrary: inLibrary)
        await gate.release()
        await model.waitForSearch()
        #expect(model.entries.map(\.key) == ["visible"])
        #expect(model.bookmarkedItems.contains("visible") == inLibrary)
    }

    @Test(arguments: ["test", "_"])
    func changingFiltersWithTheSameQueryStartsANewSearch(query: String) async {
        let requests = SearchRequestLog()
        let runner = TestableSourceRunner { _, page, _ in
            await requests.append(page)
            return .init(entries: [], hasNextPage: false)
        }
        let model = SourceSearchViewModel(source: .test(runner: runner))
        model.loadManga(searchText: query, filters: [])
        await model.waitForSearch()
        model.loadManga(searchText: query, filters: [.text(id: "author", value: "new")])
        await model.waitForSearch()

        let pages = await requests.pages
        #expect(pages == [1, 1])
    }
}

private actor SearchBookmarkGate {
    private var response: CheckedContinuation<Void, Never>?
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var suspended = false

    func suspend() async {
        await withCheckedContinuation { continuation in
            response = continuation
            suspended = true
            startWaiter?.resume()
            startWaiter = nil
        }
    }

    func waitUntilSuspended() async {
        if suspended { return }
        await withCheckedContinuation { startWaiter = $0 }
    }

    func release() {
        response?.resume()
        response = nil
    }
}

private actor SearchRequestLog {
    var pages: [Int] = []

    func append(_ page: Int) {
        pages.append(page)
    }
}
