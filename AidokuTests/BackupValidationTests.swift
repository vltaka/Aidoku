@testable import Aidoku
import Foundation
import Testing

struct BackupValidationTests {
    @Test
    func legacyEmptySectionsAreOmittedButMarkedEmptySectionsArePreserved() throws {
        for binary in [false, true] {
            let legacy = try #require(load([
                "date": 0,
                "library": [],
                "history": [],
                "manga": [],
                "chapters": [],
                "trackItems": [],
                "readingSessions": [],
                "vocabulary": [],
                "updates": [],
                "categories": [],
                "sourceLists": []
            ], binary: binary))
            #expect(legacy.library == nil)
            #expect(legacy.history == nil)
            #expect(legacy.manga == nil)
            #expect(legacy.chapters == nil)
            #expect(legacy.trackItems == nil)
            #expect(legacy.readingSessions == nil)
            #expect(legacy.vocabulary == nil)
            #expect(legacy.updates == nil)
            #expect(legacy.categories == nil)
            #expect(legacy.sourceLists == nil)

            let selectedEmpty = try #require(load([
                "date": 0,
                "includedSections": ["library", "history"],
                "library": [],
                "history": [],
                "manga": [["id": "m", "sourceId": "s", "title": "ignored", "status": 0, "nsfw": 0, "viewer": 0]],
                "chapters": [],
                "trackItems": [],
                "readingSessions": [],
                "vocabulary": [],
                "updates": [],
                "categories": [],
                "sourceLists": []
            ], binary: binary))
            #expect(selectedEmpty.library?.isEmpty == true)
            #expect(selectedEmpty.history?.isEmpty == true)
            #expect(selectedEmpty.manga == nil)
            #expect(selectedEmpty.chapters == nil)
            #expect(selectedEmpty.trackItems == nil)
            #expect(selectedEmpty.readingSessions == nil)
            #expect(selectedEmpty.vocabulary == nil)
            #expect(selectedEmpty.updates == nil)
            #expect(selectedEmpty.categories == nil)
            #expect(selectedEmpty.sourceLists == nil)
        }
    }

    @Test
    func malformedCustomSourcesAreRejectedBeforeRestore() throws {
        for version in [nil, 42, ""] as [Any?] {
            var source: [String: Any] = ["id": "custom", "config": Data([1, 2, 3]).base64EncodedString()]
            if let version { source["apiVersion"] = version }
            #expect(try load(["date": 0, "sources": [source]], binary: false) == nil)

            source["config"] = Data([1, 2, 3])
            let plist = try PropertyListSerialization.data(fromPropertyList: source, format: .binary, options: 0)
            #expect((try? PropertyListDecoder().decode(BackupSource.self, from: plist)) == nil)
        }
        #expect(try load(["date": 0, "sources": ["installed-source"]], binary: false) != nil)
        let validSource: [String: Any] = [
            "id": "custom", "apiVersion": "1", "config": Data([1, 2, 3]).base64EncodedString()
        ]
        #expect(try load(["date": 0, "sources": [validSource]], binary: false) != nil)
        #expect(try load(["date": 0, "sources": [validSource]], binary: true) != nil)
    }

    @Test
    func invalidCategoryFieldTypesCannotSilentlyReplaceExistingCategories() throws {
        let invalidRecords: [[String: Any]] = [
            ["title": 42], ["title": "Category", "sort": "not-an-integer"],
            ["title": "Category", "group": "not-a-boolean"],
            ["title": "Category", "data": 42]
        ]
        for record in invalidRecords {
            #expect(try load(["date": 0, "categories": [record]], binary: false) == nil)
            let plist = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            #expect((try? PropertyListDecoder().decode(BackupCategory.self, from: plist)) == nil)
        }
        #expect(try load(["date": 0, "categories": [["title": "Category"]]], binary: false) != nil)
    }

    // Exercise the public loading boundary, before restore can mutate Core Data.
    @Test
    func importedIntegersMustFitTheirStoredFields() throws {
        let fixtures: [(section: String, record: [String: Any], field: String, minimum: Int, maximum: Int)] = [
            ("manga", manga, "status", Int(Int16.min), Int(Int16.max)),
            ("manga", manga, "nsfw", Int(Int16.min), Int(Int16.max)),
            ("manga", manga, "viewer", Int(Int16.min), Int(Int16.max)),
            ("manga", manga, "chapterFlags", Int(Int16.min), Int(Int16.max)),
            ("manga", manga, "editedKeys", Int(Int32.min), Int(Int32.max)),
            ("chapters", chapter, "sourceOrder", Int(Int16.min), Int(Int16.max)),
            ("history", history, "progress", Int(Int16.min), Int(Int16.max)),
            ("history", history, "total", Int(Int16.min), Int(Int16.max)),
            ("readingSessions", session, "pagesRead", Int(Int16.min), Int(Int16.max)),
            ("trackItems", track, "chapterOffset", Int(Int16.min), Int(Int16.max)),
            ("categories", ["title": "test"], "sort", Int(Int16.min), Int(Int16.max)),
            ("vocabulary", vocab, "page", Int(Int16.min), Int(Int16.max)),
            ("vocabulary", vocab, "clozeOffset", Int(Int16.min), Int(Int16.max))
        ]

        for fixture in fixtures {
            for value in [fixture.minimum, fixture.maximum] {
                var record = fixture.record
                record[fixture.field] = value
                let payload: [String: Any] = ["date": 0, fixture.section: [record]]
                #expect(try load(payload, binary: false) != nil)
                #expect(try load(payload, binary: true) != nil)
            }
            for value in [fixture.minimum - 1, fixture.maximum + 1] {
                var record = fixture.record
                record[fixture.field] = value
                let payload: [String: Any] = ["date": 0, fixture.section: [record]]
                #expect(try load(payload, binary: false) == nil)
                #expect(try load(payload, binary: true) == nil)
            }
        }
    }

    @Test
    func oldOptionalFieldsAndStringCategoriesStillLoad() throws {
        let payload: [String: Any] = [
            "date": 0, "manga": [manga], "history": [history],
            "categories": ["Favorites", "Reading"]
        ]
        #expect(try load(payload, binary: false)?.categories?.count == 2)
        #expect(try load(payload, binary: true)?.categories?.count == 2)
    }

    private func load(_ payload: [String: Any], binary: Bool) throws -> Backup? {
        let json = try JSONSerialization.data(withJSONObject: payload)
        let data: Data
        if binary {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let backup = try decoder.decode(Backup.self, from: json)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            data = try encoder.encode(backup)
        } else {
            data = json
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aib")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        return Backup.load(from: url)
    }

    private var manga: [String: Any] {
        ["id": "m", "sourceId": "s", "title": "Manga", "status": 0, "nsfw": 0, "viewer": 0]
    }

    private var chapter: [String: Any] {
        ["sourceId": "s", "mangaId": "m", "id": "c", "lang": "en", "sourceOrder": 0]
    }

    private var history: [String: Any] {
        ["dateRead": 0, "sourceId": "s", "chapterId": "c", "mangaId": "m", "completed": false]
    }

    private var session: [String: Any] {
        ["pagesRead": 0, "startDate": 0, "endDate": 1, "sourceId": "s", "mangaId": "m", "chapterId": "c"]
    }

    private var track: [String: Any] {
        ["id": "t", "trackerId": "tracker", "mangaId": "m", "sourceId": "s"]
    }

    private var vocab: [String: Any] {
        ["sourceId": "s", "mangaId": "m", "chapterId": "c", "word": "test", "page": 0, "createdDate": 0]
    }
}
