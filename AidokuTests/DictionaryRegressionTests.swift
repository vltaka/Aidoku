@testable import Aidoku
import Foundation
import Testing
import UIKit

@available(iOS 18.0, *)
@MainActor
struct DictionaryRegressionTests {
    @Test func horizontalRowsFollowVisionTopToBottomCoordinates() {
        let recognizer = TextRecognizer()
        recognizer.observations = [
            observation("bottom", x: 0.1, y: 0.2, direction: .leftToRight),
            observation("top-right", x: 0.5, y: 0.8, direction: .leftToRight),
            observation("top-left", x: 0.1, y: 0.8, direction: .leftToRight)
        ]
        #expect(recognizer.orderedClusterIndices([0, 1, 2]) == [2, 1, 0])
    }

    @Test func verticalColumnsReadRightToLeftAndTopToBottom() {
        let recognizer = TextRecognizer()
        recognizer.observations = [
            observation("right-bottom", x: 0.7, y: 0.2, direction: .topToBottom),
            observation("left-top", x: 0.2, y: 0.8, direction: .topToBottom),
            observation("right-top", x: 0.7, y: 0.8, direction: .topToBottom)
        ]
        #expect(recognizer.orderedClusterIndices([0, 1, 2]) == [2, 0, 1])
    }

    @Test func trimmingPreservesCharacterRectAlignmentAndInteriorSpaces() {
        let characters: [TextRecognizer.OCRCharacter] = [" ", "猫", " ", "犬", "\n"].enumerated().map {
            .init(text: $0.element, boundingRect: CGRect(x: $0.offset, y: 0, width: 1, height: 1))
        }
        let trimmed = TextRecognizer.trimmedCharacters(characters)
        #expect(trimmed.map(\.text).joined() == "猫 犬")
        #expect(trimmed.map(\.boundingRect.minX) == [1, 2, 3])
        #expect(TextRecognizer.trimmedCharacters([characters[0], characters[4]]).isEmpty)
    }

    @Test func dictionaryTitlesCannotBecomePathComponentsOutsideTheDictionary() throws {
        for title in ["", ".", "..", "../other", "other/name", "other\\name"] {
            #expect(throws: (any Error).self) { try DictionaryManager.validateDictionaryTitle(title) }
        }
        try DictionaryManager.validateDictionaryTitle("日本語辞典")
    }

    @Test func remoteDictionariesRequireWebURLsWithHosts() throws {
        for value in ["file:///tmp/index.json", "relative.json", "https:///", "ftp://example.com/index"] {
            #expect(throws: (any Error).self) { _ = try DictionaryManager.remoteURL(value) }
        }
        #expect(try DictionaryManager.remoteURL("https://example.com/index.json").host == "example.com")
    }

    @Test func stagedReplacementKeepsTheInstalledDictionaryWhenCopyFails() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let destination = root.appendingPathComponent("installed")
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        let marker = destination.appendingPathComponent("marker")
        try Data("old".utf8).write(to: marker)
        #expect(throws: (any Error).self) {
            try DictionaryManager.installDictionary(from: root.appendingPathComponent("missing"), to: destination, replacing: true)
        }
        #expect(try String(contentsOf: marker, encoding: .utf8) == "old")
    }

    @Test func stagedReplacementReplacesOnlyWhenAllowedAndCleansStaging() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("installed")
        for directory in [source, destination] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("new".utf8).write(to: source.appendingPathComponent("marker"))
        try Data("old".utf8).write(to: destination.appendingPathComponent("marker"))
        #expect(throws: (any Error).self) {
            try DictionaryManager.installDictionary(from: source, to: destination, replacing: false)
        }
        #expect(try String(contentsOf: destination.appendingPathComponent("marker"), encoding: .utf8) == "old")
        try DictionaryManager.installDictionary(from: source, to: destination, replacing: true)
        #expect(try String(contentsOf: destination.appendingPathComponent("marker"), encoding: .utf8) == "new")
        #expect(try manager.contentsOfDirectory(atPath: root.path).sorted() == ["installed", "source"])
    }

    @Test func romajiPreservesAmbiguityAndBoundsFailedSuffixSearch() {
        #expect(RomajiConverter.hiraganaCandidates(for: "yonya") == Set(["よんや", "よにゃ"]))
        #expect(RomajiConverter.hiraganaCandidates(for: String(repeating: "nya", count: 30) + "x") == nil)
    }

    private func observation(
        _ text: String, x: CGFloat, y: CGFloat, direction: TextRecognizer.ObservationDirection
    ) -> TextRecognizer.OCRObservation {
        .init(text: text, boundingRect: CGRect(x: x, y: y, width: 0.1, height: 0.1),
              direction: direction, confidence: 1, characters: [])
    }
}
