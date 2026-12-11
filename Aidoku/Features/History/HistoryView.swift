//
//  HistoryView.swift
//  Aidoku
//
//  Created by Skitty on 7/30/25.
//

import AidokuRunner
import LocalAuthentication
import SwiftUI
import SwiftUIIntrospect

struct HistoryView: View {
    @StateObject private var viewModel = ViewModel()

    @ObservedObject private var titleStore = TitleTranslationStore.shared

    @State private var searchText = ""
    @State private var entryToDelete: HistoryEntry?
    @State private var showClearHistoryConfirm = false
    @State private var showDeleteConfirm = false

    // multi-select mode for deleting several history entries at once
    @State private var selecting = false
    @State private var selectedChapterIds: Set<ChapterIdentifier> = []

    @State private var triggerLoadMoreVisibleCheck = false
    @State private var loadTask: Task<(), Never>?

    @State private var locked = UserDefaults.standard.bool(forKey: "History.lockHistoryTab")

    // 0 = list, 1 = grid, 2 = waterfall
    @AppStorage("History.displayMode") private var displayMode = 0
    // the history page's own column counts for grid/waterfall mode.
    // 0 (unset) is seeded once from the global custom rows; afterwards
    // they belong to this page alone and global changes never move them.
    @AppStorage("History.portraitRows") private var portraitRows = 0
    @AppStorage("History.landscapeRows") private var landscapeRows = 0
    private let distributionCache = WaterfallDistributionCache.shared

    private var effectivePortraitRows: Int {
        portraitRows > 0 ? portraitRows : AppSettings.appearance.customPortraitRows.get()
    }

    private var effectiveLandscapeRows: Int {
        landscapeRows > 0 ? landscapeRows : AppSettings.appearance.customLandscapeRows.get()
    }

    private var portraitRowsBinding: Binding<Int> {
        Binding(
            get: { effectivePortraitRows },
            set: { portraitRows = $0 }
        )
    }

    private var landscapeRowsBinding: Binding<Int> {
        Binding(
            get: { effectiveLandscapeRows },
            set: { landscapeRows = $0 }
        )
    }

    private func seedHistoryRowsIfNeeded() {
        if portraitRows == 0 {
            portraitRows = AppSettings.appearance.customPortraitRows.get()
        }
        if landscapeRows == 0 {
            landscapeRows = AppSettings.appearance.customLandscapeRows.get()
        }
    }

    @State private var listSelection: String? // fix for list highlighting being buggy

    @State private var openingLastRead = false

    @EnvironmentObject private var path: NavigationCoordinator

    var body: some View {
        Group {
            if locked {
                lockedView
            } else if viewModel.filteredHistory.isEmpty && viewModel.loadingState == .complete {
                UnavailableView(
                    NSLocalizedString("NO_HISTORY"),
                    systemImage: "book.fill",
                    description: Text(NSLocalizedString("NO_HISTORY_TEXT"))
                )
                .ignoresSafeArea()
            } else if displayMode != 0 {
                historyGridContent
            } else {
                List(selection: $listSelection) {
                    let sections = viewModel.filteredHistory.values.sorted { $0.daysAgo < $1.daysAgo }
                    ForEach(sections, id: \.daysAgo) { section in
                        if !section.entries.isEmpty {
                            Section {
                                ForEach(section.entries, id: \.chapterId) { entry in
                                    cellView(entry: entry)
                                }
                            } header: {
                                headerView(daysAgo: section.daysAgo)
                            }
                        }
                    }

                    loadMoreView
                }
                .listStyle(.grouped)
                .environment(\.defaultMinListRowHeight, 1)
                .environment(\.defaultMinListHeaderHeight, 1) // for ios 15
                .listSectionSpacingPlease(10)
                .scrollBackgroundHiddenPlease()
                .scrollDismissesKeyboardImmediately()
                .background(Color(uiColor: .systemBackground))
            }
        }
        .onAppear {
            seedHistoryRowsIfNeeded()
        }
        .customSearchable(
            text: $searchText,
            stacked: false,
            onSubmit: {
                Task {
                    await viewModel.search(query: searchText, delay: false)
                }
            },
            onCancel: {
                Task {
                    await viewModel.search(query: searchText, delay: false)
                }
            }
        )
        .environment(\.autocorrectionDisabled, true)
        .onChange(of: searchText) { newValue in
            Task {
                await viewModel.search(query: newValue, delay: true)
            }
        }
        .animation(.default, value: viewModel.filteredHistory)
        .navigationTitle(NSLocalizedString("HISTORY"))
        .navigationBarTitleDisplayMode(.automatic)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button(NSLocalizedString("CANCEL")) {
                        exitSelection()
                    }
                    Button(role: .destructive) {
                        deleteSelected()
                    } label: {
                        Text(selectedChapterIds.isEmpty
                            ? NSLocalizedString("DELETE")
                            : "\(NSLocalizedString("DELETE"))（\(selectedChapterIds.count)）")
                    }
                    .disabled(selectedChapterIds.isEmpty)
                } else {
                    Menu {
                        Picker("显示模式", selection: $displayMode) {
                            Text("列表").tag(0)
                            Text("网格").tag(1)
                            Text("瀑布流").tag(2)
                        }
                        if displayMode != 0 {
                            Stepper("竖屏列数：\(effectivePortraitRows)", value: portraitRowsBinding, in: 2...12)
                            Stepper("横屏列数：\(effectiveLandscapeRows)", value: landscapeRowsBinding, in: 2...12)
                        }
                    } label: {
                        Image(systemName: displayMode == 0 ? "list.bullet" : displayMode == 1 ? "square.grid.2x2" : "square.grid.3x3")
                    }
                    if UserDefaults.standard.bool(forKey: "History.lockHistoryTab") {
                        Button {
                            if locked {
                                Task {
                                    await unlock()
                                }
                            } else {
                                locked = true
                            }
                        } label: {
                            Image(systemName: locked ? "lock" : "lock.open")
                        }
                    }
                    Button {
                        selecting = true
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    Button {
                        showClearHistoryConfirm = true
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
        .confirmationDialogOrAlert(NSLocalizedString("CLEAR_READ_HISTORY"), isPresented: $showClearHistoryConfirm, titleVisibility: .visible) {
            Button(NSLocalizedString("CLEAR"), role: .destructive) {
                viewModel.clearHistory()
            }
        } message: {
            Text(NSLocalizedString("CLEAR_READ_HISTORY_TEXT"))
        }
        .confirmationDialogOrAlert(NSLocalizedString("CLEAR_READ_HISTORY"), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(NSLocalizedString("REMOVE"), role: .destructive) {
                if let entryToDelete {
                    Task {
                        await viewModel.removeHistory(entry: entryToDelete)
                    }
                }
            }
            Button(NSLocalizedString("REMOVE_ALL_MANGA_HISTORY"), role: .destructive) {
                if let entryToDelete {
                    Task {
                        await viewModel.removeHistory(entry: entryToDelete, all: true)
                    }
                }
            }
        } message: {
            Text(NSLocalizedString("CLEAR_READ_HISTORY_TEXT"))
        }
        .onReceive(NotificationCenter.default.publisher(for: .historyLockTabSetting)) { _ in
            // update locked state when the setting changes
            locked = UserDefaults.standard.bool(forKey: "History.lockHistoryTab")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            // lock the view when the app is backgrounded
            locked = UserDefaults.standard.bool(forKey: "History.lockHistoryTab")
        }
        .onReceive(NotificationCenter.default.publisher(for: .historyTabReselected)) { _ in
            // the history tab was selected while already at the top of the list
            Task {
                await continueReading()
            }
        }
    }

    var lockedView: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 60))
                .foregroundStyle(.secondary)

            Text(NSLocalizedString("HISTORY_LOCKED"))
                .fontWeight(.medium)

            Button(NSLocalizedString("VIEW_HISTORY")) {
                Task {
                    await unlock()
                }
            }
        }
        .padding(.top, -52) // slight offset to account for search bar and make the view more centered
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func headerView(daysAgo: Int) -> some View {
        Text(Date.makeRelativeDate(days: daysAgo))
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
            .foregroundColor(.primary) // for ios 15
            .textCase(.none)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
    }

    func cellView(entry: HistoryEntry) -> some View {
        let source = viewModel.sourceCache[entry.chapterId.sourceKey]
        let manga = viewModel.mangaCache[entry.chapterId.mangaIdentifier]
        return HistoryEntryCell(
            entry: entry,
            source: source,
            manga: manga,
            chapter: viewModel.chapterCache[entry.chapterId],
            displayTitle: manga.map {
                titleStore.displayTitle(sourceKey: entry.chapterId.sourceKey, manga: $0)
            } ?? "",
            selectionActive: selecting,
            selected: selectedChapterIds.contains(entry.chapterId)
        ) {
            if selecting {
                toggleSelection(entry: entry)
            } else if let manga {
                path.push(MangaViewController(manga: manga, parent: path.rootViewController))
            }
        }
        .equatable()
        .contextMenu {
            historyContextMenu(entry: entry, manga: manga)
        }
        .contentShape(Rectangle())
        .listRowSeparator(.hidden, edges: .top)
        .listRowSeparator(.visible, edges: .bottom)
        .introspect(.listCell, on: .iOS(.v16, .v17, .v18, .v26, .v27)) { entity in
            // match cell background color to list background color when not selected (plain cell style)
            guard let cell = entity as? UICollectionViewListCell, cell.tag != 1 else { return }
            cell.backgroundConfiguration = UIBackgroundConfiguration.listPlainCell()
            cell.tag = 1
        }
        .swipeActions(edge: .trailing) {
            Button {
                entryToDelete = entry
                showDeleteConfirm = true
            } label: {
                Label(NSLocalizedString("DELETE"), systemImage: "trash")
            }
            .tint(.red) // adding destructive role breaks animation, so do this instead
        }
        .id(entry.chapterId)
        .tag(entry.chapterId)
        .offsetListSeparator()
    }

    @ContentBuilder
    var loadMoreView: some View {
        VStack {
            if viewModel.loadingState != .complete {
                ProgressView()
                    .progressViewStyle(.circular)
                    .onReportScrollVisibilityChange(trigger: $triggerLoadMoreVisibleCheck) { visible in
                        Task {
                            await loadTask?.value
                            if visible {
                                tryLoadingMore()
                            }
                        }
                    }
                    .onChange(of: viewModel.filteredHistory) { _ in
                        // trigger check to see if the loading more view is still visible after content is added
                        Task {
                            try? await Task.sleep(nanoseconds: 10_000_000) // wait 10ms
                            triggerLoadMoreVisibleCheck = true
                        }
                    }
                    .onAppear {
                        tryLoadingMore()
                    }
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(.zero)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var sortedHistorySections: [HistorySection] {
        viewModel.filteredHistory.values.sorted { $0.daysAgo < $1.daysAgo }
    }

    /// The frozen waterfall distribution for one history section, plus
    /// the cover ratios it assumed. Computed in plain code rather than
    /// inside a view builder, so the type checker doesn't have to chew
    /// through the hashing/distribution work while inferring the view
    /// tree (doing it inline made the build fail at the section
    /// ForEach with misleading Binding errors).
    private func historyRatioKey(_ id: MangaIdentifier) -> String {
        "\(id.sourceKey.utf8.count):\(id.sourceKey)\(id.mangaKey)"
    }

    private func historyWaterfallLayout(
        section: HistorySection,
        columnCount: Int,
        itemWidth: CGFloat
    ) -> (distribution: [[Int]], ratios: [String: CGFloat]) {
        let cacheKey = "history-\(section.daysAgo)"
        var signatureHasher = Hasher()
        for entry in section.entries {
            signatureHasher.combine(entry.chapterId)
        }
        // the heights depend on the displayed titles, so the
        // signature keys on those titles themselves: a translation
        // landing anywhere else no longer redistributes this page
        var titlesHasher = Hasher()
        for entry in section.entries {
            let manga = viewModel.mangaCache[entry.chapterId.mangaIdentifier]
            titlesHasher.combine(
                manga.map { titleStore.displayTitle(sourceKey: entry.chapterId.sourceKey, manga: $0) } ?? ""
            )
        }
        let signature = "\(section.entries.count)|\(columnCount)|\(Int(itemWidth.rounded()))|\(titlesHasher.finalize())|\(signatureHasher.finalize())"
        let distribution = distributionCache.distribution(key: cacheKey, signature: signature) {
            var ratios: [String: CGFloat] = [:]
            let result = WaterfallDistributor.distribute(
                count: section.entries.count,
                columns: columnCount
            ) { index in
                let entry = section.entries[index]
                let manga = viewModel.mangaCache[entry.chapterId.mangaIdentifier]
                let ratio = CoverAspectCache.shared.aspectRatio(for: manga?.cover) ?? (2.0 / 3.0)
                ratios[historyRatioKey(entry.chapterId.mangaIdentifier)] = ratio
                return itemWidth / ratio
                    + WaterfallItemMetrics.textHeight(
                        title: manga.map {
                            titleStore.displayTitle(sourceKey: entry.chapterId.sourceKey, manga: $0)
                        } ?? "",
                        tags: manga?.tags ?? [],
                        width: itemWidth
                    )
                    + 20 // chapter/progress subtitle line
            }
            distributionCache.setValues(ratios, for: cacheKey)
            return result
        }
        return (distribution, distributionCache.values(for: cacheKey) ?? [:])
    }

    // grid (mode 1) and waterfall (mode 2) rendering of the history entries,
    // still grouped into date sections like the list
    private var historyGridContent: some View {
        GeometryReader { geometry in
            let columnCount = OldMangaCollectionViewController.normalizedGridItemsPerRow(
                geometry.size.width > geometry.size.height ? effectiveLandscapeRows : effectivePortraitRows
            )
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(sortedHistorySections, id: \HistorySection.daysAgo) { section in
                        if !section.entries.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(Date.makeRelativeDate(days: section.daysAgo))
                                    .font(.body.weight(.medium))
                                    .padding(.horizontal, 20)

                                let itemWidth = max(
                                    0,
                                    (geometry.size.width - 32 - CGFloat(columnCount - 1) * 12) / CGFloat(columnCount)
                                )
                                if displayMode == 1 {
                                    LazyVGrid(
                                        columns: Array(
                                            repeating: GridItem(.flexible(), spacing: 12),
                                            count: columnCount
                                        ),
                                        spacing: 12
                                    ) {
                                        ForEach(section.entries, id: \.chapterId) { entry in
                                            historyCoverItem(entry: entry, aspectRatio: 2.0 / 3.0, itemWidth: itemWidth)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                } else {
                                    // freeze the distribution (and the ratios it
                                    // assumed) per section, so covers never
                                    // change places once shown; the math
                                    // lives in a helper so this view builder
                                    // stays trivial for the type checker
                                    let waterfall = historyWaterfallLayout(
                                        section: section,
                                        columnCount: columnCount,
                                        itemWidth: itemWidth
                                    )
                                    let distribution = waterfall.distribution
                                    let frozenRatios = waterfall.ratios
                                    HStack(alignment: .top, spacing: 12) {
                                        ForEach(distribution.indices, id: \.self) { column in
                                            LazyVStack(spacing: 12) {
                                                ForEach(distribution[column], id: \.self) { index in
                                                    let entry = section.entries[index]
                                                    historyCoverItem(
                                                        entry: entry,
                                                        aspectRatio: frozenRatios[historyRatioKey(entry.chapterId.mangaIdentifier)] ?? (2.0 / 3.0),
                                                        itemWidth: itemWidth
                                                    )
                                                }
                                            }
                                            .frame(width: itemWidth)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }
                    }

                    if viewModel.loadingState != .complete {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .onAppear {
                                tryLoadingMore()
                            }
                    }
                }
                .padding(.vertical, 10)
            }
            .background(Color(uiColor: .systemBackground))
        }
    }

    private func historyCoverItem(entry: HistoryEntry, aspectRatio: CGFloat, itemWidth: CGFloat) -> some View {
        let source = viewModel.sourceCache[entry.chapterId.sourceKey]
        let manga = viewModel.mangaCache[entry.chapterId.mangaIdentifier]
        let chapter = viewModel.chapterCache[entry.chapterId]
        let language = CoverLanguageBadge.text(forLanguageCode: chapter?.language)
            ?? CoverLanguageBadge.text(for: source)
        let tags = manga?.tags ?? []
        return Button {
            if selecting {
                toggleSelection(entry: entry)
            } else if let manga {
                path.push(MangaViewController(manga: manga, parent: path.rootViewController))
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Rectangle()
                    .fill(Color.clear)
                    .aspectRatio(aspectRatio, contentMode: .fill)
                    .background {
                        SourceImageView(
                            source: source,
                            imageUrl: manga?.cover ?? "",
                            downsampleWidth: 400
                        )
                        // a history entry whose manga isn't in the
                        // database is born with an empty cover url and
                        // only gets the real one when the background
                        // fetch lands; a view that started out empty
                        // never recovers in place, so give it a fresh
                        // identity (and a fresh image view, born with
                        // the real url like the database-backed
                        // entries) the moment the url arrives
                        .id(manga?.cover ?? "")
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 5))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: 1)
                    )
                    .overlay(alignment: .topLeading) {
                        // language badge, only when the data has one
                        if let language, !language.isEmpty {
                            Text(language.uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.55))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .padding(5)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        // source badge: history mixes sources, so each entry
                        // is labelled with the source it came from
                        if let sourceName = source?.name, !sourceName.isEmpty {
                            Text(sourceName)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.55))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .padding(5)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let manga, !selecting {
                            TitleTranslateButton(
                                sourceKey: entry.chapterId.sourceKey,
                                mangaKey: entry.chapterId.mangaKey,
                                originalTitle: manga.title,
                                translated: titleStore.isTranslated(sourceKey: entry.chapterId.sourceKey, mangaKey: entry.chapterId.mangaKey),
                                busy: titleStore.isTranslating(sourceKey: entry.chapterId.sourceKey, mangaKey: entry.chapterId.mangaKey)
                            )
                            .equatable()
                            .padding(5)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if selecting {
                            Image(systemName: selectedChapterIds.contains(entry.chapterId)
                                ? "checkmark.circle.fill"
                                : "circle")
                                .font(.title3)
                                .foregroundStyle(selectedChapterIds.contains(entry.chapterId)
                                    ? Color.accentColor
                                    : Color.secondary)
                                .background(Circle().fill(Color(uiColor: .systemBackground)))
                                .padding(5)
                        }
                    }

                Text(manga.map { titleStore.displayTitle(sourceKey: entry.chapterId.sourceKey, manga: $0) } ?? "")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(WaterfallItemMetrics.titleMaxLines)
                    .multilineTextAlignment(.leading)

                Text(historySubtitle(entry: entry, chapter: chapter))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if !tags.isEmpty {
                    let rows = WaterfallItemMetrics.tagRows(tags: tags, width: itemWidth)
                    VStack(alignment: .leading, spacing: WaterfallItemMetrics.tagRowSpacing) {
                        ForEach(rows.indices, id: \.self) { row in
                            HStack(spacing: WaterfallItemMetrics.tagChipSpacing) {
                                ForEach(rows[row], id: \.self) { tag in
                                    LabelView(text: tag)
                                }
                            }
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            historyContextMenu(entry: entry, manga: manga)
        }
    }

    // long-press menu for one history entry: translate entries plus
    // delete, which goes through the same confirmation as the swipe
    // action (this entry only, or the whole manga's history)
    @ViewBuilder
    private func historyContextMenu(entry: HistoryEntry, manga: AidokuRunner.Manga?) -> some View {
        if let manga {
            TitleTranslationMenuItems(sourceKey: entry.chapterId.sourceKey, manga: manga)
        }
        Button(role: .destructive) {
            entryToDelete = entry
            showDeleteConfirm = true
        } label: {
            Label(NSLocalizedString("DELETE"), systemImage: "trash")
        }
    }

    private func toggleSelection(entry: HistoryEntry) {
        if selectedChapterIds.contains(entry.chapterId) {
            selectedChapterIds.remove(entry.chapterId)
        } else {
            selectedChapterIds.insert(entry.chapterId)
        }
    }

    private func exitSelection() {
        selecting = false
        selectedChapterIds = []
    }

    private func deleteSelected() {
        let ids = selectedChapterIds
        let entries = viewModel.filteredHistory.values
            .flatMap { $0.entries }
            .filter { ids.contains($0.chapterId) }
        exitSelection()
        Task {
            for entry in entries {
                await viewModel.removeHistory(entry: entry)
            }
        }
    }

    private func historySubtitle(entry: HistoryEntry, chapter: AidokuRunner.Chapter?) -> String {
        var components: [String] = []
        if let volumeNum = chapter?.volumeNumber, volumeNum >= 0 {
            if let chapterNum = chapter?.chapterNumber, chapterNum >= 0 {
                components.append([
                    String(format: NSLocalizedString("VOL_X"), volumeNum),
                    String(format: NSLocalizedString("CH_X"), chapterNum)
                ].joined(separator: " "))
            } else {
                components.append(String(format: NSLocalizedString("VOL_SPACE_X"), volumeNum))
            }
        } else if let chapterNum = chapter?.chapterNumber, chapterNum >= 0 {
            components.append(String(format: NSLocalizedString("CH_SPACE_X"), chapterNum))
        } else if let title = chapter?.title, chapter?.chapterNumber == nil && chapter?.volumeNumber == nil {
            components.append(title)
        }
        if let currentPage = entry.currentPage, let totalPages = entry.totalPages, currentPage > 0, currentPage < totalPages {
            components.append(String(format: NSLocalizedString("PAGE_X_OF_X"), currentPage, totalPages))
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        components.append(formatter.string(from: entry.date))
        return components.joined(separator: " - ")
    }

    // load more history entries if the loading state is idle
    func tryLoadingMore() {
        loadTask = Task {
            if viewModel.loadingState == .idle {
                await viewModel.loadMore()
            }
        }
    }

    // open the most recently read manga, resuming from the chapter it left off on
    func continueReading() async {
        guard !locked, !openingLastRead else { return }
        openingLastRead = true
        defer { openingLastRead = false }

        let mangaId = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getRecentHistory(limit: 1, offset: 0, context: context)
                .first
                .map { $0.identifier.mangaIdentifier }
        }
        guard let mangaId else { return }

        var manga = viewModel.mangaCache[mangaId]
        if manga == nil {
            manga = await CoreDataManager.shared.container.performBackgroundTask { context in
                CoreDataManager.shared.getManga(
                    mangaId: mangaId,
                    context: context
                )?.toNewManga()
            }
        }

        let (chapters, nextChapter) = await MangaManager.shared.getNextChapter(
            mangaId: mangaId,
            fallbackChapters: manga?.chapters,
            fetchIfNeeded: true
        )

        var targetManga = manga ?? AidokuRunner.Manga(sourceKey: mangaId.sourceKey, key: mangaId.mangaKey, title: "")
        if !chapters.isEmpty {
            targetManga.chapters = chapters
        }

        // The user can navigate away or lock the tab while chapters are loading.
        guard
            !locked, !Task.isCancelled,
            let rootViewController = path.rootViewController,
            rootViewController.view.window != nil,
            rootViewController.navigationController?.topViewController === rootViewController
        else { return }

        guard
            let chapter = nextChapter,
            let source = SourceManager.shared.store.source(for: mangaId.sourceKey)
        else {
            // nothing left to read (or the source is missing), so open the manga page instead.
            // without a source to load details from or anything stored to show, the page would be blank
            guard
                SourceManager.shared.store.isInstalled(sourceKey: mangaId.sourceKey) || !targetManga.title.isEmpty
            else {
                return
            }
            path.push(MangaViewController(manga: targetManga, parent: rootViewController))
            return
        }

        let readerController = ReaderViewController(
            source: source,
            manga: targetManga,
            chapter: chapter
        )
        let navigationController = ReaderNavigationController(readerViewController: readerController)
        navigationController.modalPresentationStyle = .fullScreen
        path.present(navigationController)
    }

    // prompt for biometrics to unlock the view
    func unlock() async {
        let context = LAContext()
        let success: Bool

        do {
            success = try await context.evaluatePolicy(
                .defaultPolicy,
                localizedReason: NSLocalizedString("AUTH_FOR_HISTORY")
            )
        } catch {
            // The error is to be displayed to users, so we can ignore it.
            return
        }

        guard success else {
            return
        }

        locked = false
    }
}

private struct HistoryEntryCell: View, @MainActor Equatable {
    let entry: HistoryEntry

    let source: AidokuRunner.Source?
    let manga: AidokuRunner.Manga?
    let chapter: AidokuRunner.Chapter?
    // the title as shown (translation when one is remembered); part of
    // the equality so a finished translation re-renders the row despite
    // the equatable shortcut
    var displayTitle: String = ""

    // multi-select state; part of the equality for the same reason, so
    // entering/leaving selection mode and toggling a row re-render it
    var selectionActive: Bool = false
    var selected: Bool = false

    var onPressed: (() -> Void)?

    @ObservedObject private var titleStore = TitleTranslationStore.shared

    private static let coverImageWidth: CGFloat = 56

    var body: some View {
        Button {
            onPressed?()
        } label: {
            HStack(spacing: 12) {
                MangaCoverView(
                    source: source,
                    coverImage: manga?.cover ?? "",
                    width: Self.coverImageWidth,
                    height: Self.coverImageWidth * 3/2,
                    downsampleWidth: Self.coverImageWidth
                )
                // see historyCoverItem: a fresh cover view once the
                // fetched url replaces the empty starting one
                .id(manga?.cover ?? "")
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayTitle)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)
                    Text(makeSubtitle())
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                        .lineLimit(1)
                    if let additionalEntryCount = entry.additionalEntryCount, additionalEntryCount > 0 {
                        let text = Text(String(format: NSLocalizedString("%lld_PLUS_MORE"), additionalEntryCount))
                            .foregroundStyle(.secondary)
                            .font(.footnote)
                            .lineLimit(1)
                        if #available(iOS 16.0, *) {
                            text.contentTransition(.numericText())
                        } else {
                            text
                        }
                    }
                }
                Spacer()
                if selectionActive {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                } else if let manga {
                    TitleTranslateButton(
                        sourceKey: entry.chapterId.sourceKey,
                        mangaKey: entry.chapterId.mangaKey,
                        originalTitle: manga.title,
                        translated: titleStore.isTranslated(sourceKey: entry.chapterId.sourceKey, mangaKey: entry.chapterId.mangaKey),
                        busy: titleStore.isTranslating(sourceKey: entry.chapterId.sourceKey, mangaKey: entry.chapterId.mangaKey)
                    )
                    .equatable()
                }
            }
        }
        .tint(.primary)
    }

    func makeSubtitle() -> String {
        var components: [String] = []
        if let volumeNum = chapter?.volumeNumber, volumeNum >= 0 {
            if let chapterNum = chapter?.chapterNumber, chapterNum >= 0 {
                // both volume number and chapter number
                components.append([
                    String(format: NSLocalizedString("VOL_X"), volumeNum),
                    String(format: NSLocalizedString("CH_X"), chapterNum)
                ].joined(separator: " "))
            } else {
                // only volume number
                components.append(String(format: NSLocalizedString("VOL_SPACE_X"), volumeNum))
            }
        } else if let chapterNum = chapter?.chapterNumber, chapterNum >= 0 {
            // no volume number, just use chapter number
            components.append(String(format: NSLocalizedString("CH_SPACE_X"), chapterNum))
        } else if let title = chapter?.title, chapter?.chapterNumber == nil && chapter?.volumeNumber == nil {
            // no volume or chapter number, just use the title
            components.append(title)
        }
        if let currentPage = entry.currentPage, let totalPages = entry.totalPages, currentPage > 0, currentPage < totalPages {
            components.append(String(format: NSLocalizedString("PAGE_X_OF_X"), currentPage, totalPages))
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        components.append(formatter.string(from: entry.date))
        return components.joined(separator: " - ")
    }

    static func == (lhs: HistoryEntryCell, rhs: HistoryEntryCell) -> Bool {
        lhs.entry == rhs.entry && lhs.manga == rhs.manga && lhs.chapter == rhs.chapter
            && lhs.displayTitle == rhs.displayTitle
            && lhs.selectionActive == rhs.selectionActive && lhs.selected == rhs.selected
    }
}
