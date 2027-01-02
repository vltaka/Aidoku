//
//  FilterHeaderView.swift
//  Aidoku
//
//  Created by Skitty on 9/17/23.
//

import AidokuRunner
import SwiftUI

/// The source's search filters as a compact row of icon
/// buttons for the top-right of the navigation bar (glak),
/// in the same row as the favorite heart where there is one:
/// one button per filter, no all-filters panel, no text chips,
/// and no separate row under the search field. Tapping a button opens only that
/// filter — a menu for sort/select/multiselect, a tap-to-cycle
/// for check, a small editor sheet for text/range. Every edit
/// touches only that filter's own entry in `enabledFilters`, so
/// filters stack: choosing one never clears another, and
/// resetting one removes only itself. The whole array keeps
/// flowing to the caller through the binding, unchanged.
/// Which page a filter bar sits on. A source marks an
/// option that only exists on category listings (no
/// keyword-search equivalent on the site, e.g. wnacg
/// 推荐/mode-rec) by prefixing its option id with
/// `aidoku.listingOnly.` (source authoring rule, same
/// family as the `aidoku.listing` marker): the option
/// shows on listing bars and is hidden — and pruned from
/// any saved selection — on search bars, where picking
/// it could only silently degrade to another sort.
/// Only select/multiselect options can carry the mark:
/// sort options are index-addressed, hiding one would
/// renumber the rest.
enum FilterScene {
    case listing
    case search
}

struct FilterHeaderView: View {
    static let listingOnlyPrefix = "aidoku.listingOnly."

    static func isListingOnly(_ optionId: String) -> Bool {
        optionId.hasPrefix(listingOnlyPrefix)
    }

    let sourceKey: String?
    let scene: FilterScene
    let filters: [AidokuRunner.Filter]
    @Binding var search: String
    @Binding var enabledFilters: [FilterValue]
    /// Scope lock (browse listing filters): the value the
    /// request is pinned to because the listing itself is
    /// that sort/subclass (see
    /// SourceHomeContentView.listingScopeConstraint, which
    /// wins over a user selection on the same filter).
    /// That filter's menu shows the locked value checked
    /// with a lock and every option disabled, and its
    /// button does not light up as user-selected — picking
    /// another option there cannot take effect, so it must
    /// not look selected either. The user's own entry for
    /// the filter is left untouched underneath and applies
    /// again on a listing where it is not locked.
    let lockedFilterValue: FilterValue?
    // kept for call-site compatibility; there is no longer an
    // all-filters button for it to be called from
    let onFilterButtonClick: (() -> Void)?
    let onFilterSheetDismiss: (() -> Void)?

    @State private var editorFilter: AidokuRunner.Filter?


    init(
        sourceKey: String? = nil,
        scene: FilterScene = .search,
        filters: [AidokuRunner.Filter],
        search: Binding<String> = .constant(""),
        enabledFilters: Binding<[FilterValue]>,
        lockedFilterValue: FilterValue? = nil,
        onFilterButtonClick: (() -> Void)? = nil,
        onFilterSheetDismiss: (() -> Void)? = nil
    ) {
        self.sourceKey = sourceKey
        self.scene = scene
        self.filters = filters
        self._search = search
        self._enabledFilters = enabledFilters
        self.lockedFilterValue = lockedFilterValue
        self.onFilterButtonClick = onFilterButtonClick
        self.onFilterSheetDismiss = onFilterSheetDismiss
    }

    /// Every filter gets a button, including ones the source
    /// marked hideFromHeader and check filters with a default:
    /// with the all-filters panel gone, hiding any of them here
    /// would make them unreachable. Notes carry no value to
    /// edit, so they are the only ones left out.
    private var actionableFilters: [AidokuRunner.Filter] {
        Self.actionableFilters(in: filters)
    }

    static func actionableFilters(
        in filters: [AidokuRunner.Filter]
    ) -> [AidokuRunner.Filter] {
        filters.filter { filter in
            if case .note = filter.value {
                return false
            }
            return true
        }
    }

    /// Width of the button row at its natural size, capped so a
    /// source with many filters scrolls inside the navigation
    /// bar instead of pushing the title and heart off it.
    /// Callers hosting this in a bar button item size the
    /// hosting view from the same formula.
    static func barWidth(filterCount: Int) -> CGFloat {
        guard filterCount > 0 else { return 0 }
        // +2: trailing room for the last button's badge,
        // which spills 2pt past its disc; the row clips its
        // scroll content (see body), so the badge needs the
        // room inside the frame instead of over the neighbour
        return min(CGFloat(filterCount) * 50 - 8, 292)
    }

    /// Same width from a definition directly: notes render no
    /// button, so they must not claim width in the host's
    /// constraint either — counting every filter left a
    /// button-sized gap for each note
    static func barWidth(filters: [AidokuRunner.Filter]?) -> CGFloat {
        barWidth(filterCount: actionableFilters(in: filters ?? []).count)
    }

    /// Drop (or trim) every enabled entry the definition
    /// cannot account for. A saved/preserved selection
    /// outlives the definition it was made against: the
    /// source updates and a filter id disappears, changes
    /// type, or loses the chosen option — sending such an
    /// entry back filters by something the source no longer
    /// offers, with no button showing it active and no way
    /// to clear it. Explicit default-valued entries drop
    /// too: the buttons write no entry for a default, and
    /// keeping one makes "default" a different combination
    /// from "no filters" for the request and its caches.
    /// Duplicates collapse to the first entry, the one the
    /// menu shows. Shared by every host that restores a
    /// selection (browse listing/search, source page), so
    /// they all clean ghosts by the same rules.
    static func prunedFilters(
        _ enabled: [FilterValue],
        against definitions: [AidokuRunner.Filter],
        scene: FilterScene = .search
    ) -> [FilterValue] {
        var seenIds = Set<String>()
        return enabled.compactMap { value in
            guard seenIds.insert(value.id).inserted,
                  let definition = definitions.first(where: { $0.id == value.id })
            else { return nil }
            switch (definition.value, value) {
                case let (.sort(canAscend, options, defaultValue), .sort(sortValue)):
                    guard options.indices.contains(Int(sortValue.index)) else { return nil }
                    // direction the definition cannot express
                    // normalizes to the only one it can
                    let ascending = canAscend && sortValue.ascending
                    let isDefault = Int(sortValue.index) == (defaultValue?.index ?? 0)
                        && ascending == (defaultValue?.ascending ?? false)
                    guard !isDefault else { return nil }
                    return ascending == sortValue.ascending
                        ? value
                        : .sort(.init(id: value.id, index: Int(sortValue.index), ascending: ascending))
                case let (.select(selectFilter), .select(_, selected)):
                    let valid = Set(selectFilter.options.indices.map {
                        selectFilter.ids?[safe: $0] ?? selectFilter.options[$0]
                    })
                    guard valid.contains(selected),
                          selected != selectFilter.resolvedDefaultValue,
                          // a listing-only option saved from a
                          // listing bar must not ride into a
                          // keyword search, where the source
                          // can only degrade it silently
                          scene == .listing || !isListingOnly(selected)
                    else { return nil }
                    return value
                case let (.multiselect(multiSelectFilter), .multiselect(_, included, excluded)):
                    let valid = Set(multiSelectFilter.options.indices.map {
                        multiSelectFilter.ids?[safe: $0] ?? multiSelectFilter.options[$0]
                    })
                    var keptIncluded: [String] = []
                    for option in included where valid.contains(option)
                        && (scene == .listing || !isListingOnly(option))
                        && !keptIncluded.contains(option) {
                        keptIncluded.append(option)
                    }
                    var keptExcluded: [String] = []
                    if multiSelectFilter.canExclude {
                        for option in excluded where valid.contains(option)
                            && (scene == .listing || !isListingOnly(option))
                            && !keptIncluded.contains(option)
                            && !keptExcluded.contains(option) {
                            keptExcluded.append(option)
                        }
                    }
                    // empty only survives as an explicit
                    // override of a non-empty default; an
                    // entry emptied by ghost options, or one
                    // equal to the default, is no selection
                    let isDefault = Set(keptIncluded) == Set(multiSelectFilter.defaultIncluded ?? [])
                        && Set(keptExcluded) == Set(multiSelectFilter.defaultExcluded ?? [])
                    guard !isDefault else { return nil }
                    if keptIncluded.isEmpty, keptExcluded.isEmpty {
                        guard included.isEmpty, excluded.isEmpty else { return nil }
                    }
                    return .multiselect(
                        id: value.id,
                        included: keptIncluded,
                        excluded: keptExcluded
                    )
                case let (.check(_, canExclude, defaultValue), .check(_, state)):
                    // 0 is a real selection when the default
                    // is on/excluded (toggling writes it), so
                    // only the default state itself drops;
                    // 2 needs canExclude unless it is the
                    // default, which the line above removed
                    let defaultState = defaultValue.map { $0 ? 1 : 2 } ?? 0
                    guard state != defaultState,
                          state == 0 || state == 1 || (state == 2 && canExclude)
                    else { return nil }
                    return value
                case let (.text, .text(_, text)):
                    return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? nil
                        : value
                case let (.range(min, max, _), .range(_, from, to)):
                    var from = from
                    var to = to
                    if let min {
                        from = from.map { Swift.max($0, min) }
                        to = to.map { Swift.max($0, min) }
                    }
                    if let max {
                        from = from.map { Swift.min($0, max) }
                        to = to.map { Swift.min($0, max) }
                    }
                    guard from != nil || to != nil,
                          !(from != nil && to != nil && from! > to!)
                    else { return nil }
                    return .range(id: value.id, from: from, to: to)
                default:
                    // type changed under the saved entry, or the
                    // definition is a note, which holds no value
                    return nil
            }
        }
    }

    var body: some View {
        Group {
            if actionableFilters.isEmpty {
                Color.clear.frame(width: 0, height: 44)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(
                            Array(actionableFilters.enumerated()),
                            id: \.offset
                        ) { _, filter in
                            filterButton(filter)
                        }
                    }
                    // badge spill room for the last disc,
                    // inside the clipped frame (barWidth
                    // carries the same 2pt)
                    .padding(.trailing, 2)
                    .frame(height: 44)
                }
                // clipped, not scrollClipDisabled: with the
                // clip off, a scrolled row drew its buttons
                // outside the bar over the heart/title/search
                // field beside it. The badge no longer needs
                // the spill — barWidth reserves its 2pt
                .clipped()
                // a new source (or a definition landing with a
                // different button count) starts unscrolled:
                // the old row's scroll offset otherwise carried
                // over and could leave the new buttons shifted
                // partly or wholly out of view
                .id("\(sourceKey ?? "")-\(actionableFilters.count)")
                // maxWidth, not width: a host with less room
                // than the natural bar width (iPhone top bar /
                // search row protecting its search field) caps
                // this view narrower and the buttons scroll
                // inside it, instead of the fixed-width scroll
                // view overflowing centered over its neighbours
                .frame(height: 44)
                .frame(
                    maxWidth: Self.barWidth(filterCount: actionableFilters.count)
                )
                .animation(.easeInOut, value: enabledFilters)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { editorFilter != nil },
                set: { if !$0 { editorFilter = nil } }
            ),
            onDismiss: onFilterSheetDismiss
        ) {
            if let editorFilter {
                FilterValueEditorView(
                    filter: editorFilter,
                    currentValue: enabledValue(for: editorFilter.id)
                ) { newValue in
                    setFilterValue(newValue, for: editorFilter.id)
                }
                .filterEditorDetent()
            }
        }
    }

    /// Option indices this scene may offer: listing-only
    /// options are omitted on search bars (see FilterScene)
    private func visibleOptionIndices(options: [String], ids: [String]?) -> [Int] {
        options.indices.filter { offset in
            scene == .listing || !Self.isListingOnly(ids?[safe: offset] ?? options[offset])
        }
    }

    // MARK: - Buttons

    @ViewBuilder
    private func filterButton(_ filter: AidokuRunner.Filter) -> some View {
        switch filter.value {
            case let .sort(canAscend, options, defaultValue):
                Menu {
                    Section(menuTitle(for: filter)) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            Button {
                                selectSort(
                                    filter: filter,
                                    index: index,
                                    canAscend: canAscend,
                                    defaultValue: defaultValue
                                )
                            } label: {
                                HStack {
                                    Text(option)
                                    Spacer()
                                    let current = sortValue(filter: filter, defaultValue: defaultValue)
                                    if current.index == index {
                                        if canAscend {
                                            Image(systemName: current.ascending ? "chevron.up" : "chevron.down")
                                        }
                                        if isLocked(filter) {
                                            Image(systemName: "lock.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .disabled(isLocked(filter))
                        }
                    }
                    resetMenuItem(filter)
                } label: {
                    iconLabel(for: filter)
                }
                // plain: the label already carries its own
                // 40pt glass disc like the neighbouring
                // buttons; the default style adds a second
                // system glass circle around it (double ring)
                .buttonStyle(.plain)
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case let .select(selectFilter):
                Menu {
                    Section(menuTitle(for: filter)) {
                        ForEach(visibleOptionIndices(
                            options: selectFilter.options, ids: selectFilter.ids
                        ), id: \.self) { offset in
                            let option = selectFilter.options[offset]
                            let value = selectFilter.ids?[safe: offset] ?? option
                            Button {
                                setFilterValue(
                                    value == selectFilter.resolvedDefaultValue
                                        ? nil
                                        : .select(id: filter.id, value: value),
                                    for: filter.id
                                )
                            } label: {
                                HStack {
                                    Text(option)
                                    Spacer()
                                    if selectValue(filter: filter, selectFilter: selectFilter) == value {
                                        if isLocked(filter) {
                                            Image(systemName: "lock.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .disabled(isLocked(filter))
                        }
                    }
                    resetMenuItem(filter)
                } label: {
                    iconLabel(for: filter)
                }
                // plain: the label already carries its own
                // 40pt glass disc like the neighbouring
                // buttons; the default style adds a second
                // system glass circle around it (double ring)
                .buttonStyle(.plain)
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case let .multiselect(multiSelectFilter):
                Menu {
                    Section(menuTitle(for: filter)) {
                        ForEach(
                            visibleOptionIndices(
                                options: multiSelectFilter.options,
                                ids: multiSelectFilter.ids
                            ),
                            id: \.self
                        ) { offset in
                            let option = multiSelectFilter.options[offset]
                            let id = multiSelectFilter.ids?[safe: offset] ?? option
                            Button {
                                toggleMultiSelect(
                                    filter: filter,
                                    multiSelectFilter: multiSelectFilter,
                                    option: id
                                )
                            } label: {
                                HStack {
                                    Text(option)
                                    Spacer()
                                    let current = multiSelectValue(
                                        filter: filter,
                                        multiSelectFilter: multiSelectFilter
                                    )
                                    if current.included.contains(id) {
                                        if isLocked(filter) {
                                            Image(systemName: "lock.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    } else if multiSelectFilter.canExclude,
                                              current.excluded.contains(id) {
                                        Image(systemName: "xmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .disabled(isLocked(filter))
                        }
                        .menuActionDismissDisabled()
                    }
                    resetMenuItem(filter)
                } label: {
                    iconLabel(for: filter)
                }
                // plain: the label already carries its own
                // 40pt glass disc like the neighbouring
                // buttons; the default style adds a second
                // system glass circle around it (double ring)
                .buttonStyle(.plain)
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case let .check(_, canExclude, defaultValue):
                Button {
                    toggleCheck(
                        filter: filter,
                        canExclude: canExclude,
                        defaultValue: defaultValue
                    )
                } label: {
                    iconLabel(for: filter)
                }
                // plain: the label already carries its own
                // 40pt glass disc like the neighbouring
                // buttons; the default style adds a second
                // system glass circle around it (double ring)
                .buttonStyle(.plain)
                .disabled(isLocked(filter))
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case .text, .range:
                Button {
                    editorFilter = filter
                } label: {
                    iconLabel(for: filter)
                }
                // plain: the label already carries its own
                // 40pt glass disc like the neighbouring
                // buttons; the default style adds a second
                // system glass circle around it (double ring)
                .buttonStyle(.plain)
                .disabled(isLocked(filter))
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case .note:
                EmptyView()
        }
    }

    /// Resetting removes only this filter's entry; the rest of
    /// the enabled filters stay exactly as they are.
    @ViewBuilder
    private func resetMenuItem(_ filter: AidokuRunner.Filter) -> some View {
        if isActive(filter) {
            Button(role: .destructive) {
                setFilterValue(nil, for: filter.id)
            } label: {
                Label(NSLocalizedString("RESET"), systemImage: "arrow.uturn.backward")
            }
        }
    }

    private func iconLabel(for filter: AidokuRunner.Filter) -> some View {
        let active = isActive(filter)
        let badgeCount = badgeCount(for: filter)
        // only a user-set exclusion badges: a check whose
        // default is excluded (or a locked one) showed the
        // red x with no entry in effect, unlike the
        // multiselect badge which already requires active
        let showsExcludedBadge = active && checkState(for: filter) == 2
        // same size, colour and glass disc as the buttons beside
        // it (browse top bar: 40pt glass circle, 16pt medium
        // label-coloured symbol) — not a bare accent icon (glak)
        let icon = Image(systemName: iconName(for: filter))
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(iconColor(active: active))
            .frame(width: 40, height: 40)

        return ZStack(alignment: .topTrailing) {
            if #available(iOS 26.0, *) {
                icon.glassEffect(
                    active ? .regular.tint(.accentColor) : .regular,
                    in: .circle
                )
            } else {
                icon.background(
                    Circle().fill(
                        active
                            ? Color.accentColor
                            : Color(uiColor: .secondarySystemBackground)
                    )
                )
            }

            if let badgeCount, badgeCount > 0 {
                Text(String(badgeCount))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Capsule().fill(Color.red))
                    .offset(x: 2, y: -2)
            } else if showsExcludedBadge {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.red))
                    .offset(x: 2, y: -2)
            }
        }
        .contentShape(Circle())
    }

    private func iconColor(active: Bool) -> Color {
        // label colour like the neighbouring glass buttons;
        // white only on the accent disc of an active filter
        active ? .white : .primary
    }

    // MARK: - Icons

    /// Icon by filter type first for sort, then by title/id
    /// keywords (language, tag, category, …), then by type.
    private func iconName(for filter: AidokuRunner.Filter) -> String {
        if case .sort = filter.value {
            return "arrow.up.arrow.down"
        }

        let haystack = ((filter.title ?? "") + " " + filter.id).lowercased()
        func matches(_ keywords: [String]) -> Bool {
            keywords.contains { haystack.contains($0) }
        }

        if matches(["language", "languages", "语言", "語言", "语种", "語種"]) || filter.id == "lang" {
            return "globe"
        }
        if matches(["contentrating", "content rating", "分级", "分級", "年龄", "年齡", "nsfw"]) {
            return "exclamationmark.circle"
        }
        if matches(["标签", "標籤", "tag"]) {
            return "number"
        }
        if matches([
            "分类", "分類", "类别", "類別", "题材", "題材", "类型", "類型",
            "genre", "category", "categories"
        ]) {
            return "square.grid.2x2"
        }
        if matches(["排序", "sort", "order"]) {
            return "arrow.up.arrow.down"
        }
        if matches(["作者", "author", "artist", "画师", "畫師", "绘师", "繪師"]) {
            return "person"
        }
        if matches(["状态", "狀態", "status"]) {
            return "book.closed"
        }
        if matches(["年份", "年代", "year", "日期", "date"]) {
            return "calendar"
        }
        if matches(["评分", "評分", "rating", "score"]) {
            return "star"
        }
        if matches(["来源", "來源", "sources"]) {
            return "books.vertical.fill"
        }
        if matches(["章节", "章節", "chapter", "页数", "頁數", "pages"]) {
            return "list.bullet"
        }

        switch filter.value {
            case .sort:
                return "arrow.up.arrow.down"
            case .check:
                return "checkmark.circle"
            case .text:
                return "textformat"
            case .range:
                return "slider.horizontal.3"
            case let .select(selectFilter):
                return selectFilter.usesTagStyle ? "number" : "line.3.horizontal.decrease"
            case let .multiselect(multiSelectFilter):
                if multiSelectFilter.isGenre {
                    return "square.grid.2x2"
                }
                return multiSelectFilter.usesTagStyle ? "number" : "line.3.horizontal.decrease"
            case .note:
                return "line.3.horizontal.decrease"
        }
    }

    private func menuTitle(for filter: AidokuRunner.Filter) -> String {
        if let title = filter.title, !title.isEmpty {
            return title
        }
        if case .sort = filter.value {
            return NSLocalizedString("SORT")
        }
        return NSLocalizedString("FILTERS")
    }

    // MARK: - Current values
    //
    // State is derived from `enabledFilters` on every render
    // rather than mirrored in @State, so the buttons always
    // show exactly what will be sent to the source, and an
    // outside change (reset, saved search, another page) is
    // reflected without any syncing.

    private func enabledValue(for id: String) -> FilterValue? {
        enabledFilters.first { $0.id == id }
    }

    private func isLocked(_ filter: AidokuRunner.Filter) -> Bool {
        lockedFilterValue?.id == filter.id
    }

    private func isActive(_ filter: AidokuRunner.Filter) -> Bool {
        // a locked filter is the listing's own scope, not a
        // user selection: no accent disc, no badge, and no
        // reset item (resetting the entry underneath would
        // not change this listing's request anyway)
        guard !isLocked(filter) else { return false }
        // an entry the request would not actually send must
        // not light the button up: a ghost whose type/value
        // the definition no longer offers (saved against an
        // older version of the source), and an explicit entry
        // equal to the default (the buttons write no entry
        // for a default, but a preserved/saved selection can
        // carry one — the listing request normalizes it away,
        // so a lit button + reset item here would claim a
        // filter is in effect when none is)
        guard let enabled = enabledValue(for: filter.id) else { return false }
        switch (filter.value, enabled) {
            case let (.sort(canAscend, options, defaultValue), .sort(value)):
                guard options.indices.contains(Int(value.index)) else { return false }
                let ascending = canAscend && value.ascending
                return Int(value.index) != (defaultValue?.index ?? 0)
                    || ascending != (defaultValue?.ascending ?? false)
            case let (.select(selectFilter), .select(_, selected)):
                let valid = Set(selectFilter.options.indices.map {
                    selectFilter.ids?[safe: $0] ?? selectFilter.options[$0]
                })
                return valid.contains(selected)
                    && selected != selectFilter.resolvedDefaultValue
            case let (.multiselect(multiSelectFilter), .multiselect(_, included, excluded)):
                let valid = Set(multiSelectFilter.options.indices.map {
                    multiSelectFilter.ids?[safe: $0] ?? multiSelectFilter.options[$0]
                })
                let keptIncluded = Set(included).intersection(valid)
                let keptExcluded = multiSelectFilter.canExclude
                    ? Set(excluded).intersection(valid).subtracting(keptIncluded)
                    : []
                // an entry emptied by ghost options is not in
                // effect — unless empty itself overrides a
                // non-empty default, which the menu shows as
                // nothing checked and reset must stay reachable
                if keptIncluded.isEmpty, keptExcluded.isEmpty {
                    return included.isEmpty && excluded.isEmpty
                        && (!(multiSelectFilter.defaultIncluded ?? []).isEmpty
                            || !(multiSelectFilter.defaultExcluded ?? []).isEmpty)
                }
                return keptIncluded != Set(multiSelectFilter.defaultIncluded ?? [])
                    || keptExcluded != Set(multiSelectFilter.defaultExcluded ?? [])
            case let (.check(_, canExclude, defaultValue), .check(_, state)):
                let defaultState = defaultValue.map { $0 ? 1 : 2 } ?? 0
                guard state != defaultState else { return false }
                return state == 0 || state == 1 || (state == 2 && canExclude)
            case let (.text, .text(_, text)):
                return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case let (.range, .range(_, from, to)):
                guard from != nil || to != nil else { return false }
                return !(from != nil && to != nil && from! > to!)
            default:
                return false
        }
    }

    private func sortValue(
        filter: AidokuRunner.Filter,
        defaultValue: AidokuRunner.Filter.SortDefault?
    ) -> (index: Int, ascending: Bool) {
        // the locked value is what the request sends, so it
        // is what the menu checks, whatever the user picked
        // on another listing
        if let lockedFilterValue, lockedFilterValue.id == filter.id,
           case let .sort(value) = lockedFilterValue {
            return (Int(value.index), value.ascending)
        }
        if let enabled = enabledValue(for: filter.id), case let .sort(value) = enabled {
            return (Int(value.index), value.ascending)
        }
        return (defaultValue?.index ?? 0, defaultValue?.ascending ?? false)
    }

    private func selectValue(
        filter: AidokuRunner.Filter,
        selectFilter: AidokuRunner.SelectFilter
    ) -> String {
        if let lockedFilterValue, lockedFilterValue.id == filter.id,
           case let .select(_, value) = lockedFilterValue {
            return value
        }
        if let enabled = enabledValue(for: filter.id), case let .select(_, value) = enabled {
            return value
        }
        return selectFilter.resolvedDefaultValue
    }

    private func multiSelectValue(
        filter: AidokuRunner.Filter,
        multiSelectFilter: MultiSelectFilter
    ) -> (included: [String], excluded: [String]) {
        if let lockedFilterValue, lockedFilterValue.id == filter.id,
           case let .multiselect(_, included, excluded) = lockedFilterValue {
            return (included, excluded)
        }
        if let enabled = enabledValue(for: filter.id),
           case let .multiselect(_, included, excluded) = enabled {
            return (included, excluded)
        }
        return (multiSelectFilter.defaultIncluded ?? [], multiSelectFilter.defaultExcluded ?? [])
    }

    /// 0 off, 1 included, 2 excluded; nil for non-check filters.
    private func checkState(for filter: AidokuRunner.Filter) -> Int? {
        guard case let .check(_, _, defaultValue) = filter.value else {
            return nil
        }
        if let enabled = enabledValue(for: filter.id), case let .check(_, value) = enabled {
            return value
        }
        return defaultValue.map { $0 ? 1 : 2 } ?? 0
    }

    private func badgeCount(for filter: AidokuRunner.Filter) -> Int? {
        guard isActive(filter), case let .multiselect(multiSelectFilter) = filter.value else {
            return nil
        }
        // count only options the definition still offers:
        // ghost ids in a saved entry are not checked in the
        // menu and must not inflate the badge
        let valid = Set(multiSelectFilter.options.indices.map {
            multiSelectFilter.ids?[safe: $0] ?? multiSelectFilter.options[$0]
        })
        let current = multiSelectValue(filter: filter, multiSelectFilter: multiSelectFilter)
        let included = Set(current.included).intersection(valid)
        let excluded = multiSelectFilter.canExclude
            ? Set(current.excluded).intersection(valid).subtracting(included)
            : []
        return included.count + excluded.count
    }

    // MARK: - Mutations
    //
    // Each one replaces or removes only its own filter's entry;
    // every other enabled filter is left untouched, so they all
    // apply together on the next search.

    private func setFilterValue(_ value: FilterValue?, for id: String) {
        // a locked filter cannot be changed from here at
        // all: writing the entry would only make the button
        // show a selection the request overrides
        guard lockedFilterValue?.id != id else { return }
        // replace/remove every entry with this id, not just
        // the first: a saved selection carrying duplicates
        // would otherwise keep a ghost tail that reset could
        // not clear and the request might read instead of
        // the value the menu shows
        var newEnabledFilters = enabledFilters.filter { $0.id != id }
        if let value {
            // keep the entry where the first duplicate sat,
            // so unrelated filters keep their order
            let index = enabledFilters.firstIndex(where: { $0.id == id })
                .map { min($0, newEnabledFilters.count) }
                ?? newEnabledFilters.count
            newEnabledFilters.insert(value, at: index)
        }
        // always write, even when unchanged: tapping the
        // default option （最新） or reset while the selection
        // already is the default must still reach the host,
        // so it can clear to the default listing and fetch
        // it again — swallowing the tap here left an empty
        // page with no way to re-ask (glak)
        enabledFilters = newEnabledFilters
    }

    private func selectSort(
        filter: AidokuRunner.Filter,
        index: Int,
        canAscend: Bool,
        defaultValue: AidokuRunner.Filter.SortDefault?
    ) {
        let current = sortValue(filter: filter, defaultValue: defaultValue)
        // tapping the current option again flips the direction,
        // like the old sort chip did
        let ascending = current.index == index && canAscend ? !current.ascending : false
        let isDefault = index == (defaultValue?.index ?? 0)
            && ascending == (defaultValue?.ascending ?? false)
        setFilterValue(
            isDefault
                ? nil
                : .sort(.init(id: filter.id, index: index, ascending: ascending)),
            for: filter.id
        )
    }

    private func toggleMultiSelect(
        filter: AidokuRunner.Filter,
        multiSelectFilter: MultiSelectFilter,
        option: String
    ) {
        var current = multiSelectValue(filter: filter, multiSelectFilter: multiSelectFilter)
        // drop ghost ids the definition no longer offers
        // before toggling, or they ride along in every
        // entry this menu writes from now on
        let valid = Set(multiSelectFilter.options.indices.map {
            multiSelectFilter.ids?[safe: $0] ?? multiSelectFilter.options[$0]
        })
        current.included = current.included.filter { valid.contains($0) }
        current.excluded = multiSelectFilter.canExclude
            ? current.excluded.filter { valid.contains($0) }
            : []
        if let index = current.included.firstIndex(of: option) {
            let removed = current.included.remove(at: index)
            if multiSelectFilter.canExclude {
                current.excluded.append(removed)
            }
        } else if multiSelectFilter.canExclude,
                  let index = current.excluded.firstIndex(of: option) {
            current.excluded.remove(at: index)
        } else {
            current.included.append(option)
        }
        // set comparison: toggling options off and back on
        // in a different order is the default again, not a
        // selection the request would normalize away while
        // the button stayed lit
        let isDefault = Set(current.included) == Set(multiSelectFilter.defaultIncluded ?? [])
            && Set(current.excluded) == Set(multiSelectFilter.defaultExcluded ?? [])
        setFilterValue(
            isDefault
                ? nil
                : .multiselect(id: filter.id, included: current.included, excluded: current.excluded),
            for: filter.id
        )
    }

    private func toggleCheck(
        filter: AidokuRunner.Filter,
        canExclude: Bool,
        defaultValue: Bool?
    ) {
        let current = checkState(for: filter) ?? 0
        let next = switch current {
            case 0: 1
            case 1: canExclude ? 2 : 0
            default: 0
        }
        let defaultState = defaultValue.map { $0 ? 1 : 2 } ?? 0
        setFilterValue(
            next == defaultState ? nil : .check(id: filter.id, value: next),
            for: filter.id
        )
    }
}

/// Small editor for one text or range filter. Nothing is
/// applied while typing — Apply writes only this filter's
/// entry, Cancel leaves every filter as it was.
private struct FilterValueEditorView: View {
    let filter: AidokuRunner.Filter
    let onApply: (FilterValue?) -> Void

    @State private var text: String
    @State private var from: Float?
    @State private var to: Float?
    @FocusState private var textFieldFocused: Bool

    @Environment(\.dismiss) private var dismiss

    init(
        filter: AidokuRunner.Filter,
        currentValue: FilterValue?,
        onApply: @escaping (FilterValue?) -> Void
    ) {
        self.filter = filter
        self.onApply = onApply

        var text = ""
        var from: Float?
        var to: Float?
        switch currentValue {
            case let .text(_, value):
                text = value
            case let .range(_, fromValue, toValue):
                from = fromValue
                to = toValue
            default:
                break
        }
        self._text = State(initialValue: text)
        self._from = State(initialValue: from)
        self._to = State(initialValue: to)
    }

    private var title: String {
        if let title = filter.title, !title.isEmpty {
            return title
        }
        return NSLocalizedString("FILTERS")
    }

    private var rangeIsInvalid: Bool {
        guard case let .range(min, max, _) = filter.value else {
            return false
        }
        if let from, let min, from < min {
            return true
        }
        if let to, let max, to > max {
            return true
        }
        if let from, let to, from > to {
            return true
        }
        return false
    }

    var body: some View {
        PlatformNavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                switch filter.value {
                    case let .text(placeholder):
                        TextFieldWrapper {
                            TextField(placeholder ?? "", text: $text)
                                .autocorrectionDisabled()
                                .focused($textFieldFocused)
                                .submitLabel(.done)
                                .onSubmit {
                                    apply()
                                }
                            if !text.isEmpty {
                                ClearFieldButton {
                                    text = ""
                                }
                            }
                        }

                    case let .range(_, _, decimal):
                        HStack {
                            TextFieldWrapper {
                                TextField(
                                    NSLocalizedString("RANGE_FROM"),
                                    value: $from,
                                    format: .number
                                )
                                .keyboardType(decimal ? .decimalPad : .numberPad)
                                if from != nil {
                                    ClearFieldButton {
                                        from = nil
                                    }
                                }
                            }
                            TextFieldWrapper {
                                TextField(
                                    NSLocalizedString("RANGE_TO"),
                                    value: $to,
                                    format: .number
                                )
                                .keyboardType(decimal ? .decimalPad : .numberPad)
                                if to != nil {
                                    ClearFieldButton {
                                        to = nil
                                    }
                                }
                            }
                        }
                        if rangeIsInvalid {
                            Text("起始值不能大于结束值，且不能超出允许范围")
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }

                    default:
                        EmptyView()
                }

                Button(role: .destructive) {
                    onApply(nil)
                    dismiss()
                } label: {
                    Label(NSLocalizedString("RESET"), systemImage: "arrow.uturn.backward")
                }

                Spacer()
            }
            .padding()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(NSLocalizedString("CANCEL")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(NSLocalizedString("APPLY")) {
                        apply()
                    }
                    .font(.body.weight(.medium))
                    .disabled(rangeIsInvalid)
                }
            }
            .onAppear {
                if case .text = filter.value {
                    textFieldFocused = true
                }
            }
        }
    }

    private func apply() {
        switch filter.value {
            case .text:
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                onApply(value.isEmpty ? nil : .text(id: filter.id, value: value))
            case .range:
                guard !rangeIsInvalid else { return }
                onApply(
                    from == nil && to == nil
                        ? nil
                        : .range(id: filter.id, from: from, to: to)
                )
            default:
                break
        }
        dismiss()
    }
}

@available(iOS 17.0, macOS 14.0, *)
#Preview {
    @Previewable @State var enabledFilters: [FilterValue] = []
    return FilterHeaderView(
        filters: [
            .init(
                id: "text",
                title: "Text",
                value: .text(placeholder: "Placeholder")
            ),
            .init(
                id: "sort",
                title: "Sort",
                value: .sort(
                    canAscend: true,
                    options: ["Latest", "Popular"],
                    defaultValue: nil
                )
            ),
            .init(
                id: "language",
                title: "Language",
                value: .select(
                    .init(
                        usesTagStyle: false,
                        options: ["Option 1", "Option 2"],
                        defaultValue: nil
                    )
                )
            ),
            .init(
                id: "select2",
                title: "Tags",
                value: .select(
                    .init(
                        usesTagStyle: true,
                        options: ["Option 1", "Option 2"],
                        defaultValue: nil
                    )
                )
            ),
            .init(
                id: "multi-select",
                title: "Genre",
                value: .multiselect(.init(
                    canExclude: true,
                    options: ["Option 1", "Option 2"],
                    ids: nil
                ))
            ),
            .init(
                id: "genre",
                title: "Genre",
                hideFromHeader: true,
                value: .multiselect(.init(
                    isGenre: true,
                    canExclude: true,
                    options: ["Option 1", "Option 2"],
                    ids: nil
                ))
            ),
            .init(
                id: "check",
                title: "Check",
                value: .check(
                    name: nil,
                    canExclude: true,
                    defaultValue: nil
                )
            ),
            .init(
                id: "note",
                title: nil,
                value: .note("This is a note.")
            )
        ],
        enabledFilters: $enabledFilters
    )
}

private extension View {
    @ViewBuilder
    func filterEditorDetent() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents([.height(300)])
        } else {
            self
        }
    }
}
