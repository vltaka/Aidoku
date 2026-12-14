//
//  HomeBigScrollerView.swift
//  Aidoku
//
//  Created by Skitty on 10/13/23.
//

import AidokuRunner
import SwiftUI

struct HomeBigScrollerView: View {
    let source: AidokuRunner.Source
    let component: HomeComponent
    let partial: Bool

    private let entries: [AidokuRunner.Manga]
    private let autoScrollInterval: TimeInterval?
    private let hasTags: Bool

    // the cover height follows the ranking cover slider, like the
    // ranking list's covers; it used to be fixed at 170
    @State private var coverHeight: CGFloat = 170

    @State private var autoScrollPaused = false
    @State private var bookmarkedItems: Set<String> = .init()
    @State private var bookmarkGeneration = UUID()

    @State private var titleScroll = HomeTitleScrollState()
    @State private var titleRefresh = 0
    private var titleStore: TitleTranslationStore {
        _ = titleRefresh
        return .shared
    }

    // fingerprint of everything the carousel cells display, so the
    // carousel only reloads when one of those actually changes
    private var carouselToken: Int {
        var hasher = Hasher()
        hasher.combine(coverHeight)
        hasher.combine(hasTags)
        for entry in entries {
            hasher.combine(entry.key)
            hasher.combine(entry.cover ?? "")
            hasher.combine(entry.authors ?? [])
            hasher.combine(entry.description ?? "")
            hasher.combine(entry.tags ?? [])
            hasher.combine(entry.contentRating)
            hasher.combine(titleStore.displayTitle(sourceKey: source.key, manga: entry))
            hasher.combine(titleStore.isTranslated(sourceKey: source.key, mangaKey: entry.key))
            hasher.combine(titleStore.isTranslating(sourceKey: source.key, mangaKey: entry.key))
            hasher.combine(bookmarkedItems.contains(entry.key))
        }
        return hasher.finalize()
    }

    @EnvironmentObject private var path: NavigationCoordinator

    init(
        source: AidokuRunner.Source,
        component: HomeComponent,
        partial: Bool = false
    ) {
        self.source = source
        self.component = component
        self.partial = partial
        guard case let .bigScroller(entries, autoScrollInterval) = component.value else {
            fatalError("invalid component type")
        }
        self.entries = entries
        self.autoScrollInterval = autoScrollInterval
        self.hasTags = entries.contains { !($0.tags?.isEmpty ?? true) }
        self._coverHeight = State(initialValue: CGFloat(AppSettings.appearance.listCoverHeight.get()))
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let title = component.title {
                TitleView(
                    title: title,
                    subtitle: component.subtitle
                )
            }

            if partial && entries.isEmpty {
                PlaceholderMangaHomeBigScroller.mainView
                    .redacted(reason: .placeholder)
                    .shimmering()
            } else {
                let carouselHeight: CGFloat = coverHeight + (hasTags ? 40 : 0)
                Carousel(
                    entries,
                    autoScrollInterval: autoScrollInterval,
                    itemHeight: carouselHeight,
                    itemsToken: carouselToken,
                    autoScrollPaused: $autoScrollPaused,
                ) { offset, entry in
                    Button {
                        path.push(MangaViewController(source: source, manga: entry, parent: path.rootViewController))
                    } label: {
                        VStack(spacing: 0) {
                            HStack(alignment: .top, spacing: 12) {
                                let isBookmarked = bookmarkedItems.contains(entry.key)
                                MangaCoverView(
                                    source: source,
                                    coverImage: entry.cover ?? "",
                                    width: coverHeight * 2/3,
                                    height: coverHeight,
                                    downsampleWidth: 400,
                                    bookmarked: isBookmarked,
                                    // the cover's own badge: top-left,
                                    // like everywhere else (glak)
                                    languageBadgeText: CoverLanguageBadge.text(for: source)
                                )
                                .id(entry.cover ?? "") // fixes cover not updating when view is reused
                                .overlay(alignment: .bottomTrailing) {
                                    TitleTranslateButton(
                                        sourceKey: source.key,
                                        mangaKey: entry.key,
                                        originalTitle: entry.title,
                                        translated: titleStore.isTranslated(sourceKey: source.key, mangaKey: entry.key),
                                        busy: titleStore.isTranslating(sourceKey: source.key, mangaKey: entry.key)
                                    )
                                    .equatable()
                                    .padding(4)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    let displayedTitle = titleStore.displayTitle(sourceKey: source.key, manga: entry)
                                    Text(displayedTitle)
                                        .font(.title3)
                                        .fontWeight(.semibold)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                        // a fresh text view for a fresh
                                        // title: inside the carousel's
                                        // hosting cells, swapping the
                                        // title in place left the old
                                        // title drawn underneath the new
                                        // one, the two overlapping
                                        .id(displayedTitle)
                                    if let authors = entry.authors, !authors.isEmpty {
                                        Text(authors.joined(separator: ", "))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    // title flush with the cover's top,
                                    // the description block (image count
                                    // and date on the wnacg rankings)
                                    // flush with its bottom (glak)
                                    Spacer(minLength: 0)
                                    if let description = entry.description {
                                        Text(description)
                                            .foregroundStyle(.secondary)
                                            .font(.callout)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            }
                            .frame(height: coverHeight)
                            .padding(.bottom, hasTags ? 16 : 0)

                            if let tags = entry.tags {
                                GeometryReader { geo in
                                    HStack {
                                        let hasRating = entry.contentRating != .unknown && entry.contentRating != .safe
                                        if hasRating {
                                            LabelView(
                                                text: entry.contentRating.title,
                                                background: entry.contentRating == .suggestive
                                                    ? .orange.opacity(0.3)
                                                    : .red.opacity(0.3)
                                            )
                                        }

                                        let availableTags = numberOfItemsThatFit(in: geo.size.width, items: tags)
                                        let tagCount = availableTags - (hasRating ? 1 : 0)

                                        if tagCount > 0 {
                                            ForEach(tags.prefix(tagCount), id: \.self) { tag in
                                                LabelView(text: tag)
                                            }
                                        }

                                        Spacer(minLength: 0)
                                    }
                                }
                            }

                            // if items without tags are present while others do have them, align the view to the top
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal)
                    }
                    .foregroundStyle(.primary)
                    .tag(offset + 1)
                    .ignoresSafeArea() // needed for ios 15 bug
                }
                .frame(height: carouselHeight) // todo: if accessible text sizes are enabled, this is wrong
                // the carousel's layout is built once with its item
                // height, so a new cover height needs a fresh one
                .id(carouselHeight)
                .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.listCoverHeight.key))) { _ in
                    coverHeight = CGFloat(AppSettings.appearance.listCoverHeight.get())
                }
                .onAppear {
                    autoScrollPaused = false
                }
                .onDisappear {
                    autoScrollPaused = true
                }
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
                .onChange(of: entries) { _ in
                    bookmarkGeneration = UUID()
                }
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
            for entry in entries where CoreDataManager.shared.hasLibraryManga(
                mangaId: entry.identifier,
                context: context
            ) {
                keys.insert(entry.key)
            }
            return keys
        }
        guard !Task.isCancelled, bookmarkGeneration == generation else { return }
        bookmarkedItems = bookmarks
    }

    private func enqueueAutoTranslations() {
        AutoTitleTranslator.enqueue(
            sourceKey: source.key,
            entries: entries.map { (mangaKey: $0.key, title: $0.title) }
        )
    }

    private func numberOfItemsThatFit(in availableWidth: CGFloat, items: [String]) -> Int {
        var totalWidth: CGFloat = 0
        var count = 0

        for item in items {
            // padding of 8 on both sides, plus 8 for the spacing in between
            let padding: CGFloat = 8 + 8 + 8
            let itemWidth = item
                .size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .caption2)])
                .width + padding
            if totalWidth + itemWidth > availableWidth {
                break
            }
            totalWidth += itemWidth
            count += 1
        }

        return count
    }
}

struct PlaceholderMangaHomeBigScroller: View {
    var body: some View {
        VStack(alignment: .leading) {
            Text("Loading")
                .font(.title3)
                .fontWeight(.semibold)
                .lineLimit(1)
                .padding(.horizontal)

            Self.mainView
        }
        .redacted(reason: .placeholder)
        .shimmering()
    }

    static var mainView: some View {
        let placeholderCoverHeight = CGFloat(AppSettings.appearance.listCoverHeight.get())
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(.secondarySystemFill))
                    .frame(
                        width: placeholderCoverHeight * 2/3,
                        height: placeholderCoverHeight
                    )

                VStack(alignment: .leading, spacing: 6) {
                    Text("Loading Title")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .multilineTextAlignment(.leading)

                    Text("Loading")
                        .foregroundStyle(.secondary)

                    // fake redacted text lines, to avoid layout issues with multiline redacted text
                    VStack(alignment: .leading, spacing: 29/3) {
                        ForEach(0..<3) { _ in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(uiColor: .secondaryLabel).opacity(0.25))
                                .frame(maxWidth: .infinity, minHeight: 34/3, maxHeight: 34/3)
                        }
                    }
                    .padding(.top, 4)
                    .opacity(0.5)
                }
                .padding(.vertical, 8)
            }
            .frame(height: placeholderCoverHeight)
            .padding(.bottom, 16)

            HStack {
                ForEach(0..<4) { _ in
                    LabelView(text: "Loading")
                }
                Spacer()
            }
        }
        .padding(.horizontal)
        .frame(height: placeholderCoverHeight + 40)
    }
}

#Preview {
    VStack {
        HomeBigScrollerView(
            source: .demo(),
            component: .init(
                title: "Title",
                value: .bigScroller(
                    entries: [
                        .init(
                            sourceKey: "",
                            key: "",
                            title: "Manga",
                            authors: ["Author"],
                            description: "Description",
                            tags: ["Test"],
                            status: .ongoing
                        )
                    ],
                    autoScrollInterval: nil
                )
            )
        )
        PlaceholderMangaHomeBigScroller()
    }
    .padding()
}
