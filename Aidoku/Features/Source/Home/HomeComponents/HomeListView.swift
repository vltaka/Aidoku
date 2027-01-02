//
//  HomeListView.swift
//  Aidoku
//
//  Created by Skitty on 10/13/23.
//

import AidokuRunner
import SafariServices
import SwiftUI

/// Identity for one home component entry, so a row's view state follows
/// its manga when a list reloads instead of staying bound to the row's
/// position. Position-bound state is what let a reloaded list keep the
/// previous entry's cover view (and its image state) on a new entry.
func homeEntryIdentity(_ entry: HomeComponent.Value.Link) -> String {
    switch entry.value {
        case .manga(let manga): "manga:\(manga.key)"
        case .url(let urlString): "url:\(urlString)"
        case .listing(let listing): "listing:\(listing.name)"
        case .none: "none"
    }
}

/// The identities for a whole component, parallel to its entries;
/// repeats of the same entry get a suffix so ids stay unique within
/// the list.
func homeEntryIdentities(_ entries: [HomeComponent.Value.Link]) -> [String] {
    var counts: [String: Int] = [:]
    return entries.map { entry in
        let base = homeEntryIdentity(entry)
        let occurrence = counts[base, default: 0]
        counts[base] = occurrence + 1
        return occurrence == 0 ? base : "\(base)#\(occurrence)"
    }
}

struct HomeListView: View {
    let source: AidokuRunner.Source
    let component: HomeComponent
    let partial: Bool
    @Binding var bookmarkedItems: Set<String>
    var loadMore: (() async -> Void)?
    var onSelect: ((AidokuRunner.Manga) -> Void)?

    private let ranking: Bool
    private let pageSize: Int?
    private let entries: [HomeComponent.Value.Link]
    private let listing: AidokuRunner.Listing?

    private let usesBookmarksState: Bool

    @State private var loadingMore = false
    @State private var loadMoreGeneration = 0
    @State private var bookmarkedItemsState: Set<String> = .init()
    @State private var loadedBookmarks: Bool
    @State private var coverHeight: CGFloat = 100
    @State private var coverFit: Bool = false
    @State private var titleCellSize: CGFloat = 19

    @ObservedObject private var titleStore = TitleTranslationStore.shared

    // the lines under the title (image count and tag chips) scale
    // along with the title size, anchored so the default 19
    // reproduces the sizes they shipped with (17 and 11)
    private var subtitleFontSize: CGFloat {
        max(1, titleCellSize - 2)
    }

    private var tagFontSize: CGFloat {
        max(1, titleCellSize * 11 / 19)
    }

    private var tagRowHeight: CGFloat {
        max(8, 20 * titleCellSize / 19)
    }

    // the height reserved for the title under the cover: three lines
    // at the title size. The reservation is what the layout math
    // uses; a shorter title simply leaves the slack at the bottom
    // of its cell, so every cell in the section stays the same
    // height either way
    private var titleBlockHeight: CGFloat {
        ceil(titleCellSize * 1.35) * 3
    }

    private var sectionHasSubtitle: Bool {
        entries.contains { $0.subtitle != nil }
    }

    private var sectionHasTags: Bool {
        entries.contains { entry in
            if case .manga(let manga) = entry.value {
                return !(manga.tags?.isEmpty ?? true)
            }
            return false
        }
    }

    // one cell: the cover, then the title block under it. The
    // subtitle and tag lines are reserved when any entry in the
    // section has them, so the height is uniform across the section
    private var cellHeight: CGFloat {
        var height = coverHeight + 6 + titleBlockHeight
        if sectionHasSubtitle {
            height += 4 + ceil(subtitleFontSize * 1.35)
        }
        if sectionHasTags {
            height += 4 + tagRowHeight
        }
        return height
    }

    @EnvironmentObject private var path: NavigationCoordinator

    init(
        source: AidokuRunner.Source,
        component: HomeComponent,
        partial: Bool = false,
        bookmarkedItems: Binding<Set<String>>? = nil,
        loadMore: (() async -> Void)? = nil,
        onSelect: ((AidokuRunner.Manga) -> Void)? = nil
    ) {
        self.source = source
        self.component = component
        self.partial = partial
        self.loadMore = loadMore
        self.onSelect = onSelect
        if let bookmarkedItems {
            self._loadedBookmarks = State(initialValue: true)
            self._bookmarkedItems = bookmarkedItems
            self.usesBookmarksState = false
        } else {
            self._loadedBookmarks = State(initialValue: false)
            self._bookmarkedItems = Binding.constant([])
            self.usesBookmarksState = true
        }

        guard case let .mangaList(ranking, pageSize, entries, listing) = component.value else {
            fatalError("invalid component type")
        }
        self.ranking = ranking
        self.pageSize = pageSize
        self.entries = entries
        self.listing = listing
        self._coverHeight = State(initialValue: CGFloat(AppSettings.appearance.listCoverHeight.get()))
        self._coverFit = State(initialValue: AppSettings.appearance.listCoverFit.get())
        self._titleCellSize = State(initialValue: CGFloat(AppSettings.appearance.verticalTitleSize.get()))
    }

    // fingerprint of everything the cells display, so the collection
    // view can skip reloading when nothing actually changed
    private var itemsToken: Int {
        var hasher = Hasher()
        for identity in homeEntryIdentities(entries) {
            hasher.combine(identity)
        }
        hasher.combine(coverHeight)
        hasher.combine(coverFit)
        hasher.combine(titleCellSize)
        // keyed on what this section's cells actually display (title
        // text and badge state per entry) instead of the store's
        // global revision: translations landing in other sections or
        // sources no longer reload this whole list
        for entry in entries {
            if case .manga(let manga) = entry.value {
                hasher.combine(titleStore.displayTitle(sourceKey: source.key, manga: manga))
                hasher.combine(titleStore.isTranslated(sourceKey: source.key, mangaKey: manga.key))
                hasher.combine(titleStore.isTranslating(sourceKey: source.key, mangaKey: manga.key))
            }
        }
        let bookmarks = usesBookmarksState ? bookmarkedItemsState : bookmarkedItems
        for key in bookmarks.sorted() {
            hasher.combine(key)
        }
        return hasher.finalize()
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let title = component.title {
                TitleView(
                    title: title,
                    subtitle: component.subtitle,
                    onTitleClick: listing == nil ? nil : {
                        if let listing {
                            path.push(SourceListingViewController(source: source, listing: listing))
                        }
                    }
                )
            }

            if partial && entries.isEmpty {
                PlaceholderMangaHomeList.mainView(itemCount: 6)
                    .redacted(reason: .placeholder)
                    .shimmering()
            } else {
                Group {
                    if let pageSize {
                        let (getSection, height) = CollectionView.mangaListLayout(
                            itemsPerPage: pageSize,
                            totalItems: entries.count,
                            itemHeight: cellHeight,
                            itemWidth: coverHeight * 2 / 3 + 12
                        )
                        CollectionView(
                            sections: [
                                CollectionViewSection(
                                    items: entries.indices.map { offset in
                                        AnyView(view(
                                            for: entries[offset],
                                            position: offset
                                        ).ignoresSafeArea())
                                    }
                                )
                            ],
                            layout: UICollectionViewCompositionalLayout { _, layoutEnvironment in
                                getSection(layoutEnvironment)
                            },
                            layoutToken: cellHeight,
                            itemsToken: itemsToken
                        )
                        .frame(height: height)
                    } else {
                        LazyVStack {
                            let entryIds = homeEntryIdentities(entries)
                            ForEach(entries.indices, id: \.self) { offset in
                                view(
                                    for: entries[offset],
                                    position: offset
                                )
                                .id(entryIds[offset])
                            }
                            loadMoreView
                        }
                    }
                }
                .task {
                    if !loadedBookmarks {
                        await loadBookmarked()
                    }
                }
                .onChange(of: entries) { _ in
                    loadingMore = false
                    Task {
                        // always, not only the first time:
                        // appended pages' bookmark ribbons
                        // were never loaded once the first
                        // page had set loadedBookmarks
                        await loadBookmarked()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.listCoverHeight.key))) { _ in
            coverHeight = CGFloat(AppSettings.appearance.listCoverHeight.get())
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.listCoverFit.key))) { _ in
            coverFit = AppSettings.appearance.listCoverFit.get()
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.verticalTitleSize.key))) { _ in
            titleCellSize = CGFloat(AppSettings.appearance.verticalTitleSize.get())
        }
        .onReceive(NotificationCenter.default.publisher(for: .addToLibrary)) { notification in
            guard usesBookmarksState,
                  let id = notification.object as? MangaIdentifier,
                  id.sourceKey == source.key else { return }
            bookmarkedItemsState.insert(id.mangaKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: .removeFromLibrary)) { notification in
            guard usesBookmarksState,
                  let id = notification.object as? MangaIdentifier,
                  id.sourceKey == source.key else { return }
            bookmarkedItemsState.remove(id.mangaKey)
        }
        .background {
            if #available(iOS 18.0, *) {
                SystemTranslationHost()
            }
        }
        .task {
            enqueueAutoTranslations()
        }
        .onChange(of: entries) { _ in
            enqueueAutoTranslations()
        }
        .onReceive(NotificationCenter.default.publisher(for: TitleTranslationStore.contentDidChangeNotification)) { _ in
            // the auto-translate switch being flipped on (from the
            // settings page or the navbar menu) starts translating
            // what is already on screen, without leaving the page
            enqueueAutoTranslations()
        }
    }

    private func enqueueAutoTranslations() {
        AutoTitleTranslator.enqueue(
            sourceKey: source.key,
            entries: entries.compactMap { entry in
                if case .manga(let manga) = entry.value {
                    return (mangaKey: manga.key, title: manga.title)
                }
                return nil
            }
        )
    }

    @ContentBuilder
    var loadMoreView: some View {
        // no spacer at all without a load-more (home
        // sections, end of listing): it used to sit in the
        // list triggering a no-op, and a load that added
        // nothing (failure, end) left loadingMore set
        // forever, wedging pagination until the view was
        // rebuilt. Mirrors HomeGridView: entries changing
        // resets the flag at once, otherwise a paused reset
        // keeps the page retryable without a tight loop
        if !loadingMore, !entries.isEmpty, let loadMore {
            Spacer()
                .onAppear {
                    loadingMore = true
                    loadMoreGeneration += 1
                    let generation = loadMoreGeneration
                    Task { @MainActor in
                        await loadMore()
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if generation == loadMoreGeneration {
                            loadingMore = false
                        }
                    }
                }
        } else {
            EmptyView()
        }
    }

    @ContentBuilder
    func view(for entry: HomeComponent.Value.Link, position: Int) -> some View {
        if let value = entry.value {
            // the cell is a column the cover's width: the cover on top
            // (the rank as a chip on its top-left corner, the
            // translate badge on its bottom-right), then the title
            // horizontally under it, then the subtitle and tag lines.
            // In a paged section the column is centered in its slot;
            // in a plain list it sits at the leading edge
            let coverWidth = coverHeight * 2 / 3
            let label = VStack(alignment: .leading, spacing: 6) {
                let mangaKey: String? = switch entry.value {
                    case .manga(let manga): manga.key
                    default: nil
                }
                let isBookmarked = mangaKey.flatMap { (usesBookmarksState ? bookmarkedItemsState : bookmarkedItems).contains($0) } ?? false
                MangaCoverView(
                    source: source,
                    coverImage: entry.imageUrl ?? "",
                    width: coverWidth,
                    height: coverHeight,
                    downsampleWidth: 200,
                    contentMode: coverFit ? .fit : .fill,
                    bookmarked: isBookmarked
                )
                .overlay(alignment: .topTrailing) {
                    // the language badge, in the same style as the
                    // other cover badges; the source-level text (only
                    // a single-language source gets one). Shifted
                    // left when the bookmark ribbon is showing, since
                    // that lives in the same corner
                    if case .manga = entry.value, let languageBadgeText = CoverLanguageBadge.text(for: source) {
                        Text(languageBadgeText)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(5)
                            .padding(.trailing, isBookmarked ? 25 : 0)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if ranking {
                        Text("\(position + 1)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(4)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if case .manga(let manga) = entry.value {
                        TitleTranslateButton(
                            sourceKey: source.key,
                            mangaKey: manga.key,
                            originalTitle: manga.title,
                            translated: titleStore.isTranslated(sourceKey: source.key, mangaKey: manga.key),
                            busy: titleStore.isTranslating(sourceKey: source.key, mangaKey: manga.key)
                        )
                        .equatable()
                        .padding(4)
                    }
                }

                let displayTitle: String = switch entry.value {
                    case .manga(let manga): titleStore.displayTitle(sourceKey: source.key, manga: manga)
                    default: entry.title
                }

                Text(displayTitle)
                    .font(.system(size: titleCellSize))
                    .lineLimit(3)
                    // inside a button label, wrapped lines center
                    // themselves unless the line alignment is pinned
                    .multilineTextAlignment(.leading)
                    .frame(width: coverWidth, alignment: .leading)

                if let subtitle = entry.subtitle {
                    Text(subtitle)
                        .font(.system(size: subtitleFontSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if case .manga(let manga) = entry.value, let tags = manga.tags, !tags.isEmpty {
                    if pageSize != nil {
                        GeometryReader { geo in
                            HStack(spacing: 4) {
                                let availableTags = numberOfItemsThatFit(in: geo.size.width, items: tags)
                                let tagCount = min(availableTags, tags.count)

                                if tagCount > 0 {
                                    ForEach(tags.prefix(tagCount), id: \.self) { tag in
                                        LabelView(text: tag, fontSize: tagFontSize)
                                    }
                                }

                                Spacer(minLength: 0)
                            }
                        }
                        .frame(width: coverWidth, height: tagRowHeight)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(tags, id: \.self) { tag in
                                    LabelView(text: tag, fontSize: tagFontSize)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(width: coverWidth)
                    }
                }
            }
            .frame(width: coverWidth, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: pageSize != nil ? .center : .leading)
                .padding(.horizontal, 6)
                Button {
                    switch value {
                        case .url(let urlString):
                            guard
                                let url = URL(string: urlString),
                                url.scheme == "http" || url.scheme == "https"
                            else { return }
                            path.present(SFSafariViewController(url: url))
                        case .listing(let listing):
                            path.push(SourceListingViewController(source: source, listing: listing))
                        case .manga(let manga):
                            if let onSelect {
                                onSelect(manga)
                            } else {
                                path.push(MangaViewController(source: source, manga: manga, parent: path.rootViewController))
                            }
                    }
                } label: {
                    label
                }
                .foregroundStyle(.primary)
                .buttonStyle(.borderless)
                .contextMenu {
                    if case .manga(let manga) = entry.value {
                        TitleTranslationMenuItems(sourceKey: source.key, manga: manga)
                    }
                }
            .frame(height: cellHeight, alignment: .top)
        }
    }

    func loadBookmarked() async {
        guard !entries.isEmpty, usesBookmarksState else { return }
        let snapshot = entries
        let loaded = await CoreDataManager.shared.container.performBackgroundTask { context in
            var keys: Set<String> = .init()
            for entry in entries {
                let mangaId: MangaIdentifier? = switch entry.value {
                    case .manga(let manga): manga.identifier
                    default: nil
                }
                if let mangaId {
                    if CoreDataManager.shared.hasLibraryManga(
                        mangaId: mangaId,
                        context: context
                    ) {
                        keys.insert(mangaId.mangaKey)
                    }
                }
            }
            return keys
        }
        // a slower load for older entries must not overwrite
        // the ribbons of the entries now on screen
        guard entries == snapshot else { return }
        bookmarkedItemsState = loaded
        loadedBookmarks = true
    }

    // the same tag sets are re-measured on every cell rebuild (every
    // reload of the list), so memoize the fit counts; they only
    // depend on the width, the tag font size and the tags themselves
    private static var tagFitCache: [String: Int] = [:]

    private func numberOfItemsThatFit(in availableWidth: CGFloat, items: [String]) -> Int {
        let cacheKey = "\(Int(availableWidth.rounded()))|\(tagFontSize)|\(items.joined(separator: "\u{1}"))"
        if let cached = Self.tagFitCache[cacheKey] {
            return cached
        }
        var totalWidth: CGFloat = 0
        var count = 0

        for item in items {
            // padding of 8 on both sides, plus 8 for the spacing in between
            let padding: CGFloat = 8 + 8 + 8
            let itemWidth = item
                .size(withAttributes: [.font: UIFont.systemFont(ofSize: tagFontSize)])
                .width + padding
            if totalWidth + itemWidth > availableWidth {
                break
            }
            totalWidth += itemWidth
            count += 1
        }

        if Self.tagFitCache.count > 300 {
            Self.tagFitCache.removeAll()
        }
        Self.tagFitCache[cacheKey] = count
        return count
    }
}

struct PlaceholderMangaHomeList: View {
    var showTitle = true
    var itemCount = 5

    var body: some View {
        VStack(alignment: .leading) {
            if showTitle {
                Text("Loading")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .padding(.horizontal)
            }

            Self.mainView(itemCount: itemCount)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .redacted(reason: .placeholder)
        .shimmering()
    }

    static func mainView(itemCount: Int) -> some View {
        let coverHeight = CGFloat(AppSettings.appearance.listCoverHeight.get())
        return LazyVStack {
            ForEach(0..<itemCount, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle()
                        .fill(Color(.secondarySystemFill))
                        .frame(width: coverHeight * 2/3, height: coverHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                    Text("Loading Title")
                        .frame(width: coverHeight * 2/3, alignment: .leading)
                    Text("Loading")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal)
            }
        }
    }
}
