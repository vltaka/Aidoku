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
    /// Generic definitions (content rating / languages / source
    /// picker). Once a source is picked, that source's own
    /// search filters are appended (glak: 筛选项跟当前源变), so
    /// switching the picked source swaps the extra buttons.
    @State private var filterDefinitions: [AidokuRunner.Filter] = []
    @State private var sourceFilterDefinitions: [AidokuRunner.Filter] = []
    @State private var sourceFilterSourceKey: String?
    @State private var filters: [FilterValue] = []

    private static let genericFilterIds: Set<String> = ["contentRating", "languages", "sources"]

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var pickedSourceKey: String? {
        for filter in filters {
            if case let .select(id, value) = filter, id == "sources", !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private var pickedSource: AidokuRunner.Source? {
        guard let pickedSourceKey else { return nil }
        return sources.first { $0.key == pickedSourceKey }
    }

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
    @State private var loadedFilterSignature: String?
    /// What the in-flight load is fetching, so a filter
    /// change that does not alter the query (a generic pick
    /// the picked source still passes) does not queue a
    /// duplicate load behind it on the source's serial queue
    @State private var loadingQuery: String?
    // in-flight loads, kept so superseding one (another
    // favorite, a filter change, clearing the selection)
    // cancels it instead of leaving it queued in the
    // source ahead of the load that replaced it; the
    // generation check alone only discarded its result
    @State private var resultsTask: Task<Void, Never>?
    @State private var loadMoreTask: Task<Void, Never>?
    // token of the load-more currently walking pages: a
    // second trigger while it runs must not fetch the same
    // page again, and a superseded walk's cleanup must not
    // clear the token of the walk that replaced it
    @State private var loadMoreToken = 0
    @State private var loadMoreInFlightToken: Int?
    // consecutive load-more failures: the grid's spacer
    // re-triggers after every failure, so an uncapped
    // failure refetched the same page forever
    @State private var loadMoreFailureCount = 0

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

    /// The picked source's own filter values, minus the generic
    /// ones (those only gate eligibility / pick the source and
    /// are never sent to the source).
    private var sourceFilterValues: [FilterValue] {
        filters.filter { !Self.genericFilterIds.contains($0.id) }
    }

    private static func fetch(
        source: AidokuRunner.Source,
        item: FavoriteStore.Item,
        page: Int,
        extraFilters: [FilterValue]
    ) async -> AidokuRunner.MangaPageResult? {
        let base: FilterValue
        switch item.kind {
            case .author:
                base = .text(id: "author", value: item.name)
            case .tag:
                guard let filter = source.matchingGenreFilter(for: item.name) else { return nil }
                base = filter
        }
        var merged: [FilterValue] = [base]
        for extra in extraFilters {
            if extra.id == base.id {
                // the favorite itself governs its own constraint:
                // a genre pick merges into the tag's genre filter
                // instead of replacing it, anything else on the
                // same id is dropped
                if case let .multiselect(id, included, excluded) = base,
                   case let .multiselect(_, extraIncluded, extraExcluded) = extra {
                    // the favorite governs its own value: an
                    // extra pick contradicting it (excluding
                    // the tapped tag itself) is dropped, not
                    // sent as included-and-excluded at once
                    merged[0] = .multiselect(
                        id: id,
                        included: included + extraIncluded.filter {
                            !included.contains($0) && !excluded.contains($0)
                        },
                        excluded: excluded + extraExcluded.filter {
                            !excluded.contains($0) && !included.contains($0)
                        }
                    )
                }
                continue
            }
            merged.append(extra)
        }
        // bounded wait, like the search/listing pages: a
        // source call stuck in its serial queue never
        // answers and does not respond to cancellation, so
        // an unbounded await left the spinner (or the
        // grid's load-more) hanging forever. On timeout or
        // cancellation the operation task is cancelled too,
        // so a request still queued app-side is dropped
        // instead of occupying the source later; a call
        // already inside the source may ignore it, and its
        // result is discarded either way
        return await withFetchTimeout(seconds: 20) {
            try? await source.getSearchMangaList(query: nil, page: page, filters: merged)
        }
    }

    /// Race an operation against a deadline (and outer
    /// cancellation), returning nil when either wins,
    /// without a task group: a group would still wait for
    /// the losing child, and a stuck source call does not
    /// respond to cancellation, so the timeout would never
    /// fire (same shape as the listing pool timeout)
    private static func withFetchTimeout<T>(
        seconds: UInt64,
        operation: @escaping () async -> T?
    ) async -> T? {
        let box = FetchTimeoutResumeOnce<T>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.setContinuation(continuation)
                let operationTask = Task {
                    box.resume(await operation())
                }
                box.setOperationTask(operationTask)
                let timeoutTask = Task {
                    try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    box.cancelAndResumeNil()
                }
                box.setTimeoutTask(timeoutTask)
            }
        } onCancel: {
            box.cancelAndResumeNil()
        }
    }

    /// Fetch pages until one adds entries the caller does
    /// not already have, walking past empty and
    /// all-duplicate pages (a source answering empty
    /// while claiming a next page, or repeating the
    /// previous page, otherwise stalled paging: the grid
    /// never grew, so its load-more never re-triggered).
    /// The walk is capped so a source returning empty
    /// pages forever does not page endlessly; hitting the
    /// cap reports no next page, stopping paging instead
    /// of refetching. Entries are de-duplicated against
    /// `known` and within each page. Nil means the fetch
    /// failed/timed out or the walk was cancelled.
    private static func fetchWalking(
        source: AidokuRunner.Source,
        item: FavoriteStore.Item,
        startPage: Int,
        extraFilters: [FilterValue],
        known: Set<String>
    ) async -> (entries: [AidokuRunner.Manga], page: Int, hasNextPage: Bool)? {
        let maxEmptyPages = 10
        var known = known
        var page = startPage
        var emptyStreak = 0
        while true {
            if Task.isCancelled { return nil }
            guard let result = await fetch(
                source: source, item: item, page: page, extraFilters: extraFilters
            ) else { return nil }
            if Task.isCancelled { return nil }
            let newEntries = result.entries.filter {
                known.insert($0.key).inserted
            }
            if !newEntries.isEmpty {
                return (newEntries, page, result.hasNextPage)
            }
            guard result.hasNextPage else {
                return ([], page, false)
            }
            emptyStreak += 1
            if emptyStreak >= maxEmptyPages {
                return ([], page, false)
            }
            page += 1
        }
    }

    // MARK: - Body

    private var content: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    authorsSection
                    tagsSection

                    resultsSection(containerWidth: geometry.size.width)
                }
                .padding(.top, 10)
            }
        }
        .navigationTitle(NSLocalizedString("FAVORITES"))
    }

    var body: some View {
        // the availability branch must live at View level:
        // ToolbarContentBuilder's buildEither is iOS 16+, and
        // the deployment target is iOS 15
        Group {
            if #available(iOS 26.0, *) {
                content
                    .toolbar {
                        favoritesToolbar26
                    }
            } else {
                content
                    .toolbar {
                        favoritesToolbarLegacy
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
            if pickedSourceKey != sourceFilterSourceKey {
                // the picked source changed: its filter buttons
                // (and any values picked on the old source) go
                // with it; generic picks stay
                sourceFilterSourceKey = pickedSourceKey
                sourceFilterDefinitions = []
                // load the new source's definitions before the
                // cleanup below returns: the cleaned `filters`
                // re-runs onChange with picked == key, which
                // skips this branch — returning first left the
                // new source with no filter buttons at all
                // whenever the old source had active values
                if let pickedSource {
                    if let cached = SearchFilterCache.cached(for: pickedSource) {
                        sourceFilterDefinitions = Self.usableSourceFilters(cached)
                    }
                    Task {
                        await loadSourceFilterDefinitions(for: pickedSource)
                    }
                }
                let genericOnly = filters.filter { Self.genericFilterIds.contains($0.id) }
                if genericOnly != filters {
                    filters = genericOnly
                    return // onChange re-runs with the cleaned set
                }
            }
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

    // MARK: - Toolbar

    /// Filter buttons and manage each carry their own glass
    /// disc/capsule; the toolbar's shared glass capsule must
    /// not wrap the whole row into one component (glak).
    /// Separate items plus a spacer break the grouping, and
    /// hiding the shared background drops the capsule behind
    /// the filter row (each button already has its own disc).
    @available(iOS 26.0, *)
    @ToolbarContentBuilder
    private var favoritesToolbar26: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            filterButtons
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.fixed, placement: .topBarTrailing)

        ToolbarItem(placement: .topBarTrailing) {
            manageButtons
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private var favoritesToolbarLegacy: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 8) {
                filterButtons
                manageButtons
            }
        }
    }

    /// Generic three (rating / languages / source picker) and
    /// the picked source's own filters as two segments, never
    /// one scroll row: FilterHeaderView's row is a horizontal
    /// ScrollView with clipping disabled (badges spill), and
    /// bare in a toolbar item it reported less width than its
    /// buttons draw — the row spilled right and the manage
    /// capsule, laid out after it, covered the source picker
    /// (glak: 源切换被管理挡住了). Every other host pins the
    /// row's width to `barWidth`; do the same here. The
    /// generic segment is exact-width and fixed-size, so the
    /// source picker can never be squeezed or covered; the
    /// source segment is the only compressible part — capped,
    /// clipped to its own frame so its spill cannot slide
    /// under manage either, and its extra buttons scroll
    /// inside it (compact width shows two, regular six;
    /// iPhone landscape is compact-width but roomy, so it
    /// gets the regular cap too; the caps include the 2pt
    /// badge room barWidth carries). Its minimum is zero, not one
    /// button: in a narrow split view the segment gives up
    /// its width entirely before the generic segment or
    /// manage is squeezed. Both segments write only their
    /// own filters' entries in the shared `filters`, so
    /// neither swallows the other.
    @ViewBuilder
    private var filterButtons: some View {
        if !managing, !filterDefinitions.isEmpty || !sourceFilterDefinitions.isEmpty {
            HStack(spacing: 10) {
                if !filterDefinitions.isEmpty {
                    FilterHeaderView(
                        sourceKey: pickedSourceKey,
                        filters: filterDefinitions,
                        enabledFilters: $filters
                    )
                    .frame(width: FilterHeaderView.barWidth(filters: filterDefinitions))
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }

                if !sourceFilterDefinitions.isEmpty {
                    FilterHeaderView(
                        sourceKey: pickedSourceKey,
                        filters: sourceFilterDefinitions,
                        enabledFilters: $filters
                    )
                    .frame(
                        minWidth: 0,
                        maxWidth: min(
                            FilterHeaderView.barWidth(filters: sourceFilterDefinitions),
                            horizontalSizeClass == .regular
                                || verticalSizeClass == .compact ? 292 : 92
                        )
                    )
                    .clipped()
                    .layoutPriority(-1)
                    // a new source starts its segment unscrolled;
                    // without this the scroll offset of the old
                    // source's longer row can carry over and
                    // leave the new buttons shifted out of view
                    .id(pickedSourceKey)
                }
            }
        }
    }

    @ViewBuilder
    private var manageButtons: some View {
        if managing {
            HStack(spacing: 8) {
                Button(role: .destructive) {
                    deleteManagedSelection()
                } label: {
                    glassCapsuleLabel(
                        NSLocalizedString("DELETE") + (manageSelection.isEmpty
                            ? ""
                            : " \(manageSelection.count)")
                    )
                }
                .buttonStyle(.plain)
                .disabled(manageSelection.isEmpty)

                Button {
                    managing = false
                    manageSelection = []
                } label: {
                    glassCapsuleLabel(NSLocalizedString("DONE"))
                }
                .buttonStyle(.plain)
            }
            // never squeezed or truncated by a narrow bar:
            // the source filter segment is the part that
            // gives up width (see filterButtons)
            .fixedSize(horizontal: true, vertical: false)
        } else {
            Button {
                managing = true
            } label: {
                glassCapsuleLabel(NSLocalizedString("MANAGE"))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// Manage/delete/done as their own glass capsule, matching
    /// the filter buttons' 40pt glass discs beside them.
    @ViewBuilder
    private func glassCapsuleLabel(_ title: String) -> some View {
        let label = Text(title)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(height: 40)
        return Group {
            if #available(iOS 26.0, *) {
                label.glassEffect(.regular, in: .capsule)
            } else {
                label.background(
                    Capsule().fill(Color(uiColor: .secondarySystemBackground))
                )
            }
        }
        .contentShape(Capsule())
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
        } else if selection != nil, !resultLoading,
                  let loadedEligibleKeys, !loadedEligibleKeys.isEmpty {
            // searched and came back with nothing: say so,
            // instead of a blank area indistinguishable from
            // "not loaded yet" (no picked source stays blank
            // by design — loadedEligibleKeys is empty then)
            HStack {
                Spacer()
                Text(NSLocalizedString("NO_RESULTS"))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.top, 24)
        }
    }

    /// Cancel whatever load the outgoing selection/filter
    /// set still has in flight, so it stops occupying the
    /// source queue ahead of its replacement
    private func cancelInFlightLoads() {
        resultsTask?.cancel()
        resultsTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        loadMoreInFlightToken = nil
        loadMoreFailureCount = 0
    }

    private func startLoadResults() {
        resultsTask?.cancel()
        // capture the generation at schedule time: a
        // cancelled task that only runs after its
        // replacement was scheduled would otherwise read
        // the replacement's generation, pass every
        // currency check, and mark the query loaded with
        // its empty cancelled result — the replacement
        // then early-returned on those markers and the
        // favorite showed no results until re-tapped
        let generation = resultsGeneration
        resultsTask = Task {
            await loadResults(generation: generation)
        }
    }

    private func clearSelection() {
        cancelInFlightLoads()
        resultsGeneration += 1
        loadedEligibleKeys = nil
        loadedFilterSignature = nil
        loadingQuery = nil
        // the in-flight load's defer only clears the spinner
        // for its own generation; bumping the generation
        // without clearing here left it spinning forever
        resultLoading = false
        selection = nil
        resultGroups = []
    }

    private func select(_ item: FavoriteStore.Item) {
        cancelInFlightLoads()
        resultsGeneration += 1
        loadedEligibleKeys = nil
        loadedFilterSignature = nil
        loadingQuery = nil
        resultLoading = false
        selection = item
        resultGroups = []
        guard !eligibleSources(for: item).isEmpty else { return }
        startLoadResults()
    }

    /// After the filters change, the selected favorite's content follows
    /// them: a changed set of searched sources reloads it, an emptied
    /// set clears the results (the rows and the selection stay).
    private func refreshResultsForFilters() {
        guard let selection else { return }
        let eligibleKeys = eligibleSources(for: selection).map { $0.key }
        if eligibleKeys.isEmpty {
            cancelInFlightLoads()
            resultsGeneration += 1
            loadedEligibleKeys = eligibleKeys
            loadedFilterSignature = filterSignature
            loadingQuery = nil
            // clearing the source picker (or ruling it out)
            // mid-load: the discarded load will not clear
            // the spinner, so clear it here or it spins
            // over the empty area forever
            resultLoading = false
            resultGroups = []
            return
        }
        // already fetching exactly this query: a generic
        // pick that changes nothing must not queue a
        // duplicate behind it
        if loadingQuery == queryKey(eligibleKeys: eligibleKeys) {
            return
        }
        if loadedEligibleKeys != eligibleKeys
            || loadedFilterSignature != filterSignature {
            // bump before loading: without it, two filter
            // changes in a row shared one generation and the
            // slower earlier load could land over the newer
            // results (the generation check in loadResults
            // only helps if something actually bumps it)
            resultsGeneration += 1
            // supersede, don't queue behind: the previous
            // load's fetch is cancelled, not left in the
            // source ahead of this one
            loadMoreTask?.cancel()
            loadMoreTask = nil
            loadMoreInFlightToken = nil
            loadMoreFailureCount = 0
            startLoadResults()
        }
    }

    /// What the current results were loaded with, beyond the
    /// eligible sources: changing a source filter (sort etc.)
    /// on the same source must reload too.
    private var filterSignature: String {
        String(describing: sourceFilterValues)
    }

    private func queryKey(eligibleKeys: [String]) -> String {
        eligibleKeys.joined(separator: ",") + "|" + filterSignature
    }

    private func loadResults(generation: Int) async {
        guard generation == resultsGeneration, !Task.isCancelled else { return }
        guard let selection else { return }
        let eligible = eligibleSources(for: selection)
        guard !eligible.isEmpty else {
            resultGroups = []
            loadedEligibleKeys = []
            loadedFilterSignature = filterSignature
            return
        }
        // two refreshes in a row can both schedule a load
        // before either runs; the second must not fetch the
        // same query again behind the first
        let query = queryKey(eligibleKeys: eligible.map { $0.key })
        if loadingQuery == query {
            return
        }
        if loadedEligibleKeys == eligible.map({ $0.key }),
           loadedFilterSignature == filterSignature {
            return
        }
        resultLoading = true
        loadingQuery = query
        defer {
            if generation == resultsGeneration {
                resultLoading = false
                loadingQuery = nil
            }
        }

        // sources freeze if too many are queried at once (the search
        // page caps at three), so go in small batches
        var groups: [ResultGroup] = []
        var anyFetchFailed = false
        var index = 0
        while index < eligible.count {
            let chunk = Array(eligible[index ..< min(index + 3, eligible.count)])
            // walk past empty/all-duplicate first pages:
            // landing one as "no results" hid every later
            // page behind a first page the source answered
            // empty while claiming a next one
            let extraFilters = sourceFilterValues
            let fetched: [(String, (entries: [AidokuRunner.Manga], page: Int, hasNextPage: Bool)?)] =
                await withTaskGroup(
                    of: (String, (entries: [AidokuRunner.Manga], page: Int, hasNextPage: Bool)?).self
                ) { group in
                    for source in chunk {
                        group.addTask {
                            (source.key, await Self.fetchWalking(
                                source: source, item: selection, startPage: 1,
                                extraFilters: extraFilters, known: []
                            ))
                        }
                    }
                    var collected: [(String, (entries: [AidokuRunner.Manga], page: Int, hasNextPage: Bool)?)] = []
                    for await pair in group {
                        collected.append(pair)
                    }
                    return collected
                }
            for source in chunk {
                // nil is a failed/timed-out/cancelled fetch,
                // not an empty result (see fetchWalking)
                if fetched.first(where: { $0.0 == source.key })?.1 == nil {
                    anyFetchFailed = true
                }
                if let result = fetched.first(where: { $0.0 == source.key })?.1,
                   !result.entries.isEmpty {
                    groups.append(ResultGroup(
                        source: source,
                        entries: result.entries,
                        page: result.page,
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
        guard generation == resultsGeneration, self.selection == selection,
              !Task.isCancelled
        else { return }
        resultGroups = groups
        // a failed/timed-out fetch is not "searched, came
        // back empty": marking it loaded showed NO_RESULTS
        // and blocked every later refresh trigger from
        // retrying (the 20s timeout made this the common
        // case whenever the source queue was busy)
        if !anyFetchFailed {
            loadedEligibleKeys = eligible.map { $0.key }
            loadedFilterSignature = filterSignature
        } else {
            loadedEligibleKeys = nil
            loadedFilterSignature = nil
        }
    }

    private func loadMore(groupId: String) async {
        // one walk at a time: the grid's bottom spacer can
        // re-trigger while a page is still fetching, and
        // two walks would fetch the same page twice
        guard loadMoreInFlightToken == nil else { return }
        loadMoreToken += 1
        let token = loadMoreToken
        loadMoreInFlightToken = token
        let task = Task {
            await loadMoreWalk(groupId: groupId)
        }
        loadMoreTask = task
        await task.value
        if loadMoreInFlightToken == token {
            loadMoreInFlightToken = nil
            loadMoreTask = nil
        }
    }

    private func loadMoreWalk(groupId: String) async {
        guard
            let selection,
            let index = resultGroups.firstIndex(where: { $0.id == groupId }),
            resultGroups[index].hasNextPage
        else { return }
        let group = resultGroups[index]
        let generation = resultsGeneration
        // walk past empty/all-duplicate pages (capped in
        // fetchWalking) instead of appending nothing and
        // stalling: the grid never grows on an empty page,
        // so nothing would ever trigger the next fetch
        let result = await Self.fetchWalking(
            source: group.source,
            item: selection,
            startPage: group.page + 1,
            extraFilters: sourceFilterValues,
            known: Set(group.entries.map { $0.key })
        )
        guard generation == resultsGeneration, self.selection == selection,
              !Task.isCancelled
        else { return }
        guard let newIndex = resultGroups.firstIndex(where: { $0.id == groupId }) else { return }
        guard let result else {
            // failed/timed out: retryable a bounded number
            // of times, then paging stops (a reload or
            // re-tap resets the count via the new group)
            loadMoreFailureCount += 1
            if loadMoreFailureCount >= 3 {
                resultGroups[newIndex].hasNextPage = false
            }
            return
        }
        loadMoreFailureCount = 0
        // the results may have been reloaded while this page was in
        // flight; writing the captured page number into the fresh
        // group would skip a page (its entries are only deduped,
        // never backfilled). Only append when the group is still on
        // the page this load started from.
        guard resultGroups[newIndex].page == group.page else { return }
        resultGroups[newIndex].entries += result.entries
        resultGroups[newIndex].page = result.page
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
        if fingerprint(newSources) == fingerprint(sources), !filterDefinitions.isEmpty {
            return
        }
        sources = newSources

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

        // the picked source may have been uninstalled since;
        // its filter buttons must not outlive it
        if pickedSourceKey != nil, pickedSource == nil {
            sourceFilterSourceKey = nil
            sourceFilterDefinitions = []
            filters = filters.filter {
                Self.genericFilterIds.contains($0.id) && $0.id != "sources"
            }
        } else if let pickedSource {
            // the source list changed under the picked source
            // (e.g. it was updated): refresh its filter
            // buttons so their count — and the segment width
            // derived from it — follows the current source
            Task {
                await loadSourceFilterDefinitions(for: pickedSource)
            }
        }

        // generic picks can ghost too when the source list
        // changes (a language no installed source offers any
        // more): left in, it rules the picked source out
        // with no menu item showing it
        let genericValues = filters.filter { Self.genericFilterIds.contains($0.id) }
        let prunedGeneric = FilterHeaderView.prunedFilters(
            genericValues,
            against: filterDefinitions
        )
        if prunedGeneric != genericValues {
            filters = prunedGeneric + sourceFilterValues
        }

        // sources are known now; a favorite tapped before they loaded
        // may have content to show after all
        refreshResultsForFilters()
    }

    /// Source filters that can sit beside the generic ones:
    /// no notes (no button), no id colliding with a generic
    /// filter (one entry in `filters` cannot serve both), and
    /// no author text field (the tapped favorite is the
    /// author constraint already).
    private static func usableSourceFilters(
        _ definitions: [AidokuRunner.Filter]
    ) -> [AidokuRunner.Filter] {
        definitions.filter { filter in
            if case .note = filter.value { return false }
            return !genericFilterIds.contains(filter.id) && filter.id != "author"
        }
    }

    private func loadSourceFilterDefinitions(for source: AidokuRunner.Source) async {
        let key = source.key
        guard let definitions = try? await SearchFilterCache.load(
            source: source,
            timeoutSeconds: 20
        ) else {
            // no buttons and no retry left the picked source
            // filterless until it was re-picked: forget the
            // key so the next filter change re-runs the
            // switch branch and loads again. Only when no
            // buttons are showing — with buttons up, the
            // branch would also strip the user's picks
            if pickedSourceKey == key, sourceFilterDefinitions.isEmpty {
                sourceFilterSourceKey = nil
            }
            return
        }
        // the user may have switched source while this loaded
        // (a nil key is the failed-load retry above landing
        // from loadSources; adopt it)
        guard pickedSourceKey == key,
              sourceFilterSourceKey == key || sourceFilterSourceKey == nil
        else { return }
        sourceFilterSourceKey = key
        sourceFilterDefinitions = Self.usableSourceFilters(definitions)
        // a refreshed definition can ghost a pick made
        // against the old one; drop what it cannot account
        // for instead of sending it invisibly
        let pruned = FilterHeaderView.prunedFilters(
            sourceFilterValues,
            against: sourceFilterDefinitions
        )
        if pruned != sourceFilterValues {
            filters = filters.filter { Self.genericFilterIds.contains($0.id) } + pruned
        }
    }
}

/// Resumes a favorites fetch timeout continuation exactly
/// once, whichever of the fetch, the deadline, and outer
/// cancellation lands first; the losing operation task is
/// cancelled so a still-queued request is dropped
private final class FetchTimeoutResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var operationTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var finished = false
    private var cancelPending = false

    func setContinuation(_ continuation: CheckedContinuation<T?, Never>) {
        lock.lock()
        if cancelPending {
            finished = true
            lock.unlock()
            continuation.resume(returning: nil)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func setOperationTask(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        operationTask = task
        lock.unlock()
    }

    func setTimeoutTask(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        timeoutTask = task
        lock.unlock()
    }

    func resume(_ value: T?) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let timeoutTask = self.timeoutTask
        self.timeoutTask = nil
        operationTask = nil
        lock.unlock()
        timeoutTask?.cancel()
        continuation?.resume(returning: value)
    }

    func cancelAndResumeNil() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        if continuation == nil {
            // cancellation beat the continuation setup:
            // remember it, setContinuation resumes nil
            cancelPending = true
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let operationTask = self.operationTask
        self.operationTask = nil
        let timeoutTask = self.timeoutTask
        self.timeoutTask = nil
        lock.unlock()
        operationTask?.cancel()
        timeoutTask?.cancel()
        continuation?.resume(returning: nil)
    }
}
