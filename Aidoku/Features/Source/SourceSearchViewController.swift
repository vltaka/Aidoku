//
//  SourceSearchViewController.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import Combine
import SwiftUI

class SourceSearchViewController: MangaCollectionViewController {
    let viewModel: SourceSearchViewModel

    var searchText: String = ""
    var enabledFilters: [FilterValue] = [] {
        didSet {
            if viewModel.hasAppeared && enabledFilters != oldValue {
                viewModel.loadManga(
                    searchText: searchText,
                    filters: enabledFilters,
                    force: true
                )
            }
        }
    }

    override var entries: [AidokuRunner.Manga] {
        get { viewModel.entries }
        set { viewModel.entries = newValue }
    }
    override var bookmarkedItems: Set<String> {
        get { viewModel.bookmarkedItems }
        set { viewModel.bookmarkedItems = newValue }
    }

    init(source: AidokuRunner.Source) {
        self.viewModel = .init(source: source)
        super.init()
    }

    override func configure() {
        super.configure()
        onContinueLoading = { [weak self] in
            Task { [weak self] in
                guard let self else { return }
                await self.viewModel.loadMore(searchText: self.searchText, filters: self.enabledFilters)
            }
        }

        errorView.onRetry = { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self.viewModel.loadManga(
                searchText: self.searchText,
                filters: self.enabledFilters,
                force: true
            )
            await self.viewModel.waitForSearch()
        }
    }

    override func bookmarkDidChange(_ id: MangaIdentifier, inLibrary: Bool) {
        viewModel.bookmarkDidChange(id, inLibrary: inLibrary)
    }

    override func observe() {
        super.observe()

        viewModel.$canContinueLoading
            .sink { [weak self] visible in
                self?.setContinueLoadingVisible(visible)
            }
            .store(in: &cancellables)

        viewModel.$loadingInitial
            .sink { [weak self] loading in
                guard let self, !loading else { return }
                if self.viewModel.error == nil {
                    self.hideLoadingView()
                    self.errorView.hide()
                }
            }
            .store(in: &cancellables)

        viewModel.$entries
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    if self.viewModel.error == nil {
                        self.preparedWaterfallCovers = self.viewModel.preparedWaterfallCovers
                        self.updateDataSource()
                    }
                }
            }
            .store(in: &cancellables)

        viewModel.$error
            .sink { [weak self] error in
                guard let self else { return }
                if let error {
                    self.errorView.setError(error)
                    self.errorView.show()
                    self.clearEntries()
                } else if !self.viewModel.loadingInitial {
                    self.errorView.hide()
                }
            }
            .store(in: &cancellables)

        viewModel.$shouldScrollToTop
            .sink { [weak self] shouldScroll in
                guard let self, shouldScroll else { return }
                self.scrollToTop()
                self.viewModel.shouldScrollToTop = false
            }
            .store(in: &cancellables)

        addObserver(forName: .init("refresh-content")) { [weak self] _ in
            guard let self else { return }
            self.viewModel.loadManga(
                searchText: self.searchText,
                filters: self.enabledFilters,
                force: true
            )
        }
    }
}

extension SourceSearchViewController {
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true else { return }
        if let coordinator = transitionCoordinator, coordinator.isInteractive {
            coordinator.notifyWhenInteractionChanges { [weak self] context in
                if !context.isCancelled { self?.viewModel.cancelLoading() }
            }
        } else {
            viewModel.cancelLoading()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        viewModel.waterfallContainerWidth = collectionView.bounds.width
        viewModel.waterfallContainerHeight = collectionView.bounds.height
    }

    func onAppear() {
        viewModel.waterfallContainerWidth = collectionView.bounds.width
        viewModel.waterfallContainerHeight = collectionView.bounds.height
        viewModel.onAppear(searchText: searchText, filters: enabledFilters)
    }

    func scrollToTop(animated: Bool = true) {
        collectionView.setContentOffset(.init(x: 0, y: -view.safeAreaInsets.top), animated: animated)
    }

    @objc override func refresh(_ control: UIRefreshControl) {
        Task {
            viewModel.loadManga(searchText: searchText, filters: enabledFilters, force: true)
            await viewModel.waitForSearch()
            control.endRefreshing()
            scrollToTop() // it scrolls down slightly after refresh ends
        }
    }
}

// MARK: UICollectionViewDelegate
extension SourceSearchViewController {
    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        let mangaCount = viewModel.entries.count
        let hasMore = viewModel.hasMore
        if indexPath.row == mangaCount - 1 && hasMore {
            Task {
                await viewModel.loadMore(searchText: searchText, filters: enabledFilters)
            }
        }
    }
}

// MARK: UISearchBarDelegate
extension SourceSearchViewController {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        guard searchBar.searchTextField.markedTextRange == nil else { return }
        self.searchText = searchText
        viewModel.loadManga(
            searchText: searchText,
            filters: enabledFilters,
            delay: true
        )
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        guard searchBar.searchTextField.markedTextRange == nil else { return }
        viewModel.loadManga(
            searchText: searchText,
            filters: enabledFilters,
            force: true
        )
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchText = ""
        viewModel.loadManga(
            searchText: searchText,
            filters: enabledFilters
        )
    }
}
