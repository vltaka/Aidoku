//
//  TrackUpdate.swift
//  Aidoku
//
//  Created by Skitty on 7/21/22.
//

import Foundation

/// A structure containing tracking state data to update.
struct TrackUpdate {
    /// An integer representing the rating score.
    var score: Int?
    /// The current reading status.
    var status: TrackStatus?
    /// The latest read chapter number.
    var lastReadChapter: Float?
    /// The latest read volume number.
    var lastReadVolume: Int?
    /// The date that reading began.
    var startReadDate: Date?
    /// The date that reading completed.
    var finishReadDate: Date?

    /// Reject non-finite and out-of-range chapter metadata without trapping.
    static func chapterInteger(_ value: Float) -> Int? {
        Int(exactly: value.rounded(.down))
    }
}

/// HTTP failures must remain failures for the tracking retry queue.
enum TrackingRequestError: Error {
    case invalidResponse
    case httpStatus(Int)

    static func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else {
            throw Self.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            throw Self.httpStatus(response.statusCode)
        }
    }
}
