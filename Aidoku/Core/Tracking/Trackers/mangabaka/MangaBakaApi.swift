//
//  MangaBakaApi.swift
//  Aidoku
//
//  Created by Skitty on 2/24/26.
//

import Foundation

actor MangaBakaApi {
    let baseApiUrl = URL(string: "https://api.mangabaka.org")!

    // registered under skitty's MangaBaka account
    nonisolated let oauth: OAuthClient
    private let session: URLSession

    init(session: URLSession = .shared, oauth: OAuthClient? = nil) {
        self.session = session
        self.oauth = oauth ?? OAuthClient(
            id: "mangabaka",
            clientId: "rhqyADkXfqdmFVZcslegTvgLvLeOpFdz",
            baseUrl: "https://mangabaka.org/auth/oauth2",
            challengeMethod: .s256
        )
    }

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private func refreshAccessToken(generation: UUID, authorization: String?) async -> OAuthResponse? {
        await oauth.refreshTokens(
            session: session,
            parameters: ["redirect_uri": "aidoku://mangabaka-auth"],
            rejectedAuthorization: authorization,
            generation: generation
        )
    }

    private func requestData(urlRequest: URLRequest) async throws -> Data {
        let generation = try await oauth.generation(for: urlRequest)
        var (data, response) = try await session.data(for: urlRequest)
        try await oauth.validateSession(generation)
        let statusCode = (response as? HTTPURLResponse)?.statusCode

        // check if token expired
        if statusCode == 400 || statusCode == 401 || statusCode == 403 {
            // ensure we have a refresh token, otherwise we need to fully re-auth
            let reloginNeeded = await oauth.checkIfReloginNeeded(trackerName: "MangaBaka")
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

    private func requestData(url: URL) async throws -> Data {
        try await requestData(urlRequest: oauth.authorizedRequest(for: url))
    }

    private func object<T: Decodable>(from url: URL) async throws -> T {
        try decoder.decode(T.self, from: try await requestData(url: url))
    }

    private func object<T: Decodable>(from request: URLRequest) async throws -> T {
        try decoder.decode(T.self, from: try await requestData(urlRequest: request))
    }
}

extension MangaBakaApi {
    func search(query: String, nsfw: Bool = true) async throws -> [MangaBakaSeries] {
        guard
            let url = URL(string: "./v1/series/search", relativeTo: baseApiUrl),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        else {
            throw MangaBakaApiError.invalidURL
        }
        var queryItems = [
            URLQueryItem(name: "q", value: query)
        ]
        if !nsfw {
            queryItems += [
                URLQueryItem(name: "not_content_rating", value: "erotica"),
                URLQueryItem(name: "not_content_rating", value: "pornographic")
            ]
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            throw MangaBakaApiError.invalidURL
        }
        let results: MangaBakaResponse<[MangaBakaSeries]> = try await object(from: url)
        if let data = results.data {
            return data
        } else {
            throw MangaBakaApiError.apiError(message: results.message ?? results.issues?.first?.message ?? "Unknown error")
        }
    }

    func getSeries(id: Int) async throws -> MangaBakaSeries {
        guard let url = URL(string: "./v1/series/\(id)", relativeTo: baseApiUrl) else {
            throw MangaBakaApiError.invalidURL
        }
        let results: MangaBakaResponse<MangaBakaSeries> = try await object(from: url)
        if let data = results.data {
            return data
        } else {
            throw MangaBakaApiError.apiError(message: results.message ?? results.issues?.first?.message ?? "Unknown error")
        }
    }

    func getLibraryEntry(seriesId: Int) async throws -> MangaBakaLibraryEntry {
        guard let url = URL(string: "./v1/my/library/\(seriesId)", relativeTo: baseApiUrl) else {
            throw MangaBakaApiError.invalidURL
        }
        let results: MangaBakaResponse<MangaBakaLibraryEntry> = try await object(from: url)
        if let data = results.data {
            return data
        } else {
            throw MangaBakaApiError.apiError(message: results.message ?? results.issues?.first?.message ?? "Unknown error")
        }
    }

    func getLibraryEntries(seriesIds: [Int]) async throws -> [MangaBakaLibraryEntry] {
        guard
            let url = URL(string: "./v1/my/library/batch", relativeTo: baseApiUrl),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        else {
            throw MangaBakaApiError.invalidURL
        }
        components.queryItems = seriesIds.map { URLQueryItem(name: "series_id", value: String($0)) }
        guard let url = components.url else {
            throw MangaBakaApiError.invalidURL
        }
        let request = await oauth.authorizedRequest(for: url)
        let results: MangaBakaResponse<[MangaBakaLibraryEntry]> = try await object(from: request)
        if let data = results.data {
            return data
        } else {
            throw MangaBakaApiError.apiError(message: results.message ?? results.issues?.first?.message ?? "Unknown error")
        }
    }

    func updateLibraryEntry(seriesId: Int, create: Bool = false, data: MangaBakaLibraryEntry) async throws {
        guard let url = URL(string: "./v1/my/library/\(seriesId)", relativeTo: baseApiUrl) else {
            throw MangaBakaApiError.invalidURL
        }
        var request = await oauth.authorizedRequest(for: url)
        request.httpMethod = create ? "POST" : "PATCH"
        request.httpBody = try encoder.encode(data)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await requestData(urlRequest: request)
    }
}

enum MangaBakaApiError: Error {
    case invalidURL
    case apiError(message: String)
    case todo
}
