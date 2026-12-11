//
//  FavoritesView.swift
//  Aidoku
//
//  Favorited authors and tags (glak). Layout, top to bottom: a row of
//  favorited authors (sideways scroll, expandable), a row of favorited
//  tags (same), the search page's filter bar, and a results area. The
//  two rows are always fully shown; the filters govern the results:
//  the source filter is a single-pick select (glak dropped the search
//  page's multi-source grouping), and the picked source is searched
//  for the tapped name, showing its results as a grid (laid out by
//  the global appearance settings); no picked source means no
//  content. A manage mode (toolbar) selects entries for deletion.
//

import AidokuRunner
import SwiftUI

struct FavoritesView: View {
    @ObservedObject private var store = FavoriteStore.shared
    @ObservedObject private var nameStore = NameTranslationStore.shared
    @EnvironmentObject private var path: NavigationCoordinator

    @State private var sources: [AidokuRunner.Source] = []
    @State private var sourceFingerprint: [String]?
    @State private var filterDefinitions: [AidokuRunner.Filter] = []
    @State private var filters: [FilterValue] = []

    @State private var authorsExpanded = false
    @State private var tagsExpanded = false

    @State private var selection: FavoriteStore.Item?
    @State private var resultGroups: [ResultGroup] = []
    @State private var resultLoading = false
    // bumped whenever the results are thrown away or re-requested, so
    // a load that finishes late can't write over newer state
    @State private var resultsGeneration = 0
    // the source keys the current results were loaded for — including
    // sources that returned nothing. Comparing against the groups'
    // keys instead re-fetched on every filter change whenever a
    // source had no results, because its group never appears.
    @State private var loadedEligibleKeys: [String]?
    @State private var loadingPages: [String: UUID] = [:]

    @State private var managing = false
    @State private var manageSelection: Set<FavoriteStore.Item> = []

    private struct ResultGroup: Identifiable {
        let source: AidokuRunner.Source
        var entries: [AidokuRunner.Manga] = []
        var page: Int = 1
        var hasNextPage: Bool = false

        var id: String { source.key }
    }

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

    // MARK: - Which sources a favorite is searched in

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
                        default:
                            continue
                    }
                default:
                    continue
            }
        }
        return true
    }

    /// The source the tapped name gets searched in: the one picked in
    /// the source filter (none picked, none searched), if the other
    /// filters don't rule it out and it can answer the query at all —
    /// an author search needs author support, a tag needs a matching
    /// genre filter in that source.
    private func eligibleSources(for item: FavoriteStore.Item) -> [AidokuRunner.Source] {
        var picked: String?
        for filter in filters {
            if case let .select(id, value) = filter, id == "sources", !value.isEmpty {
                picked = value
            }
        }
        guard let picked else { return [] }
        return sources.filter { source in
            guard source.key == picked else { return false }
            guard sourcePassesFilters(source) else { return false }
            switch item.kind {
                case .author:
                    return source.supportsAuthorSearch
                case .tag:
                    return source.matchingGenreFilter(for: item.name) != nil
            }
        }
    }

    private static func fetch(source: AidokuRunner.Source, item: FavoriteStore.Item, page: Int) async -> AidokuRunner.MangaPageResult? {
        switch item.kind {
            case .author:
                return try? await source.getSearchMangaList(query: nil, page: page, filters: [
                    .text(id: "author", value: item.name)
                ])
            case .tag:
                guard let filter = source.matchingGenreFilter(for: item.name) else { return nil }
                return try? await source.getSearchMangaList(query: nil, page: page, filters: [filter])
        }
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
        .onReceive(NotificationCenter.default.publisher(for: .updateSourceList)) { _ in
            Task {
                await loadSources()
            }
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
        if resultLoading && resultGroups.isEmpty {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .padding(.top, 24)
        } else if let group = resultGroups.first {
            // the one picked source's results as a grid
            HomeGridView(
                source: group.source,
                entries: group.entries,
                containerWidth: containerWidth,
                loadMore: group.hasNextPage ? { await loadMore(groupId: group.id) } : nil
            )
        }
    }

    private func clearSelection() {
        resultsGeneration += 1
        loadedEligibleKeys = nil
        selection = nil
        resultLoading = false
        resultGroups = []
    }

    private func select(_ item: FavoriteStore.Item) {
        resultsGeneration += 1
        loadedEligibleKeys = nil
        selection = item
        resultGroups = []
        resultLoading = false
        guard !eligibleSources(for: item).isEmpty else { return }
        Task {
            await loadResults()
        }
    }

    /// After the filters change, the selected favorite's content follows
    /// them: a changed set of searched sources reloads it, an emptied
    /// set clears the results (the rows and the selection stay).
    private func refreshResultsForFilters() {
        guard let selection else { return }
        let eligibleKeys = eligibleSources(for: selection).map { $0.key }
        if eligibleKeys.isEmpty {
            resultsGeneration += 1
            loadedEligibleKeys = eligibleKeys
            resultGroups = []
            resultLoading = false
            return
        }
        if loadedEligibleKeys != eligibleKeys {
            resultsGeneration += 1
            Task {
                await loadResults()
            }
        }
    }

    private func loadResults() async {
        guard let selection else { return }
        resultsGeneration += 1
        let generation = resultsGeneration
        let eligible = eligibleSources(for: selection)
        guard !eligible.isEmpty else {
            resultGroups = []
            loadedEligibleKeys = []
            return
        }
        resultLoading = true
        defer {
            if generation == resultsGeneration {
                resultLoading = false
            }
        }

        // sources freeze if too many are queried at once (the search
        // page caps at three), so go in small batches
        var groups: [ResultGroup] = []
        var index = 0
        while index < eligible.count {
            guard !Task.isCancelled, generation == resultsGeneration else { return }
            let chunk = Array(eligible[index ..< min(index + 3, eligible.count)])
            let fetched: [(String, AidokuRunner.MangaPageResult?)] = await withTaskGroup(
                of: (String, AidokuRunner.MangaPageResult?).self
            ) { group in
                for source in chunk {
                    group.addTask {
                        (source.key, await Self.fetch(source: source, item: selection, page: 1))
                    }
                }
                var collected: [(String, AidokuRunner.MangaPageResult?)] = []
                for await pair in group {
                    collected.append(pair)
                }
                return collected
            }
            for source in chunk {
                if let result = fetched.first(where: { $0.0 == source.key })?.1 {
                    var seen: Set<MangaIdentifier> = []
                    groups.append(ResultGroup(
                        source: source,
                        entries: result.entries.filter { seen.insert($0.identifier).inserted },
                        page: 1,
                        hasNextPage: result.hasNextPage
                    ))
                }
            }
            index += 3
        }

        // the user may have tapped another favorite or changed the
        // filters while this loaded; a late result must not land on
        // top of the newer state (the selection check alone let a
        // slow load for the same favorite overwrite the results of
        // the filters picked in the meantime)
        guard !Task.isCancelled, generation == resultsGeneration, self.selection == selection else { return }
        resultGroups = groups
        loadedEligibleKeys = eligible.map { $0.key }
    }

    private func loadMore(groupId: String) async {
        guard
            let selection,
            let index = resultGroups.firstIndex(where: { $0.id == groupId }),
            resultGroups[index].hasNextPage,
            loadingPages[groupId] == nil
        else { return }
        let token = UUID()
        loadingPages[groupId] = token
        defer {
            if loadingPages[groupId] == token { loadingPages[groupId] = nil }
        }
        let group = resultGroups[index]
        let generation = resultsGeneration
        let result = await Self.fetch(source: group.source, item: selection, page: group.page + 1)
        guard let result, !Task.isCancelled, generation == resultsGeneration, self.selection == selection else { return }
        guard let newIndex = resultGroups.firstIndex(where: { $0.id == groupId }) else { return }
        // the results may have been reloaded while this page was in
        // flight; writing the captured page number into the fresh
        // group would skip a page (its entries are only deduped,
        // never backfilled). Only append when the group is still on
        // the page this load started from.
        guard resultGroups[newIndex].page == group.page else { return }
        var known = Set(resultGroups[newIndex].entries.map { $0.identifier })
        resultGroups[newIndex].entries += result.entries.filter { known.insert($0.identifier).inserted }
        resultGroups[newIndex].page = group.page + 1
        resultGroups[newIndex].hasNextPage = result.hasNextPage
    }

    // MARK: - Sources & filter definitions

    private func loadSources() async {
        let newSources = await SourceManager.shared.getLoadedSources(sorted: true)
        // rebuilding the definitions resets the filter bar's state,
        // so only do it when the sources actually changed. The view
        // used to build them once at first appearance and never again:
        // sources installed later — or still loading when the tab was
        // first opened — left the source filter missing or stale
        // until the app relaunched. The source list's own change
        // notification (observed in the body) re-runs this.
        let fingerprint = { (list: [AidokuRunner.Source]) in
            list.map { "\($0.key)|\($0.name)|\($0.getSelectedLanguages().sorted().joined(separator: ","))" }
        }
        let newFingerprint = fingerprint(newSources)
        sources = newSources
        // A source may have a new runner while retaining the same metadata.
        // Invalidate result requests even when the filter definitions can be reused.
        loadedEligibleKeys = nil
        if newFingerprint == sourceFingerprint, !filterDefinitions.isEmpty {
            refreshResultsForFilters()
            return
        }
        sourceFingerprint = newFingerprint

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
                    // a single-pick select, not the search page's
                    // multi-select: the first entry (empty value) is
                    // the default "none picked" state
                    value: .select(.init(
                        options: [NSLocalizedString("NONE")] + sources.map { $0.name },
                        ids: [""] + sources.map { $0.key }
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
