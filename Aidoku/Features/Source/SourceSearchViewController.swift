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

    isolated deinit {
        viewModel.cancelSearch()
    }

    /// Floating footer shown when a later page fails
    /// (`loadMoreError`): the loaded entries stay on screen and
    /// this bar is the retry entry point, since the last cell's
    /// willDisplay will not fire again for a cell already shown.
    private lazy var loadMoreErrorBar: UIView = {
        let bar = UIView()
        bar.backgroundColor = .secondarySystemBackground
        bar.layer.cornerRadius = 22
        bar.layer.cornerCurve = .continuous
        bar.layer.shadowColor = UIColor.black.cgColor
        bar.layer.shadowOpacity = 0.15
        bar.layer.shadowRadius = 8
        bar.layer.shadowOffset = .init(width: 0, height: 2)
        bar.isHidden = true

        let label = UILabel()
        label.text = "加载更多失败"
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabel
        label.adjustsFontForContentSizeCategory = true

        var buttonConfig = UIButton.Configuration.borderless()
        buttonConfig.title = NSLocalizedString("RETRY")
        buttonConfig.image = .init(systemName: "arrow.clockwise")
        buttonConfig.imagePadding = 6
        buttonConfig.imagePlacement = .leading
        buttonConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let button = UIButton(configuration: buttonConfig)
        button.addTarget(self, action: #selector(retryLoadMorePressed), for: .touchUpInside)

        let stackView = UIStackView(arrangedSubviews: [label, button])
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

    /// Shown when a search lands with no entries: without
    /// it an empty result was a blank page, indistinguishable
    /// from a load that never finished. The grouped search
    /// already shows this same view for its empty state.
    private lazy var emptyHostingController = UIHostingController(
        rootView: AnyView(UnavailableView.search(text: ""))
    )

    private func updateEmptyView() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        // only a finished, successful search with nothing
        // in it is "no results": loading shows the
        // skeleton, a first-page failure the error view,
        // and an empty-page streak the load-more retry bar
        // (more pages may still hold entries). An empty
        // query in requiresQuery mode shows history in the
        // parent instead of this grid.
        let showsEmpty = viewModel.entries.isEmpty
            && !viewModel.loadingInitial
            && viewModel.error == nil
            && viewModel.loadMoreError == nil
            && (!query.isEmpty || !viewModel.requiresQuery)
        if showsEmpty {
            emptyHostingController.rootView = AnyView(
                UnavailableView.search(text: query)
            )
        }
        emptyHostingController.view.isHidden = !showsEmpty
    }

    override func configure() {
        super.configure()

        emptyHostingController.view.backgroundColor = .clear
        // display only: pull-to-refresh and scrolling the
        // (empty) collection must keep working through it
        emptyHostingController.view.isUserInteractionEnabled = false
        emptyHostingController.view.isHidden = true
        addChild(emptyHostingController)
        view.addSubview(emptyHostingController.view)
        emptyHostingController.didMove(toParent: self)

        errorView.onRetry = { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self.viewModel.loadManga(
                searchText: self.searchText,
                filters: self.enabledFilters,
                force: true
            )
        }

        view.addSubview(loadMoreErrorBar)
    }

    override func constrain() {
        super.constrain()

        emptyHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyHostingController.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            emptyHostingController.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            emptyHostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyHostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        loadMoreErrorBar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadMoreErrorBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            // clear of the floating tab capsule (bottom ~10pt
            // above the safe area, ~58pt tall) on pushed pages;
            // in the browse search overlay the capsule is
            // suppressed and this just floats above the keyboard
            loadMoreErrorBar.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -76
            ),
            loadMoreErrorBar.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: 16
            ),
            loadMoreErrorBar.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -16
            )
        ])
    }

    @objc private func retryLoadMorePressed() {
        Task {
            await viewModel.retryLoadMore(searchText: searchText, filters: enabledFilters)
        }
    }

    private func setLoadMoreErrorBarVisible(_ visible: Bool) {
        guard loadMoreErrorBar.isHidden == visible else { return }
        loadMoreErrorBar.isHidden = !visible
        // let the last row scroll clear of the bar while it is up
        collectionView.contentInset.bottom = visible ? 142 : 10
    }

    /// `hideLoadingView` removes the skeleton from the hierarchy,
    /// so a later initial load (e.g. retrying from the error
    /// page after a timeout) has to put it back; nothing else
    /// re-adds it.
    private func showLoadingView() {
        let skeleton = skeletonViewController
        guard skeleton.parent == nil else {
            // still attached: first load (already visible), or a
            // hide animation in flight (alpha already set to 0).
            // Cancelling that animation still runs its
            // completion, which removes the skeleton, so in
            // that case re-check once it has had time to land
            // and put the skeleton back if still loading
            let hideInFlight = skeleton.view.alpha < 1
            skeleton.view.layer.removeAllAnimations()
            skeleton.view.alpha = 1
            if hideInFlight {
                DispatchQueue.main.asyncAfter(deadline: .now() + CATransaction.animationDuration() + 0.05) { [weak self] in
                    guard let self, self.viewModel.loadingInitial else { return }
                    self.showLoadingView()
                }
            }
            return
        }
        skeleton.view.alpha = 1
        skeleton.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(skeleton)
        collectionView.addSubview(skeleton.view)
        skeleton.didMove(toParent: self)
        NSLayoutConstraint.activate([
            skeleton.view.topAnchor.constraint(equalTo: collectionView.safeAreaLayoutGuide.topAnchor),
            skeleton.view.bottomAnchor.constraint(equalTo: collectionView.bottomAnchor),
            skeleton.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skeleton.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    override func observe() {
        super.observe()

        viewModel.$loadingInitial
            .sink { [weak self] loading in
                guard let self else { return }
                if loading {
                    // e.g. retrying from the error page: the
                    // skeleton was removed when the first load
                    // finished, so show it again instead of
                    // leaving a blank page while waiting
                    self.showLoadingView()
                } else {
                    self.hideLoadingView()
                }
                // @Published sinks run before the new value
                // lands on the view model, so read it next
                // runloop turn, once every state is current
                DispatchQueue.main.async { [weak self] in
                    self?.updateEmptyView()
                }
            }
            .store(in: &cancellables)

        viewModel.$loadMoreError
            .sink { [weak self] error in
                guard let self else { return }
                // a failed later page keeps the loaded entries;
                // only the footer bar appears, with the retry
                self.setLoadMoreErrorBarVisible(error != nil)
                DispatchQueue.main.async { [weak self] in
                    self?.updateEmptyView()
                }
            }
            .store(in: &cancellables)

        viewModel.$entries
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    if self.viewModel.error == nil {
                        self.updateDataSource()
                    }
                    self.updateEmptyView()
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
                } else {
                    self.errorView.hide()
                }
                DispatchQueue.main.async { [weak self] in
                    self?.updateEmptyView()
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
    func onAppear() {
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
        // after a page failure, retrying is the footer bar's
        // button only; scrolling the last cell in and out must
        // not keep re-firing the failing request
        if indexPath.row == mangaCount - 1 && hasMore && viewModel.loadMoreError == nil {
            Task {
                await viewModel.loadMore(searchText: searchText, filters: enabledFilters)
            }
        }
    }
}

// MARK: UISearchBarDelegate
extension SourceSearchViewController {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        self.searchText = searchText
        viewModel.loadManga(
            searchText: searchText,
            filters: enabledFilters,
            delay: true
        )
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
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
