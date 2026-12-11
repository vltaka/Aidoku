//
//  MyAnimeListApi.swift
//  Aidoku
//
//  Created by Skitty on 6/17/22.
//

import Foundation
import CryptoKit

actor MyAnimeListApi {
    private let decoder = JSONDecoder()

    let baseApiUrl = "https://api.myanimelist.net/v2"

    // Registered under Skitty's MAL account
    nonisolated let oauth: OAuthClient
    private let session: URLSession

    init(session: URLSession = .shared, oauth: OAuthClient? = nil) {
        self.session = session
        self.oauth = oauth ?? OAuthClient(
            id: "myanimelist",
            clientId: "50cc1b37e2af29f668b087485ba46a46",
            baseUrl: "https://myanimelist.net/v1/oauth2",
            challengeMethod: .plain
        )
    }

    private func requestData(url: URL) async throws -> Data {
        try await requestData(urlRequest: oauth.authorizedRequest(for: url))
    }

    private func refreshAccessToken(generation: UUID, authorization: String?) async -> OAuthResponse? {
        await oauth.refreshTokens(
            session: session,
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
            let reloginNeeded = await oauth.checkIfReloginNeeded(trackerName: "MyAnimeList")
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

    private func request<T: Codable>(url: URL) async throws -> T {
        try decoder.decode(T.self, from: try await requestData(url: url))
    }
}

// MARK: - Data
extension MyAnimeListApi {
    func search(query: String) async throws -> MyAnimeListSearchResponse {
        var url = URL(string: baseApiUrl + "/manga")!
        url.queryParameters = [
            "q": query.take(first: 64), // Search query can't be greater than 64 characters
            "nsfw": "true"
        ]
        return try await self.request(url: url)
    }

    func getMangaDetails(id: Int) async throws -> MyAnimeListManga? {
        guard var url = URL(string: baseApiUrl + "/manga/\(id)") else { return nil }
        url.queryParameters = [
            "fields": "id,title,synopsis,num_chapters,main_picture,status,media_type,start_date,my_list_status"
        ]
        return try await self.request(url: url)
    }

    func getMangaWithStatus(id: Int) async -> MyAnimeListManga? {
        guard var url = URL(string: baseApiUrl + "/manga/\(id)") else { return nil }
        url.queryParameters = [
            "fields": "num_volumes,num_chapters,my_list_status"
        ]
        return try? await self.request(url: url)
    }

    func getMangaStatus(id: Int) async throws -> MyAnimeListMangaStatus? {
        guard var url = URL(string: baseApiUrl + "/manga/\(id)") else { return nil }
        url.queryParameters = [
            "fields": "my_list_status"
        ]
        return (try await self.request(url: url) as MyAnimeListManga).myListStatus
    }

    func updateMangaStatus(id: Int, status: MyAnimeListMangaStatus) async throws {
        guard let url = URL(string: baseApiUrl + "/manga/\(id)/my_list_status") else { return }
        var request = await oauth.authorizedRequest(for: url)
        request.httpMethod = "PATCH"
        request.httpBody = status.percentEncoded()
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try await self.requestData(urlRequest: request)
    }
}
