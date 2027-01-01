//
//  MangaListViewController.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import Combine
import SwiftUI
import UIKit

class MangaListViewController: MangaCollectionViewController {
    let source: AidokuRunner.Source

    var getEntries: ((Int) async throws -> AidokuRunner.MangaPageResult)?

    /// The preset condition this page was opened with (an author, a
    /// tag), always part of the query. When `getFilteredEntries` is
    /// set, the page also shows the source's search filters above
    /// the results (glak), and changing them re-runs the query with
    /// the preset plus the chosen filters.
    var baseFilters: [FilterValue] = []
    var getFilteredEntries: ((Int, [FilterValue]) async throws -> AidokuRunner.MangaPageResult)?

    private var filterDefinitions: [AidokuRunner.Filter]? {
        didSet {
            refreshFilterHeader()
        }
    }
    private var enabledFilters: [FilterValue] = [] {
        didSet {
            refreshFilterHeader()
        }
    }
    private var filtersEmpty = false
    private var filterHeaderController: UIHostingController<AnyView>?
    private var filterHeaderHeightConstraint: NSLayoutConstraint?
    private var filterHeaderMeasuredWidth: CGFloat = 0

    private var favoriteButtonItem: UIBarButtonItem?
    private var favoriteCancellable: AnyCancellable?

    private var hashValues: Set<Int> = []
    private var loaded = false
    private var nextPage = 1
    private var hasMore = true

    /// One source request at a time, with a UI timeout. Source
    /// calls run on the source's serial queue, shared with the
    /// detail page behind this one (details, cover request
    /// building) and this page's own filter header, so a search
    /// can sit queued for a very long time — and a source that
    /// never answers left the skeleton up forever with no way
    /// out (glak: tapping an author/tag never loaded). The
    /// timeout only gives up waiting: the request itself may
    /// still be queued in the source, so its result is applied
    /// if it eventually lands, and retry re-waits on that same
    /// request instead of queueing a second one behind it.
    private var loadGeneration = 0
    private var isLoading = false
    private var inFlightTask: Task<AidokuRunner.MangaPageResult?, Error>?
    private var inFlightGeneration = 0
    private static let loadTimeoutSeconds: UInt64 = 20

    init(
        source: AidokuRunner.Source,
        title: String = "",
        listingKind: ListingKind = .default
    ) {
        self.source = source
        super.init()

        self.usesListLayout = listingKind == .list
        self.title = title
    }

    override func configure() {
        super.configure()
        navigationItem.largeTitleDisplayMode = .never

        // the error view's retry button only shows when this is
        // set; it never was, so a failed load was a dead end
        errorView.onRetry = { [weak self] in
            await self?.retryLoad()
        }

        if getFilteredEntries != nil {
            installFilterHeader()
        }

        updateFavoriteButton()
    }

    // MARK: - Favorite author/tag

    /// The author or tag this page is a list for, if it is one.
    /// Callers open those pages with a single preset condition in
    /// `baseFilters` plus `getFilteredEntries`: an author is a
    /// text filter with id "author" (its value is the name), a
    /// tag is the genre filter matching the tag (the title is
    /// the tag's original name). Ordinary lists — home filter
    /// items, listings — set `getEntries` instead and get no
    /// heart.
    private var favoriteTarget: (kind: FavoriteStore.Kind, name: String)? {
        guard
            getFilteredEntries != nil,
            baseFilters.count == 1,
            let title,
            !title.isEmpty
        else {
            return nil
        }
        if case let .text(id, value) = baseFilters[0], id == "author" {
            return (.author, value)
        }
        return (.tag, title)
    }

    /// Show the heart in the top-right for author/tag lists,
    /// filled when already favorited. Reads and writes the same
    /// FavoriteStore as the details page's long-press menu and
    /// the favorites page, and stays in sync with changes made
    /// there while this page is in the stack.
    private func updateFavoriteButton() {
        guard let target = favoriteTarget else {
            if let favoriteButtonItem {
                navigationItem.rightBarButtonItems?.removeAll { $0 === favoriteButtonItem }
                self.favoriteButtonItem = nil
            }
            return
        }

        if favoriteCancellable == nil {
            // objectWillChange fires just before the store
            // mutates, so re-read it on the next runloop turn
            favoriteCancellable = FavoriteStore.shared.objectWillChange
                .sink { [weak self] _ in
                    DispatchQueue.main.async { [weak self] in
                        self?.updateFavoriteButton()
                    }
                }
        }

        let isFavorite = FavoriteStore.shared.isFavorite(
            kind: target.kind,
            sourceKey: source.key,
            name: target.name
        )
        let image = UIImage(systemName: isFavorite ? "heart.fill" : "heart")

        if let favoriteButtonItem {
            favoriteButtonItem.image = image
            favoriteButtonItem.tintColor = isFavorite ? .systemRed : .secondaryLabel
            favoriteButtonItem.accessibilityLabel = isFavorite ? "取消收藏" : "收藏"
        } else {
            let item = UIBarButtonItem(
                image: image,
                style: .plain,
                target: self,
                action: #selector(toggleFavorite)
            )
            item.tintColor = isFavorite ? .systemRed : .secondaryLabel
            item.accessibilityLabel = isFavorite ? "取消收藏" : "收藏"
            favoriteButtonItem = item
            // first in the array is the rightmost button
            var items = navigationItem.rightBarButtonItems ?? []
            items.insert(item, at: 0)
            navigationItem.rightBarButtonItems = items
        }
    }

    @objc private func toggleFavorite() {
        guard let target = favoriteTarget else { return }
        FavoriteStore.shared.toggle(
            kind: target.kind,
            sourceKey: source.key,
            name: target.name
        )
        updateFavoriteButton()
    }

    /// Host the filter icon buttons without a full-width material
    /// behind them. Each button supplies its own background, like
    /// the source search row.
    private func installFilterHeader() {
        let headerController = UIHostingController(rootView: makeFilterHeaderView())
        headerController.view.backgroundColor = .clear
        headerController.view.translatesAutoresizingMaskIntoConstraints = false
        // hidden until the filters land: the page never shows the
        // header's loading spinner as an empty black strip (glak)
        headerController.view.isHidden = true
        addChild(headerController)
        view.addSubview(headerController.view)
        headerController.didMove(toParent: self)
        // the height is set explicitly from the measured content
        // (see updateFilterHeaderHeight): left to its intrinsic
        // size, the hosting view came out taller than the filter
        // row it holds and the difference showed as a black band
        // between the filters and the results (glak)
        let heightConstraint = headerController.view.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            headerController.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint
        ])
        filterHeaderController = headerController
        filterHeaderHeightConstraint = heightConstraint
    }

    private func makeFilterHeaderView() -> AnyView {
        let filtersBinding = Binding<[AidokuRunner.Filter]?>(
            get: { [weak self] in self?.filterDefinitions },
            set: { [weak self] in self?.filterDefinitions = $0 }
        )
        let enabledFiltersBinding = Binding<[FilterValue]>(
            get: { [weak self] in self?.enabledFilters ?? [] },
            set: { [weak self] newValue in
                guard let self, newValue != enabledFilters else { return }
                enabledFilters = newValue
                if loaded {
                    reloadWithFilters()
                }
            }
        )
        let filtersEmptyBinding = Binding<Bool>(
            get: { [weak self] in self?.filtersEmpty ?? false },
            set: { [weak self] in self?.filtersEmpty = $0 }
        )
        // the filter row pulls itself up by 11 points: inside the
        // search bar it was made for, that tucks it into place, but
        // at the top of a page it leaves the row floating above its
        // own frame with dead space under it — the padding here
        // cancels the tuck for this embedding only
        return AnyView(
            SearchFilterHeaderView(
                source: source,
                filters: filtersBinding,
                search: .constant(""),
                enabledFilters: enabledFiltersBinding,
                filtersEmpty: filtersEmptyBinding
            )
            .padding(.top, 11)
        )
    }

    /// Rebuild the header's SwiftUI content after the values it
    /// renders from change. They reach it through plain closure
    /// bindings, which SwiftUI does not observe, so without this
    /// the header sits on its loading spinner forever even though
    /// the filters arrived — the source search page refreshes its
    /// hosting controllers from its properties' didSet for the
    /// same reason.
    private func refreshFilterHeader() {
        guard let filterHeaderController else { return }
        filterHeaderController.rootView = makeFilterHeaderView()
        // hidden while the filters are still loading (or failed,
        // or the source simply has none): no strip at all then
        filterHeaderController.view.isHidden = filterDefinitions?.isEmpty ?? true
        updateFilterHeaderHeight()
        view.setNeedsLayout()
    }

    /// Measure the header's content and pin the header view to
    /// exactly that height; the results' top inset is driven from
    /// the same constant, so the two can never drift apart.
    private func updateFilterHeaderHeight() {
        guard
            let filterHeaderController,
            let filterHeaderHeightConstraint,
            view.bounds.width > 0
        else {
            return
        }
        filterHeaderMeasuredWidth = view.bounds.width
        let fitting = filterHeaderController.sizeThatFits(
            in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)
        )
        if abs(filterHeaderHeightConstraint.constant - fitting.height) > 0.5 {
            filterHeaderHeightConstraint.constant = fitting.height
        }
    }

    private func reloadWithFilters() {
        // a still-queued request for the old filters must not
        // land on top of the new query when it finally returns
        loadGeneration += 1
        isLoading = false
        inFlightTask = nil
        entries = []
        hashValues = []
        nextPage = 1
        hasMore = true
        updateDataSource()
        Task {
            await loadEntries()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        guard let filterHeaderController else { return }
        if view.bounds.width != filterHeaderMeasuredWidth {
            updateFilterHeaderHeight()
        }
        let height = filterHeaderController.view.isHidden
            ? 0
            : (filterHeaderHeightConstraint?.constant ?? filterHeaderController.view.frame.height)
        if collectionView.contentInset.top != height {
            collectionView.contentInset.top = height
            collectionView.verticalScrollIndicatorInsets.top = height
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // the favorite may have been toggled on the details or
        // favorites page while this page was underneath
        updateFavoriteButton()
        guard !loaded else { return }
        loaded = true
        Task {
            await loadEntries()
            hideLoadingView()
        }
    }
}

extension MangaListViewController {
    func loadEntries() async {
        guard !isLoading else { return }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        errorView.hide()

        let page = nextPage
        let filters = baseFilters + enabledFilters
        let getFilteredEntries = getFilteredEntries
        let getEntries = getEntries
        let task = Task<AidokuRunner.MangaPageResult?, Error> {
            if let getFilteredEntries {
                return try await getFilteredEntries(page, filters)
            } else {
                return try await getEntries?(page)
            }
        }
        inFlightTask = task
        inFlightGeneration = generation

        await waitForLoad(task: task, generation: generation)
    }

    /// Retry after a failure or timeout. If the original request
    /// is still queued in the source, wait on it again rather
    /// than queueing a duplicate behind it on the serial queue.
    func retryLoad() async {
        if let task = inFlightTask, inFlightGeneration == loadGeneration, !isLoading {
            isLoading = true
            errorView.hide()
            await waitForLoad(task: task, generation: loadGeneration)
        } else {
            await loadEntries()
        }
    }

    private func waitForLoad(
        task: Task<AidokuRunner.MangaPageResult?, Error>,
        generation: Int
    ) async {
        do {
            let result = try await Self.withTimeout(seconds: Self.loadTimeoutSeconds) {
                try await task.value
            }
            guard generation == loadGeneration else { return }
            isLoading = false
            inFlightTask = nil
            hideLoadingView()
            if let result {
                await apply(result: result, generation: generation)
            }
        } catch is LoadTimeoutError {
            guard generation == loadGeneration else { return }
            isLoading = false
            // stop covering the page with the skeleton; show the
            // error with retry instead. The request keeps running
            // in the source queue — if it lands later, apply it.
            hideLoadingView()
            errorView.setError(SourceError.message("请求超时，源可能还在排队"))
            errorView.show()
            Task { [weak self] in
                guard let result = try? await task.value else { return }
                guard let self, generation == loadGeneration, entries.isEmpty, inFlightTask != nil else { return }
                inFlightTask = nil
                errorView.hide()
                await apply(result: result, generation: generation)
            }
        } catch {
            guard generation == loadGeneration else { return }
            isLoading = false
            inFlightTask = nil
            hideLoadingView()
            errorView.setError(error)
            errorView.show()
        }
    }

    private func apply(result: AidokuRunner.MangaPageResult, generation: Int) async {
        let newBookmarks = await CoreDataManager.shared.container.performBackgroundTask { context in
            var items: Set<String> = []
            for manga in result.entries where CoreDataManager.shared.hasLibraryManga(
                mangaId: manga.identifier,
                context: context
            ) {
                items.insert(manga.key)
            }
            return items
        }
        guard generation == loadGeneration else { return }
        bookmarkedItems.formUnion(newBookmarks)

        hasMore = result.hasNextPage
        entries += result.entries.filter { hashValues.insert($0.hashValue).inserted }
        nextPage += 1
        updateDataSource()
    }

    private struct LoadTimeoutError: Error {}

    /// Race the operation against a deadline without a task
    /// group: a group would still wait for the losing child,
    /// and a source call stuck in its serial queue does not
    /// respond to cancellation, so the timeout would never fire.
    private static func withTimeout<T>(
        seconds: UInt64,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let box = ResumeOnce(continuation)
            Task {
                do {
                    box.resume(.success(try await operation()))
                } catch {
                    box.resume(.failure(error))
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                box.resume(.failure(LoadTimeoutError()))
            }
        }
    }

    private final class ResumeOnce<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<T, Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }
    }
}

// MARK: UICollectionViewDelegate
extension MangaListViewController {
    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if indexPath.row == entries.count - 1 && hasMore {
            Task {
                await loadEntries()
            }
        }
    }
}
