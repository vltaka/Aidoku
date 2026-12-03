//
//  FavoritesView.swift
//  Aidoku
//
//  Favorited authors and tags (glak). Layout, top to bottom: a row of
//  favorited authors (sideways scroll, expandable), a row of favorited
//  tags (same), the search page's filter bar, and a results area. The
//  two rows are always fully shown; the filters govern the results:
//  tapping an author or tag shows its content only while the filters
//  let it through — above all, its source has to be picked in the
//  source filter, otherwise there is no content. Results are laid out
//  by the global appearance settings (the source home's grid view).
//  A manage mode (toolbar) selects entries for deletion.
//

import AidokuRunner
import SwiftUI

struct FavoritesView: View {
    @ObservedObject private var store = FavoriteStore.shared
    @ObservedObject private var nameStore = NameTranslationStore.shared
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

    @State private var managing = false
    @State private var manageSelection: Set<FavoriteStore.Item> = []

    // MARK: - Rows (never filtered)

    private var allAuthors: [FavoriteStore.Item] {
        store.items
            .filter { $0.kind == .author }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private var allTags: [FavoriteStore.Item] {
        store.items
            .filter { $0.kind == .tag }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    // MARK: - Result gating by the filters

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

    /// Content only exists for a favorite while its source is actually
    /// picked in the source filter — no source picked, no content — and
    /// the rest of the filters let the source through.
    private func canShowResults(for item: FavoriteStore.Item) -> Bool {
        var sourcePicked = false
        for filter in filters {
            if case let .multiselect(id, included, excluded) = filter, id == "sources" {
                sourcePicked = included.contains(item.sourceKey) && !excluded.contains(item.sourceKey)
            }
        }
        guard sourcePicked else { return false }
        guard let source = sources.first(where: { $0.key == item.sourceKey }) else { return false }
        return sourcePassesFilters(source)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if managing {
                    HStack {
                        Button(role: .destructive) {
                            deleteManagedSelection()
                        } label: {
                            Text(
                                NSLocalizedString("DELETE") + (manageSelection.isEmpty
                                    ? ""
                                    : " \(manageSelection.count)")
                            )
                        }
                        .disabled(manageSelection.isEmpty)

                        Button(NSLocalizedString("DONE")) {
                            managing = false
                            manageSelection = []
                        }
                    }
                } else {
                    Button(NSLocalizedString("MANAGE")) {
                        managing = true
                    }
                }
            }
        }
        .task {
            await loadSources()
        }
        .onChange(of: filters) { _ in
            refreshResultsForFilters()
        }
        .onChange(of: store.items) { _ in
            // the selected favorite may have just been removed
            if let selection, !store.items.contains(selection) {
                clearSelection()
            }
            manageSelection.formIntersection(Set(store.items))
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
                expandable: allAuthors.count > 5,
                expanded: $authorsExpanded
            )
            if authorsExpanded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 16) {
                    ForEach(allAuthors) { item in
                        authorChip(item)
                    }
                }
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(allAuthors) { item in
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
        let displayName = nameStore.displayName(kind: .author, sourceKey: item.sourceKey, name: item.name)
        return Button {
            tap(item)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(Self.color(for: item.name))
                        .frame(width: 52, height: 52)
                    Text(String(displayName.prefix(1)).uppercased())
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }
                .overlay {
                    if selected && !managing {
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if managing {
                        manageCheckmark(item)
                    }
                }
                Text(displayName)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(selected && !managing ? Color.accentColor : Color.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: NSLocalizedString("TAGS"),
                expandable: allTags.count > 6,
                expanded: $tagsExpanded
            )
            if tagsExpanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                    ForEach(allTags) { item in
                        tagChip(item)
                    }
                }
                .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(allTags) { item in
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
        let displayName = nameStore.displayName(kind: .tag, sourceKey: item.sourceKey, name: item.name)
        return Button {
            tap(item)
        } label: {
            HStack(spacing: 5) {
                if managing {
                    manageCheckmark(item)
                }
                Text(displayName)
                    .lineLimit(1)
                    .font(.footnote)
            }
            .foregroundStyle(selected && !managing ? Color.white : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(selected && !managing ? Color.accentColor : Color(UIColor.tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 100))
            .overlay {
                if managing && manageSelection.contains(item) {
                    RoundedRectangle(cornerRadius: 100)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func manageCheckmark(_ item: FavoriteStore.Item) -> some View {
        Image(systemName: manageSelection.contains(item) ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 18))
            .foregroundStyle(manageSelection.contains(item) ? Color.accentColor : Color.secondary)
            .background(Circle().fill(Color(UIColor.systemBackground)))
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

    // MARK: - Selection & manage mode

    private func tap(_ item: FavoriteStore.Item) {
        if managing {
            if manageSelection.contains(item) {
                manageSelection.remove(item)
            } else {
                manageSelection.insert(item)
            }
        } else {
            select(item)
        }
    }

    private func deleteManagedSelection() {
        for item in manageSelection {
            store.remove(item)
        }
        manageSelection = []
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
        guard canShowResults(for: item) else { return }
        Task {
            await loadResults(reset: true)
        }
    }

    /// After the filters change, the selected favorite's content follows
    /// them: allowed again reloads it, blocked empties the results area
    /// (the rows and the selection stay).
    private func refreshResultsForFilters() {
        guard let selection else { return }
        if canShowResults(for: selection) {
            if resultEntries.isEmpty && !resultLoading {
                Task {
                    await loadResults(reset: true)
                }
            }
        } else {
            resultEntries = []
            resultSource = nil
            resultHasNextPage = false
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

        // sources are known now; a favorite tapped before they loaded
        // may have content to show after all
        refreshResultsForFilters()
    }
}
