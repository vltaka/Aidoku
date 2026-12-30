//
//  AggregateSearchViewController.swift
//  Aidoku
//
//  Aggregate search page for the new browse layout (glak), opened
//  from the browse page's bottom-right floating button. Top-left
//  globe button picks the scope （聚合搜索 = all installed sources,
//  or a single source); results are grouped by source (the
//  existing SearchContentView), tapping a group opens that
//  source's results. No 历史/订阅流 segmented row; a single-source
//  scope shows that source's filter chips under the search bar.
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
        didSet { updateHostingControllers() }
    }
    private var searchCommitToggle: Bool = false {
        didSet { updateHostingControllers() }
    }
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
            openResult: open(result:),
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
                set: { [weak self] in self?.sourceFilters = $0 }
            ),
            search: searchTextBinding,
            enabledFilters: Binding(
                get: { [weak self] in self?.enabledSourceFilters ?? [] },
                set: { [weak self] in
                    guard let self else { return }
                    self.enabledSourceFilters = $0
                    self.viewModel.searchFilters = $0
                    self.saveSourceFilters()
                    self.updateHostingControllers()
                    self.viewModel.forceResearch()
                }
            ),
            filtersEmpty: Binding(get: { false }, set: { _ in })
        ) { [weak self] in
            guard let self, let scopeSource = self.scopeSource else { return }
            let sheet = FilterListSheetView(
                sourceKey: scopeSource.key,
                filters: self.sourceFilters ?? [],
                search: self.searchTextBinding,
                enabledFilters: Binding(
                    get: { [weak self] in self?.enabledSourceFilters ?? [] },
                    set: { [weak self] in
                        guard let self else { return }
                        self.enabledSourceFilters = $0
                        self.viewModel.searchFilters = $0
                        self.saveSourceFilters()
                        self.updateHostingControllers()
                        self.viewModel.forceResearch()
                    }
                )
            )
            self.present(UIHostingController(rootView: sheet), animated: true)
        }
    }

    private lazy var mainHostingController = UIHostingController(rootView: mainView)
    private var filterHostingController: UIHostingController<SearchFilterHeaderView>?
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
        // keep the last result row clear of the floating tab
        // capsule in the new layout (the system tab bar already
        // provides this inset in the old layout)
        additionalSafeAreaInsets.bottom = AppSettings.appearance.browseHomeLayoutEnabled ? 96 : 0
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
        // a remembered scope whose source is gone falls back to aggregate
        if !scopeSourceKey.isEmpty && scopeSource == nil {
            scopeSourceKey = ""
            AppSettings.browse.aggregateSearchScopeKey.set("")
        }
        applyScope()
        updateGlobeMenu()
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
        viewModel.forceResearch()
    }

    private func applyScope() {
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
            sourceFilters = SearchFilterCache.cached(for: scopeSource.key)
            SearchFilterCache.prefetch(source: scopeSource)
        } else {
            viewModel.sources = allSources
            viewModel.searchFilters = []
            enabledSourceFilters = []
            sourceFilters = nil
        }
        updateScopeBar()
        updateHostingControllers()
    }

    // the filter chips row lives in the search bar's scope container,
    // shown only for a single-source scope
    private func updateScopeBar() {
        let showsFilters = scopeSource != nil
        searchController.searchBar.showsScopeBar = showsFilters
        guard showsFilters, let filterHeaderView else {
            filterHostingController?.view.removeFromSuperview()
            filterHostingController = nil
            return
        }
        searchController.searchBar.scopeButtonTitles = [""]
        searchController.searchBar.scopeBarBackgroundImage = UIImage()
        (searchController.searchBar.value(forKey: "_scopeBar") as? UIView)?.isHidden = true

        if filterHostingController == nil {
            let hosting = UIHostingController(rootView: filterHeaderView)
            hosting.view.backgroundColor = .clear
            hosting.view.clipsToBounds = false
            hosting.view.translatesAutoresizingMaskIntoConstraints = false
            filterHostingController = hosting
        } else {
            filterHostingController?.rootView = filterHeaderView
        }
        guard
            let hosting = filterHostingController,
            let containerView = searchController.searchBar.value(forKey: "_scopeBarContainerView") as? UIView,
            hosting.view.superview !== containerView
        else {
            return
        }
        hosting.view.removeFromSuperview()
        containerView.clipsToBounds = false
        containerView.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: containerView.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.trailingAnchor)
        ])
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
            Task {
                await sourceController.viewModel.setTitleQuery(searchText)
                await sourceController.viewModel.setCurrentPage(1)
                await sourceController.viewModel.setManga(result.result.entries.map { $0.toOld().toInfo() })
                await sourceController.viewModel.setHasMore(result.result.hasNextPage)
                navigationController?.pushViewController(sourceController, animated: true)
            }
        } else {
            // that source's results page, with its filter chips row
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
