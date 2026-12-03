//
//  FavoritesView.swift
//  Aidoku
//
//  Favorited authors and tags (glak). Layout, top to bottom: a row of
//  favorited authors (sideways scroll, expandable), a row of favorited
//  tags (same), the search page's filter bar (the source picked there is
//  the page's source switch), and a results area that stays empty until
//  an author or tag is tapped — then it shows that author's works or the
//  manga carrying that tag, laid out by the global appearance settings
//  (it reuses the source home's grid view).
//

import AidokuRunner
import SwiftUI

struct FavoritesView: View {
    @ObservedObject private var store = FavoriteStore.shared
    @EnvironmentObject private var path: NavigationCoordinator

    @State private var sources: [AidokuRunner.Source] = []
    @State private var filterDefinitions: [AidokuRunner.Filter] = []
    @State private var filters: [FilterValue] = []

    @State private var authorsExpanded = false
    @State private var tagsExpanded = false

    @State private var selection: FavoriteStore.Item?
    @State private var resultSource: AidokuRunner.Source?
    @State private var resultEntries: [AidokuRunner.Manga] = []
    @State private var resultPage = 1
    @State private var resultHasNextPage = false
    @State private var resultLoading = false

    // MARK: - Filtering

    /// Whether a loaded source passes the header filters. Same semantics
    /// as the search page: included values must match, excluded must not.
    private func sourcePassesFilters(_ source: AidokuRunner.Source) -> Bool {
        for filter in filters {
            switch filter {
                case let .multiselect(id, included, excluded):
                    switch id {
                        case "contentRating":
                            let includedRatings = included.compactMap { SourceContentRating(string: $0) }
                            let excludedRatings = excluded.compactMap { SourceContentRating(string: $0) }
                            let sourceRating = source.contentRating
                            if !includedRatings.isEmpty && !includedRatings.contains(sourceRating) {
                                return false
                            } else if !excludedRatings.isEmpty && excludedRatings.contains(sourceRating) {
                                return false
                            }
                        case "languages":
                            let sourceLanguages = source.getSelectedLanguages()
                            if !included.isEmpty && !sourceLanguages.contains(where: { included.contains($0) }) {
                                return false
                            } else if !excluded.isEmpty && sourceLanguages.contains(where: { excluded.contains($0) }) {
                                return false
                            }
                        case "sources":
                            if !included.isEmpty && !included.contains(source.key) {
                                return false
                            } else if !excluded.isEmpty && excluded.contains(source.key) {
                                return false
                            }
                        default:
                            continue
                    }
                default:
                    continue
            }
        }
        return true
    }

    private func itemIsVisible(_ item: FavoriteStore.Item) -> Bool {
        guard let source = sources.first(where: { $0.key == item.sourceKey }) else {
            // a favorite whose source is gone (or not loaded yet) only
            // shows when nothing is being filtered out
            return filters.isEmpty
        }
        return sourcePassesFilters(source)
    }

    private var visibleAuthors: [FavoriteStore.Item] {
        store.items
            .filter { $0.kind == .author && itemIsVisible($0) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private var visibleTags: [FavoriteStore.Item] {
        store.items
            .filter { $0.kind == .tag && itemIsVisible($0) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    // MARK: - Body

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    authorsSection
                    tagsSection

                    if !filterDefinitions.isEmpty {
                        FilterHeaderView(filters: filterDefinitions, enabledFilters: $filters)
                    }

                    resultsSection(containerWidth: geometry.size.width)
                }
                .padding(.top, 10)
            }
        }
        .navigationTitle(NSLocalizedString("FAVORITES"))
        .task {
            await loadSources()
        }
        .onChange(of: filters) { _ in
            // the selection may have been filtered out of the rows above
            if let selection, !itemIsVisible(selection) {
                clearSelection()
            }
        }
        .onChange(of: store.items) { _ in
            // the selected favorite may have just been removed
            if let selection, !store.items.contains(selection) {
                clearSelection()
            }
        }
    }

    // MARK: - Author / tag rows

    private func sectionHeader(title: String, expandable: Bool, expanded: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
            Spacer()
            if expandable {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expanded.wrappedValue.toggle()
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(NSLocalizedString(expanded.wrappedValue ? "COLLAPSE" : "EXPAND"))
                        Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                    }
                    .font(.subheadline)
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var authorsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: NSLocalizedString("AUTHORS"),
                expandable: visibleAuthors.count > 5,
                expanded: $authorsExpanded
            )
            if authorsExpanded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 16) {
                    ForEach(visibleAuthors) { item in
                        authorChip(item)
                    }
                }
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(visibleAuthors) { item in
                            authorChip(item)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func authorChip(_ item: FavoriteStore.Item) -> some View {
        let selected = selection == item
        return Button {
            select(item)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(Self.color(for: item.name))
                        .frame(width: 52, height: 52)
                    Text(String(item.name.prefix(1)).uppercased())
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }
                .overlay {
                    if selected {
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    }
                }
                Text(item.name)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .favoriteBurst(kind: .author, sourceKey: item.sourceKey, name: item.name)
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: NSLocalizedString("TAGS"),
                expandable: visibleTags.count > 6,
                expanded: $tagsExpanded
            )
            if tagsExpanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                    ForEach(visibleTags) { item in
                        tagChip(item)
                    }
                }
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(visibleTags) { item in
                            tagChip(item)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func tagChip(_ item: FavoriteStore.Item) -> some View {
        let selected = selection == item
        return Button {
            select(item)
        } label: {
            Text(item.name)
                .lineLimit(1)
                .font(.footnote)
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor : Color(UIColor.tertiarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: 100))
        }
        .buttonStyle(.plain)
        .favoriteBurst(kind: .tag, sourceKey: item.sourceKey, name: item.name)
    }

    /// A stable color per name (String.hashValue changes per launch, so
    /// hash the scalars directly).
    private static func color(for name: String) -> Color {
        var hash: UInt64 = 5381
        for scalar in name.unicodeScalars {
            hash = hash &* 33 &+ UInt64(scalar.value)
        }
        return Color(hue: Double(hash % 360) / 360.0, saturation: 0.45, brightness: 0.62)
    }

    // MARK: - Results

    @ViewBuilder
    private func resultsSection(containerWidth: CGFloat) -> some View {
        if resultLoading && resultEntries.isEmpty {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .padding(.top, 24)
        } else if let resultSource, !resultEntries.isEmpty {
            HomeGridView(
                source: resultSource,
                entries: resultEntries,
                containerWidth: containerWidth,
                loadMore: resultHasNextPage ? { await loadResults(reset: false) } : nil
            )
        }
    }

    private func clearSelection() {
        selection = nil
        resultEntries = []
        resultSource = nil
        resultHasNextPage = false
    }

    private func select(_ item: FavoriteStore.Item) {
        selection = item
        resultEntries = []
        resultSource = nil
        resultPage = 1
        resultHasNextPage = false
        Task {
            await loadResults(reset: true)
        }
    }

    private func loadResults(reset: Bool) async {
        guard let selection else { return }
        if reset {
            resultLoading = true
        }
        defer {
            if reset {
                resultLoading = false
            }
        }
        guard let source = await SourceManager.shared.source(for: selection.sourceKey) else { return }
        let page = reset ? 1 : resultPage + 1
        let result: AidokuRunner.MangaPageResult?
        switch selection.kind {
            case .author:
                result = try? await source.getSearchMangaList(query: nil, page: page, filters: [
                    .text(id: "author", value: selection.name)
                ])
            case .tag:
                if let filter = source.matchingGenreFilter(for: selection.name) {
                    result = try? await source.getSearchMangaList(query: nil, page: page, filters: [filter])
                } else {
                    result = nil
                }
        }
        guard let result else { return }
        // the user may have tapped another favorite while this loaded
        guard self.selection == selection else { return }
        resultSource = source
        resultPage = page
        resultHasNextPage = result.hasNextPage
        if reset {
            resultEntries = result.entries
        } else {
            let known = Set(resultEntries.map { $0.identifier })
            resultEntries += result.entries.filter { !known.contains($0.identifier) }
        }
    }

    // MARK: - Sources & filter definitions

    private func loadSources() async {
        sources = await SourceManager.shared.getLoadedSources(sorted: true)

        var definitions: [AidokuRunner.Filter] = [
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

        var languages: Set<String> = []
        for source in sources {
            languages.formUnion(source.getSelectedLanguages())
        }
        let hasMulti = languages.remove("multi") != nil
        var sortedLanguages = languages.sorted()
        if hasMulti {
            sortedLanguages.insert("multi", at: 0)
        }
        if !sortedLanguages.isEmpty {
            definitions.append(
                .init(
                    id: "languages",
                    title: NSLocalizedString("LANGUAGES"),
                    value: .multiselect(.init(
                        canExclude: true,
                        usesTagStyle: true,
                        options: sortedLanguages.map { SourceLanguage.displayName(for: $0) },
                        ids: sortedLanguages
                    ))
                )
            )
        }

        if !sources.isEmpty {
            definitions.append(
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

        filterDefinitions = definitions
    }
}
