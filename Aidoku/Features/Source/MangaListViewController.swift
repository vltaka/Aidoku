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
    /// set, the page also shows the source's search filters in
    /// the top-right of the navigation bar (glak), and changing
    /// them re-runs the query with
    /// the preset plus the chosen filters.
    var baseFilters: [FilterValue] = []
    var getFilteredEntries: ((Int, [FilterValue]) async throws -> AidokuRunner.MangaPageResult)?

    private var filterDefinitions: [AidokuRunner.Filter]? {
        didSet {
            // an author page's preset is the author: the
            // source's author text field would only fight it
            // (a second author value for the same id), so it
            // gets no button — same rule as the favorites
            // page. The genre filter on a tag page stays:
            // extra genre picks merge into the preset
            if let filterDefinitions,
               baseFilters.contains(where: {
                   if case let .text(id, _) = $0 { return id == "author" }
                   return false
               }) {
                let stripped = filterDefinitions.filter { $0.id != "author" }
                if stripped.count != filterDefinitions.count {
                    self.filterDefinitions = stripped
                }
            }
            // a definition landing or refreshing under
            // existing picks can ghost them (id gone, type
            // changed, option removed): drop what it cannot
            // account for and reload, instead of filtering
            // invisibly with no button to clear it
            if let filterDefinitions {
                let pruned = FilterHeaderView.prunedFilters(
                    enabledFilters,
                    against: filterDefinitions
                )
                if pruned != enabledFilters {
                    enabledFilters = pruned
                    if loaded {
                        reloadWithFilters()
                    }
                }
            }
            refreshFilterHeader()
        }
    }
    private var enabledFilters: [FilterValue] = [] {
        didSet {
            refreshFilterHeader()
        }
    }
    private var filtersEmpty = false
    // definition load failed with nothing cached: reserve
    // the error label's width (see refreshFilterHeader)
    private var filterLoadFailed = false
    private var filterHeaderController: UIHostingController<AnyView>?
    private var filterBarItem: UIBarButtonItem?
    private var filterBarWidthConstraint: NSLayoutConstraint?

    private var favoriteButtonItem: UIBarButtonItem?
    private var favoriteCancellable: AnyCancellable?

    /// Shown while a filter change reloads into an empty
    /// page: the skeleton only exists for the first load,
    /// so clearing a filter otherwise left a blank page
    /// with no sign anything was loading
    private let reloadIndicator = UIActivityIndicatorView(style: .medium)
    /// A search that lands with no entries at all otherwise
    /// leaves the same blank page as one still loading
    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.text = NSLocalizedString("NO_RESULTS")
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .secondaryLabel
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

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
    /// Identity of the in-flight request, so exactly one of
    /// the waiters on it (the original wait, a retry re-wait,
    /// the timeout's late-landing handler) claims and applies
    /// its result; the others stand down instead of applying
    /// the same page twice and skipping the next one.
    private var inFlightID: UUID?
    /// A page load failed, timed out, or walked too many
    /// empty/duplicate pages: automatic loading (the last
    /// cell's willDisplay) must not re-fire the same page —
    /// only the retry entry point continues, re-waiting on
    /// the still-queued request when there is one instead of
    /// queueing a duplicate behind it.
    private var needsRetry = false
    /// Consecutive pages that added no new entries. Walking
    /// past them is capped so a source returning empty pages
    /// forever does not page endlessly; hitting the cap
    /// surfaces the continue entry point with nextPage kept.
    private var emptyPageStreak = 0
    private static let maxEmptyPages = 10
    private static let loadTimeoutSeconds: UInt64 = 20

    /// Floating footer for a later-page failure or an
    /// empty-page streak, mirroring the source search page:
    /// the loaded entries stay on screen and this bar is the
    /// retry/continue entry point, since the last cell's
    /// willDisplay will not fire again for a cell already
    /// shown. (A first-page failure still uses the
    /// full-screen error view.)
    private let loadMoreBarLabel = UILabel()
    private let loadMoreBarButton = UIButton(configuration: .borderless())
    private lazy var loadMoreBar: UIView = {
        let bar = UIView()
        bar.backgroundColor = .secondarySystemBackground
        bar.layer.cornerRadius = 22
        bar.layer.cornerCurve = .continuous
        bar.layer.shadowColor = UIColor.black.cgColor
        bar.layer.shadowOpacity = 0.15
        bar.layer.shadowRadius = 8
        bar.layer.shadowOffset = .init(width: 0, height: 2)
        bar.isHidden = true

        self.loadMoreBarLabel.text = "加载更多失败"
        self.loadMoreBarLabel.font = .preferredFont(forTextStyle: .subheadline)
        self.loadMoreBarLabel.textColor = .secondaryLabel
        self.loadMoreBarLabel.adjustsFontForContentSizeCategory = true

        var buttonConfig = UIButton.Configuration.borderless()
        buttonConfig.title = NSLocalizedString("RETRY")
        buttonConfig.image = .init(systemName: "arrow.clockwise")
        buttonConfig.imagePadding = 6
        buttonConfig.imagePlacement = .leading
        buttonConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        self.loadMoreBarButton.configuration = buttonConfig
        self.loadMoreBarButton.addTarget(self, action: #selector(loadMoreBarPressed), for: .touchUpInside)

        let stackView = UIStackView(arrangedSubviews: [self.loadMoreBarLabel, self.loadMoreBarButton])
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: bar.topAnchor, constant: 6),
            stackView.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -6),
            stackView.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
            stackView.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10)
        ])
        return bar
    }()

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

        view.addSubview(loadMoreBar)
        reloadIndicator.hidesWhenStopped = true
        reloadIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(reloadIndicator)
        view.addSubview(emptyLabel)

        updateFavoriteButton()
    }

    override func constrain() {
        super.constrain()

        loadMoreBar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadMoreBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            // clear of the floating tab capsule, like the
            // source search page's retry bar
            loadMoreBar.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -76
            ),
            loadMoreBar.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: 16
            ),
            loadMoreBar.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -16
            ),
            reloadIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            reloadIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    @objc private func loadMoreBarPressed() {
        Task {
            await retryLoad()
        }
    }

    private func setLoadMoreBarVisible(_ visible: Bool, label: String? = nil, buttonTitle: String? = nil) {
        if let label {
            loadMoreBarLabel.text = label
        }
        if let buttonTitle {
            loadMoreBarButton.configuration?.title = buttonTitle
        }
        guard loadMoreBar.isHidden == visible else { return }
        loadMoreBar.isHidden = !visible
        // let the last row scroll clear of the bar while it is up
        collectionView.contentInset.bottom = visible ? 142 : 10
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
            return value.isEmpty ? nil : (.author, value)
        }
        // a tag page's preset is the genre multiselect
        // matching the tag; any other preset shape is not a
        // tag list and must not grow a heart that favorites
        // the title as a tag
        if case .multiselect = baseFilters[0] {
            return (.tag, title)
        }
        return nil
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
            favoriteButtonItem.tintColor = isFavorite ? .systemRed : view.tintColor
            favoriteButtonItem.accessibilityLabel = isFavorite ? "取消收藏" : "收藏"
        } else {
            let item = UIBarButtonItem(
                image: image,
                style: .plain,
                target: self,
                action: #selector(toggleFavorite)
            )
            item.tintColor = isFavorite ? .systemRed : view.tintColor
            item.accessibilityLabel = isFavorite ? "取消收藏" : "收藏"
            favoriteButtonItem = item
            // first in the array is the rightmost button: the
            // filter buttons sit at the far right, the heart
            // just to their left, in the same row
            var items = navigationItem.rightBarButtonItems ?? []
            items.append(item)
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

    /// Host the filter icon buttons in the top-right of the
    /// navigation bar, in the same row as the favorite heart —
    /// no separate row above the results (glak).
    private func installFilterHeader() {
        let headerController = UIHostingController(rootView: makeFilterHeaderView())
        headerController.view.backgroundColor = .clear
        headerController.view.clipsToBounds = false
        headerController.view.translatesAutoresizingMaskIntoConstraints = false
        // no addChild: the view goes in the navigation bar,
        // outside this controller's view hierarchy; making it
        // a child tripped UIKit's hierarchy check and crashed
        // when SwiftUI inserted the filter buttons. Retained
        // by filterHeaderController
        let widthConstraint = headerController.view.widthAnchor
            .constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            widthConstraint,
            headerController.view.heightAnchor.constraint(equalToConstant: 44)
        ])
        filterHeaderController = headerController
        filterBarWidthConstraint = widthConstraint
        let item = UIBarButtonItem(customView: headerController.view)
        if #available(iOS 26.0, *) { item.hidesSharedBackground = true }
        filterBarItem = item
        // first in the array is the rightmost button
        var items = navigationItem.rightBarButtonItems ?? []
        items.insert(item, at: 0)
        navigationItem.rightBarButtonItems = items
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
        return AnyView(
            SearchFilterHeaderView(
                source: source,
                filters: filtersBinding,
                search: .constant(""),
                enabledFilters: enabledFiltersBinding,
                filtersEmpty: filtersEmptyBinding,
                onLoadError: { [weak self] failed in
                    guard let self, filterLoadFailed != failed else { return }
                    filterLoadFailed = failed
                    refreshFilterHeader()
                }
            )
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
        updateFilterBarWidth()
        filterHeaderController.view.invalidateIntrinsicContentSize()
    }

    /// Size the bar item to the buttons that actually exist:
    /// zero while the filters are still loading (or failed,
    /// or the source simply has none), so no empty gap sits
    /// in the navigation bar then. Capped to what the bar
    /// can spare beside the back button, a readable title
    /// and the heart: the natural width (up to 292) on an
    /// iPhone crushed the title to nothing and pushed the
    /// heart off; the buttons scroll inside the cap instead
    private func updateFilterBarWidth() {
        let desired = filterLoadFailed && filterDefinitions == nil
            ? SearchFilterHeaderView.errorWidth
            : FilterHeaderView.barWidth(filters: filterDefinitions)
        var width = desired
        if desired > 0, let view = viewIfLoaded, view.bounds.width > 0 {
            width = min(desired, max(42, view.bounds.width - 170))
        }
        if let constraint = filterBarWidthConstraint,
           abs(constraint.constant - width) > 0.5 {
            constraint.constant = width
            filterHeaderController?.view.invalidateIntrinsicContentSize()
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // rotation / split-view resize changes what the bar
        // can spare; the guarded write above keeps this from
        // scheduling layout passes forever
        updateFilterBarWidth()
    }

    private func reloadWithFilters() {
        // a still-queued request for the old filters must not
        // land on top of the new query when it finally returns
        loadGeneration += 1
        isLoading = false
        inFlightTask = nil
        inFlightID = nil
        needsRetry = false
        emptyPageStreak = 0
        errorView.hide()
        setLoadMoreBarVisible(false)
        entries = []
        // bookmarks belong to the cleared entries; keeping
        // them resurrects ones removed from the library
        bookmarkedItems = []
        hashValues = []
        nextPage = 1
        hasMore = true
        updateDataSource()
        emptyLabel.isHidden = true
        reloadIndicator.startAnimating()
        Task {
            await loadEntries()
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
    /// The preset condition plus the user's picks, merged
    /// per id: sending both entries for one id (the tag's
    /// genre preset and a genre pick) left the source to
    /// take whichever it read first — the preset or the
    /// pick silently ignored. A genre pick merges into the
    /// preset, the preset's own value governing (excluding
    /// the page's tag itself is dropped); any other
    /// same-id pick is dropped, as on the favorites page.
    private func mergedFilters() -> [FilterValue] {
        var merged = baseFilters
        for extra in enabledFilters {
            guard let index = merged.firstIndex(where: { $0.id == extra.id }) else {
                merged.append(extra)
                continue
            }
            if case let .multiselect(id, included, excluded) = merged[index],
               case let .multiselect(_, extraIncluded, extraExcluded) = extra {
                merged[index] = .multiselect(
                    id: id,
                    included: included + extraIncluded.filter {
                        !included.contains($0) && !excluded.contains($0)
                    },
                    excluded: excluded + extraExcluded.filter {
                        !excluded.contains($0) && !included.contains($0)
                    }
                )
            }
        }
        return merged
    }

    func loadEntries() async {
        // needsRetry: a failed/timed-out page (or an empty-page
        // streak) is waiting on its retry entry point; the
        // last cell scrolling back into view must not fetch
        // the same page again, least of all queue a duplicate
        // behind a request still sitting in the source queue
        guard !isLoading, !needsRetry, hasMore else { return }
        isLoading = true
        // a retry into an empty page (skeleton long gone)
        // gets the same sign of life as a filter reload
        if entries.isEmpty, skeletonViewController.parent == nil {
            reloadIndicator.startAnimating()
        }
        loadGeneration += 1
        let generation = loadGeneration
        errorView.hide()
        setLoadMoreBarVisible(false)

        let page = nextPage
        let filters = mergedFilters()
        let getFilteredEntries = getFilteredEntries
        let getEntries = getEntries
        let task = Task<AidokuRunner.MangaPageResult?, Error> {
            if let getFilteredEntries {
                return try await getFilteredEntries(page, filters)
            } else {
                return try await getEntries?(page)
            }
        }
        let id = UUID()
        inFlightTask = task
        inFlightGeneration = generation
        inFlightID = id

        await waitForLoad(task: task, generation: generation, page: page, id: id)
    }

    /// Retry after a failure or timeout, or continue after an
    /// empty-page streak. If the original request is still
    /// queued in the source, wait on it again rather than
    /// queueing a duplicate behind it on the serial queue.
    func retryLoad() async {
        guard !isLoading else { return }
        needsRetry = false
        // continuing after an empty-page streak walks another
        // batch of pages, not just one
        emptyPageStreak = 0
        if let task = inFlightTask, let id = inFlightID, inFlightGeneration == loadGeneration {
            isLoading = true
            errorView.hide()
            setLoadMoreBarVisible(false)
            await waitForLoad(task: task, generation: loadGeneration, page: nextPage, id: id)
        } else {
            await loadEntries()
        }
    }

    /// Claim the in-flight request: only the first waiter to
    /// claim it applies its outcome.
    private func claimInFlight(id: UUID) -> Bool {
        guard inFlightID == id else { return false }
        inFlightTask = nil
        inFlightID = nil
        return true
    }

    private func waitForLoad(
        task: Task<AidokuRunner.MangaPageResult?, Error>,
        generation: Int,
        page: Int,
        id: UUID
    ) async {
        do {
            let result = try await Self.withTimeout(seconds: Self.loadTimeoutSeconds) {
                try await task.value
            }
            guard generation == loadGeneration else { return }
            // the timeout's late-landing handler may have
            // claimed this page already; it owns isLoading
            // until it finishes applying, so don't touch it
            guard claimInFlight(id: id) else { return }
            await finishLoad(result: result, generation: generation, page: page)
        } catch is LoadTimeoutError {
            guard generation == loadGeneration else { return }
            isLoading = false
            needsRetry = true
            // stop covering the page with the skeleton; show
            // the retry entry point instead. The request keeps
            // running in the source queue — if it lands later,
            // apply it, whatever page it was for: a later
            // page's late result used to be discarded just
            // because entries were already on screen
            hideLoadingView()
            showLoadError(SourceError.message("请求超时，源可能还在排队"))
            Task { [weak self] in
                do {
                    let result = try await task.value
                    guard let self, generation == loadGeneration, claimInFlight(id: id) else { return }
                    needsRetry = false
                    isLoading = true
                    errorView.hide()
                    setLoadMoreBarVisible(false)
                    await finishLoad(result: result, generation: generation, page: page)
                } catch {
                    guard let self, generation == loadGeneration, claimInFlight(id: id) else { return }
                    // the queued request finally failed; the
                    // retry entry point now fetches the page
                    // afresh instead of re-waiting on it
                    needsRetry = true
                    showLoadError(error)
                }
            }
        } catch {
            guard generation == loadGeneration else { return }
            guard claimInFlight(id: id) else { return }
            isLoading = false
            needsRetry = true
            hideLoadingView()
            showLoadError(error)
        }
    }

    /// First-page failures take the full screen; later pages
    /// keep the loaded entries and get the footer bar.
    private func showLoadError(_ error: Error) {
        reloadIndicator.stopAnimating()
        emptyLabel.isHidden = true
        if entries.isEmpty {
            setLoadMoreBarVisible(false)
            errorView.setError(error)
            errorView.show()
        } else {
            errorView.hide()
            setLoadMoreBarVisible(
                true,
                label: "加载更多失败",
                buttonTitle: NSLocalizedString("RETRY")
            )
        }
    }

    /// Apply a landed page (isLoading is held by the caller),
    /// then keep paging on its own when the page added
    /// nothing: an empty or all-duplicate page leaves the
    /// entry count unchanged, so the last cell's willDisplay
    /// never fires again and pagination would stall there.
    private func finishLoad(
        result: AidokuRunner.MangaPageResult?,
        generation: Int,
        page: Int
    ) async {
        guard let result else {
            // no entry provider: nothing more to page through
            hasMore = false
            isLoading = false
            if generation == loadGeneration {
                reloadIndicator.stopAnimating()
            }
            hideLoadingView()
            return
        }
        let newCount = await apply(result: result, generation: generation, page: page)
        // stale generation: the reload that bumped it owns
        // isLoading now. Same generation but nothing applied
        // (page already landed): release the load here
        guard generation == loadGeneration else { return }
        guard let newCount else {
            isLoading = false
            reloadIndicator.stopAnimating()
            hideLoadingView()
            return
        }
        isLoading = false
        guard newCount == 0, hasMore else {
            emptyPageStreak = 0
            reloadIndicator.stopAnimating()
            emptyLabel.isHidden = !entries.isEmpty
            hideLoadingView()
            return
        }
        emptyPageStreak += 1
        if emptyPageStreak >= Self.maxEmptyPages {
            needsRetry = true
            reloadIndicator.stopAnimating()
            hideLoadingView()
            if entries.isEmpty {
                setLoadMoreBarVisible(false)
                errorView.setError(SourceError.message("连续多页没有新内容"))
                errorView.show()
            } else {
                setLoadMoreBarVisible(
                    true,
                    label: "连续多页没有新内容",
                    buttonTitle: "继续加载"
                )
            }
            return
        }
        await loadEntries()
    }

    /// Returns how many entries the page actually added, or
    /// nil when the page is stale (filters changed, or this
    /// page was already applied by another waiter).
    private func apply(
        result: AidokuRunner.MangaPageResult,
        generation: Int,
        page: Int
    ) async -> Int? {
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
        guard generation == loadGeneration, nextPage == page else { return nil }
        bookmarkedItems.formUnion(newBookmarks)

        hasMore = result.hasNextPage
        let newEntries = result.entries.filter { hashValues.insert($0.hashValue).inserted }
        entries += newEntries
        nextPage = page + 1
        updateDataSource()
        return newEntries.count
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
