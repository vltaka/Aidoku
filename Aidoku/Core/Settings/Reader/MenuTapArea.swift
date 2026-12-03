//
//  MenuTapArea.swift
//  Aidoku
//

import Foundation

extension ReaderSettings {
    enum MenuTapArea: String, SettingsValue, CaseIterable {
        case full
        case third
        case half
        case twoThirds

        /// Width of the active center band as a percentage of the view width.
        /// Only used to migrate the legacy preset to the free-form percentage.
        var percent: Double {
            switch self {
                case .full: 100
                case .third: 35
                case .half: 50
                case .twoThirds: 65
            }
        }

        /// The free-form percentage stored under `percentKey` when the user has
        /// set one, otherwise the percentage equivalent of the legacy preset.
        static var currentPercent: Double {
            if let stored = UserDefaults.standard.object(forKey: percentKey) as? Double {
                return min(100, max(10, stored))
            }
            return AppSettings.reader.menuTapArea.get().percent
        }

        static let percentKey = "Reader.menuTapAreaPercent"

        static let followsImageKey = "Reader.menuTapAreaFollowsImage"

        /// When on, the webtoon reader only counts taps that land on a page's
        /// displayed image area, instead of the percentage band.
        static var followsImage: Bool {
            UserDefaults.standard.bool(forKey: followsImageKey)
        }
    }
}
