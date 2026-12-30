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
            oldLayout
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
    // old layout (glak): settings main page, under incognito
    // mode, named 旧版布局. ON restores the old source-list
    // browse page and the system tab bar position; OFF (the
    // default) is the new browse-home layout with the hero
    // carousel and floating tab capsule. This replaces the
    // inverted Appearance.browseHomeLayout toggle that lived
    // in Appearance; the requires closure migrates an existing
    // value once (old ON = new layout = oldLayout OFF) so the
    // user's current layout never flips on upgrade.
    let oldLayout = SettingsKey<Bool>(
        "Appearance.oldLayout",
        default: false,
        requires: {
            let defaults = UserDefaults.standard
            // persistent domain only: registered defaults make
            // object(forKey:) non-nil even when never set
            let persisted = defaults.persistentDomain(
                forName: Bundle.main.bundleIdentifier ?? ""
            ) ?? [:]
            guard persisted["Appearance.oldLayout"] == nil,
                  let legacy = persisted["Appearance.browseHomeLayout"] as? Bool
            else { return nil }
            defaults.set(!legacy, forKey: "Appearance.oldLayout")
            defaults.removeObject(forKey: "Appearance.browseHomeLayout")
            return !legacy
        }
    )
    /// new browse-home layout is active when old layout is off
    var browseHomeLayoutEnabled: Bool { !oldLayout.get() }
}
