//
//  NewSourceViewController.swift
//  Aidoku
//
//  Created by Skitty on 8/21/23.
//

import AidokuRunner
import Combine
import NukeUI
import SafariServices
import SwiftUI

class NewSourceViewController: UIViewController {
    let source: AidokuRunner.Source
    // if the listings/home should be hidden and the search view shown by default
    private let onlySearch: Bool
    // new browse home layout (glak): embedded as the browse tab's
    // content; the container provides the top bar (source switcher,
    // migrate/add/settings/listing-switcher/search) and the search
    // overlay, so this controller hides its listings chips header
    // and navbar buttons and shows the hero carousel instead
    let browseHome: Bool
    var onListingsChange: (([AidokuRunner.Listing], Int) -> Void)?
    var onTintChange: ((UIColor?, Bool) -> Void)?
    // browse-home only: height of the container's glass top bar
    // the scrolling content must clear at rest (the content view
    // extends under the bar; see BrowseHomeViewController)
    var topContentInset: CGFloat = 0 {
        didSet {
            if oldValue != topContentInset, isViewLoaded {
                updateHostingControllers()
            }
        }
    }

    private let searchController: UISearchController = .init(searchResultsController: nil)

    private var originalNavbarAppearance: UINavigationBarAppearance?
    private var originalNavbarEdgeAppearance: UINavigationBarAppearance?
    // the navigation controller's delegate before this page
    // installed itself (see installNavigationDelegate); put
    // back when another page takes over, instead of leaving
    // this controller intercepting didShow for pages it has
    // nothing to do with — or, once deallocated, leaving the
    // slot empty where a previous delegate used to be
    private weak var previousNavigationDelegate: UINavigationControllerDelegate?
    // bumped on every search show/hide; animation completions
    // from a superseded transition check it and bail out
    // instead of applying the old transition's end state over
    // the new one (cancel, then immediately reopen)
    private var searchTransitionGeneration = 0

    private var cancellable: AnyCancellable?

    private lazy var searchOverlayView = {
        let scrollView = UIView()
        scrollView.backgroundColor = .systemBackground
        scrollView.clipsToBounds = false
        return scrollView
    }()

    private lazy var searchViewController = SourceSearchViewController(source: source)

    // MARK: SwiftUI Bindings
    private(set) var listings: [AidokuRunner.Listing] = [] {
        didSet {
            updateHostingControllers()
            onListingsChange?(listings, headerListingSelection)
        }
    }
    private(set) var headerListingSelection: Int = 0 {
        didSet {
            updateHostingControllers()
            onListingsChange?(listings, headerListingSelection)
        }
    }

    func selectListing(_ selection: Int) {
        headerListingSelection = selection
    }

    // browse-home listing filters (glak): set from the browse
    // top bar while a non-home listing is selected; the home
    // content reloads the current listing through the search
    // endpoint with these applied (see SourceHomeContentView)
    var listingFilters: [FilterValue] = [] {
        didSet {
            if listingFilters != oldValue {
                updateHostingControllers()
            }
        }
    }

    // browse-home: the container bumps this when the
    // filter definition lands/changes under a showing
    // filtered listing, so the content reloads with the
    // scope constraint the menu now shows (its grid may
    // have been fetched marker-only, before any definition
    // was cached)
    private var listingReloadToken = 0
    func reloadListingFilters() {
        listingReloadToken += 1
        updateHostingControllers()
    }

    // browse-home top bar's import button (local-files source);
    // same sheet the old layout's navbar plus opens
    func presentLocalImport() {
        importing = true
    }
    private var importing: Bool = false {
        didSet {
            importHostingController.rootView = importFileView
        }
    }
    private var searchText: String {
        didSet {
            handleFilterHeaderVisibility()
        }
    }
    private var filters: [AidokuRunner.Filter]? {
        didSet {
            // a definition landing cleans the restored
            // search selection: without this the source page
            // kept sending ghost/default entries the buttons
            // could not show or clear (the browse container
            // prunes its own copies the same way). The
            // enabledFilters didSet pushes the cleaned
            // selection to the search page and persists it
            if let filters {
                let pruned = FilterHeaderView.prunedFilters(enabledFilters, against: filters)
                if pruned != enabledFilters {
                    enabledFilters = pruned
                }
            }
            updateHostingControllers()
        }
    }
    private var enabledFilters: [FilterValue] = [] {
        didSet {
            searchViewController.enabledFilters = enabledFilters
            updateHostingControllers()
            saveEnabledFilters()
        }
    }
    // filter definition failed to load with nothing cached:
    // the header's error label needs its reserved width in
    // the navigation bar instead of the 0 a nil definition
    // would size it to
    private var filterLoadFailed = false
    private var filtersEmpty: Bool = false {
        didSet {
            updateFilterBarVisibility()
        }
    }
    // filter buttons in the navigation bar (glak): the base
    // right-hand buttons loadNavbarButtons installed, plus the
    // filter item while searching
    private var baseRightBarButtonItems: [UIBarButtonItem] = []
    private var filterBarItem: UIBarButtonItem?
    private var filterBarWidthConstraint: NSLayoutConstraint?
    private var isSearchShowing = false

    private var searchBinding: Binding<String> {
        .init(
            get: { [weak self] in self?.searchText ?? "" },
            set: { [weak self] in
                guard let self else { return }
                self.searchController.searchBar.text = $0
                self.searchBar(self.searchController.searchBar, textDidChange: $0)
                self.searchBarSearchButtonClicked(self.searchController.searchBar)
            }
        )
    }
    private var listingsBinding: Binding<[AidokuRunner.Listing]> {
        .init(
            get: { [weak self] in self?.listings ?? [] },
            set: { [weak self] in self?.listings = $0 }
        )
    }
    private var headerListingSelectionBinding: Binding<Int> {
        .init(
            get: { [weak self] in self?.headerListingSelection ?? 0 },
            set: { [weak self] in self?.headerListingSelection = $0 }
        )
    }
    // bindings, not plain values, so the content view's
    // onChange/Task closures (which capture the view struct
    // by value) read the current selection instead of the
    // previous render's — the filter-lags-one-change bug.
    // The content view never writes either; the setters
    // exist only to satisfy Binding
    private var listingFiltersBinding: Binding<[FilterValue]> {
        .init(
            get: { [weak self] in
                guard let self, browseHome else { return [] }
                return listingFilters
            },
            set: { [weak self] in self?.listingFilters = $0 }
        )
    }
    private var listingReloadTokenBinding: Binding<Int> {
        .init(
            get: { [weak self] in self?.listingReloadToken ?? 0 },
            set: { [weak self] in self?.listingReloadToken = $0 }
        )
    }
    private var importingBinding: Binding<Bool> {
        .init(
            get: { [weak self] in self?.importing ?? false },
            set: { [weak self] in self?.importing = $0 }
        )
    }
    private var filtersBinding: Binding<[AidokuRunner.Filter]?> {
        .init(
            get: { [weak self] in self?.filters },
            set: { [weak self] in self?.filters = $0 }
        )
    }
    private var enabledFiltersBinding: Binding<[FilterValue]> {
        .init(
            get: { [weak self] in self?.enabledFilters ?? [] },
            set: { [weak self] in self?.enabledFilters = $0 }
        )
    }
    private var filtersEmptyBinding: Binding<Bool> {
        .init(
            get: { [weak self] in self?.filtersEmpty ?? false },
            set: { [weak self] in self?.filtersEmpty = $0 }
        )
    }

    // MARK: SwiftUI Views
    private var searchFilterHeaderView: SearchFilterHeaderView {
        SearchFilterHeaderView(
            source: source,
            filters: filtersBinding,
            search: searchBinding,
            enabledFilters: enabledFiltersBinding,
            filtersEmpty: filtersEmptyBinding,
            onLoadError: { [weak self] failed in
                guard let self, filterLoadFailed != failed else { return }
                filterLoadFailed = failed
                updateHostingControllers()
            }
        ) { [weak self] in
            guard let self else { return }
            self.present(
                UIHostingController(rootView: self.filterSheetView),
                animated: true
            )
        }
    }

    private var listingsHeaderView: ListingsHeaderView {
        ListingsHeaderView(
            source: source,
            listings: listingsBinding,
            selectedListing: headerListingSelectionBinding
        )
    }

    private var mainView: SourceHomeContentView {
        SourceHomeContentView(
            source: source,
            holdingViewController: self,
            listings: listingsBinding,
            headerListingSelection: headerListingSelectionBinding,
            showsCarousel: browseHome,
            listingFilters: listingFiltersBinding,
            listingReloadToken: listingReloadTokenBinding,
            topContentInset: browseHome ? topContentInset : 0,
            onTintChange: onTintChange
        )
    }

    private var filterSheetView: FilterListSheetView {
        FilterListSheetView(
            sourceKey: source.key,
            filters: filters ?? [],
            search: searchBinding,
            enabledFilters: enabledFiltersBinding
        )
    }

    struct ImportFileView: View {
        @Binding var importing: Bool

        var body: some View {
            EmptyView()
                .sheet(isPresented: $importing) {
                    LocalFileImportView()
                }
        }
    }
    private var importFileView: ImportFileView {
        ImportFileView(importing: importingBinding)
    }

    // MARK: Hosting Controllers
    private lazy var searchFilterController = {
        let searchFilterController = UIHostingController(rootView: searchFilterHeaderView)
        searchFilterController.view.backgroundColor = .clear
        searchFilterController.view.clipsToBounds = false
        searchFilterController.view.translatesAutoresizingMaskIntoConstraints = false
        return searchFilterController
    }()
    private lazy var listingHeaderController = UIHostingController(rootView: listingsHeaderView)
    private lazy var mainHostingController = UIHostingController(rootView: mainView)
    private lazy var importHostingController = UIHostingController(rootView: importFileView)

    init(
        source: AidokuRunner.Source,
        onlySearch: Bool? = nil,
        searchQuery: String? = nil,
        browseHome: Bool = false
    ) {
        self.source = source
        self.browseHome = browseHome
        self.onlySearch = browseHome ? false : (onlySearch ?? source.onlySearch)
        self.searchText = searchQuery ?? ""
        super.init(nibName: nil, bundle: nil)

        self.searchViewController.searchText = self.searchText

        // load filters from defaults
        let filtersData: Data? = SettingsStore.shared.get(key: "\(source.key).filters")
        if let filtersData {
            let enabledFilters = try? JSONDecoder().decode([FilterValue].self, from: filtersData)
            self.enabledFilters = enabledFilters ?? []
            self.searchViewController.enabledFilters = self.enabledFilters
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        // if it isn't removed, an old search bar can potentially block pressing the filter
        // header buttons in a newer source view controller for some reason
        searchController.searchBar.removeFromSuperview()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configure()
        constrain()
    }

    func configure() {
        title = source.name
        // Never use the large title on the source home page: its collapse
        // animation hitches because the search bar (with the listings
        // header embedded in it) and the home content's safe area all
        // have to relayout in the same moment.
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = browseHome ? .clear : .systemBackground

        if browseHome {
            // the browse container owns the top bar and search;
            // listings are normally loaded by the listings header
            // view, which browse mode doesn't show, so load them here
            Task { @MainActor in
                if let newListings = try? await source.getListings() {
                    // the local-files source has no home and no
                    // listings, so the browse home rendered blank;
                    // give it one synthetic listing (its runner
                    // returns the imported series for any listing)
                    // so imported files show as a grid
                    listings = newListings.isEmpty && source.id == LocalSourceRunner.sourceKey
                        ? [AidokuRunner.Listing(id: LocalSourceRunner.sourceKey, name: source.name)]
                        : newListings
                }
            }
        } else {
            loadNavbarButtons()
        }

        installNavigationDelegate()
        navigationItem.searchController = browseHome ? nil : searchController
        navigationItem.hidesSearchBarWhenScrolling = false

        if #available(iOS 16, *) {
            navigationItem.preferredSearchBarPlacement = .stacked
        }

        searchController.hidesNavigationBarDuringPresentation = true
        searchController.searchBar.delegate = self

        // fix iPadOS 26 bug
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .pad {
            typealias SetClearAsCancelButtonVisibility = @convention(c) (NSObject, Selector, NSInteger) -> Void
            let selector = NSSelectorFromString("_setClearAsCancelButtonVisibilityWhenEmpty:")
            let methodIMP = searchController.method(for: selector)
            let method = unsafeBitCast(methodIMP, to: SetClearAsCancelButtonVisibility.self)
            method(searchController, selector, 1)
        }

        setSearchBarHidden(!onlySearch)

        // disable the search bar tap gesture while it's hidden
        let searchBar = searchController.searchBar
        if !onlySearch {
            searchBar.gestureRecognizers?.forEach {
                $0.isEnabled = false
            }
        }

        searchBar.text = searchText

        // filter buttons in the top-right of the navigation
        // bar while searching, no row under the search field
        // (glak). Browse-home mode has its own top bar and
        // search overlay, which host the buttons themselves
        searchController.searchBar.showsScopeBar = false
        if !browseHome {
            // no addChild: the view goes in the navigation
            // bar, outside this controller's view hierarchy;
            // making it a child tripped UIKit's hierarchy
            // check and crashed when SwiftUI inserted the
            // filter buttons. Retained by searchFilterController
            let widthConstraint = searchFilterController.view.widthAnchor
                .constraint(equalToConstant: 0)
            NSLayoutConstraint.activate([
                widthConstraint,
                searchFilterController.view.heightAnchor.constraint(equalToConstant: 44)
            ])
            filterBarWidthConstraint = widthConstraint
            let item = UIBarButtonItem(customView: searchFilterController.view)
            if #available(iOS 26.0, *) { item.hidesSharedBackground = true }
            filterBarItem = item
            updateFilterBarVisibility()
        }

        // replace search bar view with listings header view
        if !onlySearch {
            if browseHome {
                mainHostingController.view.backgroundColor = .clear
            } else if source.hasListings {
                listingHeaderController.view.backgroundColor = .clear
                listingHeaderController.view.clipsToBounds = false
                searchBar.addSubview(listingHeaderController.view)

                // this superview keeps setting clipsToBounds to true, which messes up the shadow on ios 26
                listingHeaderController.view.superview?.forceNoClip()
            } else {
                navigationItem.searchController = nil
            }

            // only add these views if we need them
            addChild(mainHostingController)
            view.addSubview(mainHostingController.view)
            mainHostingController.didMove(toParent: self)

            // hide search view by default (show home view instead)
            searchOverlayView.alpha = 0
            searchOverlayView.isHidden = true

            searchViewController.view.alpha = 0
            searchViewController.view.isHidden = true
        } else {
            searchViewController.onAppear()
        }

        view.addSubview(searchOverlayView)
        addChild(searchViewController)
        searchOverlayView.addSubview(searchViewController.view)
        searchViewController.didMove(toParent: self)

        if source.id == LocalSourceRunner.sourceKey {
            addChild(importHostingController)
            view.addSubview(importHostingController.view)
            importHostingController.didMove(toParent: self)
        }
    }

    private func constrain() {
        searchOverlayView.translatesAutoresizingMaskIntoConstraints = false
        searchViewController.view.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            searchOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            searchOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            searchOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            searchViewController.view.topAnchor.constraint(equalTo: searchOverlayView.topAnchor),
            searchViewController.view.bottomAnchor.constraint(equalTo: searchOverlayView.bottomAnchor),
            searchViewController.view.leadingAnchor.constraint(equalTo: searchOverlayView.leadingAnchor),
            searchViewController.view.trailingAnchor.constraint(equalTo: searchOverlayView.trailingAnchor)
        ])

        if !onlySearch {
            mainHostingController.view.translatesAutoresizingMaskIntoConstraints = false

            if !browseHome && source.hasListings {
                let searchBar = searchController.searchBar
                listingHeaderController.view.translatesAutoresizingMaskIntoConstraints = false

                NSLayoutConstraint.activate([
                    listingHeaderController.view.topAnchor.constraint(equalTo: searchBar.topAnchor),
                    listingHeaderController.view.bottomAnchor.constraint(equalTo: searchBar.bottomAnchor),
                    listingHeaderController.view.leadingAnchor.constraint(equalTo: searchBar.safeAreaLayoutGuide.leadingAnchor),
                    listingHeaderController.view.trailingAnchor.constraint(equalTo: searchBar.safeAreaLayoutGuide.trailingAnchor)
                ])
            }

            NSLayoutConstraint.activate([
                mainHostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
                mainHostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                mainHostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                mainHostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // re-install after a pushed page took over (didShow
        // handed the delegate back to whoever held it before)
        installNavigationDelegate()

        // save original navbar appearance
        if originalNavbarAppearance == nil, let navigationBar = navigationController?.navigationBar {
            originalNavbarAppearance = navigationBar.standardAppearance
            originalNavbarEdgeAppearance = navigationBar.scrollEdgeAppearance
        }
        if !searchOverlayView.isHidden {
            // set navbar back to opaque if we entered the view while still searching
            // e.g. returned to search page after exiting manga page
            self.setNavigationBarOpaque(true)
        }
    }
}

extension NewSourceViewController: UINavigationControllerDelegate {
    /// Take over the navigation controller's delegate slot
    /// (only to restore the navbar appearance on exit),
    /// remembering whoever held it. Browse-home mode is
    /// embedded in the browse tab, whose container owns the
    /// bar and the stack: hijacking the delegate there made
    /// this child intercept didShow for the whole tab.
    fileprivate func installNavigationDelegate() {
        guard !browseHome, let navigationController else { return }
        guard navigationController.delegate as AnyObject? !== self else { return }
        previousNavigationDelegate = navigationController.delegate
        navigationController.delegate = self
    }

    /// Hand the delegate slot back to its previous holder,
    /// but only if this controller still holds it — a page
    /// pushed on top may have installed itself meanwhile, and
    /// its slot is not ours to clear.
    fileprivate func restoreNavigationDelegate() {
        guard let navigationController,
              navigationController.delegate as AnyObject? === self
        else { return }
        navigationController.delegate = previousNavigationDelegate
        previousNavigationDelegate = nil
    }

    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        // ensure navbar is set back to normal when view is exited
        if viewController !== self {
            if let navigationBar = navigationController.navigationBar as UINavigationBar? {
                if let originalNavbarAppearance {
                    navigationBar.standardAppearance = originalNavbarAppearance
                }
                navigationBar.scrollEdgeAppearance = originalNavbarEdgeAppearance
            }
            // another page is on top now (pushed detail, or
            // this page was popped): stop intercepting didShow
            // until viewWillAppear installs us again on return.
            // A cancelled swipe-back shows this page itself, so
            // it keeps the delegate
            restoreNavigationDelegate()
        }
    }
}

extension NewSourceViewController {
    /// Put the search view back into the overlay if a hide
    /// transition had popped it onto the window (see
    /// hideSearchView) and was interrupted by reopening before
    /// its completion could reparent it. No-op when it is
    /// already in place, so the normal show path is untouched.
    private func restoreSearchViewToOverlayIfNeeded() {
        guard searchViewController.parent !== self
            || searchViewController.view.superview !== searchOverlayView
        else { return }
        searchViewController.view.removeFromSuperview()
        searchViewController.view.transform = .identity
        searchViewController.view.layer.mask = nil
        if searchViewController.parent !== self {
            addChild(searchViewController)
        }
        searchOverlayView.addSubview(searchViewController.view)
        searchViewController.didMove(toParent: self)
        searchViewController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            searchViewController.view.topAnchor.constraint(equalTo: searchOverlayView.topAnchor),
            searchViewController.view.bottomAnchor.constraint(equalTo: searchOverlayView.bottomAnchor),
            searchViewController.view.leadingAnchor.constraint(equalTo: searchOverlayView.leadingAnchor),
            searchViewController.view.trailingAnchor.constraint(equalTo: searchOverlayView.trailingAnchor)
        ])
    }

    // show search view, hide listings view
    func showSearchView() {
        // supersede any hide transition still animating: its
        // completions must not hide the search bar / overlay /
        // content out from under this reopen
        searchTransitionGeneration += 1
        let generation = searchTransitionGeneration
        restoreSearchViewToOverlayIfNeeded()

        // set search view offset to top before we show it
        searchViewController.scrollToTop(animated: false)

        // show original search bar
        setSearchBarHidden(false)

        // hide listing selector
        listingHeaderController.view.isHidden = true

        isSearchShowing = true
        updateFilterBarVisibility()

        searchOverlayView.isHidden = false

        searchViewController.onAppear()

        // fade in search overlay (background), and hide navbar background
        UIView.animate(withDuration: 0.2) {
            self.searchOverlayView.alpha = 1
            self.setNavigationBarOpaque(true)

            // show search bar drawer if it was hidden
            if !self.source.hasListings {
                self.navigationItem.searchController = self.searchController
            }
        } completion: { _ in
            guard generation == self.searchTransitionGeneration else { return }
            // fade in search content
            self.searchViewController.view.isHidden = false
            UIView.animate(withDuration: 0.1) {
                self.searchViewController.view.alpha = 1
            }
        }

        // focus search bar
        Task { @MainActor in
            // cancelled again before this ran: don't resurrect
            // the keyboard over the listings
            guard generation == searchTransitionGeneration else { return }
            searchController.isActive = true
            searchController.searchBar.becomeFirstResponder()
        }
    }

    // hide search view, show listings view
    func hideSearchView() {
        guard
            let window = view.window,
            let tabBarController = window.rootViewController as? UITabBarController
        else {
            return
        }

        // supersede any show transition still animating; if
        // the user reopens before this hide finishes, the
        // reopen bumps the generation again and the
        // completions below bail out instead of tearing down
        // the reopened search (it restores the search view
        // from the window itself)
        searchTransitionGeneration += 1
        let generation = searchTransitionGeneration

        // pop the scroll view off the search overlay and put it on the window above everything;
        // stops the content from moving around when the navbar height changes during transition
        let originalFrame = searchViewController.view.frame

        searchViewController.removeFromParent()
        searchViewController.view.removeFromSuperview()
        searchViewController.view.translatesAutoresizingMaskIntoConstraints = true

        searchViewController.view.frame = UIScreen.main.bounds
        searchViewController.view.transform = .identity.translatedBy(x: 0, y: view.safeAreaInsets.top)

        // scroll view frame changes automatically, so make sure it doesn't clip in the wrong place
        searchViewController.view.clipsToBounds = false

        // use mask to clip scroll view so it doesn't cover tab bar
        let maskLayer = CAShapeLayer()
        let path = UIBezierPath(rect: CGRect(
            x: 0,
            y: 0,
            width: window.bounds.width,
            // half point for tab bar separator
            height: tabBarController.tabBar.frame.origin.y - 0.5 - view.safeAreaInsets.top
        ))
        maskLayer.path = path.cgPath
        searchViewController.view.layer.mask = maskLayer

        window.addSubview(searchViewController.view)

        isSearchShowing = false
        updateFilterBarVisibility()

        UIView.animate(withDuration: 0.1) {
            // fade out search content
            self.searchViewController.view.alpha = 0
        } completion: { _ in
            guard generation == self.searchTransitionGeneration else { return }
            self.searchViewController.view.isHidden = true

            // hide search bar drawer if it should be
            if !self.source.hasListings {
                self.navigationItem.searchController = nil
            }

            // hide original search bar
            self.setSearchBarHidden(true)

            // show listings header
            self.listingHeaderController.view.isHidden = false

            // fix for ios 15 navbar background not updating size properly
            if UIDevice.current.systemVersion.hasPrefix("15.") {
                if
                    let navigationBar = self.navigationController?.navigationBar,
                    let backgroundView = navigationBar.value(forKey: "_backgroundView") as? UIView
                {
                    let newFrame = CGRect(
                        x: backgroundView.frame.origin.x,
                        y: backgroundView.frame.origin.y,
                        width: navigationBar.bounds.width,
                        height: navigationBar.bounds.height - backgroundView.frame.origin.y
                    )
                    (navigationBar.value(forKey: "_backgroundView") as? UIView)?.frame = newFrame
                }
            }

            UIView.animate(withDuration: 0.2) {
                // fade out search background
                self.searchOverlayView.alpha = 0
                // reset navigation bar background
                self.setNavigationBarOpaque(false)
            } completion: { _ in
                guard generation == self.searchTransitionGeneration else { return }
                self.searchOverlayView.isHidden = true

                // put scroll view back on original superview
                self.restoreSearchViewToOverlayIfNeeded()
                self.searchViewController.view.frame = originalFrame

                // show shadow line
                if let originalNavbarAppearance = self.originalNavbarAppearance {
                    self.navigationController?.navigationBar.standardAppearance = originalNavbarAppearance
                }
            }
        }
    }

    @objc private func search() {
        showSearchView()
    }

    // refresh views in hosting controllers to update bindings
    // (basically a substitute for swiftui state reactivity)
    private func updateHostingControllers() {
        searchFilterController.rootView = searchFilterHeaderView
        listingHeaderController.rootView = listingsHeaderView
        mainHostingController.rootView = mainView
        filterBarWidthConstraint?.constant = filterLoadFailed && filters == nil
            ? SearchFilterHeaderView.errorWidth
            : FilterHeaderView.barWidth(filters: filters)
        searchFilterController.view.invalidateIntrinsicContentSize()
        updateFilterBarVisibility()
    }

    /// The filter buttons join the right-hand navigation bar
    /// buttons while searching (always, for an only-search
    /// source), unless the source hides filters while a query
    /// is typed or it has no filters at all.
    private func updateFilterBarVisibility() {
        guard !browseHome, let filterBarItem else { return }
        let hidesWhileSearching = (source.config?.hidesFiltersWhileSearching ?? false)
            && !searchText.isEmpty
        let shows = (onlySearch || isSearchShowing) && !filtersEmpty && !hidesWhileSearching
        // first in the array is the rightmost button
        navigationItem.rightBarButtonItems = shows
            ? [filterBarItem] + baseRightBarButtonItems
            : baseRightBarButtonItems
    }

    // load navbar buttons (search, website, settings)
    // - hide search button when source is onlySearch
    // - hide website button when source doesn't have a url
    // - put website and settings buttons into a menu button if we have all three
    // the source page's top-right menu elements (settings, website,
    // auto-translate); also used by the browse home top bar's
    // source-settings button so both stay identical
    func makeSourceMenu() -> UIMenu {
        let elements = makeSourceMenuElements()
        return UIMenu(children: [elements.settings, elements.safari, elements.autoTranslate])
    }

    private func makeSourceMenuElements() -> (settings: UIAction, safari: UIAction, autoTranslate: UIDeferredMenuElement) {
        let settingsAction = UIAction(title: NSLocalizedString("SETTINGS"), image: UIImage(systemName: "gear")) { [weak self] _ in
            guard let self else { return }

            // there's a bug where navigationlinks in settingview don't work in NavigationView/NavigationStack,
            // so we need to use a uikit navigation controller instead

            let coordinator = NavigationCoordinator(rootViewController: self)

            let hostingController = UIHostingController(
                rootView: SourceSettingsView(source: self.source)
                    .environmentObject(coordinator)
            )
            let navigationController = NavigationController(rootViewController: hostingController)
            navigationController.navigationBar.prefersLargeTitles = true

            // update navigation coordinator
            coordinator.rootViewController = hostingController

            present(navigationController, animated: true)
        }

        let safariAction = UIAction(title: NSLocalizedString("OPEN_WEBSITE"), image: UIImage(systemName: "safari")) { [weak self] _ in
            guard let self else { return }
            Task {
                guard
                    let url = (try? await self.source.getBaseUrl()) ?? self.source.urls.first,
                    let scheme = url.scheme,
                    scheme.hasPrefix("http")
                else {
                    let alert = UIAlertController(
                        title: NSLocalizedString("INVALID_URL"),
                        message: NSLocalizedString("INVALID_URL_TEXT"),
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: NSLocalizedString("OK"), style: .cancel) { _ in })
                    alert.view.tintColor = self.view.tintColor // uikit bug :)
                    self.present(alert, animated: true, completion: nil)
                    return
                }
                let safariController = SFSafariViewController(url: url)
                self.present(safariController, animated: true)
            }
        }

        // the auto-translate switch lives in this menu too (below the
        // website item), but this one is per-source (glak): it records
        // an override for this source only, while the "翻译" settings
        // page keeps the global switch; the checkmark shows whether
        // this source effectively auto-translates. The element must be
        // uncached — a plain deferred element caches its first result,
        // which froze the checkmark at whatever state the menu first
        // opened with
        let autoTranslateElement = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else {
                completion([])
                return
            }
            let store = TitleTranslationStore.shared
            let isOn = store.isAutoTranslateEnabled(sourceKey: source.key)
            let action = UIAction(
                title: "自动翻译标题",
                image: UIImage(systemName: "character.bubble"),
                state: isOn ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                let store = TitleTranslationStore.shared
                store.setAutoTranslate(
                    sourceKey: source.key,
                    enabled: !store.isAutoTranslateEnabled(sourceKey: source.key)
                )
            }
            completion([action])
        }

        return (settingsAction, safariAction, autoTranslateElement)
    }

    private func loadNavbarButtons() {
        let elements = makeSourceMenuElements()
        let settingsAction = elements.settings
        let safariAction = elements.safari
        let autoTranslateElement = elements.autoTranslate

        let rightmostButton = if !onlySearch && source.urls.first != nil {
            UIBarButtonItem(
                title: NSLocalizedString("MORE_BARBUTTON"),
                image: UIImage(systemName: "ellipsis"),
                primaryAction: nil,
                menu: UIMenu(children: [
                    settingsAction,
                    safariAction,
                    autoTranslateElement
                ])
            )
        } else {
            UIBarButtonItem(
                title: NSLocalizedString("SETTINGS"),
                image: UIImage(systemName: "gear"),
                primaryAction: settingsAction
            )
        }

        var rightBarButtonItems: [UIBarButtonItem] = [rightmostButton]

        if !onlySearch {
            rightBarButtonItems.append(UIBarButtonItem(barButtonSystemItem: .search, target: self, action: #selector(search)))
        } else if source.urls.first != nil {
            rightBarButtonItems.append(
                UIBarButtonItem(
                    title: NSLocalizedString("OPEN_WEBSITE"),
                    image: UIImage(systemName: "safari"),
                    primaryAction: safariAction
                )
            )
        }

        if source.id == LocalSourceRunner.sourceKey {
            rightBarButtonItems.append(
                UIBarButtonItem(
                    title: NSLocalizedString("UPLOAD_FILE"),
                    image: UIImage(systemName: "plus"),
                    primaryAction: UIAction(title: NSLocalizedString("UPLOAD_FILE"), image: UIImage(systemName: "plus")) { [weak self] _ in
                        guard let self else { return }
                        self.importing = true
//                        self.showImportSheet()
                    }
                )
            )
        }

        baseRightBarButtonItems = rightBarButtonItems
        navigationItem.rightBarButtonItems = rightBarButtonItems
        updateFilterBarVisibility()
    }

    // browse-home in-place source update: the container
    // captures the page's scroll offset before rebuilding
    // it from the new source version and hands it back
    var browseScrollOffset: CGPoint? {
        guard isViewLoaded else { return nil }
        return findScrollView(in: view)?.contentOffset
    }

    func restoreBrowseScrollOffset(_ offset: CGPoint) {
        guard offset.y > 0 else { return }
        // content loads asynchronously and grows in steps;
        // reapply until the scroll view is tall enough to
        // hold the offset, then stop
        for delay in [0.3, 0.8, 1.5, 2.5, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, isViewLoaded,
                      let scrollView = findScrollView(in: view),
                      scrollView.contentSize.height
                        >= offset.y + scrollView.bounds.height
                else { return }
                scrollView.setContentOffset(offset, animated: false)
            }
        }
    }

    // find a uiscrollview in a view hierarchy
    // useful for finding swiftui scrollviews in a hosting controller
    private func findScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView {
            return scrollView
        }
        for subview in view.subviews {
            if let scrollView = findScrollView(in: subview) {
                return scrollView
            }
        }
        return nil
    }

    // hides the search bar so that a blank space is left on the navbar
    private func setSearchBarHidden(_ hidden: Bool) {
        self.searchController.searchBar.subviews.first?.subviews.forEach {
            $0.isHidden = hidden
        }
    }

    // toggles the navigation bar background to opaque or transparent
    private func setNavigationBarOpaque(_ opaque: Bool) {
        // the bar stays transparent in every state (glak): the
        // search overlay has its own background, and an opaque
        // bar here was a white band across the top
        navigationController?.navigationBar.makeTransparent()
    }

    private func handleFilterHeaderVisibility() {
        updateFilterBarVisibility()
    }
}

extension NewSourceViewController {
    private func saveEnabledFilters() {
        guard !AppSettings.general.incognitoMode.get() else { return }

        let filtersData = try? JSONEncoder().encode(enabledFilters)
        if let filtersData {
            SettingsStore.shared.set(key: "\(source.id).filters", value: filtersData)
        }
    }

    private func showImportSheet() {
        let viewController = UIHostingController(rootView: LocalFileImportView())
        viewController.modalPresentationStyle = .pageSheet
        present(viewController, animated: true)
    }
}

// MARK: UISearchBarDelegate
extension NewSourceViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchViewController.searchBar(searchBar, textDidChange: searchText)
        self.searchText = searchText
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchViewController.searchBarSearchButtonClicked(searchBar)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchViewController.searchBarCancelButtonClicked(searchBar)
        searchText = ""
        // dismiss search view
        if !onlySearch {
            hideSearchView()
        }
    }
}
