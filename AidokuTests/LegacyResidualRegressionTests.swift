//
//  LegacyResidualRegressionTests.swift
//  AidokuTests
//

@testable import Aidoku
import Foundation
import Testing
import UIKit

@MainActor
struct LegacyResidualRegressionTests {
    @Test
    func nestedFilterViewsReleaseTheirParents() {
        weak var releasedRoot: FilterCell?
        weak var releasedStack: FilterStackView?
        weak var releasedChild: FilterCell?
        autoreleasepool {
            let root = FilterCell(
                filter: SelectFilter(name: "Order", options: ["First", "Second"]),
                selectedFilters: SelectedFilters()
            )
            releasedRoot = root
            releasedStack = root.detailView
            releasedChild = root.detailView?.cells.first
            #expect(root.detailView?.cells.first?.parent === root)
        }
        #expect(releasedRoot == nil)
        #expect(releasedStack == nil)
        #expect(releasedChild == nil)
    }

    @Test(arguments: [true, false])
    func listingSelectionUpdatesRegardlessOfAssignmentOrder(optionsFirst: Bool) {
        let header = MangaListSelectionHeader(frame: .zero)
        if optionsFirst {
            header.options = ["First", "Second"]
            header.selectedOption = 1
        } else {
            header.selectedOption = 1
            header.options = ["First", "Second"]
        }
        #expect(header.menuButton.title(for: .normal) == "Second")
        let actions = header.menuButton.menu?.children.compactMap { $0 as? UIAction }
        #expect(actions?.map(\.state) == [.off, .on])
        header.selectedOption = -1
        #expect(header.menuButton.title(for: .normal) == "")
    }

    @Test(arguments: [0, 1])
    func failedLegacyPageRetriesTheSamePage(startingPage: Int) async {
        let model = SourceViewModel()
        if startingPage > 0 {
            await model.setCurrentPage(startingPage)
            await model.setManga([MangaInfo(id: .init(sourceKey: "legacy-test", mangaKey: "retained"))])
        }
        let requests = LegacyPageRequestLog()
        await model.loadNextMangaPage(using: { page, _ in
            await requests.append(page)
            throw LegacyPageFailure.failed
        })
        let failedPage = await model.currentPage
        let stillHasMore = await model.hasMore
        #expect(failedPage == (startingPage == 0 ? nil : startingPage))
        #expect(stillHasMore)
        await model.loadNextMangaPage(using: { page, _ in
            await requests.append(page)
            return MangaPageResult(manga: [], hasNextPage: false)
        })
        let pages = await requests.pages
        let finishedPage = await model.currentPage
        let hasMore = await model.hasMore
        let manga = await model.manga
        #expect(pages == [startingPage + 1, startingPage + 1])
        #expect(finishedPage == startingPage + 1)
        #expect(!hasMore)
        #expect(manga.map(\.id.mangaKey) == (startingPage == 0 ? [] : ["retained"]))
    }

    @Test(arguments: [true, false])
    func protectedSwitchOnlyCommitsAfterSuccessfulAuthentication(success: Bool) throws {
        let key = "LegacyResidual.\(UUID().uuidString)"
        let notification = "LegacyResidual.action.\(UUID().uuidString)"
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let changes = LegacyNotificationCounter()
        let actions = LegacyNotificationCounter()
        let token = NotificationCenter.default.addObserver(forName: .init(key), object: nil, queue: nil) { _ in
            changes.increment()
        }
        let actionToken = NotificationCenter.default.addObserver(forName: .init(notification), object: nil, queue: nil) { _ in
            actions.increment()
        }
        defer {
            NotificationCenter.default.removeObserver(token)
            NotificationCenter.default.removeObserver(actionToken)
        }
        let controller = LegacyAuthenticationController()
        let item = SettingItem(type: "switch", key: key, notification: notification, authToDisable: true)
        let cell = controller.switchCell(for: item)
        let control = try #require(cell.accessoryView as? UISwitch)
        control.isOn = false
        control.sendActions(for: .valueChanged)
        #expect(control.isOn)
        #expect(!control.isEnabled)
        #expect(UserDefaults.standard.bool(forKey: key))
        #expect(changes.value == 0)
        #expect(actions.value == 0)
        let completion = try #require(controller.completion)
        controller.completion = nil
        completion(success)
        #expect(control.isOn == !success)
        #expect(control.isEnabled)
        #expect(UserDefaults.standard.bool(forKey: key) == !success)
        #expect(changes.value == (success ? 1 : 0))
        #expect(actions.value == (success ? 1 : 0))
    }

    @Test
    func endingTextEditingPostsTheSavedKey() {
        let key = "LegacyResidual.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let changes = LegacyNotificationCounter()
        let token = NotificationCenter.default.addObserver(forName: .init(key), object: nil, queue: nil) { _ in
            changes.increment()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let cell = TextInputTableViewCell(reuseIdentifier: nil)
        cell.item = SettingItem(type: "text", key: key)
        cell.textField.text = "Saved"
        cell.textFieldDidEndEditing(cell.textField)
        #expect(UserDefaults.standard.string(forKey: key) == "Saved")
        #expect(changes.value == 1)
    }
}

@MainActor
private final class LegacyAuthenticationController: SettingsTableViewController {
    var completion: (@MainActor (Bool) -> Void)?

    override func authenticateToDisable(_ completion: @escaping @MainActor (Bool) -> Void) {
        self.completion = completion
    }
}

private enum LegacyPageFailure: Error {
    case failed
}

private actor LegacyPageRequestLog {
    var pages: [Int] = []

    func append(_ page: Int) {
        pages.append(page)
    }
}

private final class LegacyNotificationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        count += 1
    }
}
