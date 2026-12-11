@testable import Aidoku
import AidokuRunner
import Foundation
import Testing

@Suite(.serialized)
struct KavitaMirrorRegressionTests {
    @Test func libraryListingRemembersSuccessfulMirror() async throws {
        try await withRunner { runner in
            _ = try await runner.getMangaList(listing: .init(id: "library-1", name: "Library"), page: 1)
            #expect(KavitaMirrorProtocol.hosts.contains("sources-main.invalid"))
            #expect(KavitaMirrorProtocol.hosts.contains("sources-mirror.invalid"))
            KavitaMirrorProtocol.reset()
            _ = try await runner.getMangaList(listing: .init(id: "library-1", name: "Library"), page: 1)
            #expect(KavitaMirrorProtocol.hosts == ["sources-mirror.invalid"])
        }
    }

    @Test func parallelSearchFiltersRememberSuccessfulMirrorForFollowingListing() async throws {
        try await withRunner { runner in
            _ = try await runner.getSearchFilters()
            #expect(KavitaMirrorProtocol.hosts.filter { $0 == "sources-mirror.invalid" }.count == 6)
            KavitaMirrorProtocol.reset()
            _ = try await runner.getMangaList(listing: .init(id: "library-1", name: "Library"), page: 1)
            #expect(KavitaMirrorProtocol.hosts == ["sources-mirror.invalid"])
        }
    }

    private func withRunner(_ body: (KavitaSourceRunner) async throws -> Void) async throws {
        let key = "sources-mirror-test-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defaults.set("https://sources-main.invalid/", forKey: "\(key).server")
        defaults.set(["https://sources-mirror.invalid/"], forKey: "\(key).mirrors")
        defaults.set("fixture", forKey: "\(key).token")
        #expect(URLProtocol.registerClass(KavitaMirrorProtocol.self))
        KavitaMirrorProtocol.reset()
        defer {
            URLProtocol.unregisterClass(KavitaMirrorProtocol.self)
            for suffix in ["server", "mirrors", "token"] { defaults.removeObject(forKey: "\(key).\(suffix)") }
        }
        let runner = KavitaSourceRunner(sourceKey: key, name: "Test", server: "https://sources-main.invalid/")
        try await body(runner)
    }
}

private final class KavitaMirrorProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recorded: [String] = []

    static var hosts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        recorded = []
    }

    override class func canInit(with request: URLRequest) -> Bool {
        ["sources-main.invalid", "sources-mirror.invalid"].contains(request.url?.host ?? "")
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.lock()
        Self.recorded.append(url.host ?? "")
        Self.lock.unlock()
        if url.host == "sources-main.invalid" {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
