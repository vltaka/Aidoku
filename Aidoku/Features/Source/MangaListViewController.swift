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
    private var filterHeaderController: UIHostingController<SearchFilterHeaderView>?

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
    /// it (it has a solid background).
    private func installFilterHeader() {
        let headerController = UIHostingController(rootView: makeFilterHeaderView())
        headerController.view.backgroundColor = .systemBackground
        headerController.view.translatesAutoresizingMaskIntoConstraints = false
        // hidden until the filters land: the page never shows the
        // header's loading spinner as an empty black strip (glak)
        headerController.view.isHidden = true
        addChild(headerController)
        view.addSubview(headerController.view)
        headerController.didMove(toParent: self)
        NSLayoutConstraint.activate([
            headerController.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        filterHeaderController = headerController
    }

    private func makeFilterHeaderView() -> SearchFilterHeaderView {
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
        return SearchFilterHeaderView(
            source: source,
            filters: filtersBinding,
            search: .constant(""),
            enabledFilters: enabledFiltersBinding,
            filtersEmpty: filtersEmptyBinding,
            onFilterButtonClick: { [weak self] in
                self?.presentFilterSheet()
            }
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
        filterHeaderController.view.isHidden = filterDefinitions == nil
        view.setNeedsLayout()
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
        let height = filterHeaderController.view.isHidden ? 0 : filterHeaderController.view.frame.height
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
