//
//  HomeScrollerView.swift
//  Aidoku
//
//  Created by Skitty on 10/13/23.
//

import AidokuRunner
import SafariServices
import SwiftUI

struct HomeScrollerView: View {
    let source: AidokuRunner.Source
    let component: HomeComponent
    let partial: Bool
    let pressAction: ((AidokuRunner.Manga) -> Void)?

    private let entries: [HomeComponent.Value.Link]
    private let listing: AidokuRunner.Listing?
    private let hasSubtitles: Bool

    @State private var coverHeight: CGFloat = 180
    @State private var titleSize: CGFloat = 17
    @State private var bookmarkedItems: Set<String> = .init()
    @State private var bookmarkGeneration = UUID()
    @State private var scrolledEntryIndex: Int?

    @State private var titleScroll = HomeTitleScrollState()
    @State private var titleRefresh = 0
    private var titleStore: TitleTranslationStore {
        _ = titleRefresh
        return .shared
    }

    // the subtitle line ("21張圖片" and friends) scales along with the
    // title size, anchored so the default 17 keeps its shipped 13
    private var subtitleFontSize: CGFloat {
        max(1, 13 * titleSize / 17)
    }

    @EnvironmentObject private var path: NavigationCoordinator

    init(
        source: AidokuRunner.Source,
        component: HomeComponent,
        partial: Bool = false,
        pressAction: ((AidokuRunner.Manga) -> Void)? = nil
    ) {
        self.source = source
        self.component = component
        self.partial = partial
        self.pressAction = pressAction

        guard case let .scroller(entries, listing) = component.value else {
            fatalError("invalid component type")
        }
        self.entries = entries
        self.listing = listing
        self.hasSubtitles = entries.contains(where: { $0.subtitle != nil })
        self._coverHeight = State(initialValue: CGFloat(AppSettings.appearance.scrollerCoverHeight.get()))
        self._titleSize = State(initialValue: CGFloat(AppSettings.appearance.scrollerTitleSize.get()))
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
                PlaceholderMangaScroller.mainView
                    .redacted(reason: .placeholder)
                    .shimmering()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(entries.indices, id: \.self) { offset in
                            let entry = entries[offset]
                            let label = VStack(alignment: .leading) {
                                let mangaKey: String? = switch entry.value {
                                    case .manga(let manga): manga.key
                                    default: nil
                                }
                                MangaCoverView(
                                    source: source,
                                    coverImage: entry.imageUrl ?? "",
                                    width: coverHeight * 2/3,
                                    height: coverHeight,
                                    downsampleWidth: 200,
                                    bookmarked: mangaKey.flatMap { bookmarkedItems.contains($0) } ?? false,
                                    languageBadgeText: CoverLanguageBadge.text(for: source)
                                )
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
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(displayTitle)
                                        .font(.system(size: titleSize))
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)

                                    if let subtitle = entry.subtitle {
                                        Text(subtitle)
                                            .foregroundStyle(.secondary)
                                            .font(.system(size: subtitleFontSize))
                                            .lineLimit(1)
                                            .padding(.top, 2)
                                    } else if hasSubtitles {
                                        Text("empty")
                                            .font(.system(size: subtitleFontSize))
                                            .lineLimit(1)
                                            .opacity(0)
                                    }

                                    // Pad the title block out to three lines so
                                    // every item in the row is the same height
                                    let missingLines = 3 - titleLineCount(for: displayTitle)
                                    if missingLines > 0 {
                                        ForEach(0..<missingLines, id: \.self) { _ in
                                            Text("empty")
                                                .font(.system(size: titleSize))
                                                .lineLimit(1)
                                                .opacity(0)
                                        }
                                    }
                                }
                                .padding(.horizontal, 4)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(width: coverHeight * 2/3)

                            if let value = entry.value {
                                let tapAction = {
                                    switch value {
                                        case .url(let urlString):
                                            guard
                                                let url = URL(string: urlString),
                                                url.scheme == "http" || url.scheme == "https"
                                            else {
                                                return
                                            }
                                            path.present(SFSafariViewController(url: url))
                                        case .listing(let listing):
                                            path.push(SourceListingViewController(source: source, listing: listing))
                                        case .manga(let manga):
                                            if let pressAction {
                                                pressAction(manga)
                                            } else {
                                                path.push(MangaViewController(source: source, manga: manga, parent: path.rootViewController))
                                            }
                                    }
                                }
                                let longPressAction = {
                                    switch value {
                                        case .manga(let manga):
                                            path.push(MangaViewController(source: source, manga: manga, parent: path.rootViewController))
                                        default:
                                            break
                                    }
                                }
                                if #unavailable(iOS 18.0), pressAction != nil {
                                    // there's a bug on <= ios 17 where the scroll view won't scroll if there's a long press gesture on a button
                                    label
                                        .onTapGesture {
                                            tapAction()
                                        }
                                        .onLongPressGesture {
                                            longPressAction()
                                        }
                                } else {
                                    let button = Button {
                                        tapAction()
                                    } label: {
                                        label
                                    }
                                    .foregroundStyle(.primary)
                                    .buttonStyle(.borderless)

                                    if pressAction != nil {
                                        button.simultaneousGesture(
                                            LongPressGesture()
                                                .onEnded { _ in
                                                    longPressAction()
                                                }
                                        )
                                    } else {
                                        button.contextMenu {
                                            if case .manga(let manga) = entry.value {
                                                TitleTranslationMenuItems(sourceKey: source.key, manga: manga)
                                            }
                                        }
                                    }
                                }
                            } else {
                                label
                            }
                        }
                    }
                    .padding(.horizontal)
                    .scrollTargetLayoutPlease()
                }
                .scrollViewAlignedPlease()
                .scrollPositionPlease(id: $scrolledEntryIndex)
                .task(id: bookmarkGeneration) {
                    await loadBookmarked()
                }
                .task {
                    enqueueAutoTranslations()
                }
                .background {
                    WaterfallScrollActivityObserver { scrolling in
                        titleScroll.active = scrolling
                        if !scrolling, titleScroll.pending {
                            titleScroll.pending = false
                            titleRefresh &+= 1
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: TitleTranslationStore.didChangeNotification)) { _ in
                    if titleScroll.active { titleScroll.pending = true } else { titleRefresh &+= 1 }
                }
                .onReceive(NotificationCenter.default.publisher(for: TitleTranslationStore.contentDidChangeNotification)) { notification in
                    guard notification.userInfo?["changedKeys"] == nil else { return }
                    // the auto-translate switch being flipped on (from
                    // the settings page or the navbar menu) starts
                    // translating what is already on screen
                    enqueueAutoTranslations()
                }
                .onChange(of: entries) { _ in
                    bookmarkGeneration = UUID()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addToLibrary)) { notification in
            guard let id = notification.object as? MangaIdentifier, id.sourceKey == source.key else { return }
            bookmarkGeneration = UUID()
            bookmarkedItems.insert(id.mangaKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: .removeFromLibrary)) { notification in
            guard let id = notification.object as? MangaIdentifier, id.sourceKey == source.key else { return }
            bookmarkGeneration = UUID()
            bookmarkedItems.remove(id.mangaKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.scrollerCoverHeight.key))) { _ in
            coverHeight = CGFloat(AppSettings.appearance.scrollerCoverHeight.get())
        }
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.scrollerTitleSize.key))) { _ in
            titleSize = CGFloat(AppSettings.appearance.scrollerTitleSize.get())
        }
        .background {
            if #available(iOS 18.0, *) {
                SystemTranslationHost()
            }
        }
    }

    func loadBookmarked() async {
        let generation = bookmarkGeneration
        guard !entries.isEmpty else {
            bookmarkedItems = []
            return
        }
        let bookmarks = await CoreDataManager.shared.container.performBackgroundTask { context in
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
        guard !Task.isCancelled, bookmarkGeneration == generation else { return }
        bookmarkedItems = bookmarks
    }

    /// How many lines the title wraps to at the current title size,
    /// measured with the same single-line test the empty-line padding
    /// used before, generalized to the three-line title block. An
    /// empty title counts as zero lines (an empty `Text` takes no
    /// height), so it is padded with the full three lines.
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

    // the same titles are re-measured on every rebuild of the
    // scroller, so memoize the line counts; they only depend on
    // the title text, the title size and the cover height
    private static var lineCountCache: [String: Int] = [:]

    private func titleLineCount(for title: String) -> Int {
        guard !title.isEmpty else { return 0 }
        let cacheKey = "\(title)|\(titleSize)|\(coverHeight)"
        if let cached = Self.lineCountCache[cacheKey] {
            return cached
        }
        let font = UIFont.systemFont(ofSize: titleSize)
        let maxWidth = coverHeight * 2/3 - 8 // subtract padding
        let height = (title as NSString).boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height
        let result = min(3, max(1, Int(ceil(height / font.lineHeight))))
        if Self.lineCountCache.count > 500 {
            Self.lineCountCache.removeAll()
        }
        Self.lineCountCache[cacheKey] = result
        return result
    }
}

struct PlaceholderMangaScroller: View {
    var showTitle = true

    var body: some View {
        VStack(alignment: .leading) {
            if showTitle {
                Text("Loading")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .padding(.horizontal)
            }

            Self.mainView
        }
        .redacted(reason: .placeholder)
        .shimmering()
    }

    static var mainView: some View {
        let coverHeight = CGFloat(AppSettings.appearance.scrollerCoverHeight.get())
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(0..<20) { _ in
                    VStack(alignment: .leading) {
                        MangaGridItem.placeholder
                            .frame(height: coverHeight)

                        let text = Text("Loading\n")
                            .padding(.horizontal, 4)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if #available(iOS 16.0, *) {
                            text.lineLimit(2, reservesSpace: true)
                        } else {
                            text.lineLimit(2)
                        }
                    }
                    .frame(width: coverHeight * 2/3)
                }
            }
            .padding(.horizontal)
            .scrollTargetLayoutPlease()
        }
        .scrollViewAlignedPlease()
    }
}
