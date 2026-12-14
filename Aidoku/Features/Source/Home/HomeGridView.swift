//
//  HomeGridView.swift
//  Aidoku
//
//  Created by Skitty on 5/27/25.
//

import AidokuRunner
import SwiftUI
import UIKit

struct HomeGridView: View {
    let source: AidokuRunner.Source
    let entries: [AidokuRunner.Manga]
    let containerWidth: CGFloat
    let preparedCovers: PreparedWaterfallCovers?
    @Binding var bookmarkedItems: Set<String>
    var loadMore: (() async -> Void)?
    var onSelect: ((AidokuRunner.Manga) -> Void)?

    @State private var gridTitleSize: CGFloat = 15

    // Badge busy state remains live; placement and text use displayedTitles.
    @State private var titleRefresh = 0
    private var titleStore: TitleTranslationStore {
        _ = titleRefresh
        return .shared
    }
    @State private var displayedTitles: [String: String]
    @State private var isScrolling = false
    // Track lazy cells without invalidating the grid on every appearance.
    private final class VisibleTitles {
        var titles: [String: String] = [:]
    }
    @State private var visibleTitles = VisibleTitles()
    // the width the layout is actually computed from. it only follows
    // containerWidth while the app is active: in the app switcher the
    // system reports a transient size/orientation for this window, and
    // laying out at that size rebuilds the grid and drops the scroll
    // position before the user even comes back
    @State private var layoutWidth: CGFloat
    @State private var columns: [GridItem]
    @State private var itemsPerRow: Int = 1
    @State private var isWaterfall = false
    private let distributionCache = WaterfallDistributionCache.shared

    @EnvironmentObject private var path: NavigationCoordinator

    static let spacing: CGFloat = OldMangaCollectionViewController.itemSpacing

    init(
        source: AidokuRunner.Source,
        entries: [AidokuRunner.Manga],
        containerWidth: CGFloat,
        preparedCovers: PreparedWaterfallCovers? = nil,
        bookmarkedItems: Binding<Set<String>> = .constant([]),
        loadMore: (() async -> Void)? = nil,
        onSelect: ((AidokuRunner.Manga) -> Void)? = nil
    ) {
        self.source = source
        self.entries = entries
        self.containerWidth = containerWidth
        self.preparedCovers = preparedCovers
        var initialTitles: [String: String] = [:]
        for entry in entries {
            initialTitles[entry.key] = TitleTranslationStore.shared.displayTitle(sourceKey: source.key, manga: entry)
        }
        self._displayedTitles = State(initialValue: initialTitles)
        self._layoutWidth = State(initialValue: containerWidth)
        self._bookmarkedItems = bookmarkedItems
        self.loadMore = loadMore
        self.onSelect = onSelect
        self._columns = State(initialValue: Self.getColumns(itemsPerRow: 1))
        self._gridTitleSize = State(initialValue: CGFloat(AppSettings.appearance.gridTitleSize.get()))
    }

    private static var isLandscape: Bool {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        let orientation = if #available(iOS 16.0, *) {
            scene?.effectiveGeometry.interfaceOrientation
        } else {
            scene?.interfaceOrientation
        }
        return orientation?.isLandscape ?? false
    }

    private static func getColumns(itemsPerRow: Int) -> [GridItem] {
        (0..<itemsPerRow).map { _ in GridItem(.flexible(), spacing: Self.spacing) }
    }

    var body: some View {
        Group {
            if isWaterfall {
                waterfallBody
            } else {
                LazyVGrid(
                    columns: columns,
                    spacing: Self.spacing
                ) {
                    ForEach(entries.indices, id: \.self) { index in
                        mangaGridItem(entry: entries[index])
                    }
                    loadMoreView
                }
                .padding([.horizontal, .bottom])
            }
        }
        .onAppear {
            updateItemsPerRow()
            refreshDisplayedTitles(keepingExisting: isScrolling)
        }
        .background {
            WaterfallScrollActivityObserver { scrolling in
                isScrolling = scrolling
                if !scrolling {
                    refreshDisplayedTitles()
                    prioritizeVisibleTitles()
                }
            }
        }
        .onChange(of: entries) { _ in
            var current: [String: String] = [:]
            for entry in entries where visibleTitles.titles[entry.key] != nil {
                current[entry.key] = entry.title
            }
            visibleTitles.titles = current
            refreshDisplayedTitles(keepingExisting: isScrolling)
            // pages appended by scrolling never re-run the .task
            // below, so enqueue again here; already-translated and
            // already-attempted entries are skipped inside
            AutoTitleTranslator.enqueue(
                sourceKey: source.key,
                entries: entries.map { (mangaKey: $0.key, title: $0.title) }
            )
        }
        .onChange(of: containerWidth) { width in
            guard UIApplication.shared.applicationState == .active else {
                return
            }
            layoutWidth = width
            updateItemsPerRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // fixes bug where item per row is incorrect when closing and opening app
            layoutWidth = containerWidth
            updateItemsPerRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .orientationDidChange)) { _ in
            updateItemsPerRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.layout.key))) { _ in
            updateItemsPerRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.customPortraitRows.key))) { _ in
            updateItemsPerRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.customLandscapeRows.key))) { _ in
            updateItemsPerRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.gridTitleSize.key))) { _ in
            gridTitleSize = CGFloat(AppSettings.appearance.gridTitleSize.get())
        }
        .onChange(of: itemsPerRow) { newValue in
            columns = Self.getColumns(itemsPerRow: newValue)
        }
        .background {
            if #available(iOS 18.0, *) {
                SystemTranslationHost()
            }
        }
        .task {
            AutoTitleTranslator.enqueue(
                sourceKey: source.key,
                entries: entries.map { (mangaKey: $0.key, title: $0.title) }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: TitleTranslationStore.didChangeNotification)) { _ in
            if !isScrolling { titleRefresh &+= 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: TitleTranslationStore.contentDidChangeNotification)) { notification in
            if !isScrolling { refreshDisplayedTitles() }
            guard notification.userInfo?["changedKeys"] == nil else { return }
            prioritizeVisibleTitles()
            AutoTitleTranslator.enqueue(
                sourceKey: source.key,
                entries: entries.map { (mangaKey: $0.key, title: $0.title) }
            )
        }
    }

    private func titleAppeared(_ entry: AidokuRunner.Manga) {
        guard visibleTitles.titles.updateValue(entry.title, forKey: entry.key) != entry.title, !isScrolling else { return }
        AutoTitleTranslator.enqueue(
            sourceKey: source.key,
            entries: [(mangaKey: entry.key, title: entry.title)],
            prioritize: true
        )
    }

    private func prioritizeVisibleTitles() {
        let visible = visibleTitles.titles
        guard !visible.isEmpty else { return }
        AutoTitleTranslator.enqueue(
            sourceKey: source.key,
            entries: visible.map { (mangaKey: $0.key, title: $0.value) },
            prioritize: true
        )
    }

    private func displayedTitle(for entry: AidokuRunner.Manga) -> String {
        displayedTitles[entry.key] ?? entry.title
    }

    private func refreshDisplayedTitles(keepingExisting: Bool = false) {
        var titles: [String: String] = [:]
        for entry in entries {
            titles[entry.key] = keepingExisting
                ? (displayedTitles[entry.key] ?? titleStore.displayTitle(sourceKey: source.key, manga: entry))
                : titleStore.displayTitle(sourceKey: source.key, manga: entry)
        }
        if titles != displayedTitles { displayedTitles = titles }
    }

    private var waterfallBody: some View {
        let columnCount = max(1, itemsPerRow)
        let horizontalPadding: CGFloat = 16
        let itemWidth = max(
            0,
            (layoutWidth - horizontalPadding * 2 - CGFloat(columnCount - 1) * Self.spacing) / CGFloat(columnCount)
        )
        // Placement and cells share the same page ratios and displayed-title
        // snapshot. Unrelated store updates cannot redistribute this page.
        var signatureHasher = Hasher()
        for entry in entries {
            signatureHasher.combine(entry.key)
            signatureHasher.combine(entry.cover)
            signatureHasher.combine(entry.tags)
        }
        // the heights depend on the displayed titles, so the signature
        // keys on those titles themselves: a translation landing
        // anywhere else (another source, another page) no longer
        // redistributes this page, while one landing here still does
        var titlesHasher = Hasher()
        for entry in entries {
            titlesHasher.combine(displayedTitle(for: entry))
        }
        let coverRevision = preparedCovers.map { $0.revision.uuidString } ?? "unprepared"
        let signature = "\(entries.count)|\(columnCount)|\(itemWidth)|\(gridTitleSize)|\(coverRevision)|\(titlesHasher.finalize())|\(signatureHasher.finalize())"
        let distribution = distributionCache.distribution(key: "home-\(source.key)", signature: signature) {
            var ratios: [String: CGFloat] = [:]
            let result = WaterfallDistributor.distribute(count: entries.count, columns: columnCount) { index in
                let entry = entries[index]
                let ratio: CGFloat
                if let preparedCovers {
                    ratio = preparedCovers.aspectRatio(sourceKey: source.key, url: entry.cover) ?? (2.0 / 3.0)
                } else {
                    ratio = CoverAspectCache.shared.aspectRatio(for: entry.cover) ?? (2.0 / 3.0)
                }
                ratios[entry.key] = ratio
                return itemWidth / ratio + WaterfallItemMetrics.textHeight(
                    title: displayedTitle(for: entry),
                    tags: entry.tags ?? [],
                    width: itemWidth,
                    scale: gridTitleSize / 15
                )
            }
            distributionCache.setValues(ratios, for: "home-\(source.key)")
            return result
        }
        let frozenRatios = distributionCache.values(for: "home-\(source.key)") ?? [:]
        return VStack(spacing: Self.spacing) {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(distribution.indices, id: \.self) { column in
                    LazyVStack(spacing: Self.spacing) {
                        ForEach(distribution[column], id: \.self) { index in
                            mangaWaterfallItem(
                                entry: entries[index],
                                itemWidth: itemWidth,
                                aspectRatio: frozenRatios[entries[index].key] ?? (2.0 / 3.0)
                            )
                        }
                    }
                    .frame(width: itemWidth)
                }
            }
            loadMoreView
        }
        .padding([.horizontal, .bottom])
    }

    private func mangaWaterfallItem(entry: AidokuRunner.Manga, itemWidth: CGFloat, aspectRatio: CGFloat) -> some View {
        let inLibrary = bookmarkedItems.contains(entry.key)
        return Button {
            if let onSelect {
                onSelect(entry)
            } else {
                path.push(MangaViewController(source: source, manga: entry, parent: path.rootViewController))
            }
        } label: {
            MangaWaterfallGridItem(
                source: source,
                title: displayedTitle(for: entry),
                coverImage: entry.cover ?? "",
                bookmarked: inLibrary,
                aspectRatio: aspectRatio,
                tags: entry.tags ?? [],
                language: CoverLanguageBadge.text(for: source),
                itemWidth: itemWidth,
                titleFontSize: gridTitleSize,
                tagFontSize: 11 * gridTitleSize / 15,
                translateSourceKey: source.key,
                translateMangaKey: entry.key,
                translateOriginalTitle: entry.title,
                translateTranslated: titleStore.isTranslated(sourceKey: source.key, mangaKey: entry.key),
                translateBusy: titleStore.isTranslating(sourceKey: source.key, mangaKey: entry.key)
            )
        }
        .buttonStyle(MangaGridButtonStyle())
        .contextMenu {
            TitleTranslationMenuItems(sourceKey: source.key, manga: entry)
            if entry.isLocal() {
                Button(role: .destructive) {
                    Task {
                        await LocalFileManager.shared.removeManga(with: entry.key)
                        NotificationCenter.default.post(name: .init("refresh-content"), object: nil)
                    }
                } label: {
                    Label(NSLocalizedString("REMOVE"), systemImage: "trash")
                }
            }
            if inLibrary {
                Button(role: .destructive) {
                    bookmarkedItems.remove(entry.key)
                    Task {
                        await MangaManager.shared.removeFromLibrary(mangaId: entry.identifier)
                    }
                } label: {
                    Label(NSLocalizedString("REMOVE_FROM_LIBRARY"), systemImage: "trash")
                }
            } else {
                Button {
                    Task {
                        if await MangaManager.shouldAskForCategories() {
                            let viewController = UINavigationController(rootViewController: CategorySelectViewController(manga: entry))
                            path.present(viewController)
                        } else {
                            bookmarkedItems.insert(entry.key)
                            await MangaManager.shared.addToLibrary(
                                manga: entry,
                                fetchMangaDetails: true
                            )
                        }
                    }
                } label: {
                    Label(NSLocalizedString("ADD_TO_LIBRARY"), systemImage: "plus.circle")
                }
            }
        }
        .onAppear { titleAppeared(entry) }
        .onDisappear { visibleTitles.titles.removeValue(forKey: entry.key) }
        .id(entry.key)
    }

    private func mangaGridItem(entry: AidokuRunner.Manga) -> some View {
        let inLibrary = bookmarkedItems.contains(entry.key)
        return Button {
            if let onSelect {
                onSelect(entry)
            } else {
                path.push(MangaViewController(source: source, manga: entry, parent: path.rootViewController))
            }
        } label: {
            MangaGridItem(
                source: source,
                title: displayedTitle(for: entry),
                coverImage: entry.cover ?? "",
                bookmarked: inLibrary,
                titleFontSize: gridTitleSize
            )
            .overlay(alignment: .bottomTrailing) {
                TitleTranslateButton(
                    sourceKey: source.key,
                    mangaKey: entry.key,
                    originalTitle: entry.title,
                    translated: titleStore.isTranslated(sourceKey: source.key, mangaKey: entry.key),
                    busy: titleStore.isTranslating(sourceKey: source.key, mangaKey: entry.key)
                )
                .equatable()
                .padding(5)
            }
        }
        .buttonStyle(MangaGridButtonStyle())
        .contextMenu {
            TitleTranslationMenuItems(sourceKey: source.key, manga: entry)
            // add a remove button for manga from the local source
            if entry.isLocal() {
                Button(role: .destructive) {
                    Task {
                        await LocalFileManager.shared.removeManga(with: entry.key)
                        NotificationCenter.default.post(name: .init("refresh-content"), object: nil)
                    }
                } label: {
                    Label(NSLocalizedString("REMOVE"), systemImage: "trash")
                }
            }
            if inLibrary {
                Button(role: .destructive) {
                    bookmarkedItems.remove(entry.key)
                    Task {
                        await MangaManager.shared.removeFromLibrary(mangaId: entry.identifier)
                    }
                } label: {
                    Label(NSLocalizedString("REMOVE_FROM_LIBRARY"), systemImage: "trash")
                }
            } else {
                Button {
                    Task {
                        if await MangaManager.shouldAskForCategories() {
                            // open category select view
                            let viewController = UINavigationController(rootViewController: CategorySelectViewController(manga: entry))
                            path.present(viewController)
                        } else {
                            // add to library
                            bookmarkedItems.insert(entry.key)
                            await MangaManager.shared.addToLibrary(
                                manga: entry,
                                fetchMangaDetails: true
                            )
                        }
                    }
                } label: {
                    Label(NSLocalizedString("ADD_TO_LIBRARY"), systemImage: "plus.circle")
                }
            }
        }
        .onAppear { titleAppeared(entry) }
        .onDisappear { visibleTitles.titles.removeValue(forKey: entry.key) }
        .id(entry.key)
    }

    @ContentBuilder
    var loadMoreView: some View {
        if !entries.isEmpty, let loadMore {
            Color.clear
                .frame(height: 1)
                .task(id: entries.count) {
                    await loadMore()
                }
        }
    }

    func updateItemsPerRow(width: CGFloat? = nil) {
        // never relayout while the app isn't active (see layoutWidth);
        // the didBecomeActive handler re-runs this with the real size
        guard UIApplication.shared.applicationState == .active else {
            return
        }
        let layout = AppSettings.appearance.layout.get()
        let newIsWaterfall = layout == .waterfall
        let landscape = Self.isLandscape
        let effectiveWidth = width ?? layoutWidth
        let newItemsPerRow = OldMangaCollectionViewController.getGridItemsPerRow(
            containerWidth: effectiveWidth,
            isLandscape: landscape,
            layout: layout
        )
        // only touch the state when the result actually changed: assigning
        // the same values still invalidates the view, and a grid rebuilt
        // for no reason makes the scroll view drop its position (the page
        // lands back at the top after returning from the background)
        guard newItemsPerRow != itemsPerRow || newIsWaterfall != isWaterfall else { return }
        isWaterfall = newIsWaterfall
        itemsPerRow = newItemsPerRow
    }

    static func placeholder(width: CGFloat, availableWidth: CGFloat? = nil) -> some View {
        Placeholder(containerWidth: width, availableWidth: availableWidth ?? width)
    }

    private struct Placeholder: View {
        let containerWidth: CGFloat
        let availableWidth: CGFloat

        private var itemsPerRow: Int {
            OldMangaCollectionViewController.getGridItemsPerRow(
                containerWidth: containerWidth,
                isLandscape: HomeGridView.isLandscape,
                layout: AppSettings.appearance.layout.get()
            )
        }

        var body: some View {
            let itemCount = 30
            let itemsPerRow = itemsPerRow
            let containerPadding: CGFloat = 16
            let itemWidth = max(0, (availableWidth - containerPadding * 2 - CGFloat(itemsPerRow - 1) * HomeGridView.spacing) / CGFloat(itemsPerRow))

            VStack(alignment: .leading, spacing: HomeGridView.spacing) {
                let rowCount = (itemCount + itemsPerRow - 1) / itemsPerRow
                ForEach(0..<rowCount, id: \.self) { row in
                    HStack(spacing: HomeGridView.spacing) {
                        ForEach(0..<itemsPerRow, id: \.self) { column in
                            if row * itemsPerRow + column < itemCount {
                                MangaGridItem.placeholder
                                    .frame(width: itemWidth, height: itemWidth * 3 / 2)
                                    .clipped()
                            }
                        }
                    }
                }
            }
            .shimmering()
            .padding([.horizontal, .bottom])
        }
    }
}

/// Observes the enclosing SwiftUI scroll view without taking over its delegate.
final class HomeTitleScrollState {
    var active = false
    var pending = false
}

struct WaterfallScrollActivityObserver: UIViewRepresentable {
    var onChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.hierarchyChanged = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.attach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        context.coordinator.onChange = onChange
        // UIKit can finish embedding the representable after this update.
        DispatchQueue.main.async { [weak coordinator = context.coordinator, weak uiView] in
            guard let uiView else { return }
            coordinator?.attach(from: uiView)
        }
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: Coordinator) {
        uiView.hierarchyChanged = nil
        coordinator.detach()
    }

    final class ProbeView: UIView {
        var hierarchyChanged: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            hierarchyChanged?()
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            hierarchyChanged?()
        }
    }

    final class Coordinator: NSObject {
        var onChange: (Bool) -> Void
        private weak var scrollView: UIScrollView?
        private var offsetObservation: NSKeyValueObservation?
        private var settleWorkItem: DispatchWorkItem?
        private var attachment = UUID()
        private var active = false
        private var stopped = false

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
        }

        func attach(from view: UIView) {
            guard !stopped, view.window != nil else { return }
            var ancestor = view.superview
            while let current = ancestor, !(current is UIScrollView) {
                ancestor = current.superview
            }
            guard let found = ancestor as? UIScrollView, found !== scrollView else { return }
            detachScrollView()
            scrollView = found
            found.panGestureRecognizer.addTarget(self, action: #selector(panChanged))
            offsetObservation = found.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                self?.scheduleActivityUpdate(offsetChanged: true)
            }
            scheduleActivityUpdate()
        }

        func detach() {
            stopped = true
            detachScrollView()
        }

        private func detachScrollView() {
            attachment = UUID()
            settleWorkItem?.cancel()
            settleWorkItem = nil
            offsetObservation?.invalidate()
            offsetObservation = nil
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged))
            scrollView = nil
        }

        @objc private func panChanged() {
            scheduleActivityUpdate()
        }

        private func scheduleActivityUpdate(offsetChanged: Bool = false) {
            let expectedAttachment = attachment
            // Publish outside UIKit's layout/update callbacks.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.attachment == expectedAttachment, let scrollView = self.scrollView else { return }
                self.settleWorkItem?.cancel()
                if offsetChanged || scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating {
                    self.setActive(true)
                }
                self.scheduleSettledCheck()
            }
        }

        private func scheduleSettledCheck() {
            let expectedAttachment = attachment
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.attachment == expectedAttachment, let scrollView = self.scrollView else { return }
                if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating {
                    self.scheduleSettledCheck()
                } else {
                    self.setActive(false)
                }
            }
            settleWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
        }

        private func setActive(_ value: Bool) {
            guard active != value else { return }
            active = value
            onChange(value)
        }
    }
}
