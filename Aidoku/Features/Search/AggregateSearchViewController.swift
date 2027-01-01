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
            if scopeSource != nil, !searchText.isEmpty {
                SearchHistoryStore.record(searchText)
                syncSingleSourceSearch(delay: false, force: true)
            }
        }
    }
    private var programmaticSearchText = false
    // single-source scope filter state
    private var sourceFilters: [AidokuRunner.Filter]?
    private var enabledSourceFilters: [FilterValue] = []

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
                    guard self?.scopeSource?.key == scopeSource.key else { return }
                    self?.sourceFilters = $0
                    self?.updateFilterBarWidth()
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
        // keep the last result row clear of the floating tab capsule
        additionalSafeAreaInsets.bottom = 96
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
        SearchFilterCache.prefetchAll(sources: allSources)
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
        if !searchText.isEmpty {
            if scopeSource == nil {
                viewModel.forceResearch()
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
        scopeSourceKey = key
        AppSettings.browse.aggregateSearchScopeKey.set(key)
        applyScope()
        updateGlobeMenu()
        if scopeSource == nil {
            viewModel.forceResearch()
        }
    }

    private func applyScope() {
        // centre title follows the scope: the single source's
        // name, or 聚合搜索 for the all-sources scope
        title = scopeSource?.name ?? NSLocalizedString("聚合搜索")
        if let scopeSource {
            viewModel.sources = [scopeSource]
            // restore this source's saved filter selection
            if let data: Data = SettingsStore.shared.get(key: "\(scopeSource.key).filters"),
               let decoded = try? JSONDecoder().decode([FilterValue].self, from: data) {
                enabledSourceFilters = decoded
            } else {
                enabledSourceFilters = []
            }
            viewModel.searchFilters = enabledSourceFilters
            sourceFilters = SearchFilterCache.cached(for: scopeSource)
            SearchFilterCache.prefetch(source: scopeSource)
        } else {
            viewModel.sources = allSources
            viewModel.searchFilters = []
            enabledSourceFilters = []
            sourceFilters = nil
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
        let showsGrid = scopeSource != nil && !searchText.isEmpty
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
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: hosting.view)
        } else {
            filterHostingController?.rootView = filterHeaderView
        }
        updateFilterBarWidth()
    }

    private func updateFilterBarWidth() {
        filterBarWidthConstraint?.constant = FilterHeaderView.barWidth(
            filterCount: sourceFilters?.count ?? 0
        )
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
