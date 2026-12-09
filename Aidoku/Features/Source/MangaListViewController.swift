//
//  MangaListViewController.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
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
    private var cachedFilterHeaderHeight: (width: CGFloat, height: CGFloat)?

    private var hashValues: Set<Int> = []
    private var loaded = false
    private var nextPage = 1
    private var hasMore = true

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

        if getFilteredEntries != nil {
            installFilterHeader()
        }
    }

    /// The source's filter row, the same header view the source
    /// search page embeds in its search bar, hosted at the top of
    /// this page instead; the collection view's top inset tracks
    /// its height, so the results start below it and scroll under
    /// it (it has a frosted-glass background).
    private func installFilterHeader() {
        let headerController = UIHostingController(rootView: makeFilterHeaderView())
        // a frosted-glass background like the navigation bar's:
        // the chips only fill the left part of the row, and with a
        // solid background the empty rest of the row read as a
        // black band between the bar and the covers (glak); with
        // the blur, the covers show through it instead. The blur
        // sits behind the header as a sibling — inside the hosting
        // view it rendered on top of the chips and hid them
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

        let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        blurView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(blurView, belowSubview: headerController.view)
        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: headerController.view.topAnchor),
            blurView.bottomAnchor.constraint(equalTo: headerController.view.bottomAnchor),
            blurView.leadingAnchor.constraint(equalTo: headerController.view.leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: headerController.view.trailingAnchor)
        ])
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
                filtersEmpty: filtersEmptyBinding,
                onFilterButtonClick: { [weak self] in
                    self?.presentFilterSheet()
                }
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
    /// the same constant, so the two can never drift apart. The
    /// measurement is taken once per width and then cached: the
    /// row is a single line of chips whose height cannot change
    /// with its content, and re-measuring on every refresh let
    /// the fitting pass nudge the height (and with it the inset)
    /// after the page had already settled.
    private func updateFilterHeaderHeight() {
        guard
            let filterHeaderController,
            let filterHeaderHeightConstraint,
            view.bounds.width > 0
        else {
            return
        }
        // only a measurement of the loaded header may be cached;
        // before the filters land the header holds a spinner and
        // its height means nothing
        let loaded = filterDefinitions != nil
        if loaded, let cachedFilterHeaderHeight, cachedFilterHeaderHeight.width == view.bounds.width {
            if abs(filterHeaderHeightConstraint.constant - cachedFilterHeaderHeight.height) > 0.5 {
                filterHeaderHeightConstraint.constant = cachedFilterHeaderHeight.height
            }
            return
        }
        filterHeaderMeasuredWidth = view.bounds.width
        let fitting = filterHeaderController.sizeThatFits(
            in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)
        )
        if loaded {
            cachedFilterHeaderHeight = (width: view.bounds.width, height: fitting.height)
        }
        if abs(filterHeaderHeightConstraint.constant - fitting.height) > 0.5 {
            filterHeaderHeightConstraint.constant = fitting.height
        }
    }

    private func presentFilterSheet() {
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
        let sheetController = UIHostingController(
            rootView: FilterListSheetView(
                sourceKey: source.key,
                filters: filterDefinitions ?? [],
                search: .constant(""),
                enabledFilters: enabledFiltersBinding
            )
        )
        present(sheetController, animated: true)
    }

    private func reloadWithFilters() {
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
        do {
            errorView.hide()

            let result: AidokuRunner.MangaPageResult?
            if let getFilteredEntries {
                result = try await getFilteredEntries(nextPage, baseFilters + enabledFilters)
            } else {
                result = try await getEntries?(nextPage)
            }
            guard let result else { return }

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
            bookmarkedItems.formUnion(newBookmarks)

            hasMore = result.hasNextPage
            entries += result.entries.filter { hashValues.insert($0.hashValue).inserted }
            nextPage += 1
            updateDataSource()
        } catch {
            errorView.setError(error)
            errorView.show()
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
