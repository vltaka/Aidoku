@testable import Aidoku
import CoreData
import Foundation
import Testing

@Suite(.serialized)
struct TrackingRegressionTests {
    @Test func oauthPersistenceKeepsOriginalExpiryAndReadsLegacyResponses() throws {
        let issued = Date(timeIntervalSince1970: 1_000)
        let original = OAuthResponse(accessToken: "access", expiresIn: 3_600, createdAt: issued)
        let decoded = try JSONDecoder().decode(OAuthResponse.self, from: JSONEncoder().encode(original))
        #expect(decoded.createdAt == issued)
        #expect(decoded.expired)
        let before = Date()
        let legacy = try JSONDecoder().decode(OAuthResponse.self, from: Data(#"{"access_token":"legacy","expires_in":3600,"created_at":1234}"#.utf8))
        #expect(legacy.createdAt >= before)
        #expect(!legacy.expired)
    }

    @Test func mangaBakaDatesRemainIndependentIncludingClears() throws {
        let dates = MangaBakaLibraryEntry(startDate: "2026-01-02", finishDate: "2026-02-03")
        let data = try JSONEncoder().encode(dates)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["start_date"] as? String == "2026-01-02")
        #expect(object["finish_date"] as? String == "2026-02-03")
        let cleared = try JSONEncoder().encode(MangaBakaLibraryEntry(startDate: "2026-01-02", finishDate: "1970-01-01"))
        let clearObject = try #require(JSONSerialization.jsonObject(with: cleared) as? [String: Any])
        #expect(clearObject["start_date"] as? String == "2026-01-02")
        #expect(clearObject["finish_date"] is NSNull)
    }

    @Test func extremeChapterNumbersNeverTrap() {
        #expect(TrackUpdate.chapterInteger(12.75) == 12)
        #expect(TrackUpdate.chapterInteger(-0.5) == -1)
        for value in [Float.nan, .infinity, -.infinity, .greatestFiniteMagnitude, Float(Int.max)] {
            #expect(TrackUpdate.chapterInteger(value) == nil)
        }
        #expect(TrackUpdate.chapterInteger(Float(Int.min)) == Int.min)
        #expect(TrackerManager.applyChapterOffset(to: .nan, offset: 1, maxChapters: nil) == 0)
    }

    @Test func aniListTenPointScoreRejectsOutOfRangeIntegersBeforeScaling() throws {
        for score in 0...10 {
            #expect(try AniListTracker.apiScore(score, format: "POINT_10") == score * 10)
        }
        for score in [Int.min, -1, 11, Int.max] {
            #expect(throws: AniListTrackerError.self) {
                try AniListTracker.apiScore(score, format: "POINT_10")
            }
        }
        #expect(try AniListTracker.apiScore(100, format: "POINT_100") == 100)
    }

    @Test func httpValidationAcceptsEmptySuccessAndRejectsErrors() throws {
        let url = URL(string: "https://example.test")!
        for code in [200, 201, 204] {
            try TrackingRequestError.validate(try #require(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)))
        }
        for code in [400, 401, 403, 404, 500] {
            let response = try #require(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
            #expect(throws: TrackingRequestError.self) { try TrackingRequestError.validate(response) }
        }
    }

    @Test(arguments: [false, true])
    func successfulWriteWithLocallyExpiredTokenIsSentOnce(mangaBaka: Bool) async throws {
        try await withAPI(mangaBaka: mangaBaka, responses: [(204, "")]) { oauth, update in
            await oauth.setTokens(OAuthResponse(refreshToken: "refresh", accessToken: "old", expiresIn: 1, createdAt: .distantPast))
            try await update()
            #expect(TrackingRegressionURLProtocol.requests.count == 1)
            #expect(await oauth.tokens?.accessToken == "old")
        }
    }

    @Test(arguments: [false, true], [false, true])
    func failedRefreshRetainsCredentialsAndFailsWrite(mangaBaka: Bool, invalidJSON: Bool) async throws {
        let refreshResponse = invalidJSON ? (200, "invalid-json") : (503, #"{"access_token":"must-not-install","expires_in":3600}"#)
        try await withAPI(mangaBaka: mangaBaka, responses: [(401, "{}"), refreshResponse]) { oauth, update in
            await oauth.setTokens(OAuthResponse(refreshToken: "refresh", accessToken: "old", expiresIn: 1, createdAt: .distantPast))
            do {
                try await update()
                Issue.record("Unauthorized write must fail when refresh fails")
            } catch {}
            #expect(TrackingRegressionURLProtocol.requests.count == 2)
            #expect(await oauth.tokens?.accessToken == "old")
            #expect(await oauth.tokens?.refreshToken == "refresh")
        }
    }

    @Test(arguments: [false, true])
    func refreshRetriesWithNewAccessTokenAndRetainsUnrotatedRefreshToken(mangaBaka: Bool) async throws {
        try await withAPI(mangaBaka: mangaBaka, responses: [
            (401, "{}"), (200, #"{"access_token":"new","token_type":"Bearer","expires_in":3600}"#), (204, "")
        ]) { oauth, update in
            await oauth.setTokens(OAuthResponse(refreshToken: "refresh", accessToken: "old", expiresIn: 1, createdAt: .distantPast))
            try await update()
            let requests = TrackingRegressionURLProtocol.requests
            #expect(requests.count == 3)
            #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new")
            #expect(await oauth.tokens?.refreshToken == "refresh")
        }
    }

    @MainActor @Test
    func enhancedDeletionMatchesExactSourceAndTrackerAndRollsBackFailures() throws {
        let bundle = Bundle(for: TrackObject.self)
        let modelURL = try #require(bundle.url(forResource: "Aidoku", withExtension: "momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: modelURL))
        let container = NSPersistentContainer(name: "Aidoku", managedObjectModel: model)
        try container.persistentStoreCoordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
        let context = container.viewContext
        let ids = ["source|one", "source-extra|two", "malformed", "source|other-tracker"]
        for (index, id) in ids.enumerated() {
            let object = TrackObject(context: context)
            object.id = id
            object.trackerId = index == 3 ? "other" : "komga"
        }
        try context.save()
        enum SaveFailure: Error { case expected }
        #expect(throws: SaveFailure.self) {
            try EnhancedTrackingStore.removeTrackItems(trackerId: "komga", sourceKey: "source", context: context) { _ in
                throw SaveFailure.expected
            }
        }
        #expect(!context.hasChanges)
        #expect(try context.count(for: TrackObject.fetchRequest()) == 4)
        try EnhancedTrackingStore.removeTrackItems(trackerId: "komga", sourceKey: "source", context: context)
        #expect(Set(try context.fetch(TrackObject.fetchRequest()).compactMap(\.id)) == Set(ids.dropFirst()))
    }

    private func withAPI(
        mangaBaka: Bool,
        responses: [(Int, String)],
        body: (OAuthClient, () async throws -> Void) async throws -> Void
    ) async throws {
        let id = "tracking-regression-\(UUID().uuidString)"
        let oauth = OAuthClient(id: id, clientId: "test", baseUrl: "https://example.test")
        defer {
            for suffix in ["oauth", "token", "user_id"] { UserDefaults.standard.removeObject(forKey: "Tracker.\(id).\(suffix)") }
        }
        TrackingRegressionURLProtocol.reset(responses)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TrackingRegressionURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        if mangaBaka {
            let api = MangaBakaApi(session: session, oauth: oauth)
            try await body(oauth, { try await api.updateLibraryEntry(seriesId: 1, data: .init(progressChapter: 2)) })
        } else {
            let api = MyAnimeListApi(session: session, oauth: oauth)
            try await body(oauth, { try await api.updateMangaStatus(id: 1, status: .init(numChaptersRead: 2)) })
        }
    }
}

private final class TrackingRegressionURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var responses: [(Int, String)] = []
    nonisolated(unsafe) private static var captured: [URLRequest] = []

    static var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    static func reset(_ responses: [(Int, String)]) {
        lock.lock()
        defer { lock.unlock() }
        Self.responses = responses
        captured = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        let response = Self.responses.isEmpty ? nil : Self.responses.removeFirst()
        Self.lock.unlock()
        guard let response, let url = request.url,
              let http = HTTPURLResponse(url: url, statusCode: response.0, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
