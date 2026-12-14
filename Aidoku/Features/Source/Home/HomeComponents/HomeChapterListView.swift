//
//  HomeChapterListView.swift
//  Aidoku
//
//  Created by Skitty on 10/13/23.
//

import AidokuRunner
import SwiftUI

struct HomeChapterListView: View {
    let source: AidokuRunner.Source
    let component: HomeComponent
    let partial: Bool

    @EnvironmentObject private var path: NavigationCoordinator

    private let pageSize: Int?
    private let entries: [MangaWithChapter]
    private let listing: AidokuRunner.Listing?

    @State private var bookmarkedItems: Set<String> = .init()
    @State private var bookmarkGeneration = UUID()
    // chapter list rows share the manga list cover height slider
    @State private var coverHeight: CGFloat = 100

    @State private var titleScroll = HomeTitleScrollState()
    @State private var titleRefresh = 0
    private var titleStore: TitleTranslationStore {
        _ = titleRefresh
        return .shared
    }

    init(
        source: AidokuRunner.Source,
        component: HomeComponent,
        partial: Bool = false
    ) {
        self.source = source
        self.component = component
        self.partial = partial

        guard case let .mangaChapterList(pageSize, entries, listing) = component.value else {
            fatalError("invalid component type")
        }
        self.pageSize = pageSize
        self.entries = entries
        self.listing = listing
        self._coverHeight = State(initialValue: CGFloat(AppSettings.appearance.listCoverHeight.get()))
    }

    // fingerprint of everything the cells display, so the collection
    // view can skip reloading when nothing actually changed
    private var itemsToken: Int {
        var hasher = Hasher()
        for entry in entries {
            hasher.combine(entry.manga.key)
            hasher.combine(entry.manga.cover ?? "")
            hasher.combine(entry.chapter.key)
            hasher.combine(entry.chapter.formattedTitle())
            hasher.combine(entry.chapter.dateUploaded)
        }
        hasher.combine(coverHeight)
        // keyed on what this section's cells actually display
        // instead of the store's global revision, so translations
        // landing elsewhere no longer reload this whole list
        for entry in entries {
            hasher.combine(titleStore.displayTitle(sourceKey: source.key, manga: entry.manga))
            hasher.combine(titleStore.isTranslated(sourceKey: source.key, mangaKey: entry.manga.key))
            hasher.combine(titleStore.isTranslating(sourceKey: source.key, mangaKey: entry.manga.key))
        }
        for key in bookmarkedItems.sorted() {
            hasher.combine(key)
        }
        return hasher.finalize()
    }

    // fingerprint of everything the cells display, so the collection
    // view can skip reloading when nothing actually changed
    private var layoutToken: Int {
        var hasher = Hasher()
        hasher.combine(pageSize ?? 0)
        hasher.combine(entries.count)
        hasher.combine(coverHeight)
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

            if entries.isEmpty {
                if partial {
                    PlaceholderMangaHomeList.mainView(itemCount: 6)
                        .redacted(reason: .placeholder)
                        .shimmering()
                } else {
                    EmptyView()
                }
            } else {
                Group {
                    if let pageSize {
                        let (getSection, height) = CollectionView.mangaListLayout(
                            itemsPerPage: pageSize,
                            totalItems: entries.count,
                            itemHeight: coverHeight
                        )
                        CollectionView(
                            sections: [
                                CollectionViewSection(
                                    items: entries.indices.map { offset in
                                        AnyView(view(for: entries[offset]).ignoresSafeArea())
                                    }
                                )
                            ],
                            layout: UICollectionViewCompositionalLayout { _, layoutEnvironment in
                                getSection(layoutEnvironment)
                            },
                            layoutToken: layoutToken,
                            itemsToken: itemsToken
                        )
                        .frame(height: height)
                    } else {
                        LazyVStack {
                            ForEach(entries.indices, id: \.self) { offset in
                                view(for: entries[offset])
                            }
                        }
                    }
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: .init(AppSettings.appearance.listCoverHeight.key))) { _ in
            coverHeight = CGFloat(AppSettings.appearance.listCoverHeight.get())
        }
        .background {
            if #available(iOS 18.0, *) {
                SystemTranslationHost()
            }
        }
    }

    @ContentBuilder
    func view(for entry: MangaWithChapter) -> some View {
        Button {
            path.push(MangaViewController(source: source, manga: entry.manga, parent: path.rootViewController))
        } label: {
            HStack(spacing: 12) {
                MangaCoverView(
                    source: source,
                    coverImage: entry.manga.cover ?? "",
                    width: coverHeight * 2/3,
                    height: coverHeight,
                    downsampleWidth: 200,
                    bookmarked: bookmarkedItems.contains(entry.manga.key)
                )
                // the badge floats over the cover's bottom trailing
                // corner, like on every other surface; two attempts at
                // placing it on the row itself (in the layout flow, then
                // floating over the row's trailing edge) never showed up
                .overlay(alignment: .bottomTrailing) {
                    TitleTranslateButton(
                        sourceKey: source.key,
                        mangaKey: entry.manga.key,
                        originalTitle: entry.manga.title,
                        translated: titleStore.isTranslated(sourceKey: source.key, mangaKey: entry.manga.key),
                        busy: titleStore.isTranslating(sourceKey: source.key, mangaKey: entry.manga.key)
                    )
                    .equatable()
                    .padding(4)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(titleStore.displayTitle(sourceKey: source.key, manga: entry.manga))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(entry.chapter.formattedTitle())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let date = entry.chapter.dateUploaded {
                        Label(relativeTimeString(for: date), systemImage: "clock")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    }
                }
                Spacer()
            }
            .padding(.horizontal)
        }
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
        .buttonStyle(.borderless)
        .contextMenu {
            TitleTranslationMenuItems(sourceKey: source.key, manga: entry.manga)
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
                mangaId: entry.manga.identifier,
                context: context
            ) {
                keys.insert(entry.manga.key)
            }
            return keys
        }
        guard !Task.isCancelled, bookmarkGeneration == generation else { return }
        bookmarkedItems = bookmarks
    }

    private func enqueueAutoTranslations() {
        AutoTitleTranslator.enqueue(
            sourceKey: source.key,
            entries: entries.map { (mangaKey: $0.manga.key, title: $0.manga.title) }
        )
    }

    private func relativeTimeString(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())

        // to do it manually (but not localized):
//        let now = Date()
//        let components = Calendar.current.dateComponents(
//            [.second, .minute, .hour, .day, .weekOfYear, .month, .year],
//            from: date,
//            to: now
//        )
//
//        if let years = components.year, years > 0 {
//            return "\(years)y ago"
//        } else if let months = components.month, months > 0 {
//            return "\(months)mo ago"
//        } else if let weeks = components.weekOfYear, weeks > 0 {
//            return "\(weeks)w ago"
//        } else if let days = components.day, days > 0 {
//            return "\(days)d ago"
//        } else if let hours = components.hour, hours > 0 {
//            return "\(hours)h ago"
//        } else if let minutes = components.minute, minutes > 0 {
//            return "\(minutes)m ago"
//        } else if let seconds = components.second, seconds > 0 {
//            return "\(seconds)s ago"
//        } else {
//            return "Just now"
//        }
    }
}
