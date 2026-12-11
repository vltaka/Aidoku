@testable import Aidoku
import Foundation
import Testing
import UIKit
import WebKit

@available(iOS 18.0, *)
@MainActor
struct DictionaryPopupRegressionTests {
    @Test func entryBatchesRejectInvalidRangesAndClampOversizedCounts() {
        let parent = PopupWebView(content: "", position: .zero, clearSelection: false)
        let coordinator = PopupWebView.Coordinator(parent: parent)
        defer { coordinator.removeWordAddedObserver() }
        coordinator.entries = [["value": 0], ["value": 1], ["value": 2]]
        #expect(coordinator.entryBatch(start: -1, count: 1).isEmpty)
        #expect(coordinator.entryBatch(start: Int.max, count: Int.max).isEmpty)
        #expect(coordinator.entryBatch(start: 0, count: -1).isEmpty)
        #expect(coordinator.entryBatch(start: 0, count: 0).isEmpty)
        #expect(coordinator.entryBatch(start: 3, count: 1).isEmpty)
        #expect(coordinator.entryBatch(start: 1, count: Int.max).compactMap { $0["value"] as? Int } == [1, 2])
        #expect(coordinator.entryBatch(start: 1, count: 1).first?["value"] as? Int == 1)
    }

    @Test func stoppedAudioSchemeDoesNotDeliverFailure() async {
        let webView = WKWebView()
        let task = SchemeTask(URL(string: "audio://resource?url=unsupported-scheme%3A%2F%2Fresource")!)
        let handler = AudioHandler()
        handler.webView(webView, start: task)
        handler.webView(webView, stop: task)
        // Wait for the inherited main-actor task to observe cancellation. The
        // unsupported URL does not perform network I/O even without cancellation.
        for _ in 0..<5 { await Task.yield() }
        #expect(task.events.isEmpty)
    }

    @Test func imageSchemeMissingMediaFinishesBeforeStartReturns() {
        let task = SchemeTask(URL(string: "image://media?dictionary=missing&path=missing.png")!)
        let handler = ImageHandler()
        handler.webView(WKWebView(), start: task)
        #expect(task.events == ["failure"])
    }

    @Test func popupFitsNonzeroAvailableFrameAndClampsTinyDimensions() {
        let frame = CGRect(x: 80, y: 40, width: 240, height: 180)
        let fullWidth = PopupLayout(
            selectionRect: CGRect(x: 100, y: 50, width: 20, height: 20),
            availableFrame: frame, maxWidth: 320, maxHeight: 350,
            isVertical: false, isFullWidth: true
        )
        #expect(fullWidth.width == 228)
        #expect(fullWidth.height == 168)
        #expect(fullWidth.position.x == frame.midX)
        #expect(fullWidth.position.y == frame.midY)
        let tiny = PopupLayout(
            selectionRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            availableFrame: CGRect(x: 0, y: 0, width: 5, height: 5),
            maxWidth: 320, maxHeight: 350, isVertical: true, isFullWidth: false
        )
        #expect(tiny.width == 0)
        #expect(tiny.height == 0)
    }

    @Test func overlayPreservesCharacterHitsAfterSupplementaryUnicode() {
        let text = "𠮷猫犬"
        let overlay = TextRecognizer.ParagraphOverlay(
            text: text,
            rect: CGRect(x: 0, y: 0, width: 250, height: 60),
            segments: [.init(
                text: text,
                rect: CGRect(x: 0, y: 0, width: 250, height: 60),
                charHits: text.indices.map { index in
                    .init(text: String(text[index...]), rect: .zero)
                }
            )]
        )
        let button = DictionaryOverlayButton(type: .system)
        button.apply(overlay: overlay)
        var hitTexts = Set<String>()
        for x in 0..<250 {
            for y in 0..<60 {
                if let hit = button.lookupHit(at: CGPoint(x: x, y: y)) {
                    hitTexts.insert(hit.text)
                }
            }
        }
        #expect(hitTexts == Set(["𠮷猫犬", "猫犬", "犬"]))
    }
}

@MainActor
private final class SchemeTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    var events: [String] = []

    init(_ url: URL) { request = URLRequest(url: url) }
    func didReceive(_ response: URLResponse) { events.append("response") }
    func didReceive(_ data: Data) { events.append("data") }
    func didFinish() { events.append("finish") }
    func didFailWithError(_ error: any Error) { events.append("failure") }
}
