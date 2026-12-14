//
//  MangaCollectionViewController.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import Combine
import SwiftUI

class MangaCollectionViewController: BaseCollectionViewController {
    var usesListLayout = false

    var preparedWaterfallCovers: PreparedWaterfallCovers?

    private var waterfallRelayoutWorkItem: DispatchWorkItem?
    private var pendingWaterfallRelayout = false
    private var pendingCoverURLs = Set<String>()
    private var pendingGlobalTitleRefresh = false
    private var pendingTitleKeys = Set<String>()
    private var pendingDataSourceSnapshot: NSDiffableDataSourceSnapshot<Section, AidokuRunner.Manga>?

    private func waterfallAspectRatio(sourceKey: String?, url: String?) -> CGFloat {
        if let preparedWaterfallCovers {
            return preparedWaterfallCovers.aspectRatio(sourceKey: sourceKey, url: url) ?? (2.0 / 3.0)
        }
        return CoverAspectCache.shared.aspectRatio(for: url) ?? (2.0 / 3.0)
    }

    /// Coalesce cover updates while idle; scroll-end callbacks drain pending work.
    func scheduleWaterfallRelayout() {
        guard collectionView.collectionViewLayout is MangaWaterfallLayout else { return }
        pendingWaterfallRelayout = true
        waterfallRelayoutWorkItem?.cancel()
        waterfallRelayoutWorkItem = nil
        guard !collectionView.isTracking, !collectionView.isDragging, !collectionView.isDecelerating else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.flushPendingCollectionUpdates()
        }
        waterfallRelayoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    lazy var dataSource = makeDataSource()
    lazy var refreshControl = UIRefreshControl()
    lazy var errorView = SourceErrorView()
    private lazy var continueLoadingButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle(NSLocalizedString("CONTINUE"), for: .normal)
        button.addTarget(self, action: #selector(continueLoading), for: .touchUpInside)
        button.isHidden = true
        return button
    }()
    var onContinueLoading: (() -> Void)?
    private var bookmarkOverrides: [MangaIdentifier: Bool] = [:]

    var entries: [AidokuRunner.Manga] = []
    var bookmarkedItems: Set<String> = []

    /// The scroll anchor recorded while browsing: the identity of
    /// the first visible entry and how far its top sits from the
    /// top of the visible area. Backgrounding the app can lose this
    /// page's scroll position (nothing reloads — the collection
    /// view simply comes back at the top), so on return the anchor
    /// is what the position is restored from (glak).
    private var savedScrollAnchor: (key: String, delta: CGFloat)?
    /// Set when the app backgrounds while this page is scrolled
    /// deep; while it is set, anchor recording is frozen, so the
    /// reset position at the top cannot overwrite the deep anchor
    /// before the restore lands (the self-poisoning the listing
    /// pages' restore had to learn about).
    private var scrollRestorePending = false
    private var isRestoringScroll = false

    struct SkeletonView: View {
        let usesListLayout: Bool
        let containerWidth: CGFloat

        var body: some View {
            if usesListLayout {
                PlaceholderMangaHomeList.mainView(itemCount: 10)
                    .redacted(reason: .placeholder)
                    .shimmering()
            } else {
                GeometryReader { geometry in
                    HomeGridView.placeholder(width: containerWidth, availableWidth: geometry.size.width)
                }
            }
        }
    }
    lazy var skeletonViewController = {
        let hostingController = UIHostingController(rootView: SkeletonView(usesListLayout: usesListLayout, containerWidth: 0))
        hostingController.view.backgroundColor = .clear
        hostingController.view.clipsToBounds = false
        return hostingController
    }()

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        prioritizeVisibleTitles()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        if scrollRestorePending, UIApplication.shared.applicationState == .active {
            attemptScrollRestore()
        }

        let width = collectionView.bounds.width
        guard skeletonViewController.parent != nil, skeletonViewController.rootView.containerWidth != width else { return }
        skeletonViewController.rootView = SkeletonView(usesListLayout: usesListLayout, containerWidth: width)
    }

    override func configure() {
        super.configure()
        collectionView.dataSource = dataSource
        collectionView.contentInset = UIEdgeInsets(
            top: 0,
            left: 0,
            bottom: 10,
            right: 0
        )
        collectionView.keyboardDismissMode = .onDrag

        // pull to refresh
        refreshControl.addTarget(self, action: #selector(refresh(_:)), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        errorView.hide(animated: false)
        view.addSubview(errorView)
        view.addSubview(continueLoadingButton)

        addChild(skeletonViewController)
        collectionView.addSubview(skeletonViewController.view)
        skeletonViewController.didMove(toParent: self)
    }

    override func constrain() {
        super.constrain()

        errorView.translatesAutoresizingMaskIntoConstraints = false
        continueLoadingButton.translatesAutoresizingMaskIntoConstraints = false
        skeletonViewController.view.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            continueLoadingButton.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            continueLoadingButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            continueLoadingButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            errorView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            errorView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            errorView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            errorView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),

            skeletonViewController.view.topAnchor.constraint(equalTo: collectionView.safeAreaLayoutGuide.topAnchor),
            skeletonViewController.view.bottomAnchor.constraint(equalTo: collectionView.bottomAnchor),
            skeletonViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skeletonViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    override func observe() {
        super.observe()

        addObserver(forName: AppSettings.appearance.layout.key) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.collectionView.collectionViewLayout = self.makeCollectionViewLayout()
            }
        }
        for key in [AppSettings.appearance.customPortraitRows.key, AppSettings.appearance.customLandscapeRows.key] {
            addObserver(forName: key) { [weak self] _ in
                Task { @MainActor in
                    self?.collectionView.collectionViewLayout.invalidateLayout()
                }
            }
        }
        addObserver(forName: CoverAspectCache.didUpdateNotification) { [weak self] notification in
            guard let url = notification.object as? String else { return }
            Task { @MainActor in
                guard let self, self.preparedWaterfallCovers == nil,
                      self.collectionView.collectionViewLayout is MangaWaterfallLayout,
                      self.dataSource.snapshot().itemIdentifiers.contains(where: { $0.cover == url })
                else { return }
                self.pendingCoverURLs.insert(url)
                self.scheduleWaterfallRelayout()
            }
        }

        // reload only when a stored translation actually changes, not
        // on translation start/finish (a reload resets every visible
        // cell's cover and restarts its image load)
        addObserver(forName: TitleTranslationStore.contentDidChangeNotification) { [weak self] notification in
            Task { @MainActor in
                guard let self else { return }
                self.refreshTranslatedTitles(
                    changedKeys: notification.userInfo?["changedKeys"] as? Set<String>
                )
            }
        }

        addObserver(forName: .addToLibrary) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            self.bookmarkDidChange(id, inLibrary: true)
            guard
                let entry = self.entries.first(where: { $0.identifier == id })
            else {
                return
            }
            self.bookmarkedItems.insert(entry.key)
            self.updateBookmarkBadge(for: entry)
        }

        addObserver(forName: .removeFromLibrary) { [weak self] notification in
            guard let self, let id = notification.object as? MangaIdentifier else { return }
            self.bookmarkDidChange(id, inLibrary: false)
            guard
                let entry = self.entries.first(where: { $0.identifier == id })
            else {
                return
            }
            self.bookmarkedItems.remove(entry.key)
            self.updateBookmarkBadge(for: entry)
        }

        // Capture before UIKit changes the collection's geometry for the
        // app switcher. Restore during foreground layout, before it is shown.
        addObserver(forName: UIApplication.willResignActiveNotification) { [weak self] _ in
            guard
                let self,
                isViewLoaded,
                view.window != nil,
                !scrollRestorePending
            else {
                return
            }
            scrollViewDidScroll(collectionView)
            scrollRestorePending = savedScrollAnchor != nil
        }
        addObserver(forName: UIApplication.willEnterForegroundNotification) { [weak self] _ in
            guard let self, scrollRestorePending, isViewLoaded, view.window != nil else { return }
            view.setNeedsLayout()
            view.layoutIfNeeded()
            attemptScrollRestore()
        }
        addObserver(forName: UIApplication.didBecomeActiveNotification) { [weak self] _ in
            guard let self, scrollRestorePending, isViewLoaded, view.window != nil else { return }
            attemptScrollRestore()
        }
    }

    func bookmarkDidChange(_ id: MangaIdentifier, inLibrary: Bool) {
        bookmarkOverrides[id] = inLibrary
    }

    /// Update a manga's bookmark badge in place, without reloading its cell.
    /// Reloading the cell resets its cover to the placeholder and re-runs
    /// the image request, which leaves a visible hole while the (possibly
    /// slow) request completes — the badge is the only thing that changes.
    func updateBookmarkBadge(for manga: AidokuRunner.Manga) {
        guard
            let indexPath = dataSource.indexPath(for: manga),
            let cell = collectionView.cellForItem(at: indexPath)
        else { return }
        let bookmarked = bookmarkedItems.contains(manga.key)
        if let cell = cell as? MangaGridCell {
            cell.showsBookmark = bookmarked
        } else if let cell = cell as? MangaListCell {
            cell.setBookmarked(bookmarked)
        } else if let cell = cell as? MangaWaterfallCell {
            cell.showsBookmark = bookmarked
        }
    }

    // MARK: Collection View Layout
    override func makeCollectionViewLayout() -> UICollectionViewLayout {
        if !usesListLayout, AppSettings.appearance.layout.get() == .waterfall {
            let layout = MangaWaterfallLayout()
            layout.delegate = self
            return layout
        }
        return UICollectionViewCompositionalLayout { sectionIndex, environment in
            switch Section(rawValue: sectionIndex) {
                case .regular:
                    if self.usesListLayout {
                        return OldMangaCollectionViewController.makeListLayoutSection(environment: environment)
                    } else {
                        return OldMangaCollectionViewController.makeGridLayoutSection(environment: environment)
                    }
                case nil:
                    return nil
            }
        }
    }
}

extension MangaCollectionViewController {
    @objc private func continueLoading() {
        continueLoadingButton.isHidden = true
        onContinueLoading?()
    }

    func setContinueLoadingVisible(_ visible: Bool) {
        continueLoadingButton.isHidden = !visible
    }

    func mergingBookmarks(_ keys: Set<String>, for manga: [AidokuRunner.Manga]) -> Set<String> {
        var result = keys
        for entry in manga {
            guard let inLibrary = bookmarkOverrides[entry.identifier] else { continue }
            if inLibrary {
                result.insert(entry.key)
            } else {
                result.remove(entry.key)
            }
        }
        return result
    }

    @objc func refresh(_ control: UIRefreshControl) {
        control.endRefreshing()
    }

    func hideLoadingView() {
        UIView.animate(withDuration: CATransaction.animationDuration()) {
            self.skeletonViewController.view.alpha = 0
        } completion: { _ in
            self.skeletonViewController.view.removeFromSuperview()
            self.skeletonViewController.removeFromParent()
        }
    }
}

extension MangaCollectionViewController {
    // MARK: Cell Registration
    typealias GridCellRegistration = UICollectionView.CellRegistration<MangaGridCell, AidokuRunner.Manga>
    typealias ListCellRegistration = UICollectionView.CellRegistration<MangaListCell, AidokuRunner.Manga>

    func makeGridCellRegistration() -> GridCellRegistration {
        GridCellRegistration { [weak self] cell, _, manga in
            cell.identifier = MangaIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key)
            cell.title = TitleTranslationStore.shared.translatedTitle(
                sourceKey: manga.sourceKey,
                mangaKey: manga.key
            ) ?? manga.title
            cell.setTranslateBadge(
                sourceKey: manga.sourceKey,
                mangaKey: manga.key,
                originalTitle: manga.title
            )
            cell.showsBookmark = self?.bookmarkedItems.contains(manga.key) ?? false
            Task {
                await cell.loadImage(url: manga.cover.flatMap { URL(string: $0) })
            }
        }
    }

    func makeListCellRegistration() -> ListCellRegistration {
        ListCellRegistration { [weak self] cell, _, manga in
            cell.configure(with: manga, isBookmarked: self?.bookmarkedItems.contains(manga.key) ?? false)
        }
    }

    // MARK: Data Source
    enum Section: Int, CaseIterable {
        case regular
    }

    func makeDataSource() -> UICollectionViewDiffableDataSource<Section, AidokuRunner.Manga> {
        if usesListLayout {
            return UICollectionViewDiffableDataSource(
                collectionView: collectionView,
                cellProvider: makeListCellRegistration().cellProvider
            )
        } else {
            collectionView.register(MangaWaterfallCell.self, forCellWithReuseIdentifier: "MangaWaterfallCell")
            let gridProvider = makeGridCellRegistration().cellProvider
            return UICollectionViewDiffableDataSource(
                collectionView: collectionView
            ) { [weak self] collectionView, indexPath, manga in
                // the waterfall layout uses the text-below-cover cell;
                // the regular grid keeps the overlay-title cell
                if collectionView.collectionViewLayout is MangaWaterfallLayout {
                    // swiftlint:disable:next force_cast
                    let cell = collectionView.dequeueReusableCell(
                        withReuseIdentifier: "MangaWaterfallCell",
                        for: indexPath
                    ) as! MangaWaterfallCell
                    self?.configure(cell: cell, manga: manga)
                    return cell
                }
                return gridProvider(collectionView, indexPath, manga)
            }
        }
    }

    func configure(cell: MangaWaterfallCell, manga: AidokuRunner.Manga) {
        cell.identifier = MangaIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key)
        cell.setContent(
            title: TitleTranslationStore.shared.translatedTitle(
                sourceKey: manga.sourceKey,
                mangaKey: manga.key
            ) ?? manga.title,
            tags: manga.tags ?? [],
            language: CoverLanguageBadge.text(for: SourceManager.shared.store.source(for: manga.sourceKey)),
            aspectRatio: waterfallAspectRatio(sourceKey: manga.sourceKey, url: manga.cover),
            bookmarked: bookmarkedItems.contains(manga.key),
            translation: (manga.sourceKey, manga.key, manga.title)
        )
        Task {
            await cell.loadImage(url: manga.cover.flatMap { URL(string: $0) })
        }
    }

    func updateDataSource() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, AidokuRunner.Manga>()
        snapshot.appendSections([.regular])
        snapshot.appendItems(entries.unique(), toSection: .regular)
        let isScrolling = collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
        if isScrolling {
            // Initial results and explicit empty results must not wait for a scroll-end callback.
            if snapshot.numberOfItems == 0 || dataSource.snapshot().numberOfItems == 0 {
                pendingDataSourceSnapshot = nil
                dataSource.apply(snapshot, animatingDifferences: false)
            } else {
                pendingDataSourceSnapshot = snapshot
            }
        } else {
            pendingDataSourceSnapshot = snapshot
            flushPendingCollectionUpdates()
        }

        enqueueTitles(entries)
    }

    private func prioritizeVisibleTitles() {
        guard viewIfLoaded?.window != nil else { return }
        let visible = collectionView.indexPathsForVisibleItems.sorted().compactMap {
            dataSource.itemIdentifier(for: $0)
        }
        enqueueTitles(visible, prioritize: true)
    }

    private func enqueueTitles(_ entries: [AidokuRunner.Manga], prioritize: Bool = false) {
        var entriesBySource: [String: [(mangaKey: String, title: String)]] = [:]
        for entry in entries {
            entriesBySource[entry.sourceKey, default: []].append((mangaKey: entry.key, title: entry.title))
        }
        for (sourceKey, sourceEntries) in entriesBySource {
            AutoTitleTranslator.enqueue(sourceKey: sourceKey, entries: sourceEntries, prioritize: prioritize)
        }
    }

    /// A stored translation changed. When the change names the
    /// titles it touched, refresh only those cells: a full reload
    /// rebuilds every cell, resetting each cover to its placeholder
    /// and popping every badge back in — the whole grid flashed
    /// whenever the auto-translate queue stored another title, even
    /// for manga that aren't in this collection at all. A change
    /// with no keys is global (auto-translate switch, clear all),
    /// where any displayed title can differ, so reload everything.
    func refreshTranslatedTitles(changedKeys: Set<String>?) {
        if let changedKeys, !changedKeys.isEmpty {
            if !pendingGlobalTitleRefresh {
                pendingTitleKeys.formUnion(changedKeys)
            }
        } else {
            pendingGlobalTitleRefresh = true
            pendingTitleKeys.removeAll()
            prioritizeVisibleTitles()
            enqueueTitles(entries)
        }
        flushPendingCollectionUpdates()
    }

    private func flushPendingCollectionUpdates() {
        guard !collectionView.isTracking, !collectionView.isDragging, !collectionView.isDecelerating else { return }
        waterfallRelayoutWorkItem?.cancel()
        waterfallRelayoutWorkItem = nil
        let refreshAll = pendingGlobalTitleRefresh
        let changedKeys = pendingTitleKeys
        let coverURLs = preparedWaterfallCovers == nil ? pendingCoverURLs : []
        pendingGlobalTitleRefresh = false
        pendingTitleKeys.removeAll()
        pendingCoverURLs.removeAll()
        var needsRelayout = pendingWaterfallRelayout
        pendingWaterfallRelayout = false
        let hasDataSourceUpdate = pendingDataSourceSnapshot != nil
        var snapshot = pendingDataSourceSnapshot ?? dataSource.snapshot()
        pendingDataSourceSnapshot = nil
        let affected = snapshot.itemIdentifiers.filter {
            refreshAll
                || changedKeys.contains(TitleTranslationStore.key(sourceKey: $0.sourceKey, mangaKey: $0.key))
                || $0.cover.map { coverURLs.contains($0) } == true
        }
        // Newly appended items are configured from current titles and ratios by the cell provider.
        // Reload only identifiers already in the displayed snapshot.
        let displayedItems = Set(dataSource.snapshot().itemIdentifiers)
        let reloadItems = affected.filter { displayedItems.contains($0) }
        if !reloadItems.isEmpty {
            snapshot.reloadItems(reloadItems)
        }
        if hasDataSourceUpdate || !reloadItems.isEmpty {
            dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
                if hasDataSourceUpdate { self?.prioritizeVisibleTitles() }
            }
            needsRelayout = true
        }
        if needsRelayout, collectionView.collectionViewLayout is MangaWaterfallLayout {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    func clearEntries() {
        pendingDataSourceSnapshot = nil
        dataSource.apply(.init())
    }
}

// MARK: UICollectionViewDelegate
extension MangaCollectionViewController {
    // no didHighlightItemAt/didUnhighlightItemAt: touches must not paint
    // the dark overlay over the cover while pressed (a long press sat
    // under it for the whole press). The context menu's targeted
    // preview is the only press feedback now.

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let manga = dataSource.itemIdentifier(for: indexPath) else {
            return
        }
        let viewController = MangaViewController(manga: manga, parent: self)
        if #available(iOS 18.0, *) {
            viewController.preferredTransition = .zoom { context in
                guard
                    let detailViewController = context.zoomedViewController as? MangaViewController,
                    let indexPath = self.dataSource.indexPath(for: detailViewController.manga),
                    let cell = self.collectionView.cellForItem(at: indexPath)
                else {
                    return nil
                }
                if let cell = cell as? MangaListCell {
                    return cell.coverImageView
                } else {
                    return cell.contentView
                }
            }
        }
        navigationController?.pushViewController(viewController, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard
            indexPaths.count == 1,
            let indexPath = indexPaths.first,
            let entry = dataSource.itemIdentifier(for: indexPath)
        else {
            return nil
        }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ -> UIMenu? in
            guard let self else { return nil }

            var actions: [UIAction] = []

            if entry.isLocal() {
                actions.append(UIAction(
                    title: NSLocalizedString("REMOVE"),
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    Task {
                        await LocalFileManager.shared.removeManga(with: entry.key)
                        NotificationCenter.default.post(name: .init("refresh-content"), object: nil)
                    }
                })
            }

            let inLibrary = bookmarkedItems.contains(entry.key)
            if inLibrary {
                actions.append(UIAction(
                    title: NSLocalizedString("REMOVE_FROM_LIBRARY"),
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    let isTracking = TrackerManager.shared.isTracking(mangaId: entry.identifier)
                    @MainActor
                    func commit() {
                        // remove bookmark icon
                        self.bookmarkedItems.remove(entry.key)
                        self.updateBookmarkBadge(for: entry)
                        // remove from library
                        Task {
                            await MangaManager.shared.removeFromLibrary(mangaId: entry.identifier)
                        }
                    }
                    if isTracking {
                        self.presentAlert(
                            title: NSLocalizedString("REMOVE_FROM_LIBRARY_CONFIRM"),
                            message: NSLocalizedString("REMOVE_FROM_LIBRARY_CONFIRM_TEXT"),
                            actions: [
                                UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel),
                                UIAlertAction(title: NSLocalizedString("REMOVE"), style: .destructive) { _ in
                                    commit()
                                }
                            ]
                        )
                    } else {
                        commit()
                    }
                })
            } else {
                actions.append(UIAction(
                    title: NSLocalizedString("ADD_TO_LIBRARY"),
                    image: UIImage(systemName: "plus.circle")
                ) { _ in
                    Task {
                        if await MangaManager.shouldAskForCategories() {
                            // open category select view
                            let viewController = UINavigationController(rootViewController: CategorySelectViewController(manga: entry))
                            self.present(viewController, animated: true)
                        } else {
                            // add bookmark icon
                            self.bookmarkedItems.insert(entry.key)
                            self.updateBookmarkBadge(for: entry)

                            // add to library
                            await MangaManager.shared.addToLibrary(
                                manga: entry,
                                fetchMangaDetails: true
                            )
                        }
                    }
                })
            }

            // the same translate toggle the library's menu carries
            // (glak): one action whose title follows the title's
            // state — 翻译标题, or 显示原文 while a translation is
            // showing — running the badge's cycle
            let isTranslated = TitleTranslationStore.shared.translatedTitle(
                sourceKey: entry.sourceKey,
                mangaKey: entry.key
            ) != nil
            actions.append(UIAction(
                title: isTranslated ? "显示原文" : "翻译标题",
                image: UIImage(systemName: "character.bubble")
            ) { _ in
                TitleTranslator.toggle(
                    sourceKey: entry.sourceKey,
                    mangaKey: entry.key,
                    originalTitle: entry.title
                )
            })

            return UIMenu(title: "", children: actions)
        }
    }

    // MARK: Scroll position restore

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView == collectionView, !scrollRestorePending else { return }
        guard
            let topIndex = collectionView.indexPathsForVisibleItems.map(\.item).min(),
            let manga = dataSource.itemIdentifier(for: IndexPath(item: topIndex, section: 0)),
            let attributes = collectionView.layoutAttributesForItem(
                at: IndexPath(item: topIndex, section: 0)
            )
        else {
            return
        }
        savedScrollAnchor = (
            key: "\(manga.sourceKey)|\(manga.key)",
            delta: attributes.frame.minY
                - (collectionView.contentOffset.y + collectionView.adjustedContentInset.top)
        )
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // the user taking over cancels a restore that is still owed
        scrollRestorePending = false
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView == collectionView, !decelerate else { return }
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingCollectionUpdates()
            self?.prioritizeVisibleTitles()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView == collectionView else { return }
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingCollectionUpdates()
            self?.prioritizeVisibleTitles()
        }
    }

    /// Put the scroll position back where the recorded anchor says
    /// it was — but only if it actually moved. Backgrounding often
    /// leaves the position untouched, and yanking the offset anyway
    /// made the page visibly flash on return (glak), so every pass
    /// measures first: an anchor already sitting at its recorded
    /// offset ends the restore without the offset ever being
    /// written. When the position really was reset, the layout may
    /// need a few passes to settle (covers arriving revise the
    /// waterfall's heights), so the attempt repeats until the
    /// anchor measurably lands, or gives up after a couple of
    /// seconds.
    private func attemptScrollRestore(attempt: Int = 0) {
        guard scrollRestorePending, !isRestoringScroll, let anchor = savedScrollAnchor else { return }
        isRestoringScroll = true
        defer { isRestoringScroll = false }
        guard
            let manga = entries.first(where: { "\($0.sourceKey)|\($0.key)" == anchor.key }),
            let indexPath = dataSource.indexPath(for: manga)
        else {
            // the entries changed while away; the position is gone
            scrollRestorePending = false
            return
        }
        collectionView.layoutIfNeeded()
        guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
            retryScrollRestore(attempt: attempt)
            return
        }
        let top = collectionView.adjustedContentInset.top
        let currentDelta = attributes.frame.minY - (collectionView.contentOffset.y + top)
        if abs(currentDelta - anchor.delta) < 2 {
            // Keep the anchor frozen through the foreground transition:
            // UIKit can still revise safe-area insets before becoming active.
            if UIApplication.shared.applicationState == .active {
                scrollRestorePending = false
            }
            return
        }
        let maximumY = max(
            -top,
            collectionView.contentSize.height
                - collectionView.bounds.height
                + collectionView.adjustedContentInset.bottom
        )
        let target = min(max(attributes.frame.minY - anchor.delta - top, -top), maximumY)
        collectionView.setContentOffset(
            CGPoint(x: collectionView.contentOffset.x, y: target),
            animated: false
        )
        // Complete the offset change in the same layout transaction so the
        // first foreground frame never exposes cells from the reset position.
        collectionView.layoutIfNeeded()
        let restoredDelta = attributes.frame.minY - (collectionView.contentOffset.y + top)
        if abs(restoredDelta - anchor.delta) < 2 {
            if UIApplication.shared.applicationState == .active {
                scrollRestorePending = false
            }
        } else {
            retryScrollRestore(attempt: attempt)
        }
    }

    private func retryScrollRestore(attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, scrollRestorePending else { return }
            if attempt < 16 {
                attemptScrollRestore(attempt: attempt + 1)
            } else {
                scrollRestorePending = false
            }
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        guard
            let cell = collectionView.cellForItem(at: indexPath),
            cell is MangaListCell
        else {
            return nil
        }

        // add some padding to list cell
        let parameters = UIPreviewParameters()
        let padding: CGFloat = 8
        let rect = cell.bounds.insetBy(dx: -padding, dy: -padding)
        parameters.visiblePath = UIBezierPath(roundedRect: rect, cornerRadius: 12)

        return UITargetedPreview(view: cell.contentView, parameters: parameters)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        // without a dismissal preview, the lifted preview's return trip
        // falls back to a default target and the cell visibly drifts
        // along when the list is scrolled right after a long-press is
        // cancelled; returning the same targeted preview as the
        // highlight keeps it glued to its cell (mirrors
        // OldMangaCollectionViewController, which has this method)
        self.collectionView(
            collectionView,
            contextMenuConfiguration: configuration,
            highlightPreviewForItemAt: indexPath
        )
    }
}

// MARK: - Waterfall Layout Delegate
extension MangaCollectionViewController: MangaWaterfallLayoutDelegate {
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        aspectRatioForItemAt indexPath: IndexPath
    ) -> CGFloat {
        let manga = dataSource.itemIdentifier(for: indexPath)
        return waterfallAspectRatio(sourceKey: manga?.sourceKey, url: manga?.cover)
    }

    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        textHeightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        guard let manga = dataSource.itemIdentifier(for: indexPath) else { return 0 }
        return WaterfallItemMetrics.textHeight(
            title: TitleTranslationStore.shared.translatedTitle(
                sourceKey: manga.sourceKey,
                mangaKey: manga.key
            ) ?? manga.title,
            tags: manga.tags ?? [],
            width: width
        )
    }

    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        itemIdentifierAt indexPath: IndexPath
    ) -> AnyHashable? {
        dataSource.itemIdentifier(for: indexPath).map {
            AnyHashable("\($0.sourceKey)|\($0.key)|\($0.cover ?? "")")
        }
    }
}
