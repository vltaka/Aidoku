//
//  FilterHeaderView.swift
//  Aidoku
//
//  Created by Skitty on 9/17/23.
//

import AidokuRunner
import SwiftUI

/// The source's search filters as a right-aligned row of round
/// icon buttons (glak): one button per filter, no all-filters
/// panel and no text chips. Tapping a button opens only that
/// filter — a menu for sort/select/multiselect, a tap-to-cycle
/// for check, a small editor sheet for text/range. Every edit
/// touches only that filter's own entry in `enabledFilters`, so
/// filters stack: choosing one never clears another, and
/// resetting one removes only itself. The whole array keeps
/// flowing to the caller through the binding, unchanged.
struct FilterHeaderView: View {
    let sourceKey: String?
    let filters: [AidokuRunner.Filter]
    @Binding var search: String
    @Binding var enabledFilters: [FilterValue]
    // kept for call-site compatibility; there is no longer an
    // all-filters button for it to be called from
    let onFilterButtonClick: (() -> Void)?
    let onFilterSheetDismiss: (() -> Void)?

    @State private var editorFilter: AidokuRunner.Filter?

    @Environment(\.colorScheme) private var colorScheme

    init(
        sourceKey: String? = nil,
        filters: [AidokuRunner.Filter],
        search: Binding<String> = .constant(""),
        enabledFilters: Binding<[FilterValue]>,
        onFilterButtonClick: (() -> Void)? = nil,
        onFilterSheetDismiss: (() -> Void)? = nil
    ) {
        self.sourceKey = sourceKey
        self.filters = filters
        self._search = search
        self._enabledFilters = enabledFilters
        self.onFilterButtonClick = onFilterButtonClick
        self.onFilterSheetDismiss = onFilterSheetDismiss
    }

    /// Every filter gets a button, including ones the source
    /// marked hideFromHeader and check filters with a default:
    /// with the all-filters panel gone, hiding any of them here
    /// would make them unreachable. Notes carry no value to
    /// edit, so they are the only ones left out.
    private var actionableFilters: [AidokuRunner.Filter] {
        filters.filter { filter in
            if case .note = filter.value {
                return false
            }
            return true
        }
    }

    var body: some View {
        Group {
            if actionableFilters.isEmpty {
                EmptyView()
            } else {
                GeometryReader { geometry in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(
                                Array(actionableFilters.enumerated()),
                                id: \.offset
                            ) { _, filter in
                                filterButton(filter)
                            }
                        }
                        .padding(.horizontal, 16)
                        // at least as wide as the row's container,
                        // aligned trailing, so the buttons hug the
                        // right edge when they fit and scroll when
                        // they don't
                        .frame(
                            minWidth: geometry.size.width,
                            minHeight: 40,
                            alignment: .trailing
                        )
                    }
                    .scrollClipDisabledPlease()
                }
                .frame(height: 40)
                .padding(.top, -11)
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
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                    resetMenuItem(filter)
                } label: {
                    iconLabel(for: filter)
                }
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case let .select(selectFilter):
                Menu {
                    Section(menuTitle(for: filter)) {
                        ForEach(selectFilter.options.indices, id: \.self) { offset in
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
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                    resetMenuItem(filter)
                } label: {
                    iconLabel(for: filter)
                }
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case let .multiselect(multiSelectFilter):
                Menu {
                    Section(menuTitle(for: filter)) {
                        ForEach(
                            Array(multiSelectFilter.options.enumerated()),
                            id: \.offset
                        ) { offset, option in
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
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    } else if multiSelectFilter.canExclude,
                                              current.excluded.contains(id) {
                                        Image(systemName: "xmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                        .menuActionDismissDisabled()
                    }
                    resetMenuItem(filter)
                } label: {
                    iconLabel(for: filter)
                }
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
                .accessibilityLabel(menuTitle(for: filter))
                .help(menuTitle(for: filter))

            case .text, .range:
                Button {
                    editorFilter = filter
                } label: {
                    iconLabel(for: filter)
                }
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
        let showsExcludedBadge = checkState(for: filter) == 2
        let icon = Image(systemName: iconName(for: filter))
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(iconColor(active: active))
            .frame(width: 36, height: 36)

        return ZStack(alignment: .topTrailing) {
            Group {
                if #available(iOS 26.0, *) {
                    icon.glassEffect(
                        active
                            ? .regular.tint(.accentColor.opacity(colorScheme == .light ? 0.35 : 1))
                            : .regular,
                        in: .circle
                    )
                } else {
                    icon
                        .background(
                            Circle()
                                .fill(
                                    active
                                        ? Color.accentColor.opacity(colorScheme == .light ? 0.15 : 1)
                                        : Color(uiColor: .secondarySystemFill)
                                )
                        )
                        .overlay {
                            if !active {
                                Circle()
                                    .stroke(
                                        Color(uiColor: .tertiarySystemFill),
                                        style: .init(lineWidth: 1)
                                    )
                            }
                        }
                }
            }

            if let badgeCount, badgeCount > 0 {
                Text(String(badgeCount))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Capsule().fill(Color.red))
                    .offset(x: 6, y: -6)
            } else if showsExcludedBadge {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.red))
                    .offset(x: 6, y: -6)
            }
        }
        .contentShape(Circle())
    }

    private func iconColor(active: Bool) -> Color {
        if active {
            colorScheme == .light ? .accentColor : .white
        } else {
            .primary.opacity(0.65)
        }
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

    private func isActive(_ filter: AidokuRunner.Filter) -> Bool {
        enabledValue(for: filter.id) != nil
    }

    private func sortValue(
        filter: AidokuRunner.Filter,
        defaultValue: AidokuRunner.Filter.SortDefault?
    ) -> (index: Int, ascending: Bool) {
        if let enabled = enabledValue(for: filter.id), case let .sort(value) = enabled {
            return (Int(value.index), value.ascending)
        }
        return (defaultValue?.index ?? 0, defaultValue?.ascending ?? false)
    }

    private func selectValue(
        filter: AidokuRunner.Filter,
        selectFilter: AidokuRunner.SelectFilter
    ) -> String {
        if let enabled = enabledValue(for: filter.id), case let .select(_, value) = enabled {
            return value
        }
        return selectFilter.resolvedDefaultValue
    }

    private func multiSelectValue(
        filter: AidokuRunner.Filter,
        multiSelectFilter: MultiSelectFilter
    ) -> (included: [String], excluded: [String]) {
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
        let current = multiSelectValue(filter: filter, multiSelectFilter: multiSelectFilter)
        return current.included.count + current.excluded.count
    }

    // MARK: - Mutations
    //
    // Each one replaces or removes only its own filter's entry;
    // every other enabled filter is left untouched, so they all
    // apply together on the next search.

    private func setFilterValue(_ value: FilterValue?, for id: String) {
        var newEnabledFilters = enabledFilters
        if let index = newEnabledFilters.firstIndex(where: { $0.id == id }) {
            if let value {
                newEnabledFilters[index] = value
            } else {
                newEnabledFilters.remove(at: index)
            }
        } else if let value {
            newEnabledFilters.append(value)
        }
        if newEnabledFilters != enabledFilters {
            enabledFilters = newEnabledFilters
        }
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
        let isDefault = current.included == (multiSelectFilter.defaultIncluded ?? [])
            && current.excluded == (multiSelectFilter.defaultExcluded ?? [])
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
