//
//  AggregateSearchViewController.swift
//  Aidoku
//
//  Aggregate search page for the new browse layout (glak), opened
//  from the browse page's bottom-right floating button. Top-left
//  globe button picks the scope （聚合搜索 = all installed sources,
//  or a single source); aggregate results are grouped by source
//  (the existing SearchContentView), tapping a group opens that
//  source's results. A single-source scope instead shows that
//  source's full paginated grid (SourceSearchViewController),
//  like the original single-source search — not one horizontal
//  scroller section. No 历史/订阅流 segmented row; a single-source
//  scope shows that source's filter buttons in the top-right
//  of the navigation bar.
//

import AidokuRunner
import Combine
import SwiftUI

class AggregateSearchViewController: UIViewController {
    private let viewModel = SearchContentView.ViewModel()
    private let searchController: UISearchController = .init(searchResultsController: nil)

    private var allSources: [AidokuRunner.Source] = []
    // empty = aggregate (all sources)
    private var scopeSourceKey: String = AppSettings.browse.aggregateSearchScopeKey.get()
    private var searchText: String = "" {
        didSet {
            updateHostingControllers()
            // programmatic sets (history tap, saved search)
            // search now; typing debounces
            syncSingleSourceSearch(delay: !programmaticSearchText)
            programmaticSearchText = false
        }
    }
    private var searchCommitToggle: Bool = false {
        didSet {
            updateHostingControllers()
            if scopeSource != nil, hasSearchQuery {
                // through the view model so its published
                // history (what the empty-text rows render)
                // picks the commit up too
                viewModel.recordHistory(searchText)
                syncSingleSourceSearch(delay: false, force: true)
            }
        }
    }
    private var programmaticSearchText = false
    // a grouped search was interrupted by leaving this page
    // (see viewWillDisappear); if the page comes back (tab
    // switch back, cancelled swipe-back) it is re-run instead
    // of leaving partial results sitting under a dead spinner
    private var searchInterruptedOnLeave = false
    // single-source scope filter state
    private var sourceFilters: [AidokuRunner.Filter]?
    // the definition load failed with nothing cached: the
    // header shows its error label, which needs real width in
    // the navigation bar (see updateFilterBarWidth)
    private var sourceFiltersFailed = false
    private var enabledSourceFilters: [FilterValue] = []

    /// Whitespace-only is the empty query (no request,
    /// history shows), same as the view models treat it
    private var hasSearchQuery: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var scopeSource: AidokuRunner.Source? {
        allSources.first { $0.key == scopeSourceKey }
    }

    private var searchTextBinding: Binding<String> {
        .init(
            get: { [weak self] in self?.searchText ?? "" },
            set: { [weak self] in
                self?.programmaticSearchText = true
                self?.searchText = $0
                self?.searchController.searchBar.text = $0
            }
        )
    }
    private var searchCommitToggleBinding: Binding<Bool> {
        .init(
            get: { [weak self] in self?.searchCommitToggle ?? false },
            set: { [weak self] in self?.searchCommitToggle = $0 }
        )
    }

    private var mainView: SearchContentView {
        SearchContentView(
            viewModel: viewModel,
            searchText: searchTextBinding,
            searchCommitToggle: searchCommitToggleBinding,
            filters: .constant([]),
            searchEnabled: scopeSource == nil,
            // weak capture: a bare open(result:) method reference
            // strongly captures self, and the hosting controller
            // retains this root view — VC → hosting → root view →
            // closure → VC leaked the whole page on every open
            openResult: { [weak self] result in
                self?.open(result: result)
            },
            dismissKeyboard: { [weak self] in
                self?.searchController.searchBar.resignFirstResponder()
            },
            path: NavigationCoordinator(rootViewController: self)
        )
    }

    private var filterHeaderView: SearchFilterHeaderView? {
        guard let scopeSource else { return nil }
        return SearchFilterHeaderView(
            source: scopeSource,
            filters: Binding(
                get: { [weak self] in self?.sourceFilters },
                set: { [weak self] in
                    // a slow filter load for the previous scope
                    // source must not land on the new one
                    guard let self, self.scopeSource?.key == scopeSource.key else { return }
                    sourceFilters = $0
                    if let definitions = $0 {
                        sourceFiltersFailed = false
                        pruneEnabledSourceFilters(against: definitions)
                    }
                    // the definition reaches the header through
                    // this plain closure binding, which SwiftUI
                    // does not observe: without refreshing the
                    // root view the buttons never appear even
                    // though the definition has landed
                    refreshFilterHeader()
                }
            ),
            search: searchTextBinding,
            enabledFilters: Binding(
                get: { [weak self] in self?.enabledSourceFilters ?? [] },
                set: { [weak self] in
                    guard let self, self.scopeSource?.key == scopeSource.key else { return }
                    self.enabledSourceFilters = $0
                    self.viewModel.searchFilters = $0
                    self.saveSourceFilters()
                    self.updateHostingControllers()
                    // the grid reloads itself from its
                    // enabledFilters didSet; the grouped search
                    // behind it must not also run
                    self.singleSourceController?.enabledFilters = $0
                }
            ),
            filtersEmpty: Binding(get: { false }, set: { _ in })
        )
        // no onFilterButtonClick: the all-filters panel button
        // is gone from FilterHeaderView (each filter is edited
        // from its own icon button), so a FilterListSheetView
        // sheet presented from here could never be triggered
    }

    private lazy var mainHostingController = UIHostingController(rootView: mainView)
    // single-source scope's full grid, rebuilt per source
    private var singleSourceController: SourceSearchViewController?
    private var singleSourceKey: String?
    private var filterHostingController: UIHostingController<SearchFilterHeaderView>?
    // which source the filter hosting controller was built for;
    // switching single-source scope A→B must rebuild it (below)
    private var filterHostingSourceKey: String?
    private var filterBarWidthConstraint: NSLayoutConstraint?
    private let globeButton = UIButton(type: .system)

    isolated deinit {
        // backstop for leaving without a viewWillDisappear of
        // our own (e.g. popToRoot while a detail page covers
        // this one): the view model's search task retains the
        // view model, so without this it would keep launching
        // sources after the page is gone
        viewModel.cancelSearch()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configure()
        constrain()
        Task { @MainActor in
            await loadSources()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        viewModel.refreshHistory()
        // keep the last result row clear of the floating tab capsule
        additionalSafeAreaInsets.bottom = 96
        if searchInterruptedOnLeave {
            searchInterruptedOnLeave = false
            // only the grouped search was cancelled; in
            // single-source scope the grid owns its search and
            // switching back to aggregate re-runs via setScope
            if scopeSource == nil, hasSearchQuery {
                viewModel.forceResearch(query: searchText)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Leaving the page (pop, dismissal, tab switch) must
        // not let the grouped search keep launching sources
        // into their serial queues behind whatever page comes
        // next. Pushing a detail/source page on top and
        // presenting a modal are not leaving: the search (and
        // its results) must still be intact on return, so
        // those disappearances don't cancel anything. During a
        // push this controller is still in the stack under the
        // new top; during a pop/dismissal it is on its way
        // out; on a tab switch it stays top of its own stack.
        let isPushingOnTop = !isMovingFromParent
            && !isBeingDismissed
            && navigationController?.topViewController !== self
            && navigationController?.viewControllers.contains(self) == true
        // a sheet presented from a child hosting controller
        // (filter/author UI) also disappears this page without
        // leaving it
        let isPresentingModal = presentedViewController != nil
            || children.contains { $0.presentedViewController != nil }
            || navigationController?.presentedViewController != nil
            || tabBarController?.presentedViewController != nil
        guard !isPushingOnTop, !isPresentingModal else { return }
        if viewModel.cancelSearch() {
            searchInterruptedOnLeave = true
        }
    }

    private func configure() {
        title = NSLocalizedString("聚合搜索")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemBackground

        globeButton.setImage(UIImage(systemName: "globe"), for: .normal)
        globeButton.tintColor = .label
        globeButton.showsMenuAsPrimaryAction = true
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: globeButton)

        if #available(iOS 16, *) {
            navigationItem.preferredSearchBarPlacement = .stacked
        }
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.searchController = searchController
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.delegate = self
        searchController.searchBar.placeholder = NSLocalizedString("搜索漫画...")
        updateScopeBar()

        addChild(mainHostingController)
        view.addSubview(mainHostingController.view)
        mainHostingController.didMove(toParent: self)
    }

    private func constrain() {
        mainHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mainHostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            mainHostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mainHostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mainHostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @MainActor
    private func loadSources() async {
        allSources = await SourceManager.shared.getLoadedSources(sorted: true)
        // no prefetchAll here: browse already warms other
        // sources' definitions, and re-asking on search open
        // queued stale definitions ahead of the search
        // itself on each source's serial queue. Single-source
        // scope loads its definition on demand below
        // a remembered scope whose source is gone falls back to aggregate
        if !scopeSourceKey.isEmpty && scopeSource == nil {
            scopeSourceKey = ""
            AppSettings.browse.aggregateSearchScopeKey.set("")
        }
        applyScope()
        updateGlobeMenu()
        // a query typed before the sources finished loading was
        // searched against an empty source list, and the view
        // model now considers that query already-searched — the
        // same word would never search again. Re-run it now that
        // the sources are actually in
        if hasSearchQuery {
            if scopeSource == nil {
                viewModel.forceResearch(query: searchText)
            } else {
                syncSingleSourceSearch(delay: false, force: true)
            }
        }
    }

    private func updateGlobeMenu() {
        var children: [UIMenuElement] = [
            UIAction(
                title: NSLocalizedString("聚合搜索"),
                image: UIImage(systemName: "globe"),
                state: scopeSourceKey.isEmpty ? .on : .off
            ) { [weak self] _ in
                self?.setScope(key: "")
            }
        ]
        children.append(UIMenu(title: "", options: .displayInline, children: allSources.map { source in
            UIAction(title: source.name, state: source.key == scopeSourceKey ? .on : .off) { [weak self] _ in
                self?.setScope(key: source.key)
            }
        }))
        globeButton.menu = UIMenu(children: children)
    }

    private func setScope(key: String) {
        // re-tapping the current scope in the menu must not
        // reset its filter selection to the saved one (in
        // incognito the current selection was never saved)
        // or re-run the search
        guard key != scopeSourceKey else { return }
        scopeSourceKey = key
        // the chosen scope is remembered like a filter
        // selection, so incognito does not persist it
        if !AppSettings.general.incognitoMode.get() {
            AppSettings.browse.aggregateSearchScopeKey.set(key)
        }
        applyScope()
        updateGlobeMenu()
        if scopeSource == nil {
            // the word may have been typed or changed while
            // the grouped search was disabled in single-source
            // scope, so its remembered query is stale: search
            // what the box actually holds now
            viewModel.forceResearch(query: searchText)
        } else {
            // symmetric case: a word changed in aggregate
            // scope must reach the single-source grid, whose
            // controller may still hold the previous one.
            // Not forced: an unchanged word/filters pair the
            // grid already searched is left alone
            syncSingleSourceSearch(delay: false)
        }
    }

    private func applyScope() {
        // centre title follows the scope: the single source's
        // name, or 聚合搜索 for the all-sources scope
        title = scopeSource?.name ?? NSLocalizedString("聚合搜索")
        if let scopeSource {
            // the grouped search must not keep launching
            // every source behind the single-source grid,
            // competing for the same serial queues; switching
            // back to aggregate re-runs it (setScope)
            viewModel.cancelSearch()
            viewModel.sources = [scopeSource]
            // restore this source's saved filter selection
            if let data: Data = SettingsStore.shared.get(key: "\(scopeSource.key).filters"),
               let decoded = try? JSONDecoder().decode([FilterValue].self, from: data) {
                enabledSourceFilters = decoded
            } else {
                enabledSourceFilters = []
            }
            sourceFilters = SearchFilterCache.cached(for: scopeSource)
            // clean the restored selection against the
            // cached definition before the grid's first
            // search sends it; a definition landing later
            // prunes again in loadFilterDefinitions
            if let sourceFilters {
                pruneEnabledSourceFilters(against: sourceFilters)
            }
            viewModel.searchFilters = enabledSourceFilters
            sourceFiltersFailed = false
            loadFilterDefinitions(for: scopeSource)
        } else {
            viewModel.sources = allSources
            viewModel.searchFilters = []
            enabledSourceFilters = []
            sourceFilters = nil
            sourceFiltersFailed = false
        }
        updateScopeBar()
        updateSingleSourceController()
        updateHostingControllers()
    }

    // MARK: Single-source grid
    private func updateSingleSourceController() {
        guard let scopeSource else {
            if let singleSourceController {
                singleSourceController.willMove(toParent: nil)
                singleSourceController.view.removeFromSuperview()
                singleSourceController.removeFromParent()
            }
            singleSourceController = nil
            singleSourceKey = nil
            mainHostingController.view.isHidden = false
            return
        }
        if singleSourceKey != scopeSource.key {
            if let singleSourceController {
                singleSourceController.willMove(toParent: nil)
                singleSourceController.view.removeFromSuperview()
                singleSourceController.removeFromParent()
            }
            let controller = SourceSearchViewController(source: scopeSource)
            // empty query shows history (main view), not the
            // whole catalogue
            controller.viewModel.requiresQuery = true
            controller.searchText = searchText
            controller.enabledFilters = enabledSourceFilters
            addChild(controller)
            view.addSubview(controller.view)
            controller.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                controller.view.topAnchor.constraint(equalTo: view.topAnchor),
                controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
            controller.didMove(toParent: self)
            controller.onAppear()
            singleSourceController = controller
            singleSourceKey = scopeSource.key
        }
        updateSingleSourceVisibility()
    }

    private func updateSingleSourceVisibility() {
        let showsGrid = scopeSource != nil && hasSearchQuery
        singleSourceController?.view.isHidden = !showsGrid
        mainHostingController.view.isHidden = showsGrid
    }

    private func syncSingleSourceSearch(delay: Bool, force: Bool = false) {
        guard scopeSource != nil else { return }
        updateSingleSourceVisibility()
        guard let singleSourceController else { return }
        singleSourceController.searchText = searchText
        singleSourceController.viewModel.loadManga(
            searchText: searchText,
            filters: enabledSourceFilters,
            delay: delay,
            force: force
        )
    }

    // the filter buttons live in the top-right of the
    // navigation bar, shown only for a single-source scope —
    // no row under the search field (glak)
    private func updateScopeBar() {
        searchController.searchBar.showsScopeBar = false
        guard let scopeSource, let filterHeaderView else {
            if let filterHostingController {
                navigationItem.rightBarButtonItem = nil
                filterHostingController.willMove(toParent: nil)
                filterHostingController.view.removeFromSuperview()
                filterHostingController.removeFromParent()
            }
            filterHostingController = nil
            filterHostingSourceKey = nil
            filterBarWidthConstraint = nil
            return
        }

        if filterHostingSourceKey != scopeSource.key {
            // A→B direct switch: swapping rootView for the same
            // view type keeps the SwiftUI identity, so the header's
            // .task (which loads the filter definition) never
            // re-runs — an uncached B stayed blank forever while
            // its saved filters silently applied. A fresh hosting
            // controller gives B a fresh identity and load
            if let filterHostingController {
                navigationItem.rightBarButtonItem = nil
                filterHostingController.willMove(toParent: nil)
                filterHostingController.view.removeFromSuperview()
                filterHostingController.removeFromParent()
            }
            filterHostingController = nil
            filterHostingSourceKey = scopeSource.key
        }
        if filterHostingController == nil {
            let hosting = UIHostingController(rootView: filterHeaderView)
            hosting.view.backgroundColor = .clear
            hosting.view.clipsToBounds = false
            hosting.view.translatesAutoresizingMaskIntoConstraints = false
            // no addChild: a child controller's view must live
            // in the parent's view hierarchy, but this one goes
            // in the navigation bar — UIKit's hierarchy check
            // threw when SwiftUI inserted the filter buttons
            // (tap search -> crash). Retained by
            // filterHostingController, like the old scope bar
            let widthConstraint = hosting.view.widthAnchor.constraint(equalToConstant: 0)
            NSLayoutConstraint.activate([
                widthConstraint,
                hosting.view.heightAnchor.constraint(equalToConstant: 44)
            ])
            filterBarWidthConstraint = widthConstraint
            filterHostingController = hosting
            let item = UIBarButtonItem(customView: hosting.view)
            // the filter buttons carry their own glass discs;
            // the bar's shared glass would double-ring them
            if #available(iOS 26.0, *) { item.hidesSharedBackground = true }
            navigationItem.rightBarButtonItem = item
        } else {
            filterHostingController?.rootView = filterHeaderView
        }
        updateFilterBarWidth()
    }

    /// Fetch the scope source's filter definition and apply it
    /// the moment it lands. The header's own .task cannot be
    /// relied on for this: while the definition is unknown the
    /// hosting view is 0 wide in the navigation bar, and a
    /// hidden hosting view's task may never run — the buttons
    /// then only appeared after some unrelated refresh. The
    /// cache deduplicates this with the header's load, so no
    /// second source request is queued. A failure with nothing
    /// cached is recorded so the header's error label gets
    /// width instead of being squeezed into the 0-wide bar.
    /// Drop saved entries the definition cannot account
    /// for (source updated under the selection): a ghost
    /// entry would filter the grid with no button showing
    /// it active and no reset to clear it. The pruned
    /// selection is persisted and pushed to the grid,
    /// whose enabledFilters didSet reloads without it;
    /// an unchanged selection writes nothing.
    private func pruneEnabledSourceFilters(against definitions: [AidokuRunner.Filter]) {
        let pruned = FilterHeaderView.prunedFilters(enabledSourceFilters, against: definitions)
        guard pruned != enabledSourceFilters else { return }
        enabledSourceFilters = pruned
        viewModel.searchFilters = pruned
        saveSourceFilters()
        // during applyScope the grid may still be the
        // previous scope's controller, about to be replaced
        // with one built from the pruned selection; pushing
        // this source's filters into it would queue a
        // search on the wrong source
        if singleSourceKey == scopeSource?.key {
            singleSourceController?.enabledFilters = pruned
        }
    }

    private func loadFilterDefinitions(for source: AidokuRunner.Source) {
        Task { @MainActor [weak self] in
            do {
                let filters = try await SearchFilterCache.load(source: source)
                guard let self, scopeSource?.key == source.key else { return }
                sourceFilters = filters
                sourceFiltersFailed = false
                pruneEnabledSourceFilters(against: filters)
                refreshFilterHeader()
            } catch {
                guard let self, scopeSource?.key == source.key else { return }
                // a cached definition is already showing; a
                // failed background refresh must not replace
                // its buttons with the error label
                guard sourceFilters == nil else { return }
                sourceFiltersFailed = true
                refreshFilterHeader()
            }
        }
    }

    /// Rebuild the filter header's SwiftUI content after the
    /// values it renders from change (definition landed,
    /// load failed): they reach it through plain closure
    /// bindings, which SwiftUI does not observe.
    private func refreshFilterHeader() {
        if let filterHeaderView {
            filterHostingController?.rootView = filterHeaderView
        }
        updateFilterBarWidth()
    }

    private func updateFilterBarWidth() {
        if sourceFiltersFailed, sourceFilters == nil {
            // the header's error label caps itself at 180;
            // give it that instead of the 0 a missing
            // definition would otherwise size the bar to
            filterBarWidthConstraint?.constant = 180
        } else {
            // barWidth(filters:) excludes notes, which render
            // no button and must not claim bar width
            filterBarWidthConstraint?.constant = FilterHeaderView.barWidth(
                filters: sourceFilters
            )
        }
        filterHostingController?.view.invalidateIntrinsicContentSize()
    }

    private func saveSourceFilters() {
        guard let scopeSource, !AppSettings.general.incognitoMode.get() else { return }
        if let data = try? JSONEncoder().encode(enabledSourceFilters) {
            SettingsStore.shared.set(key: "\(scopeSource.id).filters", value: data)
        }
    }

    private func updateHostingControllers() {
        mainHostingController.rootView = mainView
        if let filterHeaderView {
            filterHostingController?.rootView = filterHeaderView
        }
    }

    private func open(result: SearchContentView.ViewModel.SearchResult) {
        if let legacySource = result.source.legacySource {
            let sourceController = SourceViewController(source: legacySource)
            sourceController.hidesListings = true
            sourceController.navigationItem.searchController?.searchBar.text = searchText
            let query = searchText
            Task { [weak self] in
                await sourceController.viewModel.setTitleQuery(query)
                await sourceController.viewModel.setCurrentPage(1)
                await sourceController.viewModel.setManga(result.result.entries.map { $0.toOld().toInfo() })
                await sourceController.viewModel.setHasMore(result.result.hasNextPage)
                self?.navigationController?.pushViewController(sourceController, animated: true)
            }
        } else {
            // that source's results page, with its filter buttons
            let sourceController = NewSourceViewController(
                source: result.source,
                onlySearch: true,
                searchQuery: searchText
            )
            navigationController?.pushViewController(sourceController, animated: true)
        }
    }
}

extension AggregateSearchViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        self.searchText = searchText
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchCommitToggle.toggle()
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchText = ""
    }
}
