//
//  ChapterSortOption.swift
//  Aidoku
//
//  Created by Skitty on 2/14/24.
//

import Foundation

enum ChapterSortOption: Int, CaseIterable {
    case sourceOrder = 0
    case chapter
    case uploadDate

    init(flags: Int) {
        let option = (flags & ChapterFlagMask.sortMethod) >> 1
        self = ChapterSortOption(rawValue: option) ?? .sourceOrder
    }

    /// Nonfinite values follow the same order as a missing chapter number.
    static func numberForSorting(_ value: Float?) -> Float {
        guard let value, value.isFinite else { return -1 }
        return value
    }

    var stringValue: String {
        switch self {
            case .sourceOrder: NSLocalizedString("SOURCE_ORDER")
            case .chapter: NSLocalizedString("CHAPTER")
            case .uploadDate: NSLocalizedString("UPLOAD_DATE")
        }
    }
}
