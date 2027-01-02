//
//  BrowseHomeViewController.swift
//  Aidoku
//
//  New browse layout (glak): the browse tab shows the current
//  source's home directly. Top-left source switcher capsule;
//  top-right migrate / add / source-settings / listing-switcher /
//  search pill; bottom-right floating aggregate-search button.
//  The home content itself is the existing NewSourceViewController
//  in browseHome mode (hero carousel + source sections).
//

import AidokuRunner
import Nuke
import SwiftUI

class BrowseHomeViewController: UIViewController {
    private let viewModel = BrowseViewModel()

    private var sources: [SourceInfo] = []
    private var updateSourceIds: Set<String> = []
    private var currentSource: AidokuRunner.Source?
    private var sourceController: NewSourceViewController?
    // bumped on every source switch: callbacks captured by a
    // previous source's page (listings, tint, filter prefetch)
    // compare against it and drop themselves instead of
    // overwriting the new source's state — a key check alone
    // misses switching away and back to the same source
    private var sourceGeneration = 0
    // generation whose filter-definition prefetch already
    // started (deferred until listings land, see below)
    private var definitionPrefetchStartedGeneration = -1
    // same idea for loadSources: a newer load supersedes an
    // older one still awaiting, so a stale source list (or a
    // stale "pick the first source") can't land last
    private var loadSourcesGeneration = 0
    private var listings: [AidokuRunner.Listing] = []
    private var listingSelection: Int = 0
    // set when the current source is (re)installed while its
    // page is showing: the following source-list reload
    // rebuilds the page in place instead of leaving the old
    // version running until the user switches away and back
    private var currentSourceReloadPending = false
    // listing to reselect after such a rebuild, matched by
    // id/name once the new version's listings land (its
    // index may have moved in the new version)
    private var preferredListingId: String?
    private var preferredListingName: String?

    // MARK: Views
    private let tintView = UIView()
    private let topBar = UIStackView()
    private let topRow = UIStackView()
    private let sourceButton = UIButton(type: .system)
    private let migrateButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)
    // local-files source only: import entry (the old layout has
    // it as a navbar plus; browse-home hides the navbar)
    private let importButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let listingButton = UIButton(type: .system)
    private let searchPillButton = UIButton(type: .system)
    private let aggregateButton = UIButton(type: .system)
    private let emptyLabel = UILabel()

    private var topBarHeightConstraint: NSLayoutConstraint?
    // how far the scrolling content must be inset from the top
    // so its first row starts below the glass top bar (8pt gap
    // above the bar + bar height + 4pt below it). Single source
    // of truth: derived from the bar's height constraint, pushed
    // into the embedded source page whenever it changes. The
    // content view itself extends to the page top so covers
    // scroll under the glass instead of being cut off at the
    // bar's bottom edge (the white/grey band glak kept seeing)
    private var topContentInset: CGFloat {
        8 + (topBarHeightConstraint?.constant ?? 40) + 4
    }
    private var searchPillWidthConstraints: [NSLayoutConstraint] = []
    // iPad narrow window (split view): search pill drops to its
    // own row under the buttons, like iPhone
    private var searchPillOnSecondRow = false
    // source icon bookkeeping: don't re-request the same icon on
    // every top-bar refresh, and don't let a slow load land after
    // the user already switched sources
    private var requestedIconSourceKey: String?
    private var requestedIconUrl: URL?
    private var lastTintColor: UIColor?
    private let tintGradient = CAGradientLayer()
    // menu source icons, loaded once and reused
    private var menuIconCache: [String: UIImage] = [:]
    private var menuIconRequested: Set<String> = []
    // snapshot of what the source UIMenu shows; the menu is
    // only rebuilt when it changes, so a refresh landing
    // while the menu is open cannot churn it
    private var sourceMenuSnapshot: String?

    // search overlay (current source, in-page)
    private var searchOverlay: UIView?
    // a second close while the fade-out is running (double
    // tap, or the source being deleted under an open overlay)
    // must not schedule a second completion: it would run
    // after a newly opened overlay and tear that one down
    private var isClosingSearchOverlay = false
    private var searchResultsController: SourceSearchViewController?
    private var searchField: UITextField?
    private var searchFilters: [AidokuRunner.Filter]?
    // definition load failed and the header is showing its
    // error label instead of buttons: the bar needs the
    // label's width reserved, or it is squeezed into the
    // zero width a missing definition would otherwise get
    private var searchFilterLoadFailed = false
    private var enabledSearchFilters: [FilterValue] = []
    private var searchText: String = ""
    private var searchResultsBottomConstraint: NSLayoutConstraint?
    private var searchFilterWidthConstraint: NSLayoutConstraint?
    private var searchFieldTrailingToFilter: NSLayoutConstraint?
    private var searchFieldTrailingToOverlay: NSLayoutConstraint?
    // recent searches shown while the query is empty (same store
    // as aggregate search). AnyView + a reload token: replacing
    // rootView with the same view type keeps the old @State
    // history snapshot, so each re-show bumps the token to force
    // a fresh identity (and a fresh read of the store)
    private var searchHistoryHostingController: UIHostingController<AnyView>?
    private var searchHistoryReloadToken = 0

    // listing filters (glak): on a non-home listing the source's
    // filter buttons sit between the listing button and the
    // search pill and filter the current listing in place.
    // Session-only and separate from the search overlay's saved
    // selection, so sorting a category never rewrites what
    // search opens with; kept across listing switches (sort
    // stays), reset on source switch
    private var listingFilterDefinitions: [AidokuRunner.Filter]?
    // definition load failed: the header shows its error
    // label in place of buttons, at the label's own width
    private var listingFilterLoadFailed = false
    private var enabledListingFilters: [FilterValue] = []
    // scope constraint the filter bar was last rendered
    // with: a listing switch that changes it must rebuild
    // the bar, or the locked filter keeps showing the
    // previous listing's value
    private var renderedListingScopeConstraint: FilterValue?
    private var listingFilterHostingController: UIHostingController<AnyView>?
    private var listingFilterWidthConstraint: NSLayoutConstraint?
    private var listingFiltersVisible: Bool {
        guard let currentSource else { return false }
        // home (selection 0 of a home source) keeps the top bar
        // as it was; every listing of a no-home source counts
        guard !currentSource.features.providesHome || listingSelection != 0
        else { return false }
        // shown whenever the source defines filters: the
        // aidoku.listing marker (source authoring rule) locks
        // them to this listing even when the listing name
        // matches no filter option — e.g. wnacg v7+ defines
        // only 排序, its categories live in listings, so the
        // old name-match gate hid the buttons on every listing
        let listingIndex = listingSelection
            - (currentSource.features.providesHome ? 1 : 0)
        guard let listing = listings[safe: listingIndex] else { return false }
        // ranking listings （日/周/月排行…) are ordered by the
        // source and the filters don't take effect there, so
        // no buttons (glak); other listings keep theirs
        guard !SourceHomeContentView.isRankingListing(listing)
        else { return false }
        if listingFilterLoadFailed, listingFilterDefinitions == nil {
            return true
        }
        guard let definitions = listingFilterDefinitions else { return false }
        // notes render no button, so a definition of only
        // notes must not claim bar width (or the spacing
        // layoutTopBarForWidth adds around it)
        return FilterHeaderView.barWidth(filters: definitions) > 0
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        configure()
        constrain()
        observe()
        Task { @MainActor in
            await loadSources()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // traits are settled by now; if no cover tint has
        // landed yet, re-resolve the plain background so a
        // cold start can't sit on a wrong-appearance snapshot
        if lastTintColor == nil {
            setTintGradientColor(nil, animated: false)
        }
        navigationController?.setNavigationBarHidden(true, animated: animated)
        // chrome belongs to this page only (see viewWillDisappear)
        topBar.isHidden = false
        aggregateButton.isHidden = false
        // the in-page search overlay keeps the capsule hidden
        (tabBarController as? TabBarController)?.setTabCapsuleSuppressed(searchOverlay != nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // pushed pages (detail, aggregate search) keep their own bars
        navigationController?.setNavigationBarHidden(false, animated: animated)
        // hide the floating chrome the moment this page leaves the
        // screen: with the iOS 26 tab transition the outgoing page's
        // glass views otherwise linger semi-transparent over the
        // incoming tab (settings/history showed the browse top bar)
        topBar.isHidden = true
        aggregateButton.isHidden = true
        // other tabs get their capsule back even if the search
        // overlay is still open here
        (tabBarController as? TabBarController)?.setTabCapsuleSuppressed(false)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        layoutTopBarForWidth(view.bounds.width)
        // filter-bar caps depend on the row width (rotation,
        // split view): recompute so a narrower window caps
        // the bars instead of squeezing their neighbours;
        // both are no-ops when the capped width is unchanged
        updateListingFilterBar()
        if searchOverlay != nil {
            updateSearchFilterBarLayout()
        }
    }

    // full top row needs ~786pt (source capsule + 4 round buttons
    // + 240pt search pill + spacing); below that the search pill
    // moves to a second row instead of squeezing everything
    private func layoutTopBarForWidth(_ width: CGFloat) {
        guard UIDevice.current.userInterfaceIdiom == .pad, width > 0 else { return }
        // listing filter buttons appearing/disappearing change
        // the width the single row needs; viewWillLayoutSubviews
        // re-runs this every layout, and the guard below keeps
        // it a no-op until the row actually has to move
        let filterWidth = listingFiltersVisible
            ? (listingFilterWidthConstraint?.constant ?? 0) + 10
            : 0
        let needsSecondRow = width < 740 + filterWidth
        guard needsSecondRow != searchPillOnSecondRow else { return }
        searchPillOnSecondRow = needsSecondRow
        if needsSecondRow {
            topRow.removeArrangedSubview(searchPillButton)
            searchPillButton.removeFromSuperview()
            searchPillWidthConstraints.forEach { $0.isActive = false }
            topBar.addArrangedSubview(searchPillButton)
            topBarHeightConstraint?.constant = 90
        } else {
            topBar.removeArrangedSubview(searchPillButton)
            searchPillButton.removeFromSuperview()
            topRow.addArrangedSubview(searchPillButton)
            searchPillWidthConstraints.forEach { $0.isActive = true }
            topBarHeightConstraint?.constant = 40
        }
        // narrow-window second row changes the bar height; the
        // content inset follows from the same constraint
        sourceController?.topContentInset = topContentInset
    }

    // MARK: Configure
    private func configure() {
        // the whole page carries one tone from the centered
        // carousel cover (reference app): tint fills the page
        // top to bottom with a slight vertical deepening, no
        // hard edge where the sections start
        tintGradient.startPoint = CGPoint(x: 0.5, y: 0)
        tintGradient.endPoint = CGPoint(x: 0.5, y: 1)
        tintGradient.locations = [0, 1]
        // resolved against the current appearance: a dynamic
        // color's cgColor is a snapshot, and taken before the
        // view joins a window it can resolve to the wrong
        // (dark) variant and freeze the page black on a cold
        // start in light mode
        let background = UIColor.systemBackground
            .resolvedColor(with: traitCollection).cgColor
        tintGradient.colors = [background, background]
        tintView.layer.addSublayer(tintGradient)
        tintView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tintView)

        emptyLabel.text = NSLocalizedString("BROWSE_NO_SOURCES")
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        // source switcher capsule
        styleCapsule(sourceButton)
        sourceButton.setTitle(NSLocalizedString("BROWSE"), for: .normal)
        sourceButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        // the capsule itself carries the source list as a
        // plain system UIMenu (glak: restore the original
        // menu; deleting a source lives in source settings,
        // since UIMenu has no per-item long-press)
        sourceButton.showsMenuAsPrimaryAction = true
        sourceButton.setImage(Self.placeholderSourceIcon(), for: .normal)

        styleCircle(migrateButton, systemName: "arrow.left.arrow.right")
        migrateButton.addTarget(self, action: #selector(openMigrateSourcePage), for: .touchUpInside)
        styleCircle(addButton, systemName: "plus")
        addButton.addTarget(self, action: #selector(openAddSourcePage), for: .touchUpInside)
        styleCircle(importButton, systemName: "square.and.arrow.down")
        importButton.accessibilityLabel = NSLocalizedString("UPLOAD_FILE")
        importButton.addTarget(self, action: #selector(openLocalImport), for: .touchUpInside)
        importButton.isHidden = true
        styleCircle(settingsButton, systemName: "gearshape")
        settingsButton.showsMenuAsPrimaryAction = true
        styleCircle(listingButton, systemName: "list.bullet")
        listingButton.showsMenuAsPrimaryAction = true

        styleCapsule(searchPillButton)
        searchPillButton.setImage(UIImage(systemName: "magnifyingglass"), for: .normal)
        searchPillButton.setTitle(NSLocalizedString("SEARCH"), for: .normal)
        searchPillButton.contentHorizontalAlignment = .leading
        searchPillButton.addTarget(self, action: #selector(openCurrentSourceSearch), for: .touchUpInside)

        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 10
        // fixed row height: without it the embedded source page's
        // huge intrinsic content height stretches this stack (its
        // top is anchored to the safe area, the content's top to
        // the stack's bottom), pushing the buttons to mid-screen
        topRow.heightAnchor.constraint(equalToConstant: 40).isActive = true
        sourceButton.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        sourceButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topRow.addArrangedSubview(sourceButton)
        topRow.addArrangedSubview(spacer)
        topRow.addArrangedSubview(migrateButton)
        topRow.addArrangedSubview(addButton)
        topRow.addArrangedSubview(importButton)
        topRow.addArrangedSubview(settingsButton)
        topRow.addArrangedSubview(listingButton)
        // filter buttons between the listing button and the
        // search pill (glak); hidden on the home listing, and
        // a hidden arranged subview collapses out of the row
        let listingFilters = UIHostingController(rootView: AnyView(EmptyView()))
        listingFilters.view.backgroundColor = .clear
        // clipped: the filter row scrolls internally with
        // scroll clipping disabled, so without this the
        // buttons scrolled out of a capped width would draw
        // over the neighbouring top-bar buttons
        listingFilters.view.clipsToBounds = true
        listingFilters.view.translatesAutoresizingMaskIntoConstraints = false
        listingFilters.view.isHidden = true
        addChild(listingFilters)
        topRow.addArrangedSubview(listingFilters.view)
        listingFilters.didMove(toParent: self)
        listingFilterHostingController = listingFilters
        let listingFilterWidth = listingFilters.view.widthAnchor
            .constraint(equalToConstant: 0)
        // below required: if the row still cannot fit (very
        // narrow window), this scrollable bar gives up width
        // before the fixed circle buttons are squeezed
        listingFilterWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            listingFilterWidth,
            listingFilters.view.heightAnchor.constraint(equalToConstant: 44)
        ])
        listingFilterWidthConstraint = listingFilterWidth
        if UIDevice.current.userInterfaceIdiom == .pad {
            topRow.addArrangedSubview(searchPillButton)
            // compressible between 140 and 220; deactivated entirely
            // when the pill drops to its own row in a narrow window
            let preferred = searchPillButton.widthAnchor.constraint(equalToConstant: 200)
            preferred.priority = .defaultHigh
            searchPillWidthConstraints = [
                preferred,
                searchPillButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
                searchPillButton.widthAnchor.constraint(lessThanOrEqualToConstant: 220)
            ]
            searchPillWidthConstraints.forEach { $0.isActive = true }
            searchPillButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        topBar.axis = .vertical
        topBar.alignment = .fill
        topBar.distribution = .fill
        topBar.spacing = 10
        topBar.addArrangedSubview(topRow)
        if UIDevice.current.userInterfaceIdiom != .pad {
            // iPhone: search pill gets its own row under the buttons
            topBar.addArrangedSubview(searchPillButton)
        }
        // pin the bar's height so nothing below can stretch it
        let topBarHeight: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 40 : 90
        topBarHeightConstraint = topBar.heightAnchor.constraint(equalToConstant: topBarHeight)
        topBarHeightConstraint?.isActive = true
        topBar.setContentHuggingPriority(.required, for: .vertical)
        topBar.setContentCompressionResistancePriority(.required, for: .vertical)
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        // diameter matches the tab capsule's height (58) so the
        // two share a row at the same visual size (reference)
        styleCircle(aggregateButton, systemName: "magnifyingglass", diameter: 56, symbolSize: 20)
        aggregateButton.addTarget(self, action: #selector(openAggregateSearch), for: .touchUpInside)
        view.addSubview(aggregateButton)
    }

    private func constrain() {
        NSLayoutConstraint.activate([
            tintView.topAnchor.constraint(equalTo: view.topAnchor),
            tintView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tintView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),

            aggregateButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            // center-aligned with the self-drawn tab capsule
            // (58pt tall, bottom at safe-area -10 iPad / -9
            // iPhone; this button is 56pt) so they share a row
            UIDevice.current.userInterfaceIdiom == .pad
                ? aggregateButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -11)
                : aggregateButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tintGradient.frame = tintView.bounds
    }

    private func observe() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sourceListChanged),
            name: .updateSourceList,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sourceListChanged),
            name: .updateSourceLists,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sourceReloaded(_:)),
            name: .sourceLoaded,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    // keep the search overlay's results clear of the keyboard
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard
            searchOverlay != nil,
            let frameValue = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        else { return }
        let keyboardFrame = view.convert(frameValue.cgRectValue, from: nil)
        let overlap = max(0, view.bounds.maxY - keyboardFrame.minY)
        let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        searchResultsBottomConstraint?.constant = -overlap
        UIView.animate(withDuration: duration) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func sourceReloaded(_ notification: Notification) {
        // same-version reinstalls don't change the version
        // number, so this notification is the only signal
        // the code under the showing page was replaced
        guard let key = notification.object as? String,
              key == currentSource?.key
        else { return }
        currentSourceReloadPending = true
    }

    @objc private func sourceListChanged() {
        Task { @MainActor in
            await loadSources(keepCurrent: true)
        }
    }

    // MARK: Glass styling
    // system glass button configuration (iOS 26) so the chrome
    // matches the tab capsule's liquid glass; a hand-rolled glass
    // backdrop behind a plain system button left the icons washed
    // out white-on-glass in light mode
    private func glassConfiguration() -> UIButton.Configuration {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .filled()
            configuration.baseBackgroundColor = .secondarySystemBackground
        }
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        return configuration
    }

    private func glassBackground(cornerRadius: CGFloat) -> UIVisualEffectView {
        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            effect = UIGlassEffect(style: .regular)
        } else {
            effect = UIBlurEffect(style: .systemThinMaterial)
        }
        let view = UIVisualEffectView(effect: effect)
        view.layer.cornerRadius = cornerRadius
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    private func styleCircle(
        _ button: UIButton,
        systemName: String,
        diameter: CGFloat = 40,
        symbolSize: CGFloat = 16
    ) {
        var configuration = glassConfiguration()
        configuration.image = UIImage(systemName: systemName)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
            pointSize: symbolSize,
            weight: .medium
        )
        configuration.contentInsets = .zero
        button.configuration = configuration
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: diameter),
            button.heightAnchor.constraint(equalToConstant: diameter)
        ])
    }

    private func styleCapsule(_ button: UIButton) {
        var configuration = glassConfiguration()
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 15, weight: .medium)
            return attributes
        }
        button.configuration = configuration
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 40).isActive = true
    }

    // MARK: Sources
    @MainActor
    private func loadSources(keepCurrent: Bool = false) async {
        loadSourcesGeneration += 1
        let generation = loadSourcesGeneration
        await viewModel.loadInstalledSources()
        await viewModel.loadPinnedSources()
        // a newer load started while this one awaited (e.g. a
        // source-list notification racing a delete's reload):
        // let it win, this one's snapshot may predate it
        guard generation == loadSourcesGeneration else { return }

        // same order as the old browse list: pinned first, then installed
        var seen = Set<String>()
        sources = (viewModel.pinnedSources + viewModel.installedSources).filter {
            seen.insert($0.sourceId).inserted
        }
        updateSourceIds = Set(viewModel.updatesSources.map { $0.sourceId })
        checkUpdateCount()

        let usable = sources.filter { !$0.disabled }
        // other sources' definitions warm after the current
        // source is picked and its content is loading (see
        // prefetchOtherSourceDefinitions): starting here put
        // getSearchFilters on the current source's serial
        // queue ahead of its home/listing content
        emptyLabel.isHidden = !usable.isEmpty
        guard !usable.isEmpty else {
            // deleted in source settings while its search
            // overlay was open: the overlay belongs to the
            // gone source and must not linger
            closeCurrentSourceSearch()
            setCurrentSource(nil)
            updateTopBar()
            return
        }

        // never yank a still-valid current source, whatever
        // keepCurrent says: deleting the current source picks
        // a replacement through here, but if the user already
        // switched to another source while the delete (or
        // this load) was in flight, that choice stands
        if let currentSource,
           usable.contains(where: { $0.sourceId == currentSource.key }) {
            // the showing source was updated/reinstalled:
            // rebuild its page from the fresh source object
            // right away, keeping the selected listing,
            // listing filters and scroll position as far as
            // the new version still has them
            if let fresh = SourceManager.shared.store.source(for: currentSource.key),
               fresh.legacySource == nil,
               currentSourceReloadPending || fresh.version != currentSource.version {
                currentSourceReloadPending = false
                let listingIndex = listingSelection
                    - (currentSource.features.providesHome ? 1 : 0)
                let listing = listings[safe: listingIndex]
                preferredListingId = listing?.id
                preferredListingName = listing?.name
                setCurrentSource(
                    fresh,
                    preservingSelection: listingSelection,
                    preservingFilters: enabledListingFilters,
                    preservingScrollOffset: sourceController?.browseScrollOffset
                )
            }
            updateTopBar()
            prefetchOtherSourceDefinitions(usable: usable)
            await viewModel.loadExternalSources()
            guard generation == loadSourcesGeneration else { return }
            viewModel.loadUpdates()
            updateSourceIds = Set(viewModel.updatesSources.map { $0.sourceId })
            checkUpdateCount()
            updateTopBar()
            return
        }

        // the current source is gone (deleted in source
        // settings) or disabled: drop its page and search
        // overlay before picking the replacement below, or
        // a stale page stays under the empty label when
        // only legacy sources remain
        if let currentSource {
            closeCurrentSourceSearch()
            if AppSettings.browse.lastSourceKey.get() == currentSource.key {
                AppSettings.browse.lastSourceKey.set("")
            }
            setCurrentSource(nil)
        }

        let lastKey = AppSettings.browse.lastSourceKey.get()
        let embeddable = usable.filter {
            SourceManager.shared.store.source(for: $0.sourceId)?.legacySource == nil
        }
        let initial = embeddable.first(where: { $0.sourceId == lastKey }) ?? embeddable.first
        if let initial {
            selectSource(id: initial.sourceId)
        } else {
            emptyLabel.isHidden = false
            updateTopBar()
        }

        prefetchOtherSourceDefinitions(usable: usable)
        // external lists (for update badges) load after first paint
        await viewModel.loadExternalSources()
        guard generation == loadSourcesGeneration else { return }
        viewModel.loadUpdates()
        updateSourceIds = Set(viewModel.updatesSources.map { $0.sourceId })
        checkUpdateCount()
        updateTopBar()
    }

    /// Warm every other source's filter definition in the
    /// background (disk-cached, fresh ones skipped) so the
    /// filter buttons are instant whichever source search
    /// opens on. The current source is excluded: its own
    /// definition fetch is deferred until its listings land
    /// (onListingsChange), so it never queues ahead of the
    /// content the user is waiting for
    private func prefetchOtherSourceDefinitions(usable: [SourceInfo]) {
        SearchFilterCache.prefetchAll(sources: usable
            .filter { $0.sourceId != currentSource?.key }
            .compactMap { SourceManager.shared.store.source(for: $0.sourceId) })
    }

    private func selectSource(id: String) {
        // re-tapping the current source in the list must not
        // rebuild its page (scroll/listing/filter all reset)
        guard id != currentSource?.key else { return }
        guard let source = SourceManager.shared.store.source(for: id) else { return }
        if let legacySource = source.legacySource {
            // legacy sources don't run in the new home layout;
            // open them the old way instead of embedding
            navigationController?.pushViewController(
                SourceViewController(source: legacySource),
                animated: true
            )
            return
        }
        AppSettings.browse.lastSourceKey.set(id)
        setCurrentSource(source)
        updateTopBar()
    }

    private func setCurrentSource(
        _ source: AidokuRunner.Source?,
        preservingSelection: Int? = nil,
        preservingFilters: [FilterValue]? = nil,
        preservingScrollOffset: CGPoint? = nil
    ) {
        sourceGeneration += 1
        let generation = sourceGeneration
        if let sourceController {
            sourceController.willMove(toParent: nil)
            sourceController.view.removeFromSuperview()
            sourceController.removeFromParent()
            self.sourceController = nil
        }
        currentSource = source
        importButton.isHidden = source?.id != LocalSourceRunner.sourceKey
        listings = []
        listingSelection = preservingSelection ?? 0
        enabledListingFilters = preservingFilters ?? []
        if preservingSelection == nil {
            preferredListingId = nil
            preferredListingName = nil
            currentSourceReloadPending = false
        }
        listingFilterLoadFailed = false
        listingFilterDefinitions = source.flatMap { SearchFilterCache.cached(for: $0) }
        // a preserved selection (in-place source update) is
        // cleaned against the new version's cached definition
        // before the page is built, so its first request
        // never carries a ghost/default entry the new
        // definition cannot account for
        if preservingFilters != nil, let listingFilterDefinitions {
            enabledListingFilters = prunedFilters(
                enabledListingFilters,
                against: listingFilterDefinitions,
                scene: .listing
            )
        }
        refreshListingFilterBar()
        // don't keep the previous source's tint/icon while the new
        // source loads (an in-place update of the same source
        // keeps both, so the page doesn't flash grey)
        if preservingSelection == nil {
            setTintGradientColor(nil)
            lastTintColor = nil
            requestedIconSourceKey = nil
            requestedIconUrl = nil
            sourceButton.setImage(Self.placeholderSourceIcon(), for: .normal)
        }
        guard let source else { return }

        // the filter definition fetch starts in
        // onListingsChange, once listings have landed:
        // starting it here queued getSearchFilters ahead of
        // the home/listing content on the source's serial
        // queue and delayed what the user is waiting for.
        // A fresh cached definition is already in
        // listingFilterDefinitions above, so buttons are
        // instant either way; only a missing/stale one
        // waits, behind content instead of in front of it

        let controller = NewSourceViewController(source: source, browseHome: true)
        // a removed page can still report late (its loads were
        // in flight when the user switched): only the current
        // source's page may drive listings/tint, never the
        // previous one landing after the switch
        controller.onListingsChange = { [weak self] listings, selection in
            guard let self,
                  generation == self.sourceGeneration,
                  self.currentSource?.key == source.key
            else { return }
            self.listings = listings
            self.listingSelection = selection
            if self.definitionPrefetchStartedGeneration != generation {
                self.definitionPrefetchStartedGeneration = generation
                SearchFilterCache.prefetch(source: source, priority: .userInitiated) { [weak self] filters in
                    guard let self,
                          generation == self.sourceGeneration,
                          self.currentSource?.key == source.key
                    else { return }
                    self.applyListingDefinitions(filters)
                }
            }
            // after an in-place source update, reselect the
            // listing the user was on if the new version
            // moved it; matched by id, then name
            if self.preferredListingId != nil || self.preferredListingName != nil {
                let homeOffset = source.features.providesHome ? 1 : 0
                if let index = listings.firstIndex(where: {
                    $0.id == self.preferredListingId
                        || $0.name == self.preferredListingName
                }), index + homeOffset != selection {
                    self.preferredListingId = nil
                    self.preferredListingName = nil
                    self.sourceController?.selectListing(index + homeOffset)
                    return
                }
                if listings.contains(where: {
                    $0.id == self.preferredListingId
                        || $0.name == self.preferredListingName
                }) {
                    self.preferredListingId = nil
                    self.preferredListingName = nil
                }
            }
            // the definition may have been warmed into the
            // cache by another page (aggregate search) since
            // this bar last rendered: sync it here, at a
            // listing change, so the menu's lock and the
            // request's constraint read the same definition
            if let cached = SearchFilterCache.cached(for: source),
               cached != self.listingFilterDefinitions {
                self.applyListingDefinitions(cached)
            }
            self.updateListingMenu()
            // the locked filter follows the listing: rebuild
            // the bar when the scope constraint changed, so
            // its menu never shows another listing's lock
            if self.currentListingScopeConstraint()
                != self.renderedListingScopeConstraint {
                self.refreshListingFilterBar()
            } else {
                self.updateListingFilterBar()
            }
        }
        controller.onTintChange = { [weak self] color, animated in
            guard let self,
                  generation == self.sourceGeneration,
                  self.currentSource?.key == source.key
            else { return }
            self.applyTint(color, animated: animated)
        }
        controller.topContentInset = topContentInset
        if preservingFilters != nil {
            controller.listingFilters = enabledListingFilters
        }
        if let preservingSelection, preservingSelection != 0 {
            controller.selectListing(preservingSelection)
        }
        sourceController = controller
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        // the SwiftUI home content reports a very tall intrinsic
        // height; it must never push the top bar around
        controller.view.setContentHuggingPriority(.defaultLow, for: .vertical)
        controller.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.insertSubview(controller.view, aboveSubview: tintView)
        // content extends to the page top and scrolls under the
        // glass top bar; topContentInset keeps the first row
        // below the bar at rest. Pinning the content below the
        // bar instead cut covers off at its bottom edge and left
        // the pale tint band above them (the white occlusion)
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo: view.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        controller.didMove(toParent: self)
        // keep chrome above the content, but never above
        // the search overlay
        view.bringSubviewToFront(topBar)
        view.bringSubviewToFront(aggregateButton)
        if let searchOverlay {
            view.bringSubviewToFront(searchOverlay)
        }
        settingsButton.menu = controller.makeSourceMenu()
        updateListingMenu()
        updateListingFilterBar()
        if let preservingScrollOffset {
            controller.restoreBrowseScrollOffset(preservingScrollOffset)
        }
    }

    // MARK: Listing filters

    /// The filter value the current listing's request is
    /// pinned to (the listing itself is that sort/subclass),
    /// computed exactly as the request computes it; nil on
    /// the home page or when the listing name matches no
    /// filter option. Handed to the filter bar as its lock
    /// so the buttons show what the request sends instead
    /// of a selection the constraint would override
    private func currentListingScopeConstraint() -> FilterValue? {
        guard let currentSource,
              let definitions = listingFilterDefinitions,
              !currentSource.features.providesHome || listingSelection != 0
        else { return nil }
        let listingIndex = listingSelection
            - (currentSource.features.providesHome ? 1 : 0)
        guard let listing = listings[safe: listingIndex] else { return nil }
        return SourceHomeContentView.listingScopeConstraint(
            definitions: definitions,
            listingName: listing.name
        )
    }

    private func listingFilterBarView(source: AidokuRunner.Source) -> AnyView {
        let scopeConstraint = currentListingScopeConstraint()
        renderedListingScopeConstraint = scopeConstraint
        return AnyView(
            SearchFilterHeaderView(
                source: source,
                scene: .listing,
                filters: Binding(
                    get: { [weak self] in self?.listingFilterDefinitions },
                    set: { [weak self] in
                        // version too: after an in-place source
                        // update the old bar's in-flight load
                        // must not overwrite the new version's
                        // definition (same key, older filters)
                        guard let self,
                              self.currentSource?.key == source.key,
                              self.currentSource?.version == source.version
                        else { return }
                        if let definitions = $0 {
                            self.applyListingDefinitions(definitions)
                        } else {
                            self.listingFilterDefinitions = nil
                            self.refreshListingFilterBar()
                        }
                    }
                ),
                search: .constant(""),
                enabledFilters: Binding(
                    get: { [weak self] in self?.enabledListingFilters ?? [] },
                    set: { [weak self] in
                        // version too, like the filters binding
                        // above: a bar left over from before an
                        // in-place source update (same key) must
                        // not write its old-definition selection
                        // into the new version's page
                        guard let self,
                              self.currentSource?.key == source.key,
                              self.currentSource?.version == source.version
                        else { return }
                        // clean against the known definition on
                        // the way in: a stale editor sheet (the
                        // definition changed under it) must not
                        // write a ghost/default entry the bar
                        // then cannot show or clear
                        let incoming = $0
                        let applied = self.listingFilterDefinitions.map { definitions in
                            self.prunedFilters(incoming, against: definitions, scene: .listing)
                        } ?? incoming
                        let unchanged = applied == self.enabledListingFilters
                        // log every write (reset = empty) with
                        // the full context — source, listing and
                        // the actual filter values, matching the
                        // [Listing] request lines — so a tap that
                        // never reloads is traceable to the exact
                        // page and selection it happened on
                        let listingIndex = self.listingSelection
                            - (source.features.providesHome ? 1 : 0)
                        let listing = self.listings[safe: listingIndex]
                        LogManager.logger.info(
                            "[Listing] filter write source=\(source.key) v\(source.version)"
                                + " listing=\(listing.map { "\($0.id)/\($0.name)" } ?? "none")"
                                + " selection=\(self.listingSelection)"
                                + " filters=\(SourceHomeContentView.describeFilters(applied))"
                                + " applied=\(applied.count) unchanged=\(unchanged)"
                        )
                        self.enabledListingFilters = applied
                        self.sourceController?.listingFilters = applied
                        self.refreshListingFilterBar()
                        if unchanged {
                            // tapping 最新/reset while already
                            // on the default writes the same
                            // selection, so no onChange fires
                            // downstream; force the reload
                            // explicitly: clear to the default
                            // listing and fetch it again (glak)
                            self.sourceController?.reloadListingFilters()
                        }
                    }
                ),
                filtersEmpty: Binding(get: { false }, set: { _ in }),
                lockedFilterValue: scopeConstraint,
                onLoadError: { [weak self] failed in
                    guard let self,
                          self.currentSource?.key == source.key,
                          self.currentSource?.version == source.version
                    else { return }
                    self.listingFilterLoadFailed = failed
                    self.updateListingFilterBar()
                }
            )
            // version in the identity too: an in-place update
            // must rebuild the bar's state, not reuse the old
            // version's under the same key
            .id("\(source.key)@\(source.version)")
        )
    }

    private func refreshListingFilterBar() {
        if let currentSource {
            listingFilterHostingController?.rootView =
                listingFilterBarView(source: currentSource)
        } else {
            listingFilterHostingController?.rootView = AnyView(EmptyView())
        }
        updateListingFilterBar()
    }

    /// Width the top row / search row can actually use:
    /// safe-area width minus the 16pt insets both rows keep
    private var rowAvailableWidth: CGFloat {
        // viewIfLoaded: a width query must never force the
        // view to load; 0 means "unknown yet, don't cap",
        // and viewWillLayoutSubviews recomputes once laid out
        guard let view = viewIfLoaded else { return 0 }
        let safeWidth = view.safeAreaLayoutGuide.layoutFrame.width
        let width = safeWidth > 0 ? safeWidth : view.bounds.width
        return max(0, width - 32)
    }

    /// Cap the listing filter bar to what the top row can
    /// spare: its natural width (up to 290) on an iPhone row
    /// already carrying the source capsule and four circle
    /// buttons crushed the capsule and overflowed the row.
    /// Reserve a readable source capsule, the visible circle
    /// buttons, stack spacing, and the search pill's minimum
    /// when it shares the row (iPad); the filter buttons
    /// scroll inside whatever remains, at least one button
    /// wide so the entry never disappears entirely
    private func cappedListingFilterWidth(desired: CGFloat) -> CGFloat {
        guard desired > 0 else { return 0 }
        let available = rowAvailableWidth
        guard available > 0 else { return desired }
        let circles = [
            migrateButton, addButton, importButton,
            settingsButton, listingButton
        ].filter { !$0.isHidden }.count
        // arranged items: source, spacer, circles, filter bar
        var reserved: CGFloat = 92 + CGFloat(circles) * 40
        var gaps = circles + 2
        if UIDevice.current.userInterfaceIdiom == .pad, !searchPillOnSecondRow {
            reserved += 140
            gaps += 1
        }
        reserved += CGFloat(gaps) * topRow.spacing
        return min(desired, max(40, available - reserved))
    }

    private func updateListingFilterBar() {
        let desired = listingFilterLoadFailed && listingFilterDefinitions == nil
            ? SearchFilterHeaderView.errorWidth
            : FilterHeaderView.barWidth(filters: listingFilterDefinitions)
        let width = cappedListingFilterWidth(desired: desired)
        // guarded: viewWillLayoutSubviews re-runs this every
        // layout pass, and rewriting the same constant would
        // schedule another one forever
        if let constraint = listingFilterWidthConstraint,
           abs(constraint.constant - width) > 0.5 {
            constraint.constant = width
            listingFilterHostingController?.view.invalidateIntrinsicContentSize()
        }
        listingFilterHostingController?.view.isHidden =
            !listingFiltersVisible || width == 0
        // the row may now need the search pill on its own row
        if viewIfLoaded != nil {
            layoutTopBarForWidth(view.bounds.width)
        }
    }

    // MARK: Ghost filter cleanup
    //
    // A saved/preserved selection outlives the definition it
    // was made against; FilterHeaderView.prunedFilters holds
    // the shared rules every host cleans by. Whenever a
    // definition lands, drop (or trim) every enabled entry
    // it cannot account for.
    private func prunedFilters(
        _ enabled: [FilterValue],
        against definitions: [AidokuRunner.Filter],
        scene: FilterScene = .search
    ) -> [FilterValue] {
        FilterHeaderView.prunedFilters(enabled, against: definitions, scene: scene)
    }

    /// Listing selection is session-only, but a refreshed
    /// definition can still ghost it; only push to the page
    /// when something actually dropped, so a definition
    /// landing unchanged does not reload the listing.
    /// Returns whether the selection changed (that push
    /// already reloads, so callers need no second reload)
    @discardableResult
    private func pruneListingFilters(against definitions: [AidokuRunner.Filter]) -> Bool {
        let pruned = prunedFilters(enabledListingFilters, against: definitions, scene: .listing)
        guard pruned != enabledListingFilters else { return false }
        enabledListingFilters = pruned
        sourceController?.listingFilters = pruned
        return true
    }

    /// Search selection is persisted, so the pruned result is
    /// written back — otherwise the ghost returns next open
    private func pruneSearchFilters(against definitions: [AidokuRunner.Filter]) {
        let pruned = prunedFilters(enabledSearchFilters, against: definitions)
        guard pruned != enabledSearchFilters else { return }
        enabledSearchFilters = pruned
        searchResultsController?.enabledFilters = pruned
        saveSearchFilters()
    }

    /// A filter definition landed or changed (prefetch,
    /// the bar's own load, a cache warmed elsewhere):
    /// prune the selection against it, re-render the bar
    /// (the definitions reach the header through a plain
    /// closure binding SwiftUI does not observe, so without
    /// a new rootView the buttons never appear), and — when
    /// a filtered listing is already showing and the prune
    /// did not already reload it — reload that listing:
    /// its grid may have been fetched before this
    /// definition existed, marker-only with no scope
    /// constraint and no default normalization, while the
    /// menu now shows the lock the request never sent.
    /// Home and ranking listings never carry the filters,
    /// so they need no reload; entering a listing reads
    /// the new definition then
    private func applyListingDefinitions(_ definitions: [AidokuRunner.Filter]) {
        let previous = listingFilterDefinitions
        listingFilterDefinitions = definitions
        listingFilterLoadFailed = false
        let prunedChanged = pruneListingFilters(against: definitions)
        refreshListingFilterBar()
        guard previous != definitions, !prunedChanged,
              !enabledListingFilters.isEmpty,
              let currentSource,
              !currentSource.features.providesHome || listingSelection != 0
        else { return }
        let listingIndex = listingSelection
            - (currentSource.features.providesHome ? 1 : 0)
        guard let listing = listings[safe: listingIndex],
              !SourceHomeContentView.isRankingListing(listing)
        else { return }
        sourceController?.reloadListingFilters()
    }

    private func applyTint(_ color: UIColor?, animated: Bool = true) {
        guard let color else { return }
        lastTintColor = color
        let isDark = traitCollection.userInterfaceStyle == .dark
        // darken in dark mode, lighten in light mode, so text stays
        // readable over the cover-derived background
        let target: UIColor = isDark ? .black : .white
        // whole page one tone: stronger than the old hero-only
        // wash, deepening slightly toward the bottom; fractions
        // keep label/secondaryLabel text readable in both modes
        let top = color.blended(with: target, fraction: isDark ? 0.45 : 0.72)
        let bottom = color.blended(with: target, fraction: isDark ? 0.62 : 0.82)
        setTintGradientColor(top, bottom: bottom, animated: animated)
    }

    private func setTintGradientColor(_ color: UIColor?, bottom: UIColor? = nil, animated: Bool = true) {
        // resolved, not the dynamic color itself: cgColor
        // snapshots whichever appearance is current, and
        // before the window's traits settle that can be the
        // dark variant on a light-mode cold start
        let top = color
            ?? UIColor.systemBackground.resolvedColor(with: traitCollection)
        let colors = [top.cgColor, (bottom ?? top).cgColor]
        if animated {
            let animation = CABasicAnimation(keyPath: "colors")
            animation.fromValue = tintGradient.colors
            animation.toValue = colors
            animation.duration = 0.45
            tintGradient.add(animation, forKey: "colors")
        } else {
            // an unanimated update (tint tracking a swipe
            // frame by frame) must also drop a fade still in
            // flight, or the presentation keeps following the
            // old animation and then snaps to the model color
            tintGradient.removeAnimation(forKey: "colors")
        }
        tintGradient.colors = colors
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle {
            // recompute the cover tint for the new appearance right
            // away instead of dropping to system background until
            // the carousel next reports
            if let lastTintColor {
                applyTint(lastTintColor, animated: false)
            } else {
                setTintGradientColor(nil, animated: false)
            }
        }
    }

    // MARK: Top bar menus
    private func updateTopBar() {
        if let currentSource {
            sourceButton.setTitle(currentSource.name, for: .normal)
            if let info = sources.first(where: { $0.sourceId == currentSource.key }),
               let iconUrl = info.iconUrl,
               // updateTopBar runs on every source-list refresh;
               // only fetch when the icon actually changed
               requestedIconSourceKey != currentSource.key || requestedIconUrl != iconUrl {
                requestedIconSourceKey = currentSource.key
                requestedIconUrl = iconUrl
                let sourceKey = currentSource.key
                Task { @MainActor in
                    if let image = try? await ImagePipeline.shared.image(for: iconUrl) {
                        // a slow load must not land on another source
                        guard self.currentSource?.key == sourceKey else { return }
                        sourceButton.setImage(
                            image.sourceIcon(size: 22),
                            for: .normal
                        )
                    } else if self.currentSource?.key == sourceKey,
                              self.requestedIconUrl == iconUrl {
                        // a failed load stays retryable on the
                        // next top-bar refresh instead of leaving
                        // the placeholder up for the whole session
                        // on this source
                        self.requestedIconSourceKey = nil
                        self.requestedIconUrl = nil
                    }
                }
            }
        }
        if currentSource == nil {
            sourceButton.setTitle(NSLocalizedString("BROWSE"), for: .normal)
            sourceButton.setImage(Self.placeholderSourceIcon(), for: .normal)
            settingsButton.menu = nil
        }
        updateListingMenu()
        refreshSourceList()
    }

    private func menuIcon(for info: SourceInfo) -> UIImage {
        // key by icon URL, not source id: a source update can
        // change its icon, and the old one must not stick
        guard let iconUrl = info.iconUrl else {
            return Self.placeholderSourceIcon(size: 20)
        }
        let key = iconUrl.absoluteString
        if let cached = menuIconCache[key] {
            return cached
        }
        if !menuIconRequested.contains(key) {
            menuIconRequested.insert(key)
            Task { @MainActor in
                // a failed load must stay retryable next open,
                // and a source deleted mid-load must not
                // re-cache its icon
                defer { menuIconRequested.remove(key) }
                if let image = try? await ImagePipeline.shared.image(for: iconUrl),
                   sources.contains(where: { $0.sourceId == info.sourceId }) {
                    menuIconCache[key] = image.sourceIcon(size: 20)
                    // refresh so the loaded icon appears in the list
                    refreshSourceList()
                }
            }
        }
        return Self.placeholderSourceIcon(size: 20)
    }

    /// Rebuild the source menu when anything it shows has
    /// changed (source set, current source, update dots, an
    /// icon landing late); a no-change refresh must not
    /// replace the menu under an open one
    private func refreshSourceList() {
        let snapshot = sources.map {
            "\($0.sourceId)|\($0.name)|\($0.version)|\($0.disabled)"
                + "|\(updateSourceIds.contains($0.sourceId))"
                // the URL itself, not only whether it loaded:
                // an icon change at the same version, with the
                // new icon already cached, must still rebuild
                + "|\($0.iconUrl?.absoluteString ?? "")"
                + "|\($0.iconUrl.map { menuIconCache[$0.absoluteString] != nil } ?? false)"
        }.joined(separator: ";") + "#\(currentSource?.key ?? "")"
        guard snapshot != sourceMenuSnapshot else { return }
        sourceMenuSnapshot = snapshot
        sourceButton.menu = makeSourceMenu()
    }

    /// The source list as the original plain system
    /// UIMenu: tap a row to switch, real source icons,
    /// checkmark on the current source, disabled sources
    /// greyed, 资源 in its own group at the bottom.
    /// Deleting a source is not here — UIMenu has no
    /// per-item long-press, and the nested-menu attempt
    /// broke switching and lost the icons (glak's device
    /// check) — it lives at the bottom of source settings.
    private func makeSourceMenu() -> UIMenu {
        // one row per source id, first wins: a duplicate entry
        // (pinned + installed overlap slipping through a racing
        // reload) would otherwise mark two rows current
        var seen = Set<String>()
        let uniqueSources = sources.filter { seen.insert($0.sourceId).inserted }
        let currentSourceId = currentSource?.key
        var children: [UIMenuElement] = uniqueSources.map { info in
            var title = "\(info.name) v\(info.version)"
            if updateSourceIds.contains(info.sourceId) {
                title += " •"
            }
            return UIAction(
                title: title,
                image: menuIcon(for: info),
                attributes: info.disabled ? .disabled : [],
                state: info.sourceId == currentSourceId ? .on : .off
            ) { [weak self] _ in
                // judge by the list as it is NOW, not the
                // row as captured when the menu was built:
                // a source disabled or deleted elsewhere
                // while the menu sat open must not switch
                guard let self,
                      let current = self.sources.first(
                          where: { $0.sourceId == info.sourceId }
                      ),
                      !current.disabled
                else { return }
                self.selectSource(id: info.sourceId)
            }
        }
        // 资源 in its own inline group at the bottom, as in
        // the original menu
        children.append(UIMenu(title: "", options: .displayInline, children: [
            UIAction(
                title: NSLocalizedString("资源"),
                image: UIImage(systemName: "plus.square")
            ) { [weak self] _ in
                self?.openAddSourcePage()
            }
        ]))
        return UIMenu(children: children)
    }

    private static func placeholderSourceIcon(size: CGFloat = 22) -> UIImage {
        let symbol = UIImage(
            systemName: "books.vertical.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.55, weight: .medium)
        )?.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            UIColor.tertiarySystemFill.setFill()
            UIBezierPath(
                roundedRect: CGRect(x: 0, y: 0, width: size, height: size),
                cornerRadius: size * 0.28
            ).fill()
            if let symbol {
                symbol.draw(in: CGRect(
                    x: (size - symbol.size.width) / 2,
                    y: (size - symbol.size.height) / 2,
                    width: symbol.size.width,
                    height: symbol.size.height
                ))
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    private func updateListingMenu() {
        guard let currentSource else {
            listingButton.menu = nil
            listingButton.isEnabled = false
            return
        }
        let options: [String] = if currentSource.features.providesHome {
            [NSLocalizedString("HOME")] + listings.map { $0.name }
        } else {
            listings.map { $0.name }
        }
        // listings named "大类·子类" collapse into a submenu per
        // 大类 (first-appearance order); plain names (主页/更新/
        // 日排行…) stay top-level. Offsets are captured verbatim
        // from the enumerated options — providesHome puts 主页 at
        // offset 0 — so grouping never shifts selectListing's index
        enum ListingMenuNode {
            case plain(offset: Int, name: String)
            case group(category: String)
        }
        // a plain listing whose name is also a 大类 (源同时给
        // "同人志" 和 "同人志·汉化"…) merges into that group:
        // top level keeps only the arrow row, the plain listing
        // becomes the submenu's first item 「全部」
        var categories: Set<String> = []
        for name in options {
            if let separator = name.firstIndex(of: "·") {
                let category = String(name[..<separator])
                    .trimmingCharacters(in: .whitespaces)
                let subclass = String(name[name.index(after: separator)...])
                    .trimmingCharacters(in: .whitespaces)
                if !category.isEmpty && !subclass.isEmpty {
                    categories.insert(category)
                }
            }
        }
        var nodes: [ListingMenuNode] = []
        var groupItems: [String: [(offset: Int, name: String)]] = [:]
        var groupNodes: Set<String> = []
        func ensureGroupNode(_ category: String) {
            if !groupNodes.contains(category) {
                groupNodes.insert(category)
                nodes.append(.group(category: category))
            }
        }
        for (offset, name) in options.enumerated() {
            if let separator = name.firstIndex(of: "·") {
                let category = String(name[..<separator])
                    .trimmingCharacters(in: .whitespaces)
                let subclass = String(name[name.index(after: separator)...])
                    .trimmingCharacters(in: .whitespaces)
                if !category.isEmpty && !subclass.isEmpty {
                    ensureGroupNode(category)
                    groupItems[category, default: []].append((offset: offset, name: subclass))
                    continue
                }
            }
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if categories.contains(trimmed) {
                ensureGroupNode(trimmed)
                // 「全部」 always first, wherever the plain
                // listing sits relative to its subclasses
                groupItems[trimmed, default: []].insert((offset: offset, name: "全部"), at: 0)
                continue
            }
            nodes.append(.plain(offset: offset, name: name))
        }
        let selection = listingSelection
        let sourceKey = currentSource.key
        // identity behind each offset, judged again at tap
        // time: listings can reload under an open menu
        // (source update, refresh), and a captured offset
        // alone would then select whatever listing moved
        // into that slot instead of the row tapped
        let optionIdentities: [String] = options.indices.map { offset in
            let listingIndex = offset - (currentSource.features.providesHome ? 1 : 0)
            guard let listing = listings[safe: listingIndex] else { return "home" }
            return "\(listing.id)|\(listing.name)"
        }
        // a closure with weak self, not a nested func:
        // the menu is retained by a button this controller
        // owns, so capturing self strongly would cycle
        let selectListing: (Int) -> Void = { [weak self] offset in
            guard let self,
                  let currentSource = self.currentSource,
                  currentSource.key == sourceKey
            else { return }
            let listingIndex = offset - (currentSource.features.providesHome ? 1 : 0)
            let identity = self.listings[safe: listingIndex]
                .map { "\($0.id)|\($0.name)" } ?? "home"
            guard optionIdentities[safe: offset] == identity else {
                // the list moved under the menu: rebuild it
                // rather than select a listing never tapped
                self.updateListingMenu()
                return
            }
            self.sourceController?.selectListing(offset)
        }
        listingButton.menu = UIMenu(children: nodes.map { node -> UIMenuElement in
            switch node {
                case let .plain(offset, name):
                    return UIAction(
                        title: name,
                        state: offset == selection ? .on : .off
                    ) { _ in
                        selectListing(offset)
                    }
                case let .group(category):
                    let items = groupItems[category] ?? []
                    // the 大类 row shows the current 子类 as its
                    // subtitle when the selection lives in this group
                    let selectedSubclass = items.first { $0.offset == selection }?.name
                    return UIMenu(
                        title: category,
                        subtitle: selectedSubclass,
                        children: items.map { item in
                            UIAction(
                                title: item.name,
                                state: item.offset == selection ? .on : .off
                            ) { _ in
                                selectListing(item.offset)
                            }
                        }
                    )
            }
        })
        listingButton.isEnabled = !options.isEmpty
    }

    private func checkUpdateCount() {
        let updateCount = viewModel.updatesSources.count
        AppSettings.browse.updateCount.set(updateCount)
        let tabBarItem = tabBarController?.tabBar.items?.first(
            where: { $0.title == NSLocalizedString("BROWSE") }
        )
        tabBarItem?.badgeValue = updateCount > 0 ? String(updateCount) : nil
        NotificationCenter.default.post(name: .browseUpdateCountChanged, object: updateCount)
    }

    // MARK: Actions
    @objc private func openMigrateSourcePage() {
        let viewController = SwiftUINavigationViewController(rootView: MigrateSourcesView())
        viewController.modalPresentationStyle = .pageSheet
        present(viewController, animated: true)
    }

    @objc private func openAddSourcePage() {
        let path = NavigationCoordinator(rootViewController: self)
        let hostingController = UIHostingController(
            rootView: AddSourceView(externalSources: viewModel.unfilteredExternalSources)
                .ignoresSafeArea()
                .environmentObject(path)
        )
        path.rootViewController = hostingController
        hostingController.modalPresentationStyle = .pageSheet
        present(hostingController, animated: true)
    }

    @objc private func openLocalImport() {
        sourceController?.presentLocalImport()
    }

    @objc private func openAggregateSearch() {
        let viewController = AggregateSearchViewController()
        navigationController?.pushViewController(viewController, animated: true)
    }

    // MARK: Current-source search overlay
    @objc private func openCurrentSourceSearch() {
        guard let currentSource, searchOverlay == nil else { return }

        // restore this source's saved filter selection, same store
        // the source page uses
        if let data: Data = SettingsStore.shared.get(key: "\(currentSource.key).filters"),
           let decoded = try? JSONDecoder().decode([FilterValue].self, from: data) {
            enabledSearchFilters = decoded
        } else {
            enabledSearchFilters = []
        }
        searchFilters = SearchFilterCache.cached(for: currentSource)
        searchFilterLoadFailed = false
        // clean the restored selection against the definition
        // it will be sent with, before the results page sees
        // it; a definition landing later prunes again then
        if let searchFilters {
            pruneSearchFilters(against: searchFilters)
        }
        searchText = ""

        let overlay = UIView()
        overlay.backgroundColor = .systemBackground
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)

        let cancelButton = UIButton(type: .system)
        cancelButton.setImage(UIImage(systemName: "xmark"), for: .normal)
        cancelButton.tintColor = .label
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.addTarget(self, action: #selector(closeCurrentSourceSearch), for: .touchUpInside)
        overlay.addSubview(cancelButton)

        let field = UITextField()
        field.placeholder = NSLocalizedString("SEARCH")
        field.borderStyle = .none
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.delegate = self
        field.addTarget(self, action: #selector(searchFieldChanged(_:)), for: .editingChanged)
        field.translatesAutoresizingMaskIntoConstraints = false
        let fieldBackground = glassBackground(cornerRadius: 23)
        fieldBackground.isUserInteractionEnabled = false
        overlay.addSubview(fieldBackground)
        overlay.addSubview(field)
        searchField = field

        let filterHeader = UIHostingController(rootView: searchFilterHeaderView(source: currentSource))
        filterHeader.view.backgroundColor = .clear
        // clipped for the same reason as the listing filter
        // bar: buttons scrolled out of the capped width must
        // not draw over the search field
        filterHeader.view.clipsToBounds = true
        filterHeader.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(filterHeader)
        overlay.addSubview(filterHeader.view)
        filterHeader.didMove(toParent: self)
        searchFilterHostingController = filterHeader

        let results = SourceSearchViewController(source: currentSource)
        results.viewModel.requiresQuery = true
        results.enabledFilters = enabledSearchFilters
        searchResultsController = results
        addChild(results)
        results.view.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(results.view)
        results.didMove(toParent: self)
        results.onAppear()

        // blank state: recent searches instead of an empty page;
        // hidden as soon as a query is typed
        let history = UIHostingController(rootView: searchHistoryView())
        history.view.backgroundColor = .clear
        history.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(history)
        overlay.addSubview(history.view)
        history.didMove(toParent: self)
        searchHistoryHostingController = history

        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            cancelButton.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 8),
            cancelButton.leadingAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            cancelButton.widthAnchor.constraint(equalToConstant: 44),
            cancelButton.heightAnchor.constraint(equalToConstant: 44),

            fieldBackground.topAnchor.constraint(equalTo: cancelButton.topAnchor),
            fieldBackground.heightAnchor.constraint(equalToConstant: 44),
            fieldBackground.leadingAnchor.constraint(equalTo: cancelButton.trailingAnchor, constant: 10),

            field.topAnchor.constraint(equalTo: fieldBackground.topAnchor),
            field.bottomAnchor.constraint(equalTo: fieldBackground.bottomAnchor),
            field.leadingAnchor.constraint(equalTo: fieldBackground.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: fieldBackground.trailingAnchor, constant: -16),

            // filter buttons at the top-right, in the same row
            // as the search field — no row under it (glak); the
            // field gives up the width they take
            filterHeader.view.centerYAnchor.constraint(equalTo: fieldBackground.centerYAnchor),
            filterHeader.view.trailingAnchor.constraint(
                equalTo: overlay.safeAreaLayoutGuide.trailingAnchor, constant: -16
            ),
            filterHeader.view.heightAnchor.constraint(equalToConstant: 44),

            results.view.topAnchor.constraint(equalTo: fieldBackground.bottomAnchor, constant: 6),
            results.view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            results.view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),

            history.view.topAnchor.constraint(equalTo: fieldBackground.bottomAnchor, constant: 6),
            history.view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            history.view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            // bottom tracks the results view, so the keyboard
            // constraint below moves both together
            history.view.bottomAnchor.constraint(equalTo: results.view.bottomAnchor)
        ])
        // the search field keeps a usable minimum width;
        // the (scrollable) filter bar is what gives way when
        // a source defines many filters on a narrow iPhone —
        // at its natural 290pt it left the field a few
        // points wide. updateSearchFilterBarLayout caps the
        // bar to the same arithmetic; these priorities are
        // the backstop if the row still cannot fit
        let fieldMinWidth = fieldBackground.widthAnchor
            .constraint(greaterThanOrEqualToConstant: 140)
        fieldMinWidth.priority = UILayoutPriority(999)
        fieldMinWidth.isActive = true
        let filterWidth = filterHeader.view.widthAnchor.constraint(
            equalToConstant: FilterHeaderView.barWidth(filters: searchFilters)
        )
        filterWidth.priority = .defaultHigh
        let fieldToFilter = fieldBackground.trailingAnchor.constraint(
            equalTo: filterHeader.view.leadingAnchor, constant: -10
        )
        let fieldToOverlay = fieldBackground.trailingAnchor.constraint(
            equalTo: overlay.safeAreaLayoutGuide.trailingAnchor, constant: -16
        )
        searchFilterWidthConstraint = filterWidth
        searchFieldTrailingToFilter = fieldToFilter
        searchFieldTrailingToOverlay = fieldToOverlay
        filterWidth.isActive = true
        updateSearchFilterBarLayout()
        // bottom follows the keyboard (see keyboardWillChangeFrame)
        searchResultsBottomConstraint = results.view.bottomAnchor.constraint(equalTo: overlay.bottomAnchor)
        searchResultsBottomConstraint?.isActive = true

        overlay.alpha = 0
        searchOverlay = overlay
        // the floating capsule would cover the results' last row
        (tabBarController as? TabBarController)?.setTabCapsuleSuppressed(true)
        UIView.animate(withDuration: 0.2) {
            overlay.alpha = 1
        }
        field.becomeFirstResponder()
    }

    private var searchFilterHostingController: UIHostingController<SearchFilterHeaderView>?

    private func searchFilterHeaderView(source: AidokuRunner.Source) -> SearchFilterHeaderView {
        SearchFilterHeaderView(
            source: source,
            filters: Binding(
                get: { [weak self] in self?.searchFilters },
                set: { [weak self] in
                    // a slow filter load for a previous source must
                    // not land in this source's overlay
                    guard let self,
                          self.currentSource?.key == source.key,
                          self.currentSource?.version == source.version
                    else { return }
                    self.searchFilters = $0
                    if let definitions = $0 {
                        self.searchFilterLoadFailed = false
                        self.pruneSearchFilters(against: definitions)
                    }
                    // new rootView so the header re-reads the
                    // definition through its binding; width
                    // alone leaves it showing the loading state
                    self.refreshSearchFilterHeader()
                }
            ),
            search: Binding(
                get: { [weak self] in self?.searchText ?? "" },
                set: { [weak self] in
                    // same stale-source guard as the filters
                    // binding above: a write landing after the
                    // source changed must not drive the new
                    // source's overlay (or save under its key)
                    guard let self,
                          self.currentSource?.key == source.key,
                          self.currentSource?.version == source.version
                    else { return }
                    self.searchText = $0
                    self.searchField?.text = $0
                    self.updateSearchHistoryVisibility()
                    self.searchResultsController?.searchText = $0
                    self.searchResultsController?.viewModel.loadManga(
                        searchText: $0,
                        filters: self.enabledSearchFilters,
                        force: true
                    )
                }
            ),
            enabledFilters: Binding(
                get: { [weak self] in self?.enabledSearchFilters ?? [] },
                set: { [weak self] in
                    guard let self,
                          self.currentSource?.key == source.key,
                          self.currentSource?.version == source.version
                    else { return }
                    // same write-side cleanup as the listing
                    // bar: never persist or send an entry the
                    // known definition cannot account for
                    let incoming = $0
                    let applied = self.searchFilters.map { definitions in
                        self.prunedFilters(incoming, against: definitions)
                    } ?? incoming
                    self.enabledSearchFilters = applied
                    self.searchResultsController?.enabledFilters = applied
                    self.saveSearchFilters()
                    self.refreshSearchFilterHeader()
                }
            ),
            filtersEmpty: Binding(get: { false }, set: { _ in }),
            onLoadError: { [weak self] failed in
                guard let self,
                      self.currentSource?.key == source.key,
                      self.currentSource?.version == source.version
                else { return }
                self.searchFilterLoadFailed = failed
                self.updateSearchFilterBarLayout()
            }
        ) { [weak self] in
            guard let self, let currentSource = self.currentSource,
                  currentSource.key == source.key,
                  currentSource.version == source.version else { return }
            let sheet = FilterListSheetView(
                sourceKey: currentSource.key,
                filters: self.searchFilters ?? [],
                search: Binding(
                    get: { [weak self] in self?.searchText ?? "" },
                    set: { [weak self] in
                        guard let self,
                              self.currentSource?.key == source.key,
                              self.currentSource?.version == source.version
                        else { return }
                        // applying a saved search writes search first,
                        // then enabledFilters (FilterListSheetView
                        // onDisappear). Sync the field and the results
                        // page now, but don't load yet: the
                        // enabledFilters write right after triggers
                        // the single reload, with the new query and
                        // the new filters together. Syncing only
                        // self.searchText left the results page on
                        // the old query, so it re-searched the old
                        // word with the saved filters
                        self.searchText = $0
                        self.searchField?.text = $0
                        self.searchResultsController?.searchText = $0
                        self.updateSearchHistoryVisibility()
                    }
                ),
                enabledFilters: Binding(
                    get: { [weak self] in self?.enabledSearchFilters ?? [] },
                    set: { [weak self] in
                        guard let self,
                              self.currentSource?.key == source.key,
                              self.currentSource?.version == source.version
                        else { return }
                        // a saved search can carry entries the
                        // current definition no longer offers;
                        // prune before they reach the results
                        // page or the persisted selection
                        let incoming = $0
                        let applied = self.searchFilters.map { definitions in
                            self.prunedFilters(incoming, against: definitions)
                        } ?? incoming
                        let filtersChanged = applied != self.enabledSearchFilters
                        self.enabledSearchFilters = applied
                        // didSet on the results page reloads with its
                        // (now synced) searchText when filters change
                        self.searchResultsController?.enabledFilters = applied
                        self.saveSearchFilters()
                        self.refreshSearchFilterHeader()
                        if !filtersChanged {
                            // saved search with unchanged filters: the
                            // didSet above skipped its reload, but the
                            // query may have changed — load explicitly
                            self.searchResultsController?.viewModel.loadManga(
                                searchText: self.searchText,
                                filters: applied,
                                force: true
                            )
                        }
                    }
                )
            )
            self.present(UIHostingController(rootView: sheet), animated: true)
        }
    }

    private func refreshSearchFilterHeader() {
        guard let currentSource else { return }
        searchFilterHostingController?.rootView = searchFilterHeaderView(source: currentSource)
        updateSearchFilterBarLayout()
    }

    private func updateSearchFilterBarLayout() {
        // a failed definition shows the header's error label
        // instead of buttons; reserve its width (the field
        // gives it up below) rather than the zero width a
        // missing definition would otherwise leave it
        let desired = searchFilterLoadFailed && searchFilters == nil
            ? SearchFilterHeaderView.errorWidth
            : FilterHeaderView.barWidth(filters: searchFilters)
        // cap to what the row can spare after the cancel
        // button, both 10pt gaps, and the search field's
        // 140pt minimum; extra filter buttons scroll inside
        // the capped bar instead of crushing the field
        let available = rowAvailableWidth
        let width = desired == 0 || available == 0
            ? desired
            : min(desired, max(40, available - 44 - 10 - 140 - 10))
        // guarded like the listing bar: this re-runs from
        // viewWillLayoutSubviews while the overlay is open
        if let constraint = searchFilterWidthConstraint,
           abs(constraint.constant - width) > 0.5 {
            constraint.constant = width
            searchFilterHostingController?.view.invalidateIntrinsicContentSize()
        }
        // the field only gives up width once buttons exist
        searchFieldTrailingToFilter?.isActive = width > 0
        searchFieldTrailingToOverlay?.isActive = width == 0
    }

    private func saveSearchFilters() {
        guard let currentSource, !AppSettings.general.incognitoMode.get() else { return }
        if let data = try? JSONEncoder().encode(enabledSearchFilters) {
            SettingsStore.shared.set(key: "\(currentSource.id).filters", value: data)
        }
    }

    private func searchHistoryView() -> AnyView {
        AnyView(
            SearchHistoryView { [weak self] query in
                guard let self else { return }
                self.searchText = query
                self.searchField?.text = query
                self.searchResultsController?.searchText = query
                SearchHistoryStore.record(query)
                self.updateSearchHistoryVisibility()
                self.searchResultsController?.viewModel.loadManga(
                    searchText: query,
                    filters: self.enabledSearchFilters,
                    force: true
                )
            }
            .id(searchHistoryReloadToken)
        )
    }

    private func updateSearchHistoryVisibility() {
        guard let history = searchHistoryHostingController else { return }
        let show = searchText.isEmpty
        if show && history.view.isHidden {
            // reload: entries may have been recorded since the
            // overlay opened (e.g. the query just searched, then
            // cleared). Bumping the token changes the view's
            // identity so its @State snapshot is re-read from the
            // store instead of surviving the rootView swap
            searchHistoryReloadToken += 1
            history.rootView = searchHistoryView()
        }
        history.view.isHidden = !show
    }

    @objc private func searchFieldChanged(_ field: UITextField) {
        searchText = field.text ?? ""
        updateSearchHistoryVisibility()
        searchResultsController?.searchText = searchText
        searchResultsController?.viewModel.loadManga(
            searchText: searchText,
            filters: enabledSearchFilters,
            delay: true
        )
    }

    @objc private func closeCurrentSourceSearch() {
        guard let overlay = searchOverlay, !isClosingSearchOverlay else { return }
        isClosingSearchOverlay = true
        searchField?.resignFirstResponder()
        UIView.animate(withDuration: 0.2) {
            overlay.alpha = 0
        } completion: { _ in
            // only clear the shared state if this overlay is
            // still the current one; a newer overlay opened
            // meanwhile owns those references now
            guard self.searchOverlay === overlay else {
                self.isClosingSearchOverlay = false
                return
            }
            self.isClosingSearchOverlay = false
            self.searchResultsController?.willMove(toParent: nil)
            self.searchResultsController?.view.removeFromSuperview()
            self.searchResultsController?.removeFromParent()
            self.searchResultsController = nil
            self.searchFilterHostingController?.willMove(toParent: nil)
            self.searchFilterHostingController?.view.removeFromSuperview()
            self.searchFilterHostingController?.removeFromParent()
            self.searchFilterHostingController = nil
            self.searchHistoryHostingController?.willMove(toParent: nil)
            self.searchHistoryHostingController?.view.removeFromSuperview()
            self.searchHistoryHostingController?.removeFromParent()
            self.searchHistoryHostingController = nil
            overlay.removeFromSuperview()
            self.searchOverlay = nil
            self.searchFilterLoadFailed = false
            self.searchField = nil
            self.searchResultsBottomConstraint = nil
            self.searchFilterWidthConstraint = nil
            self.searchFieldTrailingToFilter = nil
            self.searchFieldTrailingToOverlay = nil
            (self.tabBarController as? TabBarController)?.setTabCapsuleSuppressed(false)
        }
    }
}

extension BrowseHomeViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        SearchHistoryStore.record(searchText)
        searchResultsController?.viewModel.loadManga(
            searchText: searchText,
            filters: enabledSearchFilters,
            force: true
        )
        return true
    }
}

extension UIColor {
    func blended(with other: UIColor, fraction: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * fraction,
            green: g1 + (g2 - g1) * fraction,
            blue: b1 + (b2 - b1) * fraction,
            alpha: 1
        )
    }

}

extension UIImage {
    /// Source avatar for the capsule/menu: square, rounded
    /// corners, aspect-fill (a plain stretched resize looked like
    /// a blurry box), always-original so button tint can't wash
    /// it out in either appearance
    func sourceIcon(size: CGFloat) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        return UIGraphicsImageRenderer(size: rect.size).image { _ in
            UIBezierPath(roundedRect: rect, cornerRadius: size * 0.28).addClip()
            let scale = max(size / self.size.width, size / self.size.height)
            let drawn = CGSize(width: self.size.width * scale, height: self.size.height * scale)
            draw(in: CGRect(
                x: (size - drawn.width) / 2,
                y: (size - drawn.height) / 2,
                width: drawn.width,
                height: drawn.height
            ))
        }.withRenderingMode(.alwaysOriginal)
    }
}

extension Notification.Name {
    static let browseUpdateCountChanged = Self("browseUpdateCountChanged")
}

/// Recent searches for the current-source search overlay's blank
/// state; mirrors the aggregate search history list (same store,
/// swipe to delete, clear all in the header).
struct SearchHistoryView: View {
    let onSelect: (String) -> Void

    @State private var history: [String] = SearchHistoryStore.load()

    var body: some View {
        if history.isEmpty {
            UnavailableView(
                NSLocalizedString("NO_RECENT_SEARCHES"),
                systemImage: "magnifyingglass",
                description: Text(NSLocalizedString("NO_RECENT_SEARCHES_TEXT"))
            )
            .ignoresSafeArea(.all)
        } else {
            List {
                Section {
                    ForEach(history.reversed(), id: \.self) { item in
                        VStack(spacing: 0) {
                            Button {
                                onSelect(item)
                            } label: {
                                HStack {
                                    let imageName = if #available(iOS 18.0, *) {
                                        "clock.arrow.trianglehead.counterclockwise.rotate.90"
                                    } else {
                                        "clock.arrow.circlepath"
                                    }
                                    Image(systemName: imageName)
                                        .foregroundStyle(.tint)
                                        .imageScale(.small)
                                    Text(item)
                                        .lineLimit(1)
                                    Spacer()
                                }
                            }
                            .buttonStyle(ListButtonStyle(tint: false))

                            Divider().padding(.horizontal)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                withAnimation {
                                    history = SearchHistoryStore.remove(item)
                                }
                            } label: {
                                Label(NSLocalizedString("DELETE"), systemImage: "trash")
                            }
                        }
                        .foregroundStyle(.primary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(.zero)
                    }
                } header: {
                    HStack {
                        Text(NSLocalizedString("RECENTLY_SEARCHED"))
                        Spacer()
                        Button(NSLocalizedString("CLEAR")) {
                            SearchHistoryStore.clear()
                            withAnimation {
                                history = []
                            }
                        }
                    }
                    .font(.body)
                    .textCase(nil)
                }
            }
            .scrollBackgroundHiddenPlease()
            .scrollDismissesKeyboardImmediately()
            .listStyle(.grouped)
            .environment(\.defaultMinListRowHeight, 10)
        }
    }
}
