@testable import Aidoku
import Foundation
import Testing

@Suite(.serialized)
struct TrackingIdentityRegressionTests {
    @Test func concurrentRefreshAndDelayedUnauthorizedShareOneExchange() async throws {
        try await withClient(responses: [(200, #"{"access_token":"new"}"#)], held: true) { oauth, session, gate in
            let generation = await oauth.currentSessionGeneration()
            let first = Task { await oauth.refreshTokens(session: session, rejectedAuthorization: "Bearer old", generation: generation) }
            await gate.waitForRequest()
            let second = Task { await oauth.refreshTokens(session: session, rejectedAuthorization: "Bearer old", generation: generation) }
            IdentityURLProtocol.release()
            #expect(await first.value?.accessToken == "new")
            #expect(await second.value?.accessToken == "new")
            let delayed = await oauth.refreshTokens(session: session, rejectedAuthorization: "Bearer old", generation: generation)
            #expect(delayed?.accessToken == "new")
            #expect(IdentityURLProtocol.requests.count == 1)
            #expect(await oauth.tokens?.refreshToken == "refresh")
        }
    }

    @Test(arguments: [false, true])
    func logoutOrReplacementRejectsInflightRefresh(replaceAccount: Bool) async throws {
        try await withClient(responses: [(200, #"{"access_token":"stale"}"#)], held: true) { oauth, session, gate in
            let generation = await oauth.currentSessionGeneration()
            let refresh = Task { await oauth.refreshTokens(session: session, generation: generation) }
            await gate.waitForRequest()
            if replaceAccount {
                await oauth.setTokens(OAuthResponse(accessToken: "other"))
            } else {
                let tracker: any Tracker = ShikimoriTracker(api: ShikimoriApi(session: session, oauth: oauth))
                try await tracker.logout()
            }
            IdentityURLProtocol.release()
            #expect(await refresh.value == nil)
            #expect(await oauth.tokens?.accessToken == (replaceAccount ? "other" : nil))
            let request = await oauth.authorizedRequest(for: URL(string: "https://example.test")!)
            #expect(request.value(forHTTPHeaderField: "Authorization") == (replaceAccount ? "Bearer other" : "Bearer "))
            let stale = await oauth.refreshTokens(session: session, generation: generation)
            #expect(stale == nil)
            #expect(IdentityURLProtocol.requests.count == 1)
        }
    }

    @Test func logoutRejectsLateLoginExchangeAndClearsIdentityDefaults() async throws {
        try await withClient(responses: [(200, #"{"access_token":"stale-login"}"#)], held: true) { oauth, session, gate in
            let id = await oauth.id
            UserDefaults.standard.set("old-user", forKey: "Tracker.\(id).user_id")
            let exchange = Task {
                await oauth.exchangeTokens(request: URLRequest(url: URL(string: "https://example.test/token")!), session: session)
            }
            await gate.waitForRequest()
            await oauth.clearTokens()
            IdentityURLProtocol.release()
            #expect(await exchange.value == nil)
            #expect(await oauth.tokens == nil)
            for suffix in ["oauth", "token", "user_id"] {
                #expect(UserDefaults.standard.object(forKey: "Tracker.\(id).\(suffix)") == nil)
            }
        }
    }

    @Test(arguments: [false, true])
    func failedLoginExchangeKeepsCurrentAccount(invalidJSON: Bool) async throws {
        try await withClient(responses: [invalidJSON ? (200, "invalid") : (503, #"{"access_token":"bad"}"#)]) { oauth, session, _ in
            let result = await oauth.exchangeTokens(request: URLRequest(url: URL(string: "https://example.test/token")!), session: session)
            #expect(result == nil)
            #expect(await oauth.tokens?.accessToken == "old")
        }
    }

    @Test func aniListDiscardsPreviousAccountResponse() async throws {
        try await withClient(responses: [(200, #"{"data":{"Viewer":{"mediaListOptions":{"scoreFormat":"POINT_100"}}}}"#)], held: true) { oauth, session, gate in
            let api = AniListApi(session: session, oauth: oauth)
            let read = Task {
                do { _ = try await api.getStoreType(); return false } catch { return true }
            }
            await gate.waitForRequest()
            await oauth.setTokens(OAuthResponse(accessToken: "other"))
            IdentityURLProtocol.release()
            #expect(await read.value)
            #expect(await oauth.tokens?.accessToken == "other")
        }
    }

    @Test(arguments: [0, 1, 2, 3])
    func allProvidersRetryWithSharedRefresh(provider: Int) async throws {
        try await withClient(responses: [(401, "{}"), (200, #"{"access_token":"new"}"#), (201, "")]) { oauth, session, _ in
            switch provider {
                case 0:
                    try await MyAnimeListApi(session: session, oauth: oauth).updateMangaStatus(id: 1, status: .init(score: 3))
                case 1:
                    try await MangaBakaApi(session: session, oauth: oauth).updateLibraryEntry(seriesId: 1, data: .init(rating: 3))
                case 2:
                    try await ShikimoriApi(session: session, oauth: oauth).update(trackId: "1", update: .init(score: 3))
                default:
                    let success = await BangumiApi(session: session, oauth: oauth).update(subject: 1, update: .init(score: 3))
                    #expect(success)
            }
            let requests = IdentityURLProtocol.requests
            #expect(requests.count == 3)
            #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new")
            let refresh = try #require(requests.dropFirst().first)
            #expect(refresh.url?.path == (provider == 2 ? "/oauth/token" : provider == 3 ? "/access_token" : "/token"))
            #expect(refresh.value(forHTTPHeaderField: "Content-Type")?.hasPrefix(provider == 2 ? "multipart/form-data" : "application/x-www-form-urlencoded") == true)
            #expect(await oauth.tokens?.refreshToken == "refresh")
        }
    }

    @Test(arguments: [false, true])
    func logoutRejectsHeldServiceResponseWithoutRefreshing(mangaBaka: Bool) async throws {
        try await withClient(responses: [(401, "{}")], held: true) { oauth, session, gate in
            let write = Task {
                do {
                    if mangaBaka {
                        try await MangaBakaApi(session: session, oauth: oauth).updateLibraryEntry(seriesId: 1, data: .init(rating: 3))
                    } else {
                        try await MyAnimeListApi(session: session, oauth: oauth).updateMangaStatus(id: 1, status: .init(score: 3))
                    }
                    return false
                } catch { return true }
            }
            await gate.waitForRequest()
            await oauth.clearTokens()
            IdentityURLProtocol.release()
            #expect(await write.value)
            #expect(IdentityURLProtocol.requests.count == 1)
            #expect(await oauth.tokens == nil)
        }
    }

    @Test(arguments: [false, true])
    func failedRefreshNeverReplacesCredentials(invalidJSON: Bool) async throws {
        let response = invalidJSON ? (200, "invalid") : (503, #"{"access_token":"bad"}"#)
        try await withClient(responses: [response]) { oauth, session, _ in
            #expect(await oauth.refreshTokens(session: session) == nil)
            #expect(await oauth.tokens?.accessToken == "old")
            #expect(await oauth.tokens?.refreshToken == "refresh")
        }
    }

    @Test(arguments: [false, true])
    func shikimoriWriteAndStateFailuresReachProtocol(invalidJSON: Bool) async throws {
        let response = invalidJSON ? (200, "invalid") : (500, "{}")
        try await withClient(responses: [(500, "{}"), response, response]) { oauth, session, _ in
            let tracker: any Tracker = ShikimoriTracker(api: ShikimoriApi(session: session, oauth: oauth))
            await expectFailure { try await tracker.update(trackId: "1", update: TrackUpdate(score: 3)) }
            await expectFailure { _ = try await tracker.getState(trackId: "1") }
            await expectFailure { _ = try await tracker.register(trackId: "1", highestChapterRead: 2, earliestReadDate: nil) }
            #expect(IdentityURLProtocol.requests.count == 3)
            #expect(IdentityURLProtocol.requests.last?.url?.path == "/api/users/whoami")
        }
    }

    @Test(arguments: [404, 500, 200])
    func bangumiFailedUserLookupNeverWrites(status: Int) async throws {
        try await withClient(responses: [(status, "invalid")]) { oauth, session, _ in
            let tracker = BangumiTracker(api: BangumiApi(session: session, oauth: oauth))
            await expectFailure { _ = try await tracker.register(trackId: "1", highestChapterRead: 2, earliestReadDate: nil) }
            #expect(IdentityURLProtocol.requests.count == 1)
            #expect(IdentityURLProtocol.requests.allSatisfy { $0.httpMethod == "GET" })
        }
    }

    @Test(arguments: [false, true])
    func bangumiFailedCollectionLookupNeverWrites(invalidJSON: Bool) async throws {
        try await withClient(responses: [(200, #"{"id":1,"username":"user"}"#), invalidJSON ? (200, "invalid") : (500, "{}")]) { oauth, session, _ in
            let tracker = BangumiTracker(api: BangumiApi(session: session, oauth: oauth))
            await expectFailure { _ = try await tracker.register(trackId: "1", highestChapterRead: 2, earliestReadDate: nil) }
            #expect(IdentityURLProtocol.requests.count == 2)
            #expect(IdentityURLProtocol.requests.allSatisfy { $0.httpMethod == "GET" })
        }
    }

    @Test(arguments: [false, true])
    func bangumiOnlyAbsentCollectionCreatesEntry(absent: Bool) async throws {
        let collection = absent ? (404, "{}") : (200, #"{"subject_id":1,"subject_type":1,"type":99}"#)
        try await withClient(responses: [(200, #"{"id":1,"username":"user"}"#), collection, (201, "{}")]) { oauth, session, _ in
            let tracker = BangumiTracker(api: BangumiApi(session: session, oauth: oauth))
            _ = try await tracker.register(trackId: "1", highestChapterRead: 2, earliestReadDate: nil)
            #expect(IdentityURLProtocol.requests.count == (absent ? 3 : 2))
            #expect(IdentityURLProtocol.requests.filter { $0.httpMethod == "POST" }.count == (absent ? 1 : 0))
        }
    }

    @Test(arguments: [500, 200])
    func aniListHTTPAndGraphQLFailuresPropagate(status: Int) async throws {
        let body = status == 500 ? #"{"data":{"Media":{"id":1}}}"# : #"{"errors":[{"status":500}]}"#
        try await withClient(responses: Array(repeating: (status, body), count: 3)) { oauth, session, _ in
            let api = AniListApi(session: session, oauth: oauth)
            await expectFailure { _ = try await api.getMedia(id: 1) }
            await expectFailure { _ = try await api.getMediaState(id: 1) }
            await expectFailure { _ = try await api.getStoreType() }
        }
    }

    @Test func accountReplacementReadsFreshAniListFormatAndShikimoriUser() async throws {
        let rate = #"{"id":1,"target_id":2,"target_type":"Manga","status":"planned","chapters":0,"volumes":0,"score":0,"created_at":"","updated_at":""}"#
        try await withClient(responses: [
            (200, #"{"data":{"Viewer":{"mediaListOptions":{"scoreFormat":"POINT_100"}}}}"#),
            (200, #"{"data":{"Viewer":{"mediaListOptions":{"scoreFormat":"POINT_5"}}}}"#),
            (200, #"{"id":42}"#), (200, rate), (200, #"{"id":77}"#), (200, rate)
        ]) { oauth, session, _ in
            let anilist = AniListApi(session: session, oauth: oauth)
            #expect(try await anilist.getStoreType() == "POINT_100")
            await oauth.setTokens(OAuthResponse(accessToken: "other"))
            #expect(try await anilist.getStoreType() == "POINT_5")
            let shikimori = ShikimoriApi(session: session, oauth: oauth)
            _ = try await shikimori.register(trackId: "2", highestChapterRead: nil, earliestReadDate: nil)
            await oauth.setTokens(OAuthResponse(accessToken: "third"))
            _ = try await shikimori.register(trackId: "2", highestChapterRead: nil, earliestReadDate: nil)
            let writes = IdentityURLProtocol.requests.filter { $0.httpMethod == "POST" && $0.url?.path == "/api/v2/user_rates" }
            #expect(writes.count == 2)
            #expect(writes.first?.url?.queryParameters?["user_rate[user_id]"] == "42")
            #expect(writes.last?.url?.queryParameters?["user_rate[user_id]"] == "77")
        }
    }

    private func expectFailure(_ body: () async throws -> Void) async {
        do { try await body(); Issue.record("Expected the service failure to reach the caller") } catch {}
    }

    private func withClient(
        responses: [(Int, String)], held: Bool = false,
        body: (OAuthClient, URLSession, IdentityRequestGate) async throws -> Void
    ) async throws {
        let id = "tracking-identity-\(UUID().uuidString)"
        let oauth = OAuthClient(id: id, clientId: "test", baseUrl: "https://example.test")
        let gate = IdentityRequestGate()
        IdentityURLProtocol.reset(responses: responses, held: held, gate: gate)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [IdentityURLProtocol.self]
        config.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: config)
        defer {
            session.invalidateAndCancel()
            for suffix in ["oauth", "token", "user_id"] { UserDefaults.standard.removeObject(forKey: "Tracker.\(id).\(suffix)") }
        }
        await oauth.setTokens(OAuthResponse(refreshToken: "refresh", accessToken: "old"))
        try await body(oauth, session, gate)
    }
}

private actor IdentityRequestGate {
    private var arrived = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func waitForRequest() async {
        if arrived { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func arrive() {
        arrived = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private final class IdentityURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var responses: [(Int, String)] = []
    nonisolated(unsafe) private static var captured: [URLRequest] = []
    nonisolated(unsafe) private static var pending: [(IdentityURLProtocol, (Int, String)?)] = []
    nonisolated(unsafe) private static var held = false
    nonisolated(unsafe) private static var gate: IdentityRequestGate?

    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }
    static func reset(responses: [(Int, String)], held: Bool, gate: IdentityRequestGate) {
        lock.lock(); defer { lock.unlock() }
        Self.responses = responses
        Self.captured = []
        Self.pending = []
        Self.held = held
        Self.gate = gate
    }
    static func release() {
        lock.lock()
        held = false
        let work = pending
        pending.removeAll()
        lock.unlock()
        for (instance, response) in work { instance.respond(response) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        let response = Self.responses.isEmpty ? nil : Self.responses.removeFirst()
        let held = Self.held
        let gate = Self.gate
        if held { Self.pending.append((self, response)) }
        Self.lock.unlock()
        if let gate { Task { await gate.arrive() } }
        if !held { respond(response) }
    }
    private func respond(_ response: (Int, String)?) {
        guard let response, let url = request.url,
              let http = HTTPURLResponse(url: url, statusCode: response.0, httpVersion: nil, headerFields: nil)
        else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        Self.lock.lock(); defer { Self.lock.unlock() }
        Self.pending.removeAll { $0.0 === self }
    }
}
