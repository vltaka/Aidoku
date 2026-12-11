//
//  LegacySourceSettingsTests.swift
//  AidokuTests
//

@testable import Aidoku
import Foundation
import Testing
import UIKit

@MainActor
struct LegacySourceSettingsTests {
    @Test(arguments: ["select", "multi-select", "multi-single-select"])
    func selectionRowsFallBackToValuesWhenTitlesAreShort(type: String) {
        let key = "LegacySourceSettingsTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let item = SettingItem(type: type, key: key, values: ["first", "second"], titles: ["First title"])
        let controller = SettingSelectViewController(item: item)
        controller.loadViewIfNeeded()

        let first = controller.tableView(controller.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        let second = controller.tableView(controller.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        #expect(first.textLabel?.text == "First title")
        #expect(second.textLabel?.text == "second")
    }

    @Test(arguments: ["select", "multi-single-select"])
    func selectedValueSummaryFallsBackWhenItsTitleIsMissing(type: String) {
        let key = "LegacySourceSettingsTests.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        if type == "select" {
            UserDefaults.standard.set("second", forKey: key)
        } else {
            UserDefaults.standard.set(["second"], forKey: key)
        }
        let item = SettingItem(type: type, key: key, values: ["first", "second"], titles: [])
        let controller = SettingsTableViewController()
        controller.loadViewIfNeeded()

        let cell = controller.tableView(
            controller.tableView,
            cellForRowAt: IndexPath(row: 0, section: 0),
            settingItem: item
        )
        #expect(cell.detailTextLabel?.text == "second")
    }

    @Test
    func switchReleasesItsHandlerWithTheControl() {
        weak var capturedProbe: LegacySettingsLifetimeProbe?
        weak var releasedControl: UISwitch?
        autoreleasepool {
            let probe = LegacySettingsLifetimeProbe()
            capturedProbe = probe
            let control = UISwitch()
            releasedControl = control
            control.handleChange { [probe] _ in probe.calls += 1 }
        }
        #expect(releasedControl == nil)
        #expect(capturedProbe == nil)
    }

    @Test
    func stepperReleasesItsHandlerWithTheControl() {
        weak var capturedProbe: LegacySettingsLifetimeProbe?
        weak var releasedControl: UIStepper?
        autoreleasepool {
            let probe = LegacySettingsLifetimeProbe()
            capturedProbe = probe
            let control = UIStepper()
            releasedControl = control
            control.handleChange { [probe] _ in probe.calls += 1 }
        }
        #expect(releasedControl == nil)
        #expect(capturedProbe == nil)
    }

    @Test
    func switchRebindingPreservesPersistenceAndOneCallback() {
        let firstKey = "LegacySourceSettingsTests.\(UUID().uuidString)"
        let secondKey = "LegacySourceSettingsTests.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removeObject(forKey: firstKey)
            UserDefaults.standard.removeObject(forKey: secondKey)
        }
        let control = UISwitch()
        control.defaultsKey = firstKey
        control.defaultsKey = secondKey
        var calls = 0
        var storedValue = false
        control.handleChange { _ in
            calls += 1
            storedValue = UserDefaults.standard.bool(forKey: secondKey)
        }
        control.isOn = true
        control.sendActions(for: .valueChanged)

        #expect(calls == 1)
        #expect(storedValue)
        #expect(UserDefaults.standard.object(forKey: firstKey) == nil)
        #expect(control.defaultsKey == secondKey)
    }

    @Test
    func stepperRebindingPreservesPersistenceAndOneCallback() {
        let firstKey = "LegacySourceSettingsTests.\(UUID().uuidString)"
        let secondKey = "LegacySourceSettingsTests.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removeObject(forKey: firstKey)
            UserDefaults.standard.removeObject(forKey: secondKey)
        }
        let control = UIStepper()
        control.defaultsKey = firstKey
        control.defaultsKey = secondKey
        var calls = 0
        var storedValue = 0.0
        control.handleChange { _ in
            calls += 1
            storedValue = UserDefaults.standard.double(forKey: secondKey)
        }
        control.value = 4
        control.sendActions(for: .valueChanged)

        #expect(calls == 1)
        #expect(storedValue == 4)
        #expect(UserDefaults.standard.object(forKey: firstKey) == nil)
        #expect(control.defaultsKey == secondKey)
    }

    @Test(arguments: ["switch", "stepper", "select", "multi-single-select"])
    func observersDoNotKeepDiscardedRowsAlive(type: String) {
        let key = "LegacySourceSettingsTests.\(UUID().uuidString)"
        let dependency = "LegacySourceSettingsTests.\(UUID().uuidString)"
        let item = SettingItem(type: type, key: key, values: ["value"], requires: dependency)
        let controller = SettingsTableViewController()
        controller.loadViewIfNeeded()
        weak var releasedCell: UITableViewCell?
        autoreleasepool {
            let cell = controller.tableView(
                controller.tableView,
                cellForRowAt: IndexPath(row: 0, section: 0),
                settingItem: item
            )
            releasedCell = cell
        }
        #expect(releasedCell == nil)
        withExtendedLifetime(controller) {}
    }

    @Test(arguments: ["switch", "stepper"])
    func retainedControlRowsDoNotKeepTheirControllerAlive(type: String) {
        let item = SettingItem(type: type, key: "LegacySourceSettingsTests.\(UUID().uuidString)")
        weak var releasedController: SettingsTableViewController?
        var retainedCell: UITableViewCell?
        autoreleasepool {
            let controller = SettingsTableViewController()
            releasedController = controller
            controller.loadViewIfNeeded()
            retainedCell = controller.tableView(
                controller.tableView,
                cellForRowAt: IndexPath(row: 0, section: 0),
                settingItem: item
            )
        }
        #expect(releasedController == nil)
        withExtendedLifetime(retainedCell) {}
    }

    @Test
    func retainingTheMenuDoesNotRetainItsHeader() {
        weak var releasedHeader: MangaListSelectionHeader?
        var retainedMenu: UIMenu?
        autoreleasepool {
            let header = MangaListSelectionHeader(frame: .zero)
            releasedHeader = header
            header.options = ["First", "Second"]
            retainedMenu = header.menuButton.menu
        }
        #expect(retainedMenu?.children.count == 2)
        #expect(releasedHeader == nil)
    }
}

@MainActor
private final class LegacySettingsLifetimeProbe {
    var calls = 0
}
