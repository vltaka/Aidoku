//
//  AniListApi.swift
//  Aidoku
//
//  Created by Koding Dev on 19/7/2022.
//

import UIKit

actor AniListApi {
    private let encoder = JSONEncoder()

    nonisolated let oauth: OAuthClient
    private let session: URLSession

    init(session: URLSession = .shared, oauth: OAuthClient? = nil) {
        self.session = session
        self.oauth = oauth ?? OAuthClient(
            id: "anilist",
            clientId: "8912",
            baseUrl: "https://anilist.co/api/v2/oauth"
        )
    }
}

// MARK: - Data
extension AniListApi {
    func search(query: String, nsfw: Bool = true) async throws -> ALPage? {
        let response: GraphQLResponse<AniListSearchResponse> = try await request(
            GraphQLVariableQuery(
                query: nsfw ? AniListQueries.searchQueryNsfw : AniListQueries.searchQuery,
                variables: AniListSearchVars(search: query)
            )
        )
        return response.data?.Page
    }

    func getMedia(id: Int) async throws -> Media? {
        let response: GraphQLResponse<AniListMediaStatusResponse> = try await request(
            GraphQLVariableQuery(query: AniListQueries.mediaQuery, variables: AniListMediaStatusVars(id: id))
        )
        return response.data?.Media
    }

    func getMediaState(id: Int) async throws -> Media? {
        let response: GraphQLResponse<AniListMediaStatusResponse> = try await request(
            GraphQLVariableQuery(query: AniListQueries.mediaStatusQuery, variables: AniListMediaStatusVars(id: id))
        )
        return response.data?.Media
    }

    @discardableResult
    func update(media: Int, update: TrackUpdate, generation: UUID? = nil) async throws -> GraphQLResponse<AniListUpdateResponse> {
        try await request(
            GraphQLVariableQuery(
                query: AniListQueries.updateMediaQuery,
                variables: AniListUpdateMediaVars(
                    id: media,
                    status: update.status != nil ? getStatusString(status: update.status!) : nil,
                    progress: update.lastReadChapter.flatMap(TrackUpdate.chapterInteger),
                    volumes: update.lastReadVolume,
                    score: update.score,
                    startedAt: encodeDate(update.startReadDate),
                    completedAt: encodeDate(update.finishReadDate)
                )
            ),
            expectedGeneration: generation
        )
    }

    func getUser() async throws -> User? {
        let response: GraphQLResponse<AniListViewerResponse> = try await request(
            GraphQLQuery(query: AniListQueries.viewerQuery)
        )
        return response.data?.Viewer
    }

    private func request<T: Codable & Sendable, D: Encodable>(_ data: D, expectedGeneration: UUID? = nil) async throws -> GraphQLResponse<T> {
        let url = URL(string: "https://graphql.anilist.co")!
        var request = await oauth.authorizedRequest(for: url)

        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpMethod = "POST"
        request.httpBody = try encoder.encode(data)

        let generation = try await oauth.generation(for: request)
        if let expectedGeneration, expectedGeneration != generation { throw CancellationError() }
        let (body, httpResponse) = try await session.data(for: request)
        try await oauth.validateSession(generation)
        try TrackingRequestError.validate(httpResponse)
        let response = try JSONDecoder().decode(GraphQLResponse<T>.self, from: body)
        // check if token is invalid
        if response.errors?.contains(where: { $0.status == 400 }) ?? false {
            // don't show the relogin alert if we're not logged in in the first place
            if TrackerManager.anilist.isLoggedIn {
                await oauth.showReloginAlert(trackerName: "AniList")
            }
        }

        if response.errors?.isEmpty == false {
            throw TrackingRequestError.invalidResponse
        }
        return response
    }

    func getStoreType() async throws -> String {
        // Do not retain account-specific preferences across an OAuth identity change.
        guard let user = try await getUser() else { throw TrackingRequestError.invalidResponse }
        return user.mediaListOptions?.scoreFormat ?? "POINT_10"
    }

}

private extension AniListApi {
    func encodeDate(_ value: Date?) -> AniListDate? {
        if let date = value {
            if date == Date(timeIntervalSince1970: 0) {
                return AniListDate(year: 0, month: 0, day: 0)
            }
            let components = Calendar.current.dateComponents([.day, .month, .year], from: date)
            return AniListDate(year: components.year, month: components.month, day: components.day)
        }
        return nil
    }

    func getStatusString(status: TrackStatus) -> String? {
        switch status {
            case .reading: return "CURRENT"
            case .planning: return "PLANNING"
            case .completed: return "COMPLETED"
            case .dropped: return "DROPPED"
            case .paused: return "PAUSED"
            case .rereading: return "REPEATING"
            default: return nil
        }
    }
}
