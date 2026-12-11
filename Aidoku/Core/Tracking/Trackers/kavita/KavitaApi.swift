//
//  KomgaApi.swift
//  Aidoku
//
//  Created by Skitty on 10/23/25.
//

import Foundation

actor KavitaApi {
    func getState(sourceKey: String, seriesId: String) async throws -> TrackState? {
        let helper = KavitaHelper(sourceKey: sourceKey)
        let volumes: [KavitaVolume] = try await helper.request(path: "api/Series/volumes?seriesId=\(seriesId)")

        var totalVolumes = 0
        var totalChapters = 0

        for volume in volumes {
            if volume.number > 0 && volume.number < 100000 {
                totalVolumes = max(totalVolumes, volume.number)
            }
            let chapterMax = volume.chapters
                .compactMap { chapter -> Int? in
                    guard let number = Float(chapter.number) else { return nil }
                    if number > 0 && number < 100000 {
                        return Int(floor(number))
                    } else {
                        return nil
                    }
                }
                .max()
            if let chapterMax {
                totalChapters = max(totalChapters, chapterMax)
            }
        }

        let latestChapter: KavitaVolume.Chapter? = try await helper.request(path: "api/Tachiyomi/latest-chapter?seriesId=\(seriesId)")

        return .init(
            lastReadChapter: latestChapter.flatMap { chapter -> Float? in
                guard let number = Float(chapter.number) else { return nil }
                if number > 0 && number < 100000 {
                    return number
                } else {
                    return nil
                }
            },
            totalChapters: totalChapters,
            totalVolumes: totalVolumes
        )
    }

    func update(sourceKey: String, seriesId: String, update: TrackUpdate) async throws {
        guard let lastReadChapter = update.lastReadChapter else { return }

        let helper = KavitaHelper(sourceKey: sourceKey)

        let _: Bool = try await helper.request(
            path: "api/Tachiyomi/mark-chapter-until-as-read?seriesId=\(seriesId)&chapterNumber=\(lastReadChapter)",
            method: .POST,
            body: Data("{}".utf8)
        )
    }

    func updateReadProgress(
        sourceKey: String,
        seriesId: Int,
        chapterId: Int,
        progress: ChapterReadProgress
    ) async throws {
        let helper = KavitaHelper(sourceKey: sourceKey)

        struct Response: Decodable {
            let libraryId: Int
            let volumeId: Int
            let pages: Int
        }
        let response: Response = try await helper.request(path: "api/reader/chapter-info?chapterId=\(chapterId)")

        let pageIndex = progress.completed ? max(response.pages, 0) : (progress.page > 0 ? progress.page - 1 : 0)

        struct Payload: Encodable {
            let libraryId: Int
            let seriesId: Int
            let volumeId: Int
            let chapterId: Int
            let pageNum: Int
        }
        let payload = Payload(
            libraryId: response.libraryId,
            seriesId: seriesId,
            volumeId: response.volumeId,
            chapterId: chapterId,
            pageNum: pageIndex
        )

        // Empty successful responses are valid, but transport and HTTP failures
        // must propagate so the pending page update remains retryable.
        let body = try JSONEncoder().encode(payload)
        let servers = [try helper.getConfiguredServer()] + helper.getMirrors()
        var networkError: Error = TrackingRequestError.invalidResponse
        for server in servers {
            guard let url = URL(string: "api/reader/progress", relativeTo: server) else { continue }
            var request = URLRequest(url: url)
            if servers.count > 1 { request.timeoutInterval = 5 }
            guard helper.authorize(request: &request) else { throw KavitaTrackerError.notLoggedIn }
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let response: URLResponse
            do {
                let (_, receivedResponse) = try await URLSession.shared.data(for: request)
                response = receivedResponse
            } catch {
                if Task.isCancelled { throw error }
                networkError = error
                continue
            }
            if (response as? HTTPURLResponse)?.statusCode == 401, try await helper.refreshToken() {
                guard helper.authorize(request: &request) else { throw KavitaTrackerError.notLoggedIn }
                let (_, retryResponse) = try await URLSession.shared.data(for: request)
                try TrackingRequestError.validate(retryResponse)
            } else {
                try TrackingRequestError.validate(response)
            }
            return
        }
        throw networkError
    }

    func getSeriesReadProgress(sourceKey: String, seriesId: String) async throws -> [String: ChapterReadProgress] {
        let helper = KavitaHelper(sourceKey: sourceKey)
        let volumes: [KavitaVolume] = try await helper.request(path: "api/Series/volumes?seriesId=\(seriesId)")

        var progressMap: [String: ChapterReadProgress] = [:]

        for volume in volumes {
            for chapter in volume.chapters {
                let completed = chapter.pagesRead == chapter.pages
                let page = chapter.pagesRead
                if page == 0 && !completed {
                    continue // no progress, skip
                }
                progressMap["\(chapter.id)"] = .init(
                    completed: completed,
                    page: chapter.pagesRead == Int.max ? Int.max : chapter.pagesRead + 1,
                    date: chapter.lastReadingProgressUtc
                )
            }
        }

        return progressMap
    }
}
