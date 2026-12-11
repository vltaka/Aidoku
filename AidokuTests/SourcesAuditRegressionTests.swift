import AidokuRunner
@testable import Aidoku
import Foundation
import Testing
import UIKit
import Wasm3
import ZIPFoundation

@MainActor
struct SourcesAuditRegressionTests {
    @Test(arguments: [UInt64(Int.max), UInt64.max])
    func customConfigRejectsOverflowingStringLengths(length: UInt64) {
        var data = Data([1])
        varInt(length, data: &data)
        #expect(throws: (any Error).self) { _ = try CustomSourceConfig(from: data) }
    }

    @Test
    func customConfigRoundTripsUnicodeAndRejectsTruncation() throws {
        let config = CustomSourceConfig.kavita(.init(key: "kavita.audit", name: "漫畫📚", server: "https://example.test/books"))
        let encoded = config.encode()
        let decoded = try CustomSourceConfig(from: encoded)
        guard case let .kavita(value) = decoded else {
            Issue.record("Expected Kavita configuration")
            return
        }
        #expect(value.key == "kavita.audit")
        #expect(value.name == "漫畫📚")
        #expect(value.server == "https://example.test/books")
        for count in 0..<encoded.count {
            #expect(throws: (any Error).self) { _ = try CustomSourceConfig(from: Data(encoded.prefix(count))) }
        }
    }

    @Test(arguments: ["漫畫📚", String(repeating: "👩‍👩‍👧‍👧", count: 8), String(repeating: "e\u{301}", count: 30)])
    func duplicateMarkersUseUnicodeStringIndices(title: String) {
        #expect(LocalFileNameParser.parseMangaVolume(from: "\(title) Vol 1 Vol 2") == "1")
        #expect(LocalFileNameParser.parseMangaChapter(from: "\(title) Ch 3 Ch 4") == "3")
    }

    @Test(arguments: Array(0...8))
    func legacyImageRequestPreservesItsMethod(methodValue: Int) throws {
        let method = try #require(HttpMethod(rawValue: methodValue))
        let body = Data("page=1".utf8)
        let request = try Aidoku.Source.ImageRequest(
            id: 1, url: "https://example.test/image", method: method,
            headers: ["X-Image": "required"], body: body
        ).toURLRequest()
        #expect(request.httpMethod == method.stringValue)
        #expect(request.value(forHTTPHeaderField: "X-Image") == "required")
        #expect(request.httpBody == body)
        let defaultRequest = try Aidoku.Source.ImageRequest(
            id: 2, url: "https://example.test/image", method: nil, headers: [:], body: nil
        ).toURLRequest()
        #expect(defaultRequest.httpMethod == "GET")
    }

    @Test
    func resettingSettingsPreservesSourcesWithTheSamePrefix() {
        let source = "sources-audit.\(UUID().uuidString)"
        let removed = [source, source + ".server", source + ".login.username"]
        let retained = [source + "-other.server", source + "extra.server"]
        for key in removed + retained { UserDefaults.standard.set("retained", forKey: key) }
        defer { for key in removed + retained { UserDefaults.standard.removeObject(forKey: key) } }
        SourceManager.shared.removeSettings(from: source)
        for key in removed { #expect(UserDefaults.standard.object(forKey: key) == nil) }
        for key in retained { #expect(UserDefaults.standard.string(forKey: key) == "retained") }
    }

    @Test(arguments: [false, true])
    func komgaSharingLabelsEncodeTheirOwnCondition(exclude: Bool) throws {
        for label in ["", "Family"] {
            let data = try JSONEncoder().encode(KomgaSearchCondition.sharingLabel(label, exclude: exclude))
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let condition = try #require(object["sharingLabel"] as? [String: Any])
            #expect(object["genre"] == nil)
            #expect(condition["operator"] as? String == (label.isEmpty ? (exclude ? "isNull" : "isNotNull") : (exclude ? "isNot" : "is")))
            if !label.isEmpty { #expect(condition["value"] as? String == label) }
        }
    }

    @Test
    func kavitaMirrorKeepsItsMountPath() throws {
        let key = "kavita.audit.\(UUID().uuidString)"
        UserDefaults.standard.set(["https://example.test/books"], forKey: key + ".mirrors")
        defer { UserDefaults.standard.removeObject(forKey: key + ".mirrors") }
        let mirror = try #require(KavitaHelper(sourceKey: key).getMirrors().first)
        #expect(URL(string: "api/library/libraries", relativeTo: mirror)?.absoluteString == "https://example.test/books/api/library/libraries")
    }

    @Test(arguments: ["ON_HIATUS", "HIATUS"])
    func suwayomiHiatusStatusIsPreserved(status: String) throws {
        let data = try JSONSerialization.data(withJSONObject: ["id": 1, "title": "Series", "status": status])
        let node = try JSONDecoder().decode(SuwayomiMangaNode.self, from: data)
        let manga = node.intoManga(sourceKey: "suwayomi.audit", baseUrl: URL(string: "https://example.test/")!)
        #expect(manga?.status == .hiatus)
    }

    @Test
    func localArchiveShowsImagesAfterTextPages() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let imageData = try #require(image.pngData())
        let url = try makeArchive(entries: [("001.txt", Data("text".utf8)), ("nested/002.PNG", imageData)])
        defer { try? FileManager.default.removeItem(at: url) }
        let info = await LocalFileManager.shared.loadImportFileInfo(url: url)
        #expect(info?.pageCount == 2)
        #expect(info?.previewImages.count == 1)
    }

    @Test
    func invalidDescriptionDoesNotHideLaterDescriptions() throws {
        let url = try makeArchive(entries: [
            ("001.txt", Data("page".utf8)),
            ("bad.desc.txt", Data("ignored".utf8)),
            ("1.desc.txt", Data("accessible description".utf8))
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = LocalFileManager.shared.readPages(from: url)
        #expect(pages.count == 1)
        #expect(pages.first?.hasDescription == true)
        #expect(pages.first?.description == "accessible description")
    }

    @Test(arguments: [Int32.min, -1])
    func wasmRejectsNegativeMemoryArguments(value: Int32) throws {
        let store = try makeStore()
        store.write(bytes: [0x41], offset: 0)
        #expect(store.readString(offset: value, length: 1) == nil)
        #expect(store.readString(offset: 0, length: value) == nil)
        #expect(store.readData(offset: value, length: 1) == nil)
        #expect(store.readData(offset: 0, length: value) == nil)
        #expect(store.readBytes(offset: value, length: 1) == nil)
        #expect(store.readBytes(offset: 0, length: value) == nil)
        let negativeOffset: [Int32]? = store.readValues(offset: value, length: 1)
        let negativeLength: [Int32]? = store.readValues(offset: 0, length: value)
        #expect(negativeOffset == nil)
        #expect(negativeLength == nil)
        store.write(bytes: [0x42], offset: value)
        #expect(store.readBytes(offset: 0, length: 1) == [0x41])
    }

    @Test
    func wasmMangaRejectsInvalidTagArrays() throws {
        let store = try makeStore()
        store.write(bytes: [0x6d], offset: 0)
        let imports = WasmAidoku(globalStore: store)
        func create(tags: Int32, lengths: Int32, count: Int32) -> Int32 {
            imports.create_manga(0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, tags, lengths, count, 0, 0, 0)
        }
        #expect(create(tags: 0, lengths: 0, count: -1) == -1)
        #expect(create(tags: 65_535, lengths: 8, count: 1) == -1)
        #expect(create(tags: 8, lengths: 65_535, count: 1) == -1)
        // Empty arrays must not dereference their unused pointer arguments.
        #expect(create(tags: -1, lengths: -1, count: 0) >= 0)
        store.write(bytes: [0, 0, 0, 0, 1, 0, 0, 0], offset: 8)
        let descriptor = create(tags: 8, lengths: 12, count: 1)
        let manga = try #require(store.readStdValue(descriptor) as? Aidoku.Manga)
        #expect(manga.tags == ["m"])
    }

    @Test
    func wasmIntegerConversionHandlesNonFiniteAndOutOfRangeFloats() throws {
        let imports = WasmStd(globalStore: try makeStore())
        let invalid: [Double] = [.nan, .infinity, -.infinity, Double(Float.greatestFiniteMagnitude), Double(Int64.max)]
        for value in invalid { #expect(imports.read_int(imports.create_float(value)) == -1) }
        for (value, expected) in [(1.9, Int64(1)), (-1.9, Int64(-1)), (0, Int64(0)), (Double(Int64.min), Int64.min)] {
            #expect(imports.read_int(imports.create_float(value)) == expected)
        }
    }

    private func makeStore() throws -> WasmGlobalStore {
        let environment = try Environment()
        let runtime = try environment.createRuntime(stackSize: 64 * 1024)
        // Minimal WebAssembly module with one 64 KiB memory page.
        let module = try runtime.parseAndLoadModule(bytes: [0, 97, 115, 109, 1, 0, 0, 0, 5, 3, 1, 0, 1])
        return WasmGlobalStore(id: "sources-audit", vm: module)
    }

    private func makeArchive(entries: [(String, Data)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("cbz")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<(Int(position) + size))
            }
        }
        return url
    }
}
