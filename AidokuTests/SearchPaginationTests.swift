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
        #expect(pages == [1, 2, 3, 4])
        #expect(model.hasMore)
        // A later explicit request can continue; the slot was released.
        await model.loadMore(searchText: "test", filters: [])
        #expect(model.nextPage == 8)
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

private actor SearchRequestLog {
    var pages: [Int] = []

    func append(_ page: Int) {
        pages.append(page)
    }
}
