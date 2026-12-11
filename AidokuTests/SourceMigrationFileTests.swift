@testable import Aidoku
import Foundation
import Testing

struct SourceMigrationFileTests {
    @Test
    func movesFilesAndLeavesSourceDirectoryEmpty() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("old", isDirectory: true)
        let destination = root.appendingPathComponent("new", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let payload = Data([1, 2, 3])
        try payload.write(to: source.appendingPathComponent("source.json"))

        try FileManager.default.moveFiles(in: source, to: destination)

        #expect(try Data(contentsOf: destination.appendingPathComponent("source.json")) == payload)
        #expect(try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).isEmpty)
    }

    @Test
    func destinationCollisionThrowsAndPreservesUnmovedSourceFile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("old", isDirectory: true)
        let destination = root.appendingPathComponent("new", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let sourcePayload = Data([1, 2, 3])
        let destinationPayload = Data([9, 8, 7])
        try sourcePayload.write(to: source.appendingPathComponent("same.json"))
        try destinationPayload.write(to: destination.appendingPathComponent("same.json"))

        #expect(throws: (any Error).self) {
            try FileManager.default.moveFiles(in: source, to: destination)
        }
        #expect(try Data(contentsOf: source.appendingPathComponent("same.json")) == sourcePayload)
        #expect(try Data(contentsOf: destination.appendingPathComponent("same.json")) == destinationPayload)
    }

    @Test
    func identicalSourceAndDestinationThrowsWithoutDeletingContents() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = Data([4, 5, 6])
        try payload.write(to: root.appendingPathComponent("source.json"))

        #expect(throws: (any Error).self) {
            try FileManager.default.moveFiles(in: root, to: root)
        }
        #expect(try Data(contentsOf: root.appendingPathComponent("source.json")) == payload)
    }

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
