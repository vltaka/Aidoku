//
//  ReaderControllerRegressionTests.swift
//  AidokuTests
//

@testable import Aidoku
import AidokuRunner
import Testing
import UIKit

@MainActor
struct ReaderControllerRegressionTests {
    @Test func readingSessionGenerationClaimsEachSaveOnlyOnce() {
        let previousGeneration = ReaderSessionGeneration()
        let currentGeneration = ReaderSessionGeneration()

        #expect(currentGeneration.matches(currentGeneration))
        #expect(!currentGeneration.matches(previousGeneration))
        #expect(previousGeneration.claimSave())
        #expect(!previousGeneration.claimSave())
        #expect(currentGeneration.matches(currentGeneration))
    }

    @Test func movingAnEmptyPagedReaderDoesNotIndexAnEmptyControllerArray() {
        let reader = ReaderPagedViewController(
            source: nil,
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Test"),
            temporaryPageStore: ReaderTemporaryPageStore()
        )

        reader.move(toPage: 0, animated: false)
    }

    @Test func replacingTheReaderDoesNotRetainTheInitialController() {
        var initial: ReaderViewController? = ReaderViewController(
            source: nil,
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Initial"),
            chapter: .init(key: "initial")
        )
        weak var weakInitial = initial
        let navigationController = ReaderNavigationController(readerViewController: initial!)
        let replacement = ReaderViewController(
            source: nil,
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Replacement"),
            chapter: .init(key: "replacement")
        )

        navigationController.setViewControllers([replacement], animated: false)
        initial = nil
        #expect(weakInitial == nil)
    }

    @Test func textReaderDoesNotRetainItsHoldingDelegate() {
        let reader = ReaderTextViewController(
            source: nil,
            manga: .init(sourceKey: "test", key: UUID().uuidString, title: "Test")
        )
        var delegate: ReaderHoldingDelegateSpy? = ReaderHoldingDelegateSpy()
        weak var weakDelegate = delegate

        reader.delegate = delegate
        #expect(weakDelegate != nil)

        delegate = nil
        #expect(weakDelegate == nil)
    }
}

private final class ReaderHoldingDelegateSpy: ReaderHoldingDelegate {
    var barsHidden = false

    func hideBars() {}
    func getNextChapter() -> AidokuRunner.Chapter? { nil }
    func getNextChapter(after chapter: AidokuRunner.Chapter) -> AidokuRunner.Chapter? { nil }
    func getPreviousChapter() -> AidokuRunner.Chapter? { nil }
    func getPreviousChapter(before chapter: AidokuRunner.Chapter) -> AidokuRunner.Chapter? { nil }
    func setChapter(_ chapter: AidokuRunner.Chapter) {}
    func setCurrentPage(_ page: Int, position: Double?) {}
    func setCurrentPages(_ pages: ClosedRange<Int>) {}
    func setPages(_ pages: [Page]) {}
    func displayPage(_ page: Int) {}
    func setSliderOffset(_ offset: CGFloat) {}
    func setCompleted() {}
}
