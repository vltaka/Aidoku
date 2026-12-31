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
    // selected pill extends this far past its cell on each
    // side (flat wide slab like the reference)
    private static let capsulePillOverhang: CGFloat = 8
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
    // capsule drag (reference effect): finger drags the pill
    // across the cells, release selects the landing cell
    private var tabCapsuleDragging = false
    private var tabCapsuleDragTarget: Int?
    private var browseBadgeLabel: UILabel?
    private var searchTabObject: AnyObject?
    // the five fixed tabs (iOS 26), kept so the search tab can be
    // removed/re-added without rebuilding them
    private var fixedTabObjects: [AnyObject] = []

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
        let browseRoot: UIViewController = AppSettings.appearance.browseHomeLayoutEnabled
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
            fixedTabObjects = fixedTabs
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

        NotificationCenter.default.publisher(for: .init(AppSettings.appearance.oldLayout.key))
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
            (NSLocalizedString("LIBRARY"), "books.vertical"),
            (NSLocalizedString("BROWSE"), "globe"),
            (NSLocalizedString("FAVORITES"), "heart"),
            (NSLocalizedString("HISTORY"), "clock"),
            (NSLocalizedString("SETTINGS"), "gearshape")
        ]

        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            // clear glass: cover colors show through like the
            // reference; regular read too solid/white (glak)
            let glass = UIGlassEffect(style: .clear)
            glass.isInteractive = true
            effect = glass
        } else {
            effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        // reference capsule (glak, measured against reference
        // screenshot): items breathe — ~56pt per item with the
        // icon a size smaller, 58pt tall, five items ~292pt
        // wide. Same capsule on iPad and iPhone; narrow
        // windows shrink the cells
        let buttonWidth: CGFloat = 56
        let buttonHeight: CGFloat = 50
        let capsule = UIVisualEffectView(effect: effect)
        capsule.layer.cornerRadius = (buttonHeight + 8) / 2
        capsule.clipsToBounds = true
        // glass edge definition like the system tab bar's capsule
        capsule.layer.borderWidth = 0.5
        capsule.layer.borderColor = UIColor.separator.withAlphaComponent(0.5).cgColor
        capsule.translatesAutoresizingMaskIntoConstraints = false

        // sliding light-grey pill behind the selected cell, like
        // the reference/system capsule; selected icon/label turn
        // blue (the old black pill with black content was one of
        // the hand-drawn version's failures)
        let indicator = UIView()
        // flat, clearly visible pill (glak: reference pill is
        // a flat light slab, ours was barely visible): wider
        // than one cell, shorter than the capsule, stronger
        // fill; selected icon/label turn blue
        indicator.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.28)
                : UIColor.black.withAlphaComponent(0.14)
        }
        indicator.layer.cornerRadius = 22
        indicator.isUserInteractionEnabled = false
        indicator.translatesAutoresizingMaskIntoConstraints = false
        capsule.contentView.addSubview(indicator)
        tabCapsuleIndicator = indicator
        tabCapsuleIndicatorLeading = indicator.leadingAnchor.constraint(
            equalTo: capsule.contentView.leadingAnchor,
            constant: 4 - Self.capsulePillOverhang
        )
        tabCapsuleIndicatorWidth = indicator.widthAnchor.constraint(
            equalToConstant: buttonWidth + Self.capsulePillOverhang * 2
        )
        tabCapsuleButtonWidth = buttonWidth
        NSLayoutConstraint.activate([
            tabCapsuleIndicatorLeading!,
            tabCapsuleIndicatorWidth!,
            indicator.centerYAnchor.constraint(equalTo: capsule.contentView.centerYAnchor),
            indicator.heightAnchor.constraint(equalToConstant: 44)
        ])

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fill
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        capsule.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -4)
        ])

        for (index, tab) in tabs.enumerated() {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: tab.image)
            configuration.title = tab.title
            configuration.imagePlacement = .top
            configuration.imagePadding = 4
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: 16,
                weight: .regular
            )
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .systemFont(ofSize: 11, weight: .regular)
                return attributes
            }
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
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

        // drag the pill across the cells like the system tab
        // bar; a plain tap never moves far enough to begin the
        // pan, so button taps keep working as before. When the
        // pan does begin it cancels the buttons' touches, so a
        // drag can't also fire a tap on release
        let pan = UIPanGestureRecognizer(target: self, action: #selector(tabCapsulePanned(_:)))
        capsule.addGestureRecognizer(pan)

        view.addSubview(capsule)
        tabCapsule = capsule

        if UIDevice.current.userInterfaceIdiom == .pad {
            // bottom-left floating capsule; trailing cap keeps it
            // clear of the browse page's aggregate-search button
            // (56pt at a 20pt margin) even in a narrow split window
            NSLayoutConstraint.activate([
                capsule.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
                capsule.trailingAnchor.constraint(
                    lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                    constant: -88
                ),
                capsule.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
            ])
        } else {
            // iPhone: bottom, centered, with real side margins
            // even on the smallest screens
            NSLayoutConstraint.activate([
                capsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                capsule.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -9),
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
        // plain programmatic selection (system crossfade, no
        // performWithoutAnimation / bringSubview tricks — those
        // left the outgoing page ghosting over the incoming tab).
        // Programmatic selection doesn't fire the delegate, so run
        // the same bookkeeping didSelectTab does.
        selectedIndex = index
        handleTabSelection()
    }

    @objc private func tabCapsulePanned(_ gesture: UIPanGestureRecognizer) {
        guard let capsule = tabCapsule, !tabCapsuleButtons.isEmpty else { return }
        let cellStep = tabCapsuleButtonWidth + 1
        let minLeading: CGFloat = 4 - Self.capsulePillOverhang
        let maxLeading = minLeading + CGFloat(tabCapsuleButtons.count - 1) * cellStep
        switch gesture.state {
            case .began, .changed:
                tabCapsuleDragging = true
                // pill center follows the finger, clamped to the
                // first/last cell centers
                let x = gesture.location(in: capsule).x
                let pillWidth = tabCapsuleButtonWidth + Self.capsulePillOverhang * 2
                let leading = min(max(x - pillWidth / 2, minLeading), maxLeading)
                tabCapsuleIndicatorLeading?.constant = leading
                let target = Int(((leading - minLeading) / cellStep).rounded())
                tabCapsuleDragTarget = target
                // liquid-glass magnification: pill and capsule
                // swell slightly while held, nearest cell turns
                // blue ahead of the actual switch
                tabCapsuleIndicator?.alpha = 1
                tabCapsuleIndicator?.transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
                capsule.transform = CGAffineTransform(scaleX: 1.03, y: 1.03)
                for (offset, button) in tabCapsuleButtons.enumerated() {
                    button.isHighlighted = false
                    button.tintColor = offset == target ? .systemBlue : .label
                    button.transform = offset == target
                        ? CGAffineTransform(scaleX: 1.08, y: 1.08)
                        : .identity
                }
                capsule.layoutIfNeeded()
            case .ended, .cancelled, .failed:
                let target = tabCapsuleDragTarget
                tabCapsuleDragging = false
                tabCapsuleDragTarget = nil
                UIView.animate(
                    withDuration: 0.35,
                    delay: 0,
                    usingSpringWithDamping: 0.82,
                    initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.tabCapsuleIndicator?.transform = .identity
                    capsule.transform = .identity
                    for button in self.tabCapsuleButtons {
                        button.transform = .identity
                    }
                }
                if gesture.state == .ended, let target,
                   let button = tabCapsuleButtons[safe: target],
                   (tabCapsuleTabIndices[safe: target] ?? target) != selectedIndex {
                    // landing on another cell switches; landing
                    // back on the current one just snaps home
                    // (no reselect pop from a drag)
                    tabCapsuleButtonTapped(button)
                } else {
                    updateTabCapsuleSelection(animated: true)
                }
            default:
                break
        }
    }

    // shrink the capsule cells when the window can't fit them at
    // full size (iPad split view / narrow window, iPhone SE), so
    // the capsule never overflows or runs under the browse page's
    // aggregate-search button
    private func layoutTabCapsuleCells() {
        guard !tabCapsuleButtons.isEmpty, view.bounds.width > 0 else { return }
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let preferredWidth: CGFloat = 56
        // capsule chrome: 4pt insets each side + 1pt between cells
        let chrome: CGFloat = 8 + CGFloat(tabCapsuleButtons.count - 1)
        let available: CGFloat
        if isPad {
            // leading 20 + aggregate button reserve 88
            available = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - 20 - 88
        } else {
            available = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - 32
        }
        let cellWidth = min(
            preferredWidth,
            max(40, (available - chrome) / CGFloat(tabCapsuleButtons.count))
        )
        guard abs(cellWidth - tabCapsuleButtonWidth) > 0.5 else { return }
        tabCapsuleButtonWidth = cellWidth
        for constraint in tabCapsuleButtonWidthConstraints {
            constraint.constant = cellWidth
        }
        tabCapsuleIndicatorWidth?.constant = cellWidth + Self.capsulePillOverhang * 2
        updateTabCapsuleSelection()
    }

    private func updateTabCapsuleSelection(animated: Bool = false) {
        // while the pill is being dragged it follows the finger;
        // layout passes must not snap it back mid-drag
        guard !tabCapsuleButtons.isEmpty, !tabCapsuleDragging else { return }
        // reverse-map the real selectedIndex to a capsule cell;
        // nil when a tab with no cell is selected (the search tab,
        // reached programmatically) — then nothing is highlighted
        // rather than highlighting the wrong cell
        let index = tabCapsuleTabIndices.firstIndex(of: selectedIndex)
        if let index {
            // indicator slides to the selected cell (6pt inset + cells)
            tabCapsuleIndicatorLeading?.constant = 4 - Self.capsulePillOverhang
                + CGFloat(index) * (tabCapsuleButtonWidth + 1)
        }
        let applyColors = { [self] in
            tabCapsuleIndicator?.alpha = index == nil ? 0 : 1
            for (offset, button) in tabCapsuleButtons.enumerated() {
                button.tintColor = offset == index ? .systemBlue : .label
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
        let newLayout = AppSettings.appearance.browseHomeLayoutEnabled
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
        // New layout: self-drawn liquid-glass capsule (glak's
        // call — the system bar centers itself on iPad with no
        // public API to move it bottom-left or shrink it, and
        // five fixed tabs overflow into More while a hidden
        // search tab still occupies a slot). The capsule uses
        // the system UIGlassEffect material, so the rendering
        // is the system's; only the layout is ours: bottom-left
        // on iPad, bottom-center on iPhone, same size both.
        // Old layout removes the capsule and restores the system
        // bar (top on iPad, bottom on iPhone) untouched.
        if #available(iOS 18.0, *) {
            // no compact-size-class forcing anymore: page layouts
            // keep their natural traits in both layouts
            if UIDevice.current.userInterfaceIdiom == .pad {
                traitOverrides.horizontalSizeClass = .unspecified
                for child in children {
                    child.traitOverrides.horizontalSizeClass = .unspecified
                }
            }
            // the browse page has its own aggregate-search button;
            // remove the search tab in the new layout so exactly
            // the five fixed tabs exist (programmatic search(for:)
            // puts it back, leaving the search tab removes it
            // again). Old layout restores it.
            if #available(iOS 26.0, *),
               let searchTab = searchTabObject as? UITab,
               let fixedTabs = fixedTabObjects as? [UITab] {
                if newLayout {
                    if selectedTab === searchTab {
                        if let browseTab = fixedTabs[safe: 1] {
                            selectedTab = browseTab
                        }
                    }
                    tabs = fixedTabs
                } else {
                    tabs = fixedTabs + [searchTab]
                }
            }
            // old layout: system bar back where the system puts
            // it (top floating bar on iPad, bottom on iPhone).
            // Without pinning the mode, restoring the search tab
            // (6 tabs total) left the system bar as a bottom-left
            // capsule with a detached search button on iPad —
            // glak read it as our capsule + aggregate button
            // never leaving. New layout keeps the plain tab bar
            // mode (hidden behind our capsule anyway)
            if UIDevice.current.userInterfaceIdiom == .pad {
                tabBarControllerMode = newLayout ? .tabBar : .tabSidebar
            }
            isTabBarHidden = newLayout
        } else {
            tabBar.isHidden = newLayout
        }
        if newLayout {
            if tabCapsule == nil {
                setupTabCapsule()
            }
            updateTabCapsuleSelection()
        } else {
            tabCapsule?.removeFromSuperview()
            tabCapsule = nil
            tabCapsuleButtons = []
            tabCapsuleButtonWidthConstraints = []
            tabCapsuleIndicator = nil
            tabCapsuleIndicatorPlaced = false
            browseBadgeLabel = nil
        }
        updateTabCapsuleVisibility()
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
            // search tab is removed in the new layout; put it
            // back so programmatic selection lands on it. It is
            // removed again when the user leaves the search tab
            // (didSelectTab), so the capsule never overflows.
            if let searchTab = searchTabObject as? UITab,
               let fixedTabs = fixedTabObjects as? [UITab] {
                tabs = fixedTabs + [searchTab]
                selectedTab = searchTab
            }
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
        // New layout: the system bar stays hidden (detail/editing
        // pages toggle isTabBarHidden themselves; re-assert here
        // on every layout pass so their "show" doesn't resurrect
        // the system bar next to the capsule) and the capsule
        // hides only for the browse in-page search overlay and
        // while a navigation toolbar is up (editing), mirroring
        // when those pages hid the system bar.
        guard AppSettings.appearance.browseHomeLayoutEnabled else {
            // old layout, enforced on every layout pass (the
            // setting notification is debounced 500ms and a
            // missed/racing apply left the capsule up over the
            // old source list): no self-drawn capsule, system
            // bar visible, search tab present. The aggregate
            // button lives in BrowseHomeViewController, whose
            // root applyBrowseLayout swaps out in old layout
            if tabCapsule != nil {
                tabCapsule?.removeFromSuperview()
                tabCapsule = nil
                tabCapsuleButtons = []
                tabCapsuleButtonWidthConstraints = []
                tabCapsuleIndicator = nil
                tabCapsuleIndicatorPlaced = false
                browseBadgeLabel = nil
            }
            if #available(iOS 18.0, *) {
                if isTabBarHidden {
                    isTabBarHidden = false
                }
                if #available(iOS 26.0, *),
                   let searchTab = searchTabObject as? UITab,
                   let fixedTabs = fixedTabObjects as? [UITab],
                   !tabs.contains(where: { $0 === searchTab }) {
                    tabs = fixedTabs + [searchTab]
                }
            } else if tabBar.isHidden {
                tabBar.isHidden = false
            }
            return
        }
        if #available(iOS 18.0, *) {
            if !isTabBarHidden {
                isTabBarHidden = true
            }
        } else if !tabBar.isHidden {
            tabBar.isHidden = true
        }
        let toolbarUp = (selectedViewController as? UINavigationController)
            .map { !$0.isToolbarHidden } ?? false
        // manga detail / reader: the capsule floats over the
        // page bottom if left up (detail pages don't hide the
        // system bar themselves, and ours is an overlay sibling
        // of the navigation stack, so pushing doesn't cover
        // it). Checked on every layout pass, so it hides as the
        // detail slides in and returns on pop. The reader is
        // normally presented full-screen over everything; the
        // type check covers pushed-reader flows too
        let topViewController = (selectedViewController as? UINavigationController)?
            .topViewController
        let onDetailOrReader = topViewController is MangaViewController
            || topViewController is ReaderViewController
        tabCapsule?.isHidden = tabCapsuleSuppressed || toolbarUp || onDetailOrReader
    }

    // bookkeeping shared by the delegate callbacks and capsule
    // taps (programmatic selection doesn't fire the delegate):
    // track settings selection for reselection-pop, drop the
    // search tab again after leaving it in the new layout, and
    // move the capsule pill. Never pops settings on the way in —
    // that fought the tab transition and bounced settings back
    // to browse.
    private func handleTabSelection() {
        if #available(iOS 18.0, *), let settingsTab = settingsTabObject as? UITab {
            settingsWasSelected = selectedTab === settingsTab
        } else if let settingsContentController {
            settingsWasSelected = selectedViewController === settingsContentController
        }
        if AppSettings.appearance.browseHomeLayoutEnabled,
           #available(iOS 26.0, *),
           let searchTab = searchTabObject as? UITab,
           selectedTab !== searchTab,
           tabs.contains(where: { $0 === searchTab }),
           let fixedTabs = fixedTabObjects as? [UITab] {
            tabs = fixedTabs
        }
        updateTabCapsuleSelection(animated: true)
        updateTabCapsuleVisibility()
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
        handleTabSelection()
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        handleTabSelection()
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
