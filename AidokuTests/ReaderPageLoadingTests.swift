//
//  ReaderPageLoadingTests.swift
//  AidokuTests
//

@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

@MainActor
struct ReaderPageLoadingTests {
    @Test func archivePageRoundTripPreservesTheArchiveAndEntry() throws {
        let archive = URL(fileURLWithPath: "/tmp/reader-roundtrip.cbz")
        let entry = "chapter/page 01.png"
        let original = AidokuRunner.Page(content: .zipFile(url: archive, filePath: entry))
        let restored = original.toOld(sourceId: "test", chapterId: "chapter", language: nil).toNew()
        guard case let .zipFile(url, filePath) = restored.content else {
            Issue.record("Archive page was converted to a different content type")
            return
        }
        #expect(url == archive)
        #expect(filePath == entry)
    }

    @Test func switchingChaptersKeepsThePreviousPagesUnderTheirOwnKey() async {
        let log = ReaderPageRequestLog()
        let runner = TestableSourceRunner(pageListHandler: { chapter in
            await log.append(chapter.key)
            return [.init(content: .text(chapter.key))]
        })
        let model = ReaderPagedViewModel(
            source: .test(runner: runner),
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Test")
        )
        let first = AidokuRunner.Chapter(key: "first")
        let second = AidokuRunner.Chapter(key: "second")
        await model.loadPages(chapter: first)
        await model.loadPages(chapter: second)
        #expect(model.chapter == second)
        #expect(model.preloadedChapter == first)
        #expect(model.preloadedPages.first?.text == "first")

        await model.loadPages(chapter: first)
        #expect(model.chapter == first)
        #expect(model.pages.first?.text == "first")
        let requests = await log.keys
        #expect(requests == ["first", "second"])
    }

    @Test(.timeLimit(.minutes(1)))
    func olderChapterResponseCannotReplaceTheNewerChapter() async {
        let gate = ReaderPageGate()
        let runner = TestableSourceRunner(pageListHandler: { chapter in
            if chapter.key == "old" { await gate.suspend() }
            return [.init(content: .text(chapter.key))]
        })
        let model = ReaderPagedViewModel(
            source: .test(runner: runner),
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Test")
        )
        let oldLoad = Task { await model.loadPages(chapter: .init(key: "old")) }
        await gate.waitUntilSuspended()
        await model.loadPages(chapter: .init(key: "new"))
        await gate.release()
        await oldLoad.value
        #expect(model.chapter?.key == "new")
        #expect(model.pages.first?.text == "new")
    }

    @Test func consumingPreloadedChapterUpdatesTheCurrentChapter() async {
        let runner = TestableSourceRunner(pageListHandler: { chapter in
            [.init(content: .text(chapter.key))]
        })
        let model = ReaderPagedViewModel(
            source: .test(runner: runner),
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Test")
        )
        let chapter = AidokuRunner.Chapter(key: "preloaded")
        await model.preload(chapter: chapter)
        await model.loadPages(chapter: chapter)
        #expect(model.chapter == chapter)
        #expect(model.pages.first?.text == "preloaded")
        #expect(model.preloadedChapter == nil)
    }
}

private actor ReaderPageGate {
    private var suspended = false
    private var continuation: CheckedContinuation<Void, Never>?
    private var startWaiter: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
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
        continuation?.resume()
        continuation = nil
    }
}

private actor ReaderPageRequestLog {
    var keys: [String] = []
    func append(_ key: String) { keys.append(key) }
}
