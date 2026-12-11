//
//  BangumiApi.swift
//  Aidoku
//
//  Created by dyphire on 22/9/2025.
//

import Foundation

actor BangumiApi {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let userAgent = "Aidoku/Aidoku (https://github.com/Aidoku/Aidoku)"

    nonisolated let oauth: OAuthClient
    private let session: URLSession

    init(session: URLSession = .shared, oauth: OAuthClient? = nil) {
        self.session = session
        self.oauth = oauth ?? OAuthClient(
            id: "bangumi",
            clientId: "bgm479068d16523bfca2",
            clientSecret: "d6328f094c5e43a082b6141ab1f4ecc5",
            baseUrl: "https://bgm.tv/oauth"
        )
        decoder.dateDecodingStrategy = .iso8601
    }

    func authorizedRequest(for url: URL) async -> URLRequest {
        await oauth.authorizedRequest(for: url, additionalHeaders: ["User-Agent": userAgent])
    }

    func getAccessToken(authCode: String) async -> OAuthResponse? {
        guard let url = URL(string: oauth.baseUrl + "/access_token") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let body = [
            "grant_type": "authorization_code",
            "client_id": oauth.clientId,
            "client_secret": oauth.clientSecret!,
            "code": authCode,
            "redirect_uri": "aidoku://bangumi-auth"
        ]
        request.httpBody = body.percentEncoded()

        return await oauth.exchangeTokens(request: request, session: session)
    }

    private func refreshAccessToken(generation: UUID, authorization: String?) async -> OAuthResponse? {
        await oauth.refreshTokens(
            session: session,
            path: "/access_token",
            parameters: ["client_secret": oauth.clientSecret ?? "", "redirect_uri": "aidoku://bangumi-auth"],
            headers: ["User-Agent": userAgent],
            rejectedAuthorization: authorization,
            generation: generation
        )
    }

}

// MARK: - Data
extension BangumiApi {
    func search(query: String, nsfw: Bool = false) async -> [BangumiSubject]? {
        // Try the new v0 API first
        let url = URL(string: "https://api.bgm.tv/v0/search/subjects?limit=20")!

        // Add type parameter (type=1 for books/manga)
        var filter: [String: Any] = ["type": [1]]
        if !nsfw {
            filter["nsfw"] = false
        }
        let searchBody: [String: Any] = ["keyword": query, "sort": "match", "filter": filter]
        let body = try? JSONSerialization.data(withJSONObject: searchBody)

        if let response: BangumiSearchResponse = await request(url, method: "POST", body: body) {
            return response.subjects
        }

        // Fallback to old API
        var fallbackUrl = URL(string: "https://api.bgm.tv/search/subject/\(query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")")!
        // Add type parameter (type=1 for books/manga)
        if var urlComponents = URLComponents(url: fallbackUrl, resolvingAgainstBaseURL: false) {
            urlComponents.queryItems = [URLQueryItem(name: "type", value: "1")]
            if let urlWithType = urlComponents.url {
                fallbackUrl = urlWithType
            }
        }
        var fallbackRequest = URLRequest(url: fallbackUrl)
        fallbackRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        fallbackRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let fallbackResponse: BangumiSearchResponse? = try? await session.object(from: fallbackRequest)
        return fallbackResponse?.subjects
    }

    func getUser() async -> BangumiUser? {
        let url = URL(string: "https://api.bgm.tv/v0/me")!
        return await request(url)
    }

    func getSubject(id: Int) async -> BangumiSubject? {
        let url = URL(string: "https://api.bgm.tv/v0/subjects/\(id)")!
        return await request(url)
    }

    func getSubjectState(id: Int) async throws -> BangumiCollection? {
        let generation = await oauth.currentSessionGeneration()
        let user: BangumiUser = try await requestObject(URL(string: "https://api.bgm.tv/v0/me")!)
        try await oauth.validateSession(generation)
        let url = URL(string: "https://api.bgm.tv/v0/users/\(user.username)/collections/\(id)")!
        do {
            return try await requestObject(url)
        } catch TrackingRequestError.httpStatus(404) {
            // Only an absent collection permits registration. Failed /me must never create one.
            return nil
        }
    }

    @discardableResult
    func update(subject: Int, update: TrackUpdate, generation: UUID? = nil) async -> Bool {
        let url = URL(string: "https://api.bgm.tv/v0/users/-/collections/\(subject)")!
        var request = await authorizedRequest(for: url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpMethod = "POST"

        let collectionUpdate = BangumiCollectionUpdate(
            type: getStatusString(status: update.status),
            rate: update.score,
            comment: nil,
            tags: nil,
            vol_status: update.lastReadVolume.map { Int($0) },
            ep_status: update.lastReadChapter.flatMap(TrackUpdate.chapterInteger)
        )

        request.httpBody = try? encoder.encode(collectionUpdate)

        do {
            let (_, response) = try await requestData(urlRequest: request, expectedGeneration: generation)
            if let httpResponse = response as? HTTPURLResponse {
                return httpResponse.statusCode == 200 || httpResponse.statusCode == 201
            }
            return false
        } catch {
            // Update error - silently fail
            return false
        }
    }

    private func requestData(urlRequest: URLRequest, expectedGeneration: UUID? = nil) async throws -> (Data, URLResponse) {
        let generation = try await oauth.generation(for: urlRequest)
        if let expectedGeneration, expectedGeneration != generation { throw CancellationError() }
        var (data, response) = try await session.data(for: urlRequest)
        try await oauth.validateSession(generation)
        let statusCode = (response as? HTTPURLResponse)?.statusCode

        // Check if token expired (401 Unauthorized)
        if statusCode == 401 || statusCode == 40101 || statusCode == 40102 {
            // ensure we have a refresh token, otherwise we need to fully re-auth
            let reloginNeeded = await oauth.checkIfReloginNeeded(trackerName: "Bangumi")
            guard !reloginNeeded else {
                try TrackingRequestError.validate(response)
                return (data, response)
            }

            if let refreshed = await refreshAccessToken(
                generation: generation,
                authorization: urlRequest.value(forHTTPHeaderField: "Authorization")
            ), let accessToken = refreshed.accessToken {
                try await oauth.validateSession(generation)
                var retryRequest = urlRequest
                retryRequest.setValue("\(refreshed.tokenType ?? "Bearer") \(accessToken)", forHTTPHeaderField: "Authorization")
                (data, response) = try await session.data(for: retryRequest)
            }
        }

        try await oauth.validateSession(generation)
        try TrackingRequestError.validate(response)
        return (data, response)
    }

    private func request<T: Codable>(_ url: URL, method: String = "GET", body: Data? = nil) async -> T? {
        try? await requestObject(url, method: method, body: body)
    }

    private func requestObject<T: Codable>(_ url: URL, method: String = "GET", body: Data? = nil) async throws -> T {
        var request = await authorizedRequest(for: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let (data, _) = try await requestData(urlRequest: request)
        return try decoder.decode(T.self, from: data)
    }
}

private extension BangumiApi {
    func getStatusString(status: TrackStatus?) -> BangumiCollectionStatus? {
        switch status {
            case .reading: return .doing
            case .planning: return .wish
            case .completed: return .collect
            case .dropped: return .dropped
            case .paused: return .on_hold
            case .rereading: return .doing
            default: return nil
        }
    }
}
