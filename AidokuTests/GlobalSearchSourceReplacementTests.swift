//
//  GlobalSearchSourceReplacementTests.swift
//  AidokuTests
//

@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

@MainActor
struct GlobalSearchSourceReplacementTests {
    @Test(.timeLimit(.minutes(1)))
    func replacingASourceRestartsTheCurrentQueryAndRejectsItsOldResponse() async {
        let gate = GlobalSearchResponseGate()
        let query = UUID().uuidString
        let oldRunner = TestableSourceRunner(searchHandler: { receivedQuery, _, _ in
            #expect(receivedQuery == query)
            // Deliberately ignore cancellation to emulate an extension response.
            await gate.suspend()
            return .init(entries: [], hasNextPage: true)
        })
        let newRunner = TestableSourceRunner(searchHandler: { receivedQuery, _, _ in
            #expect(receivedQuery == query)
            return .init(entries: [], hasNextPage: false)
        })
        let model = SearchContentView.ViewModel()
        let originalHistory = model.history
        model.search(query: query, delay: true)
        let oldSearch = model.updateSources([.test(runner: oldRunner)])
        await gate.waitUntilSuspended()

        let newSearch = model.updateSources([.test(runner: newRunner)])
        await newSearch?.value
        #expect(model.results.map { $0.result.hasNextPage } == [false])
        #expect(!model.isLoading)

        await gate.release()
        await oldSearch?.value
        #expect(model.results.map { $0.result.hasNextPage } == [false])
        #expect(model.history == originalHistory)
        #expect(!model.isLoading)
    }

    @Test(.timeLimit(.minutes(1)))
    func removingSourcesClearsResultsAndRejectsAnInFlightResponse() async {
        let gate = GlobalSearchResponseGate()
        let runner = TestableSourceRunner(searchHandler: { _, _, _ in
            await gate.suspend()
            return .init(entries: [], hasNextPage: true)
        })
        let model = SearchContentView.ViewModel()
        model.search(query: UUID().uuidString, delay: true)
        let oldSearch = model.updateSources([.test(runner: runner)])
        await gate.waitUntilSuspended()

        let replacementSearch = model.updateSources([])
        await replacementSearch?.value
        #expect(model.results.isEmpty)
        #expect(!model.isLoading)
        await gate.release()
        await oldSearch?.value
        #expect(model.results.isEmpty)
        #expect(!model.isLoading)
    }

    @Test(.timeLimit(.minutes(1)))
    func changingTheQueryClearsVisibleResultsBeforeDebounceAndTagsReplacementResults() async {
        let runner = TestableSourceRunner(searchHandler: { query, _, _ in
            return .init(
                entries: [.init(sourceKey: "test", key: query ?? "", title: query ?? "")],
                hasNextPage: false
            )
        })
        let source = AidokuRunner.Source.test(runner: runner)
        let model = SearchContentView.ViewModel()

        model.search(query: "old-query", delay: true)
        let oldSearch = model.updateSources([source])
        await oldSearch?.value
        #expect(model.results.map(\.query) == ["old-query"])

        model.search(query: "new-query", delay: true)
        #expect(model.results.isEmpty)

        let newSearch = model.updateSources([source])
        await newSearch?.value
        #expect(model.results.count == 1)
        #expect(model.results.first?.query == "new-query")
    }

    @Test(.timeLimit(.minutes(1)))
    func changingTheQueryRejectsAnOlderInFlightResponseThatIgnoresCancellation() async {
        let gate = GlobalSearchResponseGate()
        let oldQuery = "old-\(UUID().uuidString)"
        let newQuery = "new-\(UUID().uuidString)"
        let runner = TestableSourceRunner(searchHandler: { query, _, _ in
            if query == oldQuery {
                // The continuation deliberately ignores task cancellation.
                await gate.suspend()
            }
            return .init(
                entries: [.init(sourceKey: "test", key: query ?? "", title: query ?? "")],
                hasNextPage: query == oldQuery
            )
        })
        let model = SearchContentView.ViewModel()
        let originalHistory = model.history
        model.search(query: oldQuery, delay: true)
        let oldSearch = model.updateSources([.test(runner: runner)])
        await gate.waitUntilSuspended()

        // Keep the same sources: only changing the query invalidates the old task.
        model.search(query: newQuery, delay: true)
        #expect(model.results.isEmpty)
        #expect(model.isLoading)
        _ = await model.$isLoading.values.first(where: { !$0 })
        #expect(model.results.map(\.query) == [newQuery])
        #expect(model.results.flatMap { $0.result.entries.map(\.key) } == [newQuery])
        #expect(model.results.map { $0.result.hasNextPage } == [false])

        await gate.release()
        await oldSearch?.value
        #expect(model.results.map(\.query) == [newQuery])
        #expect(model.results.flatMap { $0.result.entries.map(\.key) } == [newQuery])
        #expect(model.results.map { $0.result.hasNextPage } == [false])
        #expect(model.history == originalHistory)
        #expect(!model.isLoading)
    }

    @Test
    func loadingSourcesWithoutAQueryDoesNotSearchOrChangeHistory() {
        let runner = TestableSourceRunner(searchHandler: { _, _, _ in
            Issue.record("Loading sources without a query must not start a search")
            return .init(entries: [], hasNextPage: false)
        })
        let model = SearchContentView.ViewModel()
        let originalHistory = model.history
        let search = model.updateSources([.test(runner: runner)])
        #expect(search == nil)
        #expect(model.results.isEmpty)
        #expect(model.history == originalHistory)
        #expect(!model.isLoading)
    }
}

private actor GlobalSearchResponseGate {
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
