//
//  SearchContentView.swift
//  Aidoku
//
//  Created by Skitty on 11/14/25.
//

import AidokuRunner
import SwiftUI

struct SearchContentView: View {
    @StateObject private var viewModel: ViewModel
    @Binding private var searchText: String
    @Binding var searchCommitToggle: Bool
    @Binding private var filters: [FilterValue]
    // false while the aggregate page shows a single source's
    // full grid instead: this view then only renders history,
    // and must not also run the grouped search behind it
    var searchEnabled: Bool = true
    let openResult: (ViewModel.SearchResult) -> Void
    let dismissKeyboard: () -> Void
    let path: NavigationCoordinator

    @State private var keyboardOffset: CGFloat = 0

    /// A whitespace-only box is the empty query: show
    /// history, not a spinner/"no results" for a search
    /// that (correctly) never runs
    private var isSearchTextEmpty: Bool {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    @Namespace private var animation

    init(
        viewModel: ViewModel,
        searchText: Binding<String>,
        searchCommitToggle: Binding<Bool> = .constant(false),
        filters: Binding<[FilterValue]>,
        searchEnabled: Bool = true,
        openResult: @escaping (ViewModel.SearchResult) -> Void,
        dismissKeyboard: @escaping () -> Void,
        path: NavigationCoordinator
    ) {
        self._viewModel = StateObject(wrappedValue: viewModel)
        self._searchText = searchText
        self._searchCommitToggle = searchCommitToggle
        self._filters = filters
        self.searchEnabled = searchEnabled
        self.openResult = openResult
        self.dismissKeyboard = dismissKeyboard
        self.path = path
    }

    var body: some View {
        Group {
            if isSearchTextEmpty && viewModel.history.isEmpty {
                UnavailableView(
                    NSLocalizedString("NO_RECENT_SEARCHES"),
                    systemImage: "magnifyingglass",
                    description: Text(NSLocalizedString("NO_RECENT_SEARCHES_TEXT"))
                )
                .offset(y: -keyboardOffset / 2)
                .ignoresSafeArea(.all)
            } else if !isSearchTextEmpty && viewModel.resultsIsEmpty {
                if viewModel.isLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .ignoresSafeArea()
                } else if viewModel.hasSearchFailure {
                    // sources failed and nothing came back (all
                    // of them, or the rest returned empty): a
                    // failure state with a retry, not "no results"
                    searchFailedView
                        .ignoresSafeArea()
                } else {
                    UnavailableView.search(text: searchText)
                        .ignoresSafeArea()
                }
            } else {
                List {
                    if isSearchTextEmpty {
                        if !viewModel.history.isEmpty {
                            historyItems
                        }
                    } else {
                        if viewModel.hasSearchFailure {
                            partialFailureBanner
                        }
                        searchResults
                    }
                }
                .scrollBackgroundHiddenPlease()
                .scrollDismissesKeyboardImmediately()
                .listStyle(.grouped)
                .environment(\.defaultMinListRowHeight, 10)
            }
        }
        .detectKeyboardOffset($keyboardOffset)
        .animation(.default, value: viewModel.results)
        .navigationTitle(NSLocalizedString("SEARCH"))
        .onChange(of: searchText) { newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // history may have been recorded elsewhere
                // since this page last showed it
                viewModel.refreshHistory()
            }
            guard searchEnabled else { return }
            if newValue.isEmpty {
                viewModel.results = []
            }
            viewModel.search(query: newValue, delay: true)
        }
        .onChange(of: searchCommitToggle) { _ in
            guard searchEnabled else { return }
            viewModel.search(query: searchText, delay: false)
        }
        .onChange(of: filters) { newValue in
            viewModel.updateFilters(newValue)
        }
    }

    var searchFailedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            VStack(spacing: 4) {
                Text("搜索失败")
                    .font(.title2.weight(.bold))

                Text(
                    verbatim: viewModel.lastSearchAllFailed
                        ? "所有来源都未能返回结果，请检查网络后重试。"
                        : "有 \(viewModel.failedSources.count) 个来源搜索失败，其余来源没有结果。"
                )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            retryButton
        }
        .padding(.horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Some sources failed but others returned results: say so
    /// above the results instead of silently showing a partial
    /// set, and offer the same retry.
    var partialFailureBanner: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
                Text("有 \(viewModel.failedSources.count) 个来源搜索失败，结果可能不完整。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    // the text takes the row's spare width and
                    // wraps; the retry button keeps its own
                    // width instead of being squeezed by it
                    .frame(maxWidth: .infinity, alignment: .leading)
                if viewModel.isLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                } else {
                    retryButton
                        .fixedSize()
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    var retryButton: some View {
        Button {
            viewModel.retrySearch()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.medium))
                Text(NSLocalizedString("RETRY"))
            }
        }
        .buttonStyle(.borderless)
    }

    var historyItems: some View {
        Section {
            ForEach(viewModel.history.reversed(), id: \.self) { item in
                VStack(spacing: 0) {
                    Button {
                        searchText = item
                        dismissKeyboard()
                        if searchEnabled {
                            viewModel.search(query: item, delay: false)
                        } else {
                            // single-source scope: setting the
                            // text already started that source's
                            // grid search; running the grouped
                            // search here too would fetch every
                            // source behind it for nothing. Only
                            // the shared history still updates
                            viewModel.recordHistory(item)
                        }
                    } label: {
                        HStack {
                            let imageName = if #available(iOS 18.0, *) {
                                "clock.arrow.trianglehead.counterclockwise.rotate.90"
                            } else {
                                "clock.arrow.circlepath"
                            }
                            Image(systemName: imageName)
                                .foregroundStyle(.tint)
                                .imageScale(.small)
                            Text(item)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                    .buttonStyle(ListButtonStyle(tint: false))

                    Divider().padding(.horizontal)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        viewModel.removeHistory(item: item)
                    } label: {
                        Label(NSLocalizedString("DELETE"), systemImage: "trash")
                    }
                }
                .foregroundStyle(.primary)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(.zero)
            }
        } header: {
            HStack {
                Text(NSLocalizedString("RECENTLY_SEARCHED"))
                Spacer()
                Button(NSLocalizedString("CLEAR")) {
                    viewModel.clearHistory()
                }
            }
            .font(.body)
            .textCase(nil)
        }
    }

    var searchResults: some View {
        ForEach(viewModel.results) { searchResult in
            let source = searchResult.source
            let result = searchResult.result
            let id = {
                var hasher = Hasher()
                for entry in result.entries {
                    hasher.combine(entry)
                }
                return hasher.finalize()
            }()
            if !result.entries.isEmpty {
                Section {
                    HomeScrollerView(
                        source: source,
                        component: .init(
                            title: nil,
                            value: .scroller(entries: result.entries.map { $0.intoLink() })
                        )
                    )
                    .id("\(source.key).\(id)") // fixes issue with incorrect entries showing
                    .environmentObject(path)
                    .listRowBackground(Color.clear)
                    .listRowInsets(.zero)
                    .listRowSeparator(.hidden)
                } header: {
                    HStack {
                        SourceIconView(
                            sourceId: source.key,
                            imageUrl: source.imageUrl,
                            iconSize: 29
                        )
                        .scaleEffect(0.75)
                        Text(source.name)

                        Spacer()

                        Button {
                            openResult(searchResult)
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(result.entries.count)")
                                Image(systemName: "chevron.forward")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .font(.body)
                    .textCase(nil)
                }
            }
        }
    }
}
