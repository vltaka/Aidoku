//
//  SourceViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 1/23/22.
//

import UIKit
import SafariServices

class SourceViewController: OldMangaCollectionViewController {

    let viewModel = SourceViewModel()

    let source: Source
    var hidesListings = false

    private var ignoreOptionChange = false
    private var dataSourceUpdateGeneration = UUID()
    private var contentGeneration = UUID()
    private var coverPreparationTask: Task<PreparedWaterfallCovers, Never>?
    private var replacesPreparedCovers = true
    private var requestedSearchQuery: String?
    private var storedTabBarAppearance: UITabBarAppearance?

    private struct PreparedContentUpdate {
        let generation: UUID
        let snapshot: NSDiffableDataSourceSnapshot<Section, MangaInfo>
        let covers: PreparedWaterfallCovers?
        let hasMore: Bool
    }
    private var pendingPreparedContentUpdate: PreparedContentUpdate?

    private lazy var refreshControl = UIRefreshControl()

    private lazy var activityIndicator: UIActivityIndicatorView = {
        let activityIndicator = UIActivityIndicatorView(style: .medium)
        activityIndicator.startAnimating()
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        return activityIndicator
    }()

    init(source: Source) {
        self.source = source
        super.init()
        Task {
            await viewModel.setSource(source)
        }
    }

    override func configure() {
        super.configure()

        title = source.manifest.info.name
        if UIDevice.current.userInterfaceIdiom != .pad {
            navigationItem.hidesSearchBarWhenScrolling = false
        }

        collectionView.keyboardDismissMode = .onDrag

        if source.titleSearchable {
            let searchController = UISearchController(searchResultsController: nil)
            searchController.searchResultsUpdater = self
            searchController.obscuresBackgroundDuringPresentation = false
            Task {
                let query = await viewModel.titleQuery
                let bar = searchController.searchBar
                guard !searchController.isActive, !bar.searchTextField.isFirstResponder,
                      bar.searchTextField.markedTextRange == nil, (bar.text ?? "").isEmpty,
                      bar.text != query else { return }
                bar.text = query
            }
            navigationItem.searchController = searchController
        }

        refreshControl.addTarget(self, action: #selector(refresh(_:)), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        // header view
        let registration = UICollectionView.SupplementaryRegistration<MangaListSelectionHeader>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, _ in
            guard let self = self else { return }
            Task {
                let listings = await self.viewModel.listings
                let currentListing = await self.viewModel.currentListing
                header.delegate = self
                header.title = NSLocalizedString("LIST_HEADER")
                header.options = listings.map { $0.name } + [NSLocalizedString("LIST_ALL")]
                header.selectedOption = currentListing != nil
                    ? listings.firstIndex(of: currentListing!) ?? 0
                    : listings.count
                header.filterButton.alpha = self.source.filterable ? 1 : 0
                header.filterButton.addTarget(self, action: #selector(self.openFilterPopover), for: .touchUpInside)
            }
        }

        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            if kind == UICollectionView.elementKindSectionHeader {
                return collectionView.dequeueConfiguredReusableSupplementary(
                    using: registration,
                    for: indexPath
                )
            }
            return nil
        }

        view.addSubview(activityIndicator)

        updateNavbarItems(showFilterButton: false) // don't show filter button before filters/listings load

        // load initial data
        let generation = contentGeneration
        Task {
            guard !Task.isCancelled, contentGeneration == generation else { return }
            if !hidesListings {
                await viewModel.loadListings()
                guard !Task.isCancelled, contentGeneration == generation else { return }
                self.collectionView.collectionViewLayout = self.makeCollectionViewLayout(
                    showHeader: await !viewModel.listings.isEmpty
                )
                updateHeaderListing()
            }
            if source.filterable {
                await viewModel.loadFilters()
                if await viewModel.listings.isEmpty {
                    updateNavbarItems(listingsHidden: true) // add filter button to navbar
                }
            }
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await viewModel.loadNextMangaPage()
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await updateDataSource()
        }
    }

    override func constrain() {
        super.constrain()

        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func observe() {
        super.observe()
        // refresh when languages change
        addObserver(forName: "\(source.id).languages") { [weak self] _ in
            guard let self = self else { return }
            self.refresh()
        }
    }

    private func invalidatePreparedContent(replacing: Bool = true) {
        contentGeneration = UUID()
        dataSourceUpdateGeneration = UUID()
        coverPreparationTask?.cancel()
        coverPreparationTask = nil
        pendingPreparedContentUpdate = nil
        if replacing { replacesPreparedCovers = true }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true else { return }
        if let coordinator = transitionCoordinator, coordinator.isInteractive {
            coordinator.notifyWhenInteractionChanges { [weak self] context in
                if !context.isCancelled { self?.invalidatePreparedContent(replacing: false) }
            }
        } else {
            invalidatePreparedContent(replacing: false)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // fix tab bar background turning clear when presenting
        storedTabBarAppearance = navigationController?.tabBarController?.tabBar.scrollEdgeAppearance
        let tabBarAppearance = UITabBarAppearance()
        tabBarAppearance.configureWithOpaqueBackground()
        navigationController?.tabBarController?.tabBar.scrollEdgeAppearance = tabBarAppearance
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // hack to show search bar on initial presentation
        if !navigationItem.hidesSearchBarWhenScrolling {
            navigationItem.hidesSearchBarWhenScrolling = !hidesListings // if hiding listings, make search bar sticky
        }

        // reset tab bar background fix
        navigationController?.tabBarController?.tabBar.scrollEdgeAppearance = storedTabBarAppearance
    }

    override func configure(cell: MangaGridCell, info: MangaInfo, indexPath: IndexPath) {
        cell.identifier = info.id
        cell.title = TitleTranslationStore.shared.translatedTitle(
            sourceKey: info.id.sourceKey,
            mangaKey: info.id.mangaKey
        ) ?? info.title
        cell.setTranslateBadge(
            sourceKey: info.id.sourceKey,
            mangaKey: info.id.mangaKey,
            originalTitle: info.title ?? ""
        )
        Task {
            let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { context in
                CoreDataManager.shared.hasLibraryManga(
                    mangaId: info.id,
                    context: context
                )
            }
            guard cell.identifier == info.id else { return }
            cell.showsBookmark = inLibrary
            await cell.loadImage(url: info.coverUrl)
        }
    }

    // collection view layout with header
    func makeCollectionViewLayout(showHeader: Bool) -> UICollectionViewLayout {
        let layout = makeCollectionViewLayout()
        guard let layout = layout as? UICollectionViewCompositionalLayout else { return layout }

        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.interSectionSpacing = layout.configuration.interSectionSpacing
        if showHeader {
            let globalHeader = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .absolute(40)
                ),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            config.boundarySupplementaryItems = [globalHeader]
        }
        layout.configuration = config

        return layout
    }

    func updateNavbarItems(showFilterButton: Bool = true, listingsHidden: Bool = false) {
        var items = [
            UIBarButtonItem(
                image: UIImage(systemName: "ellipsis"),
                style: .plain,
                target: self,
                action: #selector(openInfoPage)
            )
        ]
        // show filter button in navbar if header is hidden
        if showFilterButton && source.filterable && (hidesListings || listingsHidden) {
            items.append(
                UIBarButtonItem(
                    image: UIImage(systemName: "line.3.horizontal.decrease.circle"),
                    style: .plain,
                    target: self,
                    action: #selector(openFilterPopover)
                )
            )
        }
        // show safari button if source has a url to open
        if source.manifest.info.url != nil || !(source.manifest.info.urls?.isEmpty ?? true) {
            items.append(
                UIBarButtonItem(
                    image: UIImage(systemName: "safari"),
                    style: .plain,
                    target: self,
                    action: #selector(openSourceWebView)
                )
            )
        }
        let finalItems = items // switch to constant
        Task { @MainActor in
            navigationItem.rightBarButtonItems = finalItems
        }
    }

    func updateHeaderListing() {
        guard let header = (collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(index: 0)
        ) as? MangaListSelectionHeader) else { return }
        Task {
            let listings = await viewModel.listings
            let currentListing = await viewModel.currentListing
            let listingOption = currentListing != nil
                ? listings.firstIndex(of: currentListing!) ?? 0
                : listings.count
            ignoreOptionChange = true
            header.setSelectedOption(listingOption)
        }
    }

    @objc func refresh(_ refreshControl: UIRefreshControl? = nil) {
        invalidatePreparedContent()
        let generation = contentGeneration
        Task {
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await viewModel.setCurrentPage(nil)
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await viewModel.loadNextMangaPage()
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await updateDataSource()
            guard !Task.isCancelled, contentGeneration == generation else { return }
            refreshControl?.endRefreshing()
            for cell in collectionView.visibleCells {
                if let indexPath = collectionView.indexPath(for: cell) {
                    collectionView(collectionView, willDisplay: cell, forItemAt: indexPath)
                }
            }
        }
    }

    @objc func openInfoPage() {
        let infoController = UINavigationController(rootViewController: SourceInfoViewController(source: source))
        present(infoController, animated: true)
    }

    @objc func openFilterPopover() {
        // save current filters to compare with when done
        Task {
            viewModel.saveSelectedFilters()
            let vc = await FilterModalViewController(filters: viewModel.filters, selectedFilters: viewModel.selectedFilters)
            vc.delegate = self
            vc.resetButton.addTarget(self, action: #selector(resetSelectedFilters), for: .touchUpInside)
            vc.modalPresentationStyle = .overFullScreen
            present(vc, animated: false)
        }
    }

    @objc func openSourceWebView() {
        let url: URL?
        if let urlString = source.manifest.info.url {
            url = URL(string: urlString)
        } else if let urlString = source.manifest.info.urls?.first  {
            url = URL(string: urlString)
        } else {
            url = nil
        }
        if let url, url.scheme == "http" || url.scheme == "https" {
            let safariViewController = SFSafariViewController(url: url)
            present(safariViewController, animated: true)
        }
    }

    @objc func resetSelectedFilters() {
        Task {
            await viewModel.resetSelectedFilters()
        }
    }
}

// MARK: Collection View Delegate
extension SourceViewController {
    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        let generation = contentGeneration
        Task {
            let mangaCount = await viewModel.manga.count
            let hasMore = await viewModel.hasMore
            guard !Task.isCancelled, contentGeneration == generation else { return }
            if indexPath.row == mangaCount - 1 && hasMore {
                await viewModel.loadNextMangaPage()
                guard !Task.isCancelled, contentGeneration == generation else { return }
                await updateDataSource()
            }
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard
            let indexPath = indexPaths.first,
            let mangaInfo = dataSource.itemIdentifier(for: indexPath)
        else {
            return nil
        }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] actions -> UIMenu? in
            var actions: [UIMenuElement] = []

            // library option
            actions.append(UIDeferredMenuElement { [weak self] completion in
                guard let self else { return }

                Task {
                    let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { context in
                        CoreDataManager.shared.hasLibraryManga(mangaId: mangaInfo.id, context: context)
                    }
                    if inLibrary {
                        completion([UIAction(
                            title: NSLocalizedString("REMOVE_FROM_LIBRARY"),
                            image: UIImage(systemName: "trash"),
                            attributes: .destructive
                        ) { _ in
                            Task {
                                await MangaManager.shared.removeFromLibrary(mangaId: mangaInfo.id)
                                self.refreshCells(for: [mangaInfo])
                            }
                        }])
                    } else {
                        completion([UIAction(
                            title: NSLocalizedString("ADD_TO_LIBRARY"),
                            image: UIImage(systemName: "plus.circle")
                        ) { _ in
                            let entry = mangaInfo.toManga().toNew()
                            Task {
                                if await MangaManager.shouldAskForCategories() { // open category select view
                                    let viewController = UINavigationController(rootViewController: CategorySelectViewController(manga: entry))
                                    self.present(viewController, animated: true)
                                } else {
                                    await MangaManager.shared.addToLibrary(
                                        manga: entry,
                                        fetchMangaDetails: true
                                    )
                                    self.refreshCells(for: [mangaInfo])
                                }
                            }
                        }])
                    }
                }
            })

            // share option
            if let url = mangaInfo.url {
                actions.append(UIAction(
                    title: NSLocalizedString("SHARE"),
                    image: UIImage(systemName: "square.and.arrow.up")
                ) { [weak self] _ in
                    guard let self = self else { return }

                    let activityViewController = UIActivityViewController(
                        activityItems: [url],
                        applicationActivities: nil
                    )
                    activityViewController.popoverPresentationController?.sourceView = self.view
                    activityViewController.popoverPresentationController?.sourceRect = CGRect(origin: point, size: .zero)

                    self.present(activityViewController, animated: true)
                })
            }

            return UIMenu(title: "", children: actions)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        self.collectionView(collectionView, contextMenuConfigurationForItemsAt: [indexPath], point: point)
    }
}

// MARK: - Data Source
extension SourceViewController {

    func updateDataSource() async {
        guard !Task.isCancelled else { return }
        let generation = UUID()
        dataSourceUpdateGeneration = generation
        coverPreparationTask?.cancel()
        coverPreparationTask = nil
        let manga = await viewModel.uniqueManga() // ensure unique elements for data source
        guard !Task.isCancelled, dataSourceUpdateGeneration == generation else { return }
        let hasMore = await viewModel.hasMore
        guard !Task.isCancelled, dataSourceUpdateGeneration == generation else { return }
        var prepared: PreparedWaterfallCovers?
        if let pendingPreparedContentUpdate {
            prepared = pendingPreparedContentUpdate.covers
        } else {
            prepared = replacesPreparedCovers ? nil : preparedWaterfallCovers
        }

        if collectionView.collectionViewLayout is MangaWaterfallLayout,
           AppSettings.appearance.layout.get() == .waterfall {
            let runnerSource = await SourceManager.shared.source(for: source.key)
            let currentManga = await viewModel.uniqueManga()
            guard !Task.isCancelled, dataSourceUpdateGeneration == generation, currentManga == manga else { return }
            let width = CoverAspectPreloader.itemWidth(
                containerWidth: collectionView.bounds.width > 0 ? collectionView.bounds.width : UIScreen.main.bounds.width,
                isLandscape: collectionView.bounds.width > collectionView.bounds.height
            )
            let unpreparedManga = manga.filter {
                prepared?.aspectRatio(sourceKey: $0.id.sourceKey, url: $0.coverUrl?.absoluteString) == nil
            }
            let task = Task {
                await CoverAspectPreloader.prepare(
                    urls: unpreparedManga.map { $0.coverUrl?.absoluteString },
                    source: runnerSource,
                    downsampleWidth: width
                )
            }
            coverPreparationTask = task
            let batch = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            let currentMangaAfterPreparation = await viewModel.uniqueManga()
            guard !Task.isCancelled, !task.isCancelled,
                  dataSourceUpdateGeneration == generation, currentMangaAfterPreparation == manga
            else { return }
            coverPreparationTask = nil
            var normalizedBatch = PreparedWaterfallCovers()
            for info in unpreparedManga {
                guard let url = info.coverUrl?.absoluteString else { continue }
                let ratio = batch.aspectRatio(sourceKey: runnerSource?.key, url: url) ?? (2.0 / 3.0)
                normalizedBatch.ratios[PreparedWaterfallCovers.key(sourceKey: info.id.sourceKey, url: url)] = ratio
            }
            if prepared == nil { prepared = PreparedWaterfallCovers() }
            prepared?.merge(normalizedBatch)
        }
        let currentManga = await viewModel.uniqueManga()
        guard !Task.isCancelled, dataSourceUpdateGeneration == generation, currentManga == manga else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, MangaInfo>()
        snapshot.appendSections([.regular])
        snapshot.appendItems(manga)
        pendingPreparedContentUpdate = PreparedContentUpdate(
            generation: generation,
            snapshot: snapshot,
            covers: prepared,
            hasMore: hasMore
        )
        performWhenCollectionIsIdle { [weak self] in
            self?.flushPreparedContentUpdate()
        }
    }

    private func flushPreparedContentUpdate() {
        guard !collectionView.isTracking, !collectionView.isDragging, !collectionView.isDecelerating,
              let update = pendingPreparedContentUpdate,
              dataSourceUpdateGeneration == update.generation
        else { return }
        pendingPreparedContentUpdate = nil
        var snapshot = update.snapshot
        if let covers = update.covers, replacesPreparedCovers {
            let current = dataSource.snapshot()
            let existing = current.itemIdentifiers
            let changed = snapshot.itemIdentifiers.filter { item in
                guard let index = current.indexOfItem(item) else { return false }
                let old = existing[index]
                let before = preparedWaterfallCovers?.aspectRatio(sourceKey: old.id.sourceKey, url: old.coverUrl?.absoluteString)
                let after = covers.aspectRatio(sourceKey: item.id.sourceKey, url: item.coverUrl?.absoluteString)
                return before != after || old.coverUrl != item.coverUrl
            }
            if !changed.isEmpty { snapshot.reloadItems(changed) }
        }
        preparedWaterfallCovers = update.covers
        replacesPreparedCovers = false

        if update.snapshot.numberOfItems == 0 && update.hasMore {
            activityIndicator.startAnimating()
            UIView.animate(withDuration: 0.3) {
                self.activityIndicator.alpha = 1
            }
        } else if activityIndicator.alpha == 1 {
            UIView.animate(withDuration: 0.3) {
                self.activityIndicator.alpha = 0
            } completion: { _ in
                self.activityIndicator.stopAnimating()
            }
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        if !snapshot.reloadedItemIdentifiers.isEmpty {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    func refreshCells(for mangaInfo: [MangaInfo]) {
        var snapshot = dataSource.snapshot()
        let presentItems = Set(snapshot.itemIdentifiers)
        let items = mangaInfo.filter { presentItems.contains($0) }
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot)
    }
}

// MARK: - Search Results
extension SourceViewController: UISearchResultsUpdating {

    func updateSearchResults(for searchController: UISearchController) {
        guard searchController.searchBar.searchTextField.markedTextRange == nil else { return }
        var query = searchController.searchBar.text
        if query?.isEmpty ?? false {
            query = nil
        }
        guard query != requestedSearchQuery else { return }
        requestedSearchQuery = query
        invalidatePreparedContent()
        let generation = contentGeneration
        Task {
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await viewModel.setCurrentListing(nil)
            guard !Task.isCancelled, contentGeneration == generation else { return }
            updateHeaderListing()
            let success = await viewModel.search(titleQuery: query)
            guard !Task.isCancelled, contentGeneration == generation else { return }
            if success {
                await updateDataSource()
            }
        }
    }
}

// MARK: - Listing Header Delegate
extension SourceViewController: MangaListSelectionHeaderDelegate {
    func optionSelected(_ index: Int) {
        guard !ignoreOptionChange else {
            ignoreOptionChange = false
            return
        }
        invalidatePreparedContent()
        let generation = contentGeneration
        Task {
            guard !Task.isCancelled, contentGeneration == generation else { return }
            if await index == viewModel.listings.count { // "all" listing
                await viewModel.setCurrentListing(nil)
                Task {
                    await CoreDataManager.shared.setListing(sourceKey: source.id, listing: 0)
                }
            } else {
                // remove search query when switching to listing
                requestedSearchQuery = nil
                navigationItem.searchController?.searchBar.text = nil
                await viewModel.setTitleQuery(nil)
                guard !Task.isCancelled, contentGeneration == generation else { return }
                await viewModel.setCurrentListing(index)
                Task {
                    await CoreDataManager.shared.setListing(sourceKey: source.id, listing: index + 1)
                }
            }
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await viewModel.setCurrentPage(nil)
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await viewModel.loadNextMangaPage()
            guard !Task.isCancelled, contentGeneration == generation else { return }
            await updateDataSource()
        }
    }
}

// MARK: - Filter Modal Delegate
extension SourceViewController: MiniModalDelegate {
    func modalWillDismiss() {
        Task {
            let shouldRefresh = viewModel.savedFiltersDiffer()
            viewModel.clearSavedFilters()
            if shouldRefresh {
                invalidatePreparedContent()
                let generation = contentGeneration
                await viewModel.setCurrentPage(nil)
                guard !Task.isCancelled, contentGeneration == generation else { return }
                await viewModel.setCurrentListing(nil)
                guard !Task.isCancelled, contentGeneration == generation else { return }
                updateHeaderListing()
                await viewModel.loadNextMangaPage()
                guard !Task.isCancelled, contentGeneration == generation else { return }
                await updateDataSource()
            }
        }
    }
}
