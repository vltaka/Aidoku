//
//  ShikimoriApi.swift
//  Aidoku
//
//  Created by Vova Lapskiy on 02.11.2024.
//

import Foundation

actor ShikimoriApi {
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private let userAgent = "Aidoku"
    private let dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"

    nonisolated let oauth: OAuthClient
    private let session: URLSession

    init(session: URLSession = .shared, oauth: OAuthClient? = nil) {
        self.session = session
        self.oauth = oauth ?? OAuthClient(
            id: "shikimori",
            clientId: "0pRPZsB87w9mp0gQe1HZbSiGt7FfVzJohPGhJKjayW4",
            clientSecret: "42vg9aoyPBnrvFoH1ey2GxbO24eVufOe8D0B6P756e8",
            baseUrl: "https://shikimori.io"
        )
    }
}

extension ShikimoriApi {
    func getAccessToken(authCode: String) async -> OAuthResponse? {
        guard let url = URL(string: oauth.baseUrl + "/oauth/token") else { return nil }
        let boundary = "--" + String(UUID().hashValue)
        var request = URLRequest(url: url)

        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = multipart(params: [
            "grant_type": "authorization_code",
            "client_id": oauth.clientId,
            "client_secret": oauth.clientSecret!,
            "redirect_uri": "aidoku://shikimori-auth",
            "scope": "users_rate",
            "code": authCode
        ], boundary: boundary)
        return await oauth.exchangeTokens(request: request, session: session)
    }

    private func refreshAccessToken(generation: UUID, authorization: String?) async -> OAuthResponse? {
        await oauth.refreshTokens(
            session: session,
            path: "/oauth/token",
            parameters: ["client_secret": oauth.clientSecret ?? ""],
            headers: ["User-Agent": userAgent],
            multipart: true,
            rejectedAuthorization: authorization,
            generation: generation
        )
    }

    // MARK: API Methods - Data

    func search(query: String, censored: Bool = false) async -> GraphQLResponse<ShikimoriMangas>? {
        await requestGraphQL(
            GraphQLVariableQuery(
                query: ShikimoriQueries.searchQuery,
                variables: ShikimoriSearchVars(
                    search: query,
                    censored: censored
                )
            )
        )
    }

    func register(trackId: String, highestChapterRead: Float?, earliestReadDate: Date?) async throws -> String? {
        let generation = await oauth.currentSessionGeneration()
        let user = try await getUser()
        try await oauth.validateSession(generation)
        var query: [String: String] = [:]
        query["user_rate[user_id]"] = user
        query["user_rate[target_id]"] = trackId
        query["user_rate[target_type]"] = "Manga"
        query["user_rate[status]"] = highestChapterRead != nil ? "watching" : "planned"
        if let highestChapterRead {
            query["user_rate[chapters]"] = String(highestChapterRead)
        }

        guard var url = URL(string: oauth.baseUrl + "/api/v2/user_rates") else { throw TrackingRequestError.invalidResponse }
        url.queryParameters = query
        var request = await authorizedRequest(for: url)
        request.httpMethod = "POST"

        try await oauth.validateSession(generation)
        let data = try await requestData(urlRequest: request, expectedGeneration: generation)
        let rate = try decoder.decode(ShikimoriUserRate.self, from: data)
        return String(rate.id)
    }

    func update(trackId: String, update: TrackUpdate) async throws {
        var query: [String: String] = [:]
        if let status = update.status {
            query["user_rate[status]"] = getStatusFromTrack(status: status)
        }
        if let score = update.score {
            query["user_rate[score]"] = String(score)
        }
        if let lastReadChapter = update.lastReadChapter {
            query["user_rate[chapters]"] = String(lastReadChapter)
        }
        if let lastReadVolume = update.lastReadVolume {
            query["user_rate[volumes]"] = String(lastReadVolume)
        }

        guard var url = URL(string: oauth.baseUrl + "/api/v2/user_rates/\(trackId)") else { throw TrackingRequestError.invalidResponse }
        url.queryParameters = query
        var request = await authorizedRequest(for: url)
        request.httpMethod = "PATCH"

        try await requestData(urlRequest: request)
    }

    func getState(_ trackId: String) async throws -> TrackState {
        guard let url = URL(string: oauth.baseUrl + "/api/v2/user_rates/\(trackId)") else {
            throw TrackingRequestError.invalidResponse
        }
        let data = try await requestData(urlRequest: authorizedRequest(for: url))
        let rate = try decoder.decode(ShikimoriUserRate.self, from: data)
        return TrackState(
            score: rate.score,
            status: getStatusFromString(status: rate.status),
            lastReadChapter: Float(rate.chapters),
            lastReadVolume: rate.volumes,
            startReadDate: rate.createdAt.date(format: dateFormat),
            finishReadDate: getStatusFromString(status: rate.status) == .completed
                ? rate.updatedAt.date(format: dateFormat)
                : nil
        )
    }

    func getMangaIdByRate(trackId: String) async -> String? {
        guard
            let url = URL(string: oauth.baseUrl + "/api/v2/user_rates/\(trackId)"),
            let data = try? await requestData(urlRequest: authorizedRequest(for: url)),
            let rate = try? decoder.decode(ShikimoriUserRate.self, from: data)
        else {
            return nil
        }
        return String(rate.targetId)
    }
}

private extension ShikimoriApi {
    func multipart(params: [String: String], boundary: String) -> Data? {
        var body = ""
        params.forEach {
            body += "--\(boundary)\r\n"
            body += "Content-Disposition: form-data; name=\"\($0.key)\"\r\n"
            body += "\r\n"
            body += $0.value
            body += "\r\n"
        }
        body += "--\(boundary)--"
        return body.data(using: .utf8)
    }

    func getStatusFromTrack(status: TrackStatus) -> String {
        switch status {
            case .completed: return "completed"
            case .dropped: return "dropped"
            case .paused: return "on_hold"
            case .planning: return "planned"
            case .reading: return "watching"
            case .rereading: return "rewatching"
            default: return ""
        }
    }

    func getStatusFromString(status: String?) -> TrackStatus {
        switch status {
            case "completed": return .completed
            case "dropped": return .dropped
            case "on_hold": return .paused
            case "planned": return .planning
            case "watching": return .reading
            case "rewatching": return .rereading
            case nil: return .none
            default: return .planning
        }
    }

    func getUser() async throws -> String {
        guard let url = URL(string: oauth.baseUrl + "/api/users/whoami") else {
            throw TrackingRequestError.invalidResponse
        }
        let data = try await requestData(urlRequest: authorizedRequest(for: url))
        return String(try decoder.decode(ShikimoriUser.self, from: data).userId)
    }

    private func requestGraphQL<T: Codable, D: Encodable>(_ data: D) async -> GraphQLResponse<T>? {
        guard let url = URL(string: oauth.baseUrl + "/api/graphql") else { return nil }
        var request = URLRequest(url: url)

        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpMethod = "POST"
        request.httpBody = try? encoder.encode(data)

        return try? await session.object(from: request)
    }

    func authorizedRequest(for url: URL) async -> URLRequest {
        await oauth.authorizedRequest(for: url, additionalHeaders: ["User-Agent": userAgent])
    }

    @discardableResult
    func requestData(urlRequest: URLRequest, expectedGeneration: UUID? = nil) async throws -> Data {
        let generation = try await oauth.generation(for: urlRequest)
        if let expectedGeneration, expectedGeneration != generation { throw CancellationError() }
        var (data, response) = try await session.data(for: urlRequest)
        try await oauth.validateSession(generation)
        let statusCode = (response as? HTTPURLResponse)?.statusCode

        // check if token expired
        if statusCode == 401 {
            // ensure we have a refresh token, otherwise we need to fully re-auth
            let reloginNeeded = await oauth.checkIfReloginNeeded(trackerName: "Shikimori")
            guard !reloginNeeded else {
                try TrackingRequestError.validate(response)
                return data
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
        return data
    }
}
