//
//  MyAnimeListModels.swift
//  Aidoku
//
//  Created by Skitty on 6/17/22.
//

import Foundation

// https://myanimelist.net/apiconfig/references/api/v2/

struct MyAnimeListSearchResponse: Codable {
    var data: [MyAnimeListMangaNode]
}

struct MyAnimeListMangaNode: Codable {
    var node: MyAnimeListManga
}

struct MyAnimeListMangaPicture: Codable {
    var medium: String?
    var large: String?
}

struct MyAnimeListMangaStatus: Codable {
    var isRereading: Bool?
    var numVolumesRead: Int?
    var numChaptersRead: Int?
    var startDate: String?
    var finishDate: String?
    var updatedAt: String?
    var status: String?
    var score: Int?
    var comments: String?

    enum CodingKeys: String, CodingKey {
        case isRereading = "is_rereading"
        case numVolumesRead = "num_volumes_read"
        case numChaptersRead = "num_chapters_read"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case updatedAt = "updated_at"
        case status
        case score
        case comments
    }

    func percentEncoded() -> Data? {
        var params: [String: String] = [:]
        if let isRereading { params["is_rereading"] = String(isRereading) }
        if let numVolumesRead { params["num_volumes_read"] = String(numVolumesRead) }
        if let numChaptersRead { params["num_chapters_read"] = String(numChaptersRead) }
        if let startDate {
            params["start_date"] = if startDate == "1969-12-31" || startDate == "1970-01-01" {
                ""
            } else {
                startDate
            }
        }
        if let finishDate {
            params["finish_date"] = if finishDate == "1969-12-31" || finishDate == "1970-01-01" {
                ""
            } else {
                finishDate
            }
        }
        if let status { params["status"] = status }
        if let score { params["score"] = String(score) }
        if let comments { params["comments"] = comments }
        return params.percentEncoded()
    }
}

struct MyAnimeListManga: Codable {
    var id: Int
    var title: String?
    var synopsis: String?
    var mainPicture: MyAnimeListMangaPicture?
    var numVolumes: Int?
    var numChapters: Int?
    var status: String?
    var mediaType: String?
    var startDate: String?
    var myListStatus: MyAnimeListMangaStatus?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case synopsis
        case mainPicture = "main_picture"
        case numVolumes = "num_volumes"
        case numChapters = "num_chapters"
        case status
        case mediaType = "media_type"
        case startDate = "start_date"
        case myListStatus = "my_list_status"
    }
}
