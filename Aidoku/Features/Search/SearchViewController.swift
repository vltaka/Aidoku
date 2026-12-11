//
//  SearchViewController.swift
//  Aidoku
//
//  Created by Skitty on 11/14/25.
//

import AidokuRunner
import Combine
import SwiftUI

class SearchViewController: UIViewController {
    private let viewModel = SearchContentView.ViewModel()
    private let searchController: UISearchController = .init(searchResultsController: nil)

    private var isSearchBarActive = false
    private var waitingForSearchPresentation = false
    private var hasLoadedSources = false
    private var sourceLoadGeneration = UUID()
    private var cancellables = Set<AnyCancellable>()

    private var sources: [AidokuRunner.Source] = [] {
        didSet {
            viewModel.sources = sources
            loadSourceLanguages()
        }
    }
    private var searchText: String = "" {
        didSet {
            updateHostingControllers()
        }
    }
    private var searchCommitToggle: Bool = false {
        didSet {
            updateHostingControllers()
        }
    }
    private var filters: [FilterValue] = [] {
        didSet {
            viewModel.filters = filters
            updateHostingControllers()
            saveFilters()
        }
    }
    private var sourceLanguages: [(title: String, value: String)] = [] {
        didSet {
            updateHostingControllers()
        }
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
    private var filtersBinding: Binding<[FilterValue]> {
        .init(
            get: { [weak self] in self?.filters ?? [] },
            set: { [weak self] in self?.filters = $0 }
        )
    }

    private var mainView: SearchContentView {
        SearchContentView(
            viewModel: viewModel,
            searchText: searchTextBinding,
            searchCommitToggle: searchCommitToggleBinding,
            filters: filtersBinding,
            openResult: { [weak self] result in
                self?.open(result: result)
            },
            dismissKeyboard: { [weak self] in
                self?.searchController.searchBar.resignFirstResponder()
            },
            path: NavigationCoordinator(rootViewController: self)
        )
    }
    private var headerView: FilterHeaderView {
        var filters: [AidokuRunner.Filter] = [
            .init(
                id: "contentRating",
                title: NSLocalizedString("CONTENT_RATING"),
                value: .multiselect(.init(
                    canExclude: true,
                    options: SourceContentRating.allCases.map { $0.title },
                    ids: SourceContentRating.allCases.map { $0.toString() }
                ))
            )
        ]
        if !sourceLanguages.isEmpty {
            filters.append(
                .init(
                    id: "languages",
                    title: NSLocalizedString("LANGUAGES"),
                    value: .multiselect(.init(
                        canExclude: true,
                        usesTagStyle: true,
                        options: sourceLanguages.map { $0.title },
                        ids: sourceLanguages.map { $0.value }
                    ))
                )
            )
        }
        if !sources.isEmpty {
            filters.append(
                .init(
                    id: "sources",
                    title: NSLocalizedString("SOURCES"),
                    value: .multiselect(.init(
                        canExclude: true,
                        options: sources.map { $0.name },
                        ids: sources.map { $0.key }
                    ))
                )
            )
        }
        return FilterHeaderView(
            filters: filters,
            enabledFilters: filtersBinding,
            onFilterSheetDismiss: { [weak self] in
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard !Task.isCancelled else { return }
                    if self?.isSearchBarActive == true {
                        self?.searchController.searchBar.becomeFirstResponder()
                    }
                }
            }
        )
    }

    private lazy var mainHostingController = UIHostingController(rootView: mainView)
    private lazy var headerHostingController = {
        let headerHostingController = UIHostingController(rootView: headerView)
        headerHostingController.view.backgroundColor = .clear
        headerHostingController.view.clipsToBounds = false
        headerHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        return headerHostingController
    }()

    init() {
        super.init(nibName: nil, bundle: nil)
        // fix search bar not activating on first present
        navigationItem.searchController = searchController
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configure()
        constrain()
        observe()
    }

    func configure() {
        title = NSLocalizedString("SEARCH")
        view.backgroundColor = .systemBackground

        if #available(iOS 16, *) {
            navigationItem.preferredSearchBarPlacement = .stacked
        }

        // the same two settings the source search page carries: its
        // comment there spells out that the large title's collapse
        // animation forces the search bar — with the filter row the
        // scope container holds — and the content safe area to
        // relayout in the same instant, which is what shoved the
        // filter row up over the search field here while scrolling
        // (and left it misplaced after the tab jump in, until a
        // round trip forced the bar to lay out again). This page's
        // navigation bar has large titles on, and the search bar
        // hides on scroll by default, so both animations were live.
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.hidesSearchBarWhenScrolling = false
        searchController.hidesNavigationBarDuringPresentation = true
        searchController.searchBar.delegate = self
        searchController.delegate = self

        // add search filters to scope bar
        searchController.searchBar.showsScopeBar = true
        searchController.searchBar.scopeButtonTitles = [""]
        (searchController.searchBar.value(forKey: "_scopeBar") as? UIView)?.isHidden = true

        if
            let containerView = searchController.searchBar.value(forKey: "_scopeBarContainerView") as? UIView,
            !containerView.subviews.contains(where: { String(describing: $0.classForCoder).contains("UIHostingView") })
        {
            containerView.clipsToBounds = false
            containerView.addSubview(headerHostingController.view)

            NSLayoutConstraint.activate([
                headerHostingController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
                headerHostingController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
                headerHostingController.view.leadingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.leadingAnchor),
                headerHostingController.view.trailingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.trailingAnchor)
            ])
        }

        addChild(mainHostingController)
        view.addSubview(mainHostingController.view)
        mainHostingController.didMove(toParent: self)

        let filtersData = UserDefaults.standard.data(forKey: "Search.filters")
        if let filtersData {
            let enabledFilters = try? JSONDecoder().decode([FilterValue].self, from: filtersData)
            filters = enabledFilters ?? []
        }

        Task {
            await loadSources()
        }
    }

    func constrain() {
        mainHostingController.view.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            mainHostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            mainHostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mainHostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mainHostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func observe() {
        NotificationCenter.default.publisher(for: .updateSourceList)
            .sink { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.loadSources()
                }
            }
            .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // fixes scope bar being hidden when dismissing and re-presenting the view
        if let containerView = searchController.searchBar.value(forKey: "_scopeBarContainerView") as? UIView {
            containerView.alpha = 1
            containerView.isHidden = false
        }
        // the history list lays out against a zero top inset until the
        // search bar finishes activating, so for a moment it paints
        // over the filter chips; keep it hidden until the transition
        // is over, then fade it in at its settled position. Note: tab
        // selection delivers animated == false here, so this must not
        // be gated on the flag (the first attempt was, and never hid)
        mainHostingController.view.layer.removeAllAnimations()
        mainHostingController.view.alpha = 0
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard mainHostingController.view.alpha == 0 else { return }
        if searchController.isBeingPresented {
            // the search bar is still sliding in and the list's top
            // inset with it; didPresentSearchController fades the
            // list in once it has docked. The delayed call is a
            // safety net in case that callback doesn't arrive.
            waitingForSearchPresentation = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, waitingForSearchPresentation else { return }
                fadeInSearchContent()
            }
        } else {
            // no presentation in flight (e.g. returning from a pushed
            // page); the list never mislays out, fade it straight in
            restoreSearchBarText()
            fadeInSearchContent()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // an interrupted transition must not leave the list invisible
        waitingForSearchPresentation = false
        mainHostingController.view.alpha = 1
    }

    private func fadeInSearchContent() {
        waitingForSearchPresentation = false
        // the page has settled (the search bar has docked, or no
        // presentation happened): make the bar lay itself out once in
        // its final configuration, so the filter row it carries lands
        // at its true height instead of keeping a frame from
        // mid-transition — the same relayout a round trip to another
        // page used to force by accident
        searchController.searchBar.setNeedsLayout()
        searchController.searchBar.layoutIfNeeded()
        guard mainHostingController.view.alpha == 0 else { return }
        UIView.animate(withDuration: 0.2) {
            self.mainHostingController.view.alpha = 1
        }
    }

    // presenting the search controller rebuilds its search bar, which
    // drops text that was set on it beforehand (e.g. by a title tap
    // jumping here); the page state still holds the query, so put it
    // back once the bar exists
    private func restoreSearchBarText() {
        if searchController.searchBar.text != searchText {
            searchController.searchBar.text = searchText
        }
    }

    func search(for query: String) {
        loadViewIfNeeded()
        viewModel.isLoading = !query.isEmpty
        searchText = query
        searchController.searchBar.text = query

        Task {
            if !hasLoadedSources {
                await loadSources()
            }
            guard searchText == query else { return }
            viewModel.search(query: query, delay: false)
        }
    }

    private func updateHostingControllers() {
        mainHostingController.rootView = mainView
        headerHostingController.rootView = headerView
    }

    private func loadSources() async {
        let generation = UUID()
        sourceLoadGeneration = generation
        let loadedSources = await SourceManager.shared.getLoadedSources(sorted: true)
        guard !Task.isCancelled, sourceLoadGeneration == generation else { return }
        sources = loadedSources
        hasLoadedSources = true

        // ensure filters don't reference removed sources
        filters = filters.compactMap {
            switch $0 {
                case let .multiselect(id, included, excluded):
                    if id == "sources" {
                        let validSourceIds = Set(sources.map { $0.key })
                        let filteredIncluded = included.filter { validSourceIds.contains($0) }
                        let filteredExcluded = excluded.filter { validSourceIds.contains($0) }
                        if filteredIncluded.isEmpty && filteredExcluded.isEmpty {
                            return nil
                        }
                        return .multiselect(
                            id: id,
                            included: filteredIncluded,
                            excluded: filteredExcluded
                        )
                    }
                default:
                    break
            }
            return $0
        }
        viewModel.updateSources(sources)
    }

    private func loadSourceLanguages() {
        var languages: Set<String> = []
        for source in viewModel.sources {
            languages.formUnion(source.getSelectedLanguages())
        }
        let hasMulti = languages.remove("multi") != nil
        var sortedLanguages = languages.sorted()
        if hasMulti {
            sortedLanguages.insert("multi", at: 0)
        }
        sourceLanguages = sortedLanguages.map { code in
            (
                title: SourceLanguage.displayName(for: code),
                value: code
            )
        }

        // ensure filters don't reference removed languages
        filters = filters.compactMap {
            switch $0 {
                case let .multiselect(id, included, excluded):
                    if id == "languages" {
                        let validLanguages = Set(sourceLanguages.map { $0.value })
                        let filteredIncluded = included.filter { validLanguages.contains($0) }
                        let filteredExcluded = excluded.filter { validLanguages.contains($0) }
                        if filteredIncluded.isEmpty && filteredExcluded.isEmpty {
                            return nil
                        }
                        return .multiselect(
                            id: id,
                            included: filteredIncluded,
                            excluded: filteredExcluded
                        )
                    }
                default:
                    break
            }
            return $0
        }
    }

    private func saveFilters() {
        let filtersData = try? JSONEncoder().encode(filters)
        if let filtersData {
            UserDefaults.standard.setValue(filtersData, forKey: "Search.filters")
        }
    }

    private func open(result: SearchContentView.ViewModel.SearchResult) {
        guard result.query == searchText else { return }
        let query = result.query
        if let legacySource = result.source.legacySource {
            let sourceController = SourceViewController(source: legacySource)
            sourceController.hidesListings = true
            sourceController.navigationItem.searchController?.searchBar.text = query
            Task {
                await sourceController.viewModel.setTitleQuery(query)
                await sourceController.viewModel.setCurrentPage(1)
                await sourceController.viewModel.setManga(result.result.entries.map { $0.toOld().toInfo() })
                await sourceController.viewModel.setHasMore(result.result.hasNextPage)
                navigationController?.pushViewController(sourceController, animated: true)
            }
        } else {
            let sourceController = NewSourceViewController(source: result.source, onlySearch: true, searchQuery: query)
            navigationController?.pushViewController(sourceController, animated: true)
        }
    }
}

// MARK: UISearchBarDelegate
extension SearchViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        // update search text for the search results
        self.searchText = searchText
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        // trigger search commit (immediate search without delay)
        self.searchCommitToggle.toggle()
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchText = ""
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        isSearchBarActive = true
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        isSearchBarActive = false
    }
}

extension SearchViewController: UISearchControllerDelegate {
    // a presentation that starts after the page already appeared
    // (tapping the search field by hand) mislays the list out the
    // same way; hide it again and let the dock fade it back in
    func willPresentSearchController(_ searchController: UISearchController) {
        mainHostingController.view.layer.removeAllAnimations()
        mainHostingController.view.alpha = 0
    }

    func didPresentSearchController(_ searchController: UISearchController) {
        restoreSearchBarText()
        fadeInSearchContent()
    }
}
