//
//  TabBarController.swift
//  Aidoku
//
//  Created by Skitty on 7/26/25.
//

import Combine
import SwiftUI
import SwiftUIIntrospect

class TabBarController: UITabBarController {
    private var originalFrame: CGRect = .zero
    private var shrunkFrame: CGRect = .zero
    private var cancellables: [AnyCancellable] = []

    private var settingsPath: NavigationCoordinator?
    // the settings tab (iOS 26 tabs API), held as AnyObject because a
    // stored property can't carry an availability marker; compared by
    // identity in checkForSettingsPop
    private var settingsTabObject: AnyObject?
    private weak var settingsContentController: UIViewController?
    private var settingsWasSelected = false

    private weak var historyNavigationController: UINavigationController?
    private weak var searchNavigationController: UINavigationController?
    private weak var browseNavigationController: UINavigationController?

    // floating tab capsule for the new browse layout (glak):
    // bottom-left on iPad, bottom on iPhone, liquid glass; replaces
    // the system tab bar while the new layout is on
    private var tabCapsule: UIView?
    private var tabCapsuleButtons: [UIButton] = []
    private var tabCapsuleIndicator: UIView?
    private var tabCapsuleIndicatorLeading: NSLayoutConstraint?
    private var tabCapsuleIndicatorWidth: NSLayoutConstraint?
    private var tabCapsuleIndicatorPlaced = false
    private var tabCapsuleButtonWidthConstraints: [NSLayoutConstraint] = []
    private var tabCapsuleButtonWidth: CGFloat = 0
    // set while the browse page's in-page search overlay is up: the
    // capsule would float over the search results
    private var tabCapsuleSuppressed = false
    private var browseBadgeLabel: UILabel?
    private var searchTabObject: AnyObject?

    // capsule cell -> real selectedIndex. On iOS 26 the tabs API
    // order is library/browse/favorites/history/settings (+ search
    // last), matching the capsule; before iOS 26 viewControllers
    // inserts search at 4 and settings is 5, so tapping the
    // capsule's settings cell must not select the search page
    private var tabCapsuleTabIndices: [Int] {
        if #available(iOS 26.0, *) {
            return [0, 1, 2, 3, 4]
        }
        return [0, 1, 2, 3, 5]
    }

    func setTabCapsuleSuppressed(_ suppressed: Bool) {
        tabCapsuleSuppressed = suppressed
        updateTabCapsuleVisibility()
    }

    private let searchController = SearchViewController()

    private lazy var libraryProgressView = CircularProgressView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))

    private lazy var libraryRefreshAccessory: UIView = {
        let view = UIView()

        let label = UILabel()
        label.text = NSLocalizedString("REFRESHING_LIBRARY")
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)

        libraryProgressView.radius = 12
        libraryProgressView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(libraryProgressView)

        if #unavailable(iOS 26) {
            // add styling for older versions without the bottom accessory view
            let backgroundView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
            backgroundView.layer.cornerRadius = 48 / 2
            backgroundView.layer.borderColor = UIColor.quaternarySystemFill.cgColor
            backgroundView.layer.borderWidth = 1
            backgroundView.clipsToBounds = true
            backgroundView.translatesAutoresizingMaskIntoConstraints = false
            view.insertSubview(backgroundView, at: 0)

            NSLayoutConstraint.activate([
                backgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                backgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                backgroundView.topAnchor.constraint(equalTo: view.topAnchor),
                backgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
        }

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: libraryProgressView.leadingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.heightAnchor.constraint(equalToConstant: 48),

            libraryProgressView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            libraryProgressView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            libraryProgressView.widthAnchor.constraint(equalToConstant: 20),
            libraryProgressView.heightAnchor.constraint(equalToConstant: 20)
        ])

        return view
    }()

    override func viewDidLoad() {
        super.viewDidLoad()

        delegate = self

        // keep a system-translation host alive at the root, so title
        // translations requested on any page (detail, library, history)
        // start right away. the only other hosts sit on the source home
        // components, so requests made elsewhere used to queue up until
        // a home page came back on screen and drained them all at once
        if #available(iOS 18.0, *) {
            let translationHost = UIHostingController(rootView: ZStack {
                SystemTranslationHost()
                SystemBatchTranslationHosts()
            })
            addChild(translationHost)
            translationHost.view.backgroundColor = .clear
            translationHost.view.isUserInteractionEnabled = false
            translationHost.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(translationHost.view)
            NSLayoutConstraint.activate([
                translationHost.view.topAnchor.constraint(equalTo: view.topAnchor),
                translationHost.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                translationHost.view.widthAnchor.constraint(equalToConstant: 1),
                translationHost.view.heightAnchor.constraint(equalToConstant: 1)
            ])
            translationHost.didMove(toParent: self)
        }

        let libraryViewController = NavigationController(rootViewController: LibraryViewController())
        let browseRoot: UIViewController = AppSettings.appearance.browseHomeLayout.get()
            ? BrowseHomeViewController()
            : BrowseViewController()
        let browseViewController = NavigationController(rootViewController: browseRoot)
        browseNavigationController = browseViewController
        let searchViewController = NavigationController(rootViewController: searchController)
        searchNavigationController = searchViewController

        let historyPath = NavigationCoordinator(rootViewController: nil)
        let historyHostingController = UIHostingController(rootView: HistoryView()
            .environmentObject(historyPath))
        historyPath.rootViewController = historyHostingController
        let historyViewController = NavigationController(rootViewController: historyHostingController)
        historyNavigationController = historyViewController

        // favorites tab (glak): favorited authors and tags, between
        // browse and history
        let favoritesPath = NavigationCoordinator(rootViewController: nil)
        let favoritesHostingController = UIHostingController(rootView: FavoritesView()
            .environmentObject(favoritesPath))
        favoritesPath.rootViewController = favoritesHostingController
        let favoritesViewController = NavigationController(rootViewController: favoritesHostingController)

        let settingsPath = NavigationCoordinator(rootViewController: nil)
        let settingsViewController: UIViewController
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom != .pad {
            settingsViewController = SettingsHostingController(
                rootView: NavigationStack {
                    SettingsView()
                        .environmentObject(settingsPath)
                }.introspect(.navigationStack, on: .iOS(.v26, .v27)) { entity in
                    settingsPath.rootViewController = entity
                }
            )
        } else {
            // this breaks the zoom transitions from the toolbar buttons in the backups setting page on ios 18 / ipads
            let hosting = UIHostingController(rootView: SettingsView().environmentObject(settingsPath))
            let entity = NavigationController(rootViewController: hosting)
            entity.navigationBar.prefersLargeTitles = true
            settingsPath.rootViewController = entity
            settingsViewController = entity
        }
        self.settingsPath = settingsPath
        settingsContentController = settingsViewController
        // pushes from settings (search results, the log page) belong
        // in the UIKit navigation controller the settings content
        // itself sits in — on iPhone that's the More tab's — not in
        // the SwiftUI stack's own controller; see the provider's note
        // in NavigationCoordinator. When there is no such controller
        // (or the else branch above, where the content controller is
        // the navigation controller itself), the provider yields nil
        // and pushes fall back to the coordinator's own controller.
        settingsPath.pushNavigationControllerProvider = { [weak settingsViewController] in
            settingsViewController?.navigationController
        }

        libraryViewController.navigationBar.prefersLargeTitles = true
        browseViewController.navigationBar.prefersLargeTitles = true
        historyViewController.navigationBar.prefersLargeTitles = true
        favoritesViewController.navigationBar.prefersLargeTitles = true
        searchViewController.navigationBar.prefersLargeTitles = true

        if #available(iOS 26.0, *) {
            let searchTab = UISearchTab { _ in
                searchViewController
            }
            searchTab.automaticallyActivatesSearch = true
            let fixedTabs = [
                UITab(
                    title: NSLocalizedString("LIBRARY"),
                    image: UIImage(systemName: "books.vertical.fill"),
                    identifier: "0"
                ) { _ in
                    libraryViewController
                },
                UITab(
                    title: NSLocalizedString("BROWSE"),
                    image: UIImage(systemName: "globe"),
                    identifier: "1"
                ) { _ in
                    browseViewController
                },
                UITab(
                    title: NSLocalizedString("FAVORITES"),
                    image: UIImage(systemName: "heart.fill"),
                    identifier: "2"
                ) { _ in
                    favoritesViewController
                },
                UITab(
                    title: NSLocalizedString("HISTORY"),
                    image: UIImage(systemName: "clock.fill"),
                    identifier: "3"
                ) { _ in
                    historyViewController
                },
                UITab(
                    title: NSLocalizedString("SETTINGS"),
                    image: UIImage(systemName: "gear"),
                    identifier: "4"
                ) { _ in
                    settingsViewController
                }
            ]
            fixedTabs.forEach {
                $0.allowsHiding = false
                $0.preferredPlacement = .fixed
            }
            tabs = fixedTabs + [searchTab]
            searchTabObject = searchTab
            settingsTabObject = fixedTabs.first(where: { $0.identifier == "4" })
        } else {
            libraryViewController.tabBarItem = UITabBarItem(
                title: NSLocalizedString("LIBRARY"),
                image: UIImage(systemName: "books.vertical.fill"),
                tag: 0
            )
            browseViewController.tabBarItem = UITabBarItem(
                title: NSLocalizedString("BROWSE"),
                image: UIImage(systemName: "globe"),
                tag: 1
            )
            favoritesViewController.tabBarItem = UITabBarItem(
                title: NSLocalizedString("FAVORITES"),
                image: UIImage(systemName: "heart.fill"),
                tag: 2
            )
            historyViewController.tabBarItem = UITabBarItem(
                tabBarSystemItem: .history,
                tag: 3
            )
            searchViewController.tabBarItem = UITabBarItem(
                tabBarSystemItem: .search,
                tag: 4
            )
            settingsViewController.tabBarItem = UITabBarItem(
                title: NSLocalizedString("SETTINGS"),
                image: UIImage(systemName: "gear"),
                tag: 5
            )
            viewControllers = [
                libraryViewController,
                browseViewController,
                favoritesViewController,
                historyViewController,
                searchViewController,
                settingsViewController
            ]
        }

        let updateCount = AppSettings.browse.updateCount.get()
        browseViewController.tabBarItem.badgeValue = updateCount > 0 ? String(updateCount) : nil

        NotificationCenter.default.publisher(for: .init(AppSettings.general.incognitoMode.key))
            .sink { [weak self] _ in
                self?.updateFrame(animated: true)
            }
            .store(in: &cancellables)

        applyBrowseLayout()

        NotificationCenter.default.publisher(for: .init(AppSettings.appearance.browseHomeLayout.key))
            .sink { [weak self] _ in
                self?.applyBrowseLayout(rebuildBrowseRoot: true)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .browseUpdateCountChanged)
            .sink { [weak self] notification in
                let count = notification.object as? Int ?? 0
                self?.updateBrowseBadge(count: count)
            }
            .store(in: &cancellables)
    }

    // MARK: Floating tab capsule (new browse layout)

    private func setupTabCapsule() {
        let tabs: [(title: String, image: String)] = [
            (NSLocalizedString("LIBRARY"), "books.vertical.fill"),
            (NSLocalizedString("BROWSE"), "globe"),
            (NSLocalizedString("FAVORITES"), "heart.fill"),
            (NSLocalizedString("HISTORY"), "clock.fill"),
            (NSLocalizedString("SETTINGS"), "gear")
        ]

        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            effect = UIGlassEffect(style: .regular)
        } else {
            effect = UIBlurEffect(style: .systemThinMaterial)
        }
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        // same size as the original tab capsule (iPad top bar /
        // iPhone bottom bar, and the reference app's capsule):
        // ~50pt tall overall, icon+label cells, not enlarged
        let buttonWidth: CGFloat = isPad ? 62 : 56
        let buttonHeight: CGFloat = 40
        let capsule = UIVisualEffectView(effect: effect)
        capsule.layer.cornerRadius = (buttonHeight + 10) / 2
        capsule.clipsToBounds = true
        // glass edge definition like the system tab bar's capsule
        capsule.layer.borderWidth = 0.5
        capsule.layer.borderColor = UIColor.separator.withAlphaComponent(0.5).cgColor
        capsule.translatesAutoresizingMaskIntoConstraints = false

        // sliding dark pill behind the selected cell, like the
        // original top tab capsule; selected icon/label turn white
        let indicator = UIView()
        indicator.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.black.withAlphaComponent(0.65)
                : UIColor.black.withAlphaComponent(0.85)
        }
        indicator.layer.borderWidth = 0.5
        indicator.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        indicator.layer.cornerRadius = buttonHeight / 2
        indicator.isUserInteractionEnabled = false
        indicator.translatesAutoresizingMaskIntoConstraints = false
        capsule.contentView.addSubview(indicator)
        tabCapsuleIndicator = indicator
        tabCapsuleIndicatorLeading = indicator.leadingAnchor.constraint(
            equalTo: capsule.contentView.leadingAnchor,
            constant: 5
        )
        tabCapsuleIndicatorWidth = indicator.widthAnchor.constraint(equalToConstant: buttonWidth)
        tabCapsuleButtonWidth = buttonWidth
        NSLayoutConstraint.activate([
            tabCapsuleIndicatorLeading!,
            tabCapsuleIndicatorWidth!,
            indicator.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: 5),
            indicator.heightAnchor.constraint(equalToConstant: buttonHeight)
        ])

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fill
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        capsule.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -5)
        ])

        for (index, tab) in tabs.enumerated() {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: tab.image)
            configuration.title = tab.title
            configuration.imagePlacement = .top
            configuration.imagePadding = 3
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: 18,
                weight: .medium
            )
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .systemFont(ofSize: 10, weight: .medium)
                return attributes
            }
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 4, bottom: 5, trailing: 4)
            let button = UIButton(configuration: configuration)
            button.tag = index
            // width is adjusted in layoutTabCapsuleCells when the
            // window is too narrow for the full-size cells (iPad
            // split view, iPhone SE)
            let widthConstraint = button.widthAnchor.constraint(equalToConstant: buttonWidth)
            widthConstraint.isActive = true
            tabCapsuleButtonWidthConstraints.append(widthConstraint)
            button.heightAnchor.constraint(equalToConstant: buttonHeight).isActive = true
            button.addTarget(self, action: #selector(tabCapsuleButtonTapped(_:)), for: .touchUpInside)
            stack.addArrangedSubview(button)
            tabCapsuleButtons.append(button)

            if index == 1 {
                // browse update badge
                let badge = UILabel()
                badge.backgroundColor = .systemRed
                badge.textColor = .white
                badge.font = .systemFont(ofSize: 11, weight: .semibold)
                badge.textAlignment = .center
                badge.layer.cornerRadius = 9
                badge.clipsToBounds = true
                badge.isHidden = true
                badge.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(badge)
                NSLayoutConstraint.activate([
                    badge.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
                    badge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8),
                    badge.heightAnchor.constraint(equalToConstant: 18),
                    badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18)
                ])
                browseBadgeLabel = badge
            }
        }

        view.addSubview(capsule)
        tabCapsule = capsule

        if UIDevice.current.userInterfaceIdiom == .pad {
            // bottom-left floating capsule; trailing cap keeps it
            // clear of the browse page's aggregate-search button
            // (48pt at a 20pt margin) even in a narrow split window
            NSLayoutConstraint.activate([
                capsule.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
                capsule.trailingAnchor.constraint(
                    lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                    constant: -80
                ),
                capsule.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
            ])
        } else {
            // iPhone: bottom, centered, with real side margins
            // even on the smallest screens
            NSLayoutConstraint.activate([
                capsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                capsule.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
                capsule.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                capsule.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
            ])
        }
        updateBrowseBadge(count: AppSettings.browse.updateCount.get())
        updateTabCapsuleSelection()
    }

    @objc private func tabCapsuleButtonTapped(_ sender: UIButton) {
        let index = tabCapsuleTabIndices[safe: sender.tag] ?? sender.tag
        if index == selectedIndex {
            // reselecting the current tab pops to its root, like the
            // system tab bar
            (selectedViewController as? UINavigationController)?.popToRootViewController(animated: true)
            checkForHistoryReselection()
            checkForSettingsPop()
            return
        }
        // switch pages instantly: the iOS 26 tab crossfade left
        // the outgoing browse page ghosting over the incoming tab
        UIView.performWithoutAnimation {
            selectedIndex = index
        }
        updateTabCapsuleSelection(animated: true)
        checkForSettingsPop()
    }

    // shrink the capsule cells when the window can't fit them at
    // full size (iPad split view / narrow window, iPhone SE), so
    // the capsule never overflows or runs under the browse page's
    // aggregate-search button
    private func layoutTabCapsuleCells() {
        guard !tabCapsuleButtons.isEmpty, view.bounds.width > 0 else { return }
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let preferredWidth: CGFloat = isPad ? 62 : 56
        // capsule chrome: 5pt insets each side + 2pt between cells
        let chrome: CGFloat = 10 + 2 * CGFloat(tabCapsuleButtons.count - 1)
        let available: CGFloat
        if isPad {
            // leading 20 + aggregate button reserve 80
            available = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - 20 - 80
        } else {
            available = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - 32
        }
        let cellWidth = min(
            preferredWidth,
            max(48, (available - chrome) / CGFloat(tabCapsuleButtons.count))
        )
        guard abs(cellWidth - tabCapsuleButtonWidth) > 0.5 else { return }
        tabCapsuleButtonWidth = cellWidth
        for constraint in tabCapsuleButtonWidthConstraints {
            constraint.constant = cellWidth
        }
        tabCapsuleIndicatorWidth?.constant = cellWidth
        updateTabCapsuleSelection()
    }

    private func updateTabCapsuleSelection(animated: Bool = false) {
        guard !tabCapsuleButtons.isEmpty else { return }
        // reverse-map the real selectedIndex to a capsule cell;
        // nil when a tab with no cell is selected (the search tab,
        // reached programmatically) — then nothing is highlighted
        // rather than highlighting the wrong cell
        let index = tabCapsuleTabIndices.firstIndex(of: selectedIndex)
        if let index {
            // indicator slides to the selected cell (6pt inset + cells)
            tabCapsuleIndicatorLeading?.constant = 5 + CGFloat(index) * (tabCapsuleButtonWidth + 2)
        }
        let applyColors = { [self] in
            tabCapsuleIndicator?.alpha = index == nil ? 0 : 1
            for (offset, button) in tabCapsuleButtons.enumerated() {
                button.tintColor = offset == index ? .white : .secondaryLabel
            }
        }
        if animated && tabCapsuleIndicatorPlaced {
            UIView.animate(
                withDuration: 0.45,
                delay: 0,
                usingSpringWithDamping: 0.82,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                applyColors()
                self.tabCapsule?.layoutIfNeeded()
            }
        } else {
            applyColors()
            tabCapsule?.layoutIfNeeded()
            tabCapsuleIndicatorPlaced = true
        }
    }

    private func updateBrowseBadge(count: Int) {
        browseBadgeLabel?.text = "\(count)"
        browseBadgeLabel?.isHidden = count <= 0
        // system tab bar carries the badge now
        if #available(iOS 18.0, *) {
            tabs.first(where: { $0.identifier == "1" })?.badgeValue = count > 0 ? String(count) : nil
        }
        browseNavigationController?.tabBarItem.badgeValue = count > 0 ? String(count) : nil
    }

    /// Applies the browse layout setting: new layout hides the system
    /// tab bar in favor of the floating capsule and swaps the browse
    /// root to the source-home page; old layout restores both.
    private func applyBrowseLayout(rebuildBrowseRoot: Bool = false) {
        let newLayout = AppSettings.appearance.browseHomeLayout.get()
        // swap the browse root first, without animation, and only
        // when it actually needs swapping: rebuilding under a bar
        // transition is what left both bars and page ghosts on
        // screen when toggling the setting
        if rebuildBrowseRoot, let browseNavigationController {
            let currentIsHome = browseNavigationController.viewControllers.first
                is BrowseHomeViewController
            if currentIsHome != newLayout {
                let root: UIViewController = newLayout
                    ? BrowseHomeViewController()
                    : BrowseViewController()
                UIView.performWithoutAnimation {
                    browseNavigationController.setViewControllers([root], animated: false)
                    browseNavigationController.setNavigationBarHidden(!newLayout, animated: false)
                    browseNavigationController.view.layoutIfNeeded()
                }
            }
        }
        // System tab bar itself in both layouts (glak: the capsule
        // must be the same kind as the original top bar / the
        // reference app — hand-drawn copies kept missing the
        // rendering). New layout on iPad: force a compact
        // horizontal size class so iPadOS puts the system bar at
        // the bottom as a floating glass capsule instead of the
        // top; children keep regular traits so page layouts
        // don't change. Old layout restores the top bar.
        if #available(iOS 18.0, *) {
            isTabBarHidden = false
            if UIDevice.current.userInterfaceIdiom == .pad {
                traitOverrides.horizontalSizeClass = newLayout ? .compact : .unspecified
                for child in children {
                    child.traitOverrides.horizontalSizeClass = .regular
                }
            }
            // the browse page has its own aggregate-search button;
            // hide the system search tab in the new layout so
            // there aren't two search buttons at the bottom
            if let searchTab = searchTabObject as? UITab {
                searchTab.isHidden = newLayout
            }
        } else {
            tabBar.isHidden = false
        }
        tabCapsule?.isHidden = true
        view.setNeedsLayout()
    }

    func updateFrame(animated: Bool = false) {
        if originalFrame == .zero {
            let bannerHeight = (UIApplication.shared.connectedScenes.first?.delegate as? SceneDelegate)?.totalBannerHeight ?? 0
            originalFrame = view.frame
            shrunkFrame = .init(
                x: originalFrame.origin.x,
                y: originalFrame.origin.y + bannerHeight,
                width: originalFrame.width,
                height: originalFrame.height - bannerHeight
            )
        }
        func commit() {
            let target = AppSettings.general.incognitoMode.get() ? shrunkFrame : originalFrame
            // assigning the same frame every layout pass fights
            // system transitions (tab switches, bar toggles)
            if view.frame != target {
                view.frame = target
            }
        }
        if animated {
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                commit()
            }
        } else {
            commit()
        }
    }
}

extension TabBarController {
    func search(for query: String) {
        if #available(iOS 26.0, *) {
            // search tab is hidden in the new layout; unhide so
            // programmatic selection still lands on it
            tabs.last?.isHidden = false
            selectedTab = tabs.last
        } else {
            selectedViewController = searchNavigationController
        }
        // programmatic selection doesn't fire the delegate; the
        // search tab has no capsule cell, so this clears the
        // highlight instead of leaving it on the previous tab
        updateTabCapsuleSelection(animated: true)
        checkForSettingsPop()

        searchNavigationController?.popToRootViewController(animated: false)
        searchController.search(for: query)
    }

    func showLibraryRefreshView() {
        libraryProgressView.setProgress(value: 0, withAnimation: false)

        if #available(iOS 26.0, *) {
            setBottomAccessory(.init(contentView: libraryRefreshAccessory), animated: true)
        } else {
            libraryRefreshAccessory.layer.opacity = 0
            view.insertSubview(libraryRefreshAccessory, belowSubview: tabBar)
            UIView.animate(withDuration: 0.5) {
                self.libraryRefreshAccessory.layer.opacity = 1
            }
        }
    }

    func setLibraryRefreshProgress(_ progress: Float) {
        libraryProgressView.setProgress(value: progress, withAnimation: true)
    }

    func hideAccessoryView() {
        if #available(iOS 26.0, *) {
            setBottomAccessory(nil, animated: true)
        } else {
            UIView.animate(withDuration: 0.5) {
                self.libraryRefreshAccessory.layer.opacity = 0
            } completion: { _ in
                self.libraryRefreshAccessory.removeFromSuperview()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if #unavailable(iOS 26.0) {
            let height: CGFloat = 48
            let padding: CGFloat = 16

            libraryRefreshAccessory.frame = CGRect(
                x: tabBar.frame.origin.x + view.safeAreaInsets.left + padding,
                y: tabBar.frame.origin.y - height - padding / 2,
                width: tabBar.frame.width - padding * 2 - view.safeAreaInsets.left - view.safeAreaInsets.right,
                height: height
            )
        }
        updateFrame()
        layoutTabCapsuleCells()
        updateTabCapsuleVisibility()
    }

    // the capsule follows the old tab bar's hide behavior: hidden on
    // manga detail (which hides the system tab bar itself) and while
    // a navigation toolbar is up (editing), shown elsewhere
    private func updateTabCapsuleVisibility() {
        // system tab bar now; only the browse in-page search
        // overlay suppresses it (it would float over results).
        // Manga detail / editing toolbars toggle isTabBarHidden
        // themselves, as in the old layout.
        let newLayout = AppSettings.appearance.browseHomeLayout.get()
        if #available(iOS 18.0, *) {
            let shouldHide = newLayout && tabCapsuleSuppressed
            if isTabBarHidden != shouldHide,
               (selectedViewController as? UINavigationController)?.topViewController is BrowseHomeViewController {
                isTabBarHidden = shouldHide
            }
        }
        // iPad new layout: if the system bar's frame is the
        // floating capsule itself (narrower than the window),
        // left-align it like the reference app; if the frame is
        // full-width with the platter centered inside, leave it
        // exactly where the system put it
        if newLayout, UIDevice.current.userInterfaceIdiom == .pad,
           tabBar.frame.width > 0, tabBar.frame.width < view.bounds.width * 0.9 {
            let targetX = view.safeAreaInsets.left + 20
            if abs(tabBar.frame.origin.x - targetX) > 0.5 {
                tabBar.frame.origin.x = targetX
            }
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        originalFrame = .init(origin: self.originalFrame.origin, size: size)
        shrunkFrame = self.originalFrame
        coordinator.animate { _ in
            self.view.setNeedsLayout()
        } completion: { _ in
            let bannerHeight = (UIApplication.shared.connectedScenes.first?.delegate as? SceneDelegate)?.totalBannerHeight ?? 0
            self.shrunkFrame = .init(
                x: self.originalFrame.origin.x,
                y: self.originalFrame.origin.y + bannerHeight,
                width: self.originalFrame.width,
                height: self.originalFrame.height - bannerHeight
            )
            self.updateFrame(animated: true)
        }
    }
}

extension TabBarController: UITabBarControllerDelegate {
    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        // only track which tab is showing here; popping settings
        // to its root belongs to reselection (shouldSelectTab),
        // otherwise the pop also fires on the way into settings
        // and fights the system tab transition (settings page
        // bounced back to browse, left ghosting on the side)
        settingsWasSelected = selectedTab === (settingsTabObject as? UITab)
        applyChildTraitOverrides()
        updateTabCapsuleSelection(animated: true)
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        if #unavailable(iOS 18.0) {
            settingsWasSelected = viewController === settingsContentController
        }
        applyChildTraitOverrides()
        updateTabCapsuleSelection(animated: true)
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if tab === tabBarController.selectedTab {
            checkForHistoryReselection()
            checkForSettingsPop()
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if viewController === selectedViewController {
            checkForHistoryReselection()
            checkForSettingsPop()
        }
        return true
    }

    // tab view controllers are created lazily by the tabs API, so
    // ones first shown after applyBrowseLayout ran would inherit
    // the compact size class meant only for the tab bar itself;
    // pin every loaded child back to regular on each selection
    private func applyChildTraitOverrides() {
        guard #available(iOS 18.0, *),
              UIDevice.current.userInterfaceIdiom == .pad else { return }
        for child in children {
            child.traitOverrides.horizontalSizeClass = .regular
        }
        if #available(iOS 26.0, *) {
            for tab in tabs {
                tab.viewController?.traitOverrides.horizontalSizeClass = .regular
            }
        }
    }

    // when the history tab is selected while it's already showing the top of the history list,
    // let the history view know so that it can continue reading the last opened manga
    private func checkForHistoryReselection() {
        guard
            AppSettings.library.continueReadingOnReselect.get(),
            let historyNavigationController,
            selectedViewController === historyNavigationController,
            // if there's anything pushed on top, the default behavior pops back to the history list
            historyNavigationController.viewControllers.count == 1,
            // if the list isn't at the top, the default behavior scrolls it there
            let scrollView = historyNavigationController.topViewController?.view.firstScrollView(),
            scrollView.isScrolledToTop
        else { return }
        NotificationCenter.default.post(name: .historyTabReselected, object: nil)
    }

    private func checkForSettingsPop() {
        // compare tab/controller identity, not a hardcoded index: the
        // favorites tab's insertion shifted every index after it, which
        // left the old constants pointing at history/search — reselecting
        // settings never popped it, and reselecting those tabs silently
        // reset the settings stack instead
        let isSettingsSelected: Bool
        if #available(iOS 18.0, *), let settingsTab = settingsTabObject as? UITab {
            isSettingsSelected = selectedTab === settingsTab
        } else if let settingsContentController {
            isSettingsSelected = selectedViewController === settingsContentController
        } else {
            isSettingsSelected = false
        }
        if isSettingsSelected && settingsWasSelected {
            settingsPath?.navigationController?.popToRootViewController(animated: true)
        }
        settingsWasSelected = isSettingsSelected
    }
}

// MARK: - Keyboard Shortcuts
extension TabBarController {
    override var keyCommands: [UIKeyCommand]? {
        tabBar.items?.enumerated().map { index, item in
            UIKeyCommand(
                title: item.title ?? "Tab \(index + 1)",
                action: #selector(selectTab),
                input: "\(index + 1)",
                modifierFlags: .shiftOrCommand,
                alternates: [],
                attributes: [],
                state: .off
            )
        }
    }

    @objc private func selectTab(sender: UIKeyCommand) {
        guard
            let input = sender.input,
            let newIndex = Int(input),
            newIndex >= 1 && newIndex <= (tabBar.items?.count ?? 0)
        else { return }
        selectedIndex = newIndex - 1
        // programmatic selection doesn't fire the delegate
        updateTabCapsuleSelection(animated: true)
        checkForSettingsPop()
    }

    override var canBecomeFirstResponder: Bool { true }
}

// On iPhone the settings tab's content can be pushed onto the More
// tab's navigation controller (when the tabs overflow into More), and
// that controller draws its own back button over the one the settings
// stack draws for its subpages — subpages end up with two back
// buttons. Hide the outer bar while settings is on top: the settings
// stack's own bar is the only one shown, and the outer bar comes back
// when settings is popped or another tab is selected.
private final class SettingsHostingController<Content: View>: UIHostingController<Content> {
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }
}
