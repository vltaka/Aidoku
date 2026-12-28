//
//  AppearanceSettings.swift
//  Aidoku
//
//  Created by skitty on 8/29/26.
//

import UIKit

struct AppearanceSettings: Sendable {
    var keys: [any SettingsDefault] {
        [
            useSystemAppearance,
            appearance,
            layout,
            customPortraitRows,
            customLandscapeRows,
            listCoverHeight,
            scrollerCoverHeight,
            listCoverFit,
            verticalTitleSize,
            gridTitleSize,
            scrollerTitleSize,
            browseHomeLayout
        ]
    }

    let useSystemAppearance = SettingsKey<Bool>("General.useSystemAppearance", default: true)
    let appearance = SettingsKey<Int>("General.appearance", default: 0)

    let layout = SettingsKey<Layout>("Appearance.layout", default: .standard)
    let customPortraitRows = SettingsKey<Int>("Appearance.customPortraitRows", default: UIDevice.current.userInterfaceIdiom == .pad ? 5 : 2)
    let customLandscapeRows = SettingsKey<Int>("Appearance.customLandscapeRows", default: UIDevice.current.userInterfaceIdiom == .pad ? 6 : 4)

    let listCoverHeight = SettingsKey<Double>("Appearance.listCoverHeight", default: 100)
    let scrollerCoverHeight = SettingsKey<Double>("Appearance.scrollerCoverHeight", default: 180)
    // when true, home ranking list covers are shown in full (aspect fit) instead of cropped (aspect fill)
    let listCoverFit = SettingsKey<Bool>("Appearance.listCoverFit", default: false)
    // cell size (and with it the glyph size) of the vertical titles in home ranking lists
    let verticalTitleSize = SettingsKey<Double>("Appearance.verticalTitleSize", default: 19)
    // title font size for the source listing grid (standard overlay title and
    // waterfall title/tags below the cover); default matches the size the
    // grid items shipped with
    let gridTitleSize = SettingsKey<Double>("Appearance.gridTitleSize", default: 15)
    // title font size for home scroller entries (the subtitle line scales
    // along with it); default matches the inherited body size
    let scrollerTitleSize = SettingsKey<Double>("Appearance.scrollerTitleSize", default: 17)
    // new browse layout (glak): the browse tab shows the current
    // source's home directly with a hero carousel, and the tab bar
    // becomes a floating capsule (bottom-left on iPad, bottom on
    // iPhone). Turning this off restores the old source-list browse
    // page and the system tab bar position.
    let browseHomeLayout = SettingsKey<Bool>("Appearance.browseHomeLayout", default: true)
}
