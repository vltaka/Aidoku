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
    // same idea for loadSources: a newer load supersedes an
    // older one still awaiting, so a stale source list (or a
    // stale "pick the first source") can't land last
    private var loadSourcesGeneration = 0
    private var listings: [AidokuRunner.Listing] = []
    private var listingSelection: Int = 0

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
    // source list popover while it is on screen, so a late
    // icon load can refresh its rows in place
    private weak var sourceListController: SourceListViewController?

    // search overlay (current source, in-page)
    private var searchOverlay: UIView?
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
        guard listings[safe: listingIndex] != nil else { return false }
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
        // tap opens the source list (system-menu look);
        // long-pressing a source row in it offers 删除 for
        // that source only (glak). A real UIMenu cannot do
        // per-item long-press, so the list is a popover
        // styled like the menu it replaces
        sourceButton.addTarget(self, action: #selector(openSourceList), for: .touchUpInside)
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
        // warm every source's search filter definition in the
        // background (disk-cached, fresh ones skipped) so the
        // filter buttons are instant whichever source search
        // opens on — not only after switching to it
        SearchFilterCache.prefetchAll(sources: usable.compactMap {
            SourceManager.shared.store.source(for: $0.sourceId)
        })
        emptyLabel.isHidden = !usable.isEmpty
        guard !usable.isEmpty else {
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
            updateTopBar()
            await viewModel.loadExternalSources()
            guard generation == loadSourcesGeneration else { return }
            viewModel.loadUpdates()
            updateSourceIds = Set(viewModel.updatesSources.map { $0.sourceId })
            checkUpdateCount()
            updateTopBar()
            return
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

        // external lists (for update badges) load after first paint
        await viewModel.loadExternalSources()
        guard generation == loadSourcesGeneration else { return }
        viewModel.loadUpdates()
        updateSourceIds = Set(viewModel.updatesSources.map { $0.sourceId })
        checkUpdateCount()
        updateTopBar()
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

    private func setCurrentSource(_ source: AidokuRunner.Source?) {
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
        listingSelection = 0
        enabledListingFilters = []
        listingFilterLoadFailed = false
        listingFilterDefinitions = source.flatMap { SearchFilterCache.cached(for: $0) }
        refreshListingFilterBar()
        // don't keep the previous source's tint/icon while the new
        // source loads
        setTintGradientColor(nil)
        lastTintColor = nil
        requestedIconSourceKey = nil
        requestedIconUrl = nil
        sourceButton.setImage(Self.placeholderSourceIcon(), for: .normal)
        guard let source else { return }

        // warm the search filter cache so opening search does
        // not wait on the source fetching its filter definition
        // selected source: fetch now at user priority (before
        // home content queues on the source's serial queue)
        // and apply the moment it lands — the hidden hosting
        // view's own .task may never run while width is 0
        SearchFilterCache.prefetch(source: source, priority: .userInitiated) { [weak self] filters in
            guard let self,
                  generation == self.sourceGeneration,
                  self.currentSource?.key == source.key
            else { return }
            self.listingFilterDefinitions = filters
            self.listingFilterLoadFailed = false
            self.pruneListingFilters(against: filters)
            // refresh rootView, not just the width: the
            // definitions reach the header through a plain
            // closure binding SwiftUI does not observe, so
            // without a new rootView the buttons never appear
            // even though the width now reserves room for them
            self.refreshListingFilterBar()
        }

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
        // keep chrome above the content
        view.bringSubviewToFront(topBar)
        view.bringSubviewToFront(aggregateButton)
        settingsButton.menu = controller.makeSourceMenu()
        updateListingMenu()
        updateListingFilterBar()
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
                filters: Binding(
                    get: { [weak self] in self?.listingFilterDefinitions },
                    set: { [weak self] in
                        guard let self, self.currentSource?.key == source.key else { return }
                        self.listingFilterDefinitions = $0
                        if let definitions = $0 {
                            self.listingFilterLoadFailed = false
                            self.pruneListingFilters(against: definitions)
                        }
                        // new rootView so the header re-reads the
                        // definitions through its binding (plain
                        // closures are not observed by SwiftUI)
                        self.refreshListingFilterBar()
                    }
                ),
                search: .constant(""),
                enabledFilters: Binding(
                    get: { [weak self] in self?.enabledListingFilters ?? [] },
                    set: { [weak self] in
                        guard let self, self.currentSource?.key == source.key else { return }
                        self.enabledListingFilters = $0
                        self.sourceController?.listingFilters = $0
                        self.refreshListingFilterBar()
                    }
                ),
                filtersEmpty: Binding(get: { false }, set: { _ in }),
                lockedFilterValue: scopeConstraint,
                onLoadError: { [weak self] failed in
                    guard let self, self.currentSource?.key == source.key else { return }
                    self.listingFilterLoadFailed = failed
                    self.updateListingFilterBar()
                }
            )
            .id(source.key)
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
    // A saved selection outlives the definition it was made
    // against: the source updates and a filter id disappears,
    // changes type, or loses the chosen option. Sending such
    // an entry back filters by something the source no longer
    // offers, with no button showing it active and no way to
    // clear it. Whenever a definition lands, drop (or trim)
    // every enabled entry it cannot account for.
    private func prunedFilters(
        _ enabled: [FilterValue],
        against definitions: [AidokuRunner.Filter]
    ) -> [FilterValue] {
        var seenIds = Set<String>()
        return enabled.compactMap { value in
            guard seenIds.insert(value.id).inserted,
                  let definition = definitions.first(where: { $0.id == value.id })
            else { return nil }
            switch (definition.value, value) {
                case let (.sort(canAscend, options, _), .sort(sortValue)):
                    guard options.indices.contains(Int(sortValue.index)) else { return nil }
                    // direction the definition cannot express
                    // normalizes to the only one it can
                    return canAscend || !sortValue.ascending
                        ? value
                        : .sort(.init(id: value.id, index: Int(sortValue.index), ascending: false))
                case let (.select(selectFilter), .select(_, selected)):
                    let valid = Set(selectFilter.options.indices.map {
                        selectFilter.ids?[safe: $0] ?? selectFilter.options[$0]
                    })
                    // the default is represented by no entry at
                    // all (the buttons write nil for it), and a
                    // value the definition no longer offers is
                    // a ghost either way
                    guard valid.contains(selected),
                          selected != selectFilter.resolvedDefaultValue
                    else { return nil }
                    return value
                case let (.multiselect(multiSelectFilter), .multiselect(_, included, excluded)):
                    let valid = Set(multiSelectFilter.options.indices.map {
                        multiSelectFilter.ids?[safe: $0] ?? multiSelectFilter.options[$0]
                    })
                    var keptIncluded: [String] = []
                    for option in included where valid.contains(option)
                        && !keptIncluded.contains(option) {
                        keptIncluded.append(option)
                    }
                    var keptExcluded: [String] = []
                    if multiSelectFilter.canExclude {
                        for option in excluded where valid.contains(option)
                            && !keptIncluded.contains(option)
                            && !keptExcluded.contains(option) {
                            keptExcluded.append(option)
                        }
                    }
                    guard !keptIncluded.isEmpty || !keptExcluded.isEmpty else { return nil }
                    return .multiselect(
                        id: value.id,
                        included: keptIncluded,
                        excluded: keptExcluded
                    )
                case let (.check(_, canExclude, _), .check(_, state)):
                    // 0 is off (no entry), 2 needs canExclude
                    guard state == 1 || (state == 2 && canExclude) else { return nil }
                    return value
                case let (.text, .text(_, text)):
                    return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? nil
                        : value
                case let (.range(min, max, _), .range(_, from, to)):
                    var from = from
                    var to = to
                    if let min {
                        from = from.map { Swift.max($0, min) }
                        to = to.map { Swift.max($0, min) }
                    }
                    if let max {
                        from = from.map { Swift.min($0, max) }
                        to = to.map { Swift.min($0, max) }
                    }
                    guard from != nil || to != nil,
                          !(from != nil && to != nil && from! > to!)
                    else { return nil }
                    return .range(id: value.id, from: from, to: to)
                default:
                    // type changed under the saved entry, or the
                    // definition is a note, which holds no value
                    return nil
            }
        }
    }

    /// Listing selection is session-only, but a refreshed
    /// definition can still ghost it; only push to the page
    /// when something actually dropped, so a definition
    /// landing unchanged does not reload the listing
    private func pruneListingFilters(against definitions: [AidokuRunner.Filter]) {
        let pruned = prunedFilters(enabledListingFilters, against: definitions)
        guard pruned != enabledListingFilters else { return }
        enabledListingFilters = pruned
        sourceController?.listingFilters = pruned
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
                    refreshSourceList(forceReload: true)
                }
            }
        }
        return Self.placeholderSourceIcon(size: 20)
    }

    /// Keep an open source list in sync (icons landing late,
    /// source set changing under it); no-op when closed
    private func refreshSourceList(forceReload: Bool = false) {
        sourceListController?.update(
            sources: sources,
            currentSourceId: currentSource?.key,
            updateSourceIds: updateSourceIds,
            forceReload: forceReload
        )
    }

    @objc private func openSourceList() {
        guard presentedViewController == nil else { return }
        let list = SourceListViewController(
            sources: sources,
            currentSourceId: currentSource?.key,
            updateSourceIds: updateSourceIds,
            iconProvider: { [weak self] info in
                self?.menuIcon(for: info) ?? Self.placeholderSourceIcon(size: 20)
            },
            onSelect: { [weak self] info in
                self?.dismiss(animated: true) {
                    self?.selectSource(id: info.sourceId)
                }
            },
            onDelete: { [weak self] info in
                // only the long-pressed source, and the list
                // must be gone before the confirm alert shows
                self?.dismiss(animated: true) {
                    self?.confirmDeleteSource(info)
                }
            },
            onResources: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.openAddSourcePage()
                }
            }
        )
        list.modalPresentationStyle = .popover
        list.popoverPresentationController?.sourceView = sourceButton
        list.popoverPresentationController?.sourceRect = sourceButton.bounds
        list.popoverPresentationController?.permittedArrowDirections = [.up]
        list.popoverPresentationController?.delegate = list
        sourceListController = list
        present(list, animated: true)
    }

    private func confirmDeleteSource(_ info: SourceInfo) {
        // the list can outlive a source set change; never
        // offer to delete a source that is already gone
        guard sources.contains(where: { $0.sourceId == info.sourceId }) else { return }
        if info.sourceId == LocalSourceRunner.sourceKey {
            // same warning as the old layout: deleting the local
            // source also deletes every imported local file
            presentAlert(
                title: NSLocalizedString("REMOVE_LOCAL_SOURCE"),
                message: NSLocalizedString("REMOVE_LOCAL_SOURCE_TEXT"),
                actions: [
                    UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel),
                    UIAlertAction(title: NSLocalizedString("OK"), style: .destructive) { [weak self] _ in
                        self?.deleteSource(info)
                    }
                ]
            )
        } else {
            presentAlert(
                title: "\(NSLocalizedString("DELETE"))「\(info.name)」？",
                message: "",
                actions: [
                    UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel),
                    UIAlertAction(title: NSLocalizedString("DELETE"), style: .destructive) { [weak self] _ in
                        self?.deleteSource(info)
                    }
                ]
            )
        }
    }

    private func deleteSource(_ info: SourceInfo) {
        if currentSource?.key == info.sourceId {
            closeCurrentSourceSearch()
        }
        Task { @MainActor in
            if info.sourceId == LocalSourceRunner.sourceKey {
                await LocalFileManager.shared.removeAllLocalFiles()
            }
            // skip the update notification like the old layout's
            // uninstall did; the reload below is the refresh, and
            // a notification would race it and rebuild the page twice
            await SourceManager.shared.remove(sourceKey: info.sourceId, skipUpdateNotification: true)
            if let iconUrl = info.iconUrl {
                menuIconCache.removeValue(forKey: iconUrl.absoluteString)
            }
            // decide from the source current NOW, not the one
            // current when the delete started: removal takes a
            // while, and switching source during it must not
            // be yanked back to the first remaining source
            // (nor have its lastSourceKey cleared) when the
            // delete lands. Conversely, switching TO the
            // source being deleted still has to drop it
            let isCurrent = currentSource?.key == info.sourceId
            if isCurrent {
                closeCurrentSourceSearch()
                // drop the deleted source's page first, then let
                // loadSources pick the first remaining source
                // (or show the empty state when none are left)
                setCurrentSource(nil)
                AppSettings.browse.lastSourceKey.set("")
            }
            await loadSources(keepCurrent: !isCurrent)
        }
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
        listingButton.menu = UIMenu(children: nodes.map { node -> UIMenuElement in
            switch node {
                case let .plain(offset, name):
                    return UIAction(
                        title: name,
                        state: offset == selection ? .on : .off
                    ) { [weak self] _ in
                        self?.sourceController?.selectListing(offset)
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
                            ) { [weak self] _ in
                                self?.sourceController?.selectListing(item.offset)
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
                    guard let self, self.currentSource?.key == source.key else { return }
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
                    guard let self else { return }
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
                    guard let self else { return }
                    self.enabledSearchFilters = $0
                    self.searchResultsController?.enabledFilters = $0
                    self.saveSearchFilters()
                    self.refreshSearchFilterHeader()
                }
            ),
            filtersEmpty: Binding(get: { false }, set: { _ in }),
            onLoadError: { [weak self] failed in
                guard let self, self.currentSource?.key == source.key else { return }
                self.searchFilterLoadFailed = failed
                self.updateSearchFilterBarLayout()
            }
        ) { [weak self] in
            guard let self, let currentSource = self.currentSource else { return }
            let sheet = FilterListSheetView(
                sourceKey: currentSource.key,
                filters: self.searchFilters ?? [],
                search: Binding(
                    get: { [weak self] in self?.searchText ?? "" },
                    set: { [weak self] in
                        guard let self else { return }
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
                        guard let self else { return }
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
        guard let overlay = searchOverlay else { return }
        searchField?.resignFirstResponder()
        UIView.animate(withDuration: 0.2) {
            overlay.alpha = 0
        } completion: { _ in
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

/// Source list popover in the system menu's clothes: one
/// 40pt row per source (checkmark gutter, icon, "名称 vX",
/// update dot), 资源 at the bottom. Tap switches source;
/// long-pressing a row brings up 删除 for that source only —
/// the per-item long-press a UIMenu cannot do (glak).
private final class SourceListViewController: UITableViewController,
    UIPopoverPresentationControllerDelegate
{
    private var sources: [SourceInfo]
    private var currentSourceId: String?
    private var updateSourceIds: Set<String>
    private let iconProvider: (SourceInfo) -> UIImage
    private let onSelect: (SourceInfo) -> Void
    private let onDelete: (SourceInfo) -> Void
    private let onResources: () -> Void

    init(
        sources: [SourceInfo],
        currentSourceId: String?,
        updateSourceIds: Set<String>,
        iconProvider: @escaping (SourceInfo) -> UIImage,
        onSelect: @escaping (SourceInfo) -> Void,
        onDelete: @escaping (SourceInfo) -> Void,
        onResources: @escaping () -> Void
    ) {
        self.sources = Self.deduped(sources)
        self.currentSourceId = currentSourceId
        self.updateSourceIds = updateSourceIds
        self.iconProvider = iconProvider
        self.onSelect = onSelect
        self.onDelete = onDelete
        self.onResources = onResources
        super.init(style: .plain)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        // clear so the popover's own system material (glass
        // on iOS 26) is the background, like a menu
        view.backgroundColor = .clear
        tableView.backgroundColor = .clear
        tableView.rowHeight = 40
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 46, bottom: 0, right: 0)
        tableView.alwaysBounceVertical = false
        tableView.register(SourceListCell.self, forCellReuseIdentifier: "source")
        updatePreferredSize()
    }

    private var contextMenuActive = false
    private var reloadDeferred = false

    /// One row per source id, first wins: a duplicate entry
    /// (pinned + installed overlap slipping through a racing
    /// reload) would otherwise draw the checkmark twice,
    /// since checked is matched by id (glak saw two selected)
    private static func deduped(_ sources: [SourceInfo]) -> [SourceInfo] {
        var seen = Set<String>()
        return sources.filter { seen.insert($0.sourceId).inserted }
    }

    /// The single checked row: first id match only, never
    /// every row whose id equals the current source
    private var checkedRow: Int? {
        guard let currentSourceId else { return nil }
        return sources.firstIndex { $0.sourceId == currentSourceId }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // a row left selected by a tap/context-menu from a
        // previous presentation must not read as a second
        // selection next to the checkmark
        tableView.indexPathsForSelectedRows?.forEach {
            tableView.deselectRow(at: $0, animated: false)
        }
    }

    func update(
        sources: [SourceInfo],
        currentSourceId: String?,
        updateSourceIds: Set<String>,
        forceReload: Bool = false
    ) {
        let sources = Self.deduped(sources)
        let changed = forceReload
            || sources.map(\.sourceId) != self.sources.map(\.sourceId)
            || sources.map(\.name) != self.sources.map(\.name)
            || sources.map(\.version) != self.sources.map(\.version)
            || sources.map(\.disabled) != self.sources.map(\.disabled)
            || currentSourceId != self.currentSourceId
            || updateSourceIds != self.updateSourceIds
        self.sources = sources
        self.currentSourceId = currentSourceId
        self.updateSourceIds = updateSourceIds
        updatePreferredSize()
        guard changed, isViewLoaded else { return }
        // reloading under an open long-press menu kills the
        // menu (an icon landing late did exactly that)
        if contextMenuActive {
            reloadDeferred = true
        } else {
            tableView.reloadData()
        }
    }

    private func updatePreferredSize() {
        // sources + 资源 row; sized like the system menu it
        // replaced (~235pt wide on iPad, 40pt rows — measured
        // from glak's screenshot), width fits the longest title
        let font = UIFont.systemFont(ofSize: 16)
        let titles = sources.map {
            "\($0.name) v\($0.version)" + (updateSourceIds.contains($0.sourceId) ? " •" : "")
        } + [NSLocalizedString("资源")]
        let textWidth = titles
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // check gutter 6+18, icon 4+18, gap 10, trailing 12
        let width = min(max(textWidth + 68, 200), 280)
        let contentHeight = CGFloat(sources.count + 1) * 40
        // never taller than the screen (landscape iPhone):
        // the popover would clip rows with no way to reach them
        let maxHeight = min(520, UIScreen.main.bounds.height * 0.75)
        preferredContentSize = CGSize(width: width, height: min(contentHeight, maxHeight))
        if isViewLoaded {
            tableView.isScrollEnabled = contentHeight > maxHeight
        }
    }

    // stay a popover on iPhone too, anchored to the capsule
    func adaptivePresentationStyle(
        for controller: UIPresentationController
    ) -> UIModalPresentationStyle { .none }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sources.count + 1
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: "source",
            for: indexPath
        ) as! SourceListCell
        if indexPath.row < sources.count {
            let info = sources[indexPath.row]
            var title = "\(info.name) v\(info.version)"
            if updateSourceIds.contains(info.sourceId) {
                title += " •"
            }
            cell.configure(
                title: title,
                icon: iconProvider(info),
                checked: indexPath.row == checkedRow,
                enabled: !info.disabled
            )
        } else {
            cell.configure(
                title: NSLocalizedString("资源"),
                icon: UIImage(systemName: "plus.square"),
                checked: false,
                enabled: true
            )
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.row < sources.count {
            let info = sources[indexPath.row]
            guard !info.disabled else { return }
            onSelect(info)
        } else {
            onResources()
        }
    }

    override func tableView(
        _ tableView: UITableView,
        willDisplayContextMenu configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        contextMenuActive = true
    }

    override func tableView(
        _ tableView: UITableView,
        willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        contextMenuActive = false
        if reloadDeferred {
            reloadDeferred = false
            tableView.reloadData()
        }
    }

    // long-press a source row: 删除 menu for that source only
    override func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard indexPath.row < sources.count else { return nil }
        let info = sources[indexPath.row]
        return UIContextMenuConfiguration(
            identifier: info.sourceId as NSString,
            previewProvider: nil
        ) { [weak self] _ in
            UIMenu(children: [
                UIAction(
                    title: NSLocalizedString("DELETE"),
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    self?.onDelete(info)
                }
            ])
        }
    }
}

private final class SourceListCell: UITableViewCell {
    private let highlightView = UIView()
    private var rowEnabled = true
    private let checkLabel = UILabel()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        // menu-style highlight: rounded, inset from the edges,
        // drawn inside this cell's own contentView so it can
        // only ever cover this one row — as a subview of
        // selectedBackgroundView it stretched over two rows
        // (glak). No system selection background at all.
        selectionStyle = .none
        selectedBackgroundView = nil
        highlightView.backgroundColor = .tertiarySystemFill
        highlightView.layer.cornerRadius = 10
        highlightView.layer.cornerCurve = .continuous
        highlightView.isHidden = true
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(highlightView)
        NSLayoutConstraint.activate([
            highlightView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            highlightView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            highlightView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            highlightView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3)
        ])
        checkLabel.isAccessibilityElement = false
        iconView.isAccessibilityElement = false
        checkLabel.text = "✓"
        checkLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        checkLabel.textAlignment = .center
        iconView.contentMode = .scaleAspectFit
        titleLabel.font = .systemFont(ofSize: 16)
        titleLabel.lineBreakMode = .byTruncatingTail
        for subview in [checkLabel, iconView, titleLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            // checkmark gutter first, then icon, then title —
            // the system menu's own arrangement
            checkLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            checkLabel.widthAnchor.constraint(equalToConstant: 18),
            checkLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconView.leadingAnchor.constraint(equalTo: checkLabel.trailingAnchor, constant: 4),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            iconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: contentView.trailingAnchor,
                constant: -12
            ),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        highlightView.isHidden = !rowEnabled || !(selected || isHighlighted)
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        highlightView.isHidden = !rowEnabled || !(highlighted || isSelected)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        // a reused cell must never carry the previous row's
        // checkmark or highlight into its new row
        checkLabel.isHidden = true
        highlightView.isHidden = true
        accessoryType = .none
        titleLabel.text = nil
        iconView.image = nil
    }

    func configure(title: String, icon: UIImage?, checked: Bool, enabled: Bool) {
        titleLabel.text = title
        iconView.image = icon
        // the drawn ✓ is the only selection mark; never let
        // a system accessory checkmark join it
        accessoryType = .none
        checkLabel.isHidden = !checked
        let color: UIColor = enabled ? .label : .tertiaryLabel
        titleLabel.textColor = color
        checkLabel.textColor = color
        iconView.tintColor = color
        iconView.alpha = enabled ? 1 : 0.4
        rowEnabled = enabled
        if !enabled { highlightView.isHidden = true }
        // selectionStyle stays .none: highlightView above is
        // the only highlight, exactly one row tall
        accessibilityLabel = title
        var traits: UIAccessibilityTraits = .button
        if checked { traits.insert(.selected) }
        if !enabled { traits.insert(.notEnabled) }
        accessibilityTraits = traits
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
