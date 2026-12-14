//
//  SourceHomeContentView.swift
//  Aidoku
//
//  Created by Skitty on 4/28/25.
//

import AidokuRunner
import SwiftUI

struct SourceHomeContentView: View {
    let source: AidokuRunner.Source

    @Binding var listings: [AidokuRunner.Listing]
    @Binding var headerListingSelection: Int // used only for listing header

    @State private var home: Home?
    @State private var listingHome: Home? // Home-like layout for current listing
    @State private var entries: [AidokuRunner.Manga] = []
    @State private var preparedWaterfallCovers = PreparedWaterfallCovers()
    @State private var containerWidth: CGFloat = 0

    @State private var hasLoaded = false
    @State private var loading = true
    @State private var homeFullyLoaded = false
    @State private var listingSelection = 0
    @State private var page = 1
    @State private var hasMore = false
    @State private var canContinueListing = false
    @State private var bookmarkedItems: Set<String> = .init()
    @State private var bookmarkOverrides: [String: Bool] = [:]

    @State private var error: Error?

    @State private var loadTask: Task<(), Never>?
    @State private var loadListingTask: Task<(), Never>?
    @State private var listingGeneration = UUID()
    @State private var homeGeneration = UUID()
    @State private var reloadGeneration = UUID()
    @State private var activePartialHomeGeneration: UUID?

    enum ListingLoadState {
        case loading
        case notLoading
        case allLoaded
    }

    @State private var listingLoadState: ListingLoadState = .loading

    // set while a listing switch is in flight, so a load-more that
    // started under the old listing cannot land under the new one and
    // a reload cannot cancel the switch half-way through
    @State private var listingSwitchInFlight = false

    @StateObject private var path: NavigationCoordinator

    private var currentListing: AidokuRunner.Listing? {
        listing(for: listingSelection)
    }

    private func listing(for selection: Int) -> AidokuRunner.Listing? {
        let listingIndex = selection - (source.features.providesHome ? 1 : 0)
        return listings[safe: listingIndex]
    }

    init(
        source: AidokuRunner.Source,
        holdingViewController: UIViewController,
        listings: Binding<[AidokuRunner.Listing]>,
        headerListingSelection: Binding<Int>
    ) {
        self.source = source
        self._listings = listings
        self._headerListingSelection = headerListingSelection
        self._path = StateObject(wrappedValue: NavigationCoordinator(rootViewController: holdingViewController))
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { reader in
                ScrollView {
                    VStack {}.id(0) // indicator to scroll to the top

                    scrollContent(containerWidth: containerWidth)
                        .frame(maxWidth: .infinity)
                        .opacity(error != nil ? 0 : 1)
                }
                .overlay {
                    if let error {
                        ErrorView(
                            error: error,
                            restart: { try await source.restart() },
                            retry: { await reload() }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                        .padding()
                    }
                }
                .refreshable {
                    // nesting task prevents it from being cancelled
                    let task = Task {
                        try? await Task.sleep(nanoseconds: 100_000_000) // delay to fix animation
                        await reload()
                    }
                    await task.value
                }
                // update listingSelection when header selection changes;
                // a separate variable is used in order to perform the rest of the changes along with listingSelection
                // immediately rather than having a slight delay
                .onChange(of: headerListingSelection) { value in
                    let switchGeneration = UUID()
                    listingGeneration = switchGeneration
                    preparedWaterfallCovers = PreparedWaterfallCovers()
                    listingSwitchInFlight = true
                    loadListingTask?.cancel()
                    loadListingTask = Task {
                        guard !Task.isCancelled else { return }
                        defer {
                            if listingGeneration == switchGeneration {
                                listingSwitchInFlight = false
                            }
                        }
                        error = nil

                        if value != 0 || !source.features.providesHome {
                            // load listing. The selection flips right
                            // now, with the tap, and the incoming
                            // listing's skeleton takes the screen: the
                            // outgoing listing's content never lingers
                            // waiting for the new data, and nothing but
                            // the new listing's skeleton or its own
                            // content can appear in between. (This is
                            // the original app's switch shape, minus its
                            // staged waits.) The flip itself is NOT
                            // animated: animating the state change makes
                            // SwiftUI cross-fade the outgoing and
                            // incoming content, so the two listings show
                            // through each other. The short fade belongs
                            // only to the moment the new data lands.
                            listingSelection = value
                            entries = []
                            listingHome = nil
                            loading = true
                            reader.scrollTo(0)
                            await loadListing()
                        } else {
                            // switch to home: its content is already in
                            // memory, so this swap lands immediately too.
                            // Not animated either (see above): the two
                            // pages must never cross-fade through each
                            // other.
                            entries = []
                            listingHome = nil
                            listingSelection = value
                            reader.scrollTo(0)

                            if home == nil {
                                loading = true
                                homeFullyLoaded = false
                                await loadHome()
                            } else {
                                loading = false
                            }
                        }
                    }
                }
            }
            .onChange(of: listings) { value in
                // reset listing selection to the first if the selected one disappears
                let maxListings = value.count - (source.features.providesHome ? 0 : 1)
                if listingSelection > maxListings {
                    headerListingSelection = 0
                } else if !source.features.providesHome || (source.features.providesHome && listingSelection > 0) {
                    // otherwise, reload current listing
                    Task {
                        await reload(initial: true)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .addToLibrary)) { notification in
                guard let id = notification.object as? MangaIdentifier, id.sourceKey == source.key else { return }
                bookmarkOverrides[id.mangaKey] = true
                bookmarkedItems.insert(id.mangaKey)
            }
            .onReceive(NotificationCenter.default.publisher(for: .removeFromLibrary)) { notification in
                guard let id = notification.object as? MangaIdentifier, id.sourceKey == source.key else { return }
                bookmarkOverrides[id.mangaKey] = false
                bookmarkedItems.remove(id.mangaKey)
            }
            .onReceive(NotificationCenter.default.publisher(for: .init("refresh-content"))) { _ in
                loadTask?.cancel()
                loadTask = Task {
                    guard !Task.isCancelled else { return }
                    await reload()
                    // reload home page even if we're not on it
                    guard !Task.isCancelled else { return }
                    if source.features.providesHome && listingSelection != 0 {
                        await loadHome()
                    }
                }
            }
            .task {
                guard !hasLoaded else { return }
                await reload(initial: true)
                if !Task.isCancelled {
                    hasLoaded = true
                }
            }
            .environmentObject(path)
            .onAppear {
                containerWidth = geometry.size.width
            }
            .onChange(of: geometry.size.width) { width in
                containerWidth = width
            }
        }
    }

    @ContentBuilder
    private func scrollContent(containerWidth: CGFloat) -> some View {
        if loading {
            // loading skeleton
            loadingView(width: containerWidth).transition(.opacity)
        } else if let home, listingSelection == 0 {
            // home page
            homeView(for: home, partial: !homeFullyLoaded)
        } else if listingSelection > 0 || !source.features.providesHome, let listing = currentListing {
            // listing page - check if source provides custom Home-like layout
            if let listingHome {
                homeView(for: listingHome, partial: false)
                    .transition(.opacity)
            } else {
                // Display listing with listing.kind
                Group {
                    switch listing.kind {
                        case .default:
                            HomeGridView(
                                source: source,
                                entries: entries,
                                containerWidth: containerWidth,
                                preparedCovers: preparedWaterfallCovers,
                                bookmarkedItems: $bookmarkedItems,
                                loadMore: {
                                    if hasMore && listingLoadState != .loading {
                                        await loadEntries()
                                    }
                                }
                            )
                            .id(listingSelection) // Force recreation on listing change
                        case .list:
                            HomeListView(
                                source: source,
                                component: .init(title: nil, value: .mangaList(entries: entries.map { $0.intoLink() })),
                                bookmarkedItems: $bookmarkedItems
                            ) {
                                if hasMore && listingLoadState != .loading {
                                    await loadEntries()
                                }
                            }
                            .id(listingSelection) // Force recreation on listing change
                            .padding(.bottom)
                    }
                }
                .transition(.opacity)
                if canContinueListing && hasMore && listingLoadState == .notLoading {
                    Button(NSLocalizedString("CONTINUE")) {
                        Task {
                            await loadEntries()
                        }
                    }
                    .padding()
                }
            }
        } else {
            loadingView(width: containerWidth).frame(height: 200).hidden()
        }
    }

    @ContentBuilder
    private func loadingView(width: CGFloat) -> some View {
        Group {
            if listingSelection == 0 && source.features.providesHome {
                SourceHomeSkeletonView(source: source)
            } else if let listing = currentListing {
                switch listing.kind {
                    case .default:
                        HomeGridView.placeholder(width: width)
                    case .list:
                        PlaceholderMangaHomeList(showTitle: false)
                }
            }
        }
    }

    @ContentBuilder
    private func homeView(for home: Home, partial: Bool) -> some View {
        VStack(spacing: 24) {
            ForEach(home.components.indices, id: \.self) { offset in
                let component = home.components[offset]
                switch component.value {
                    case .imageScroller:
                        HomeImageScrollerView(source: source, component: component, partial: partial)
                    case .bigScroller:
                        HomeBigScrollerView(source: source, component: component, partial: partial)
                    case .scroller:
                        HomeScrollerView(source: source, component: component, partial: partial)
                    case .mangaList:
                        HomeListView(source: source, component: component, partial: partial)
                            .id("listing-\(offset)") // Force recreation for listing components
                    case .mangaChapterList:
                        HomeChapterListView(source: source, component: component, partial: partial)
                    case .filters:
                        HomeFiltersView(source: source, component: component, partial: partial)
                    case .links:
                        HomeLinksView(source: source, component: component, partial: partial)
                }
            }
            .transition(.opacity)
        }
        .padding(.bottom)
    }
}

extension SourceHomeContentView {
    func reload(initial: Bool = false) async {
        guard !Task.isCancelled else { return }
        let generation = UUID()
        reloadGeneration = generation
        if listingSwitchInFlight {
            // a listing switch is mid-flight; cancelling it here would
            // strand the page on the old listing while the chip bar
            // already shows the new one — let it land first
            await loadListingTask?.value
        } else {
            loadListingTask?.cancel()
        }
        guard !Task.isCancelled, reloadGeneration == generation else { return }
        if error != nil {
            withAnimation {
                loading = true
                error = nil
            }
        }
        // only load listings when actually reloading
        // they're loaded in ListingsHeaderView initially
        if !initial {
            // Don't commit a superseded request, even if the runner ignores cancellation.
            let newListings = try? await source.getListings()
            guard !Task.isCancelled, reloadGeneration == generation else { return }
            if let newListings {
                listings = newListings
            }
        }
        guard !Task.isCancelled, reloadGeneration == generation else { return }
        listingGeneration = UUID()
        homeFullyLoaded = false
        if source.features.providesHome && listingSelection == 0 {
            await loadHome()
        } else {
            await loadListing()
        }
    }

    func loadHome() async {
        guard !Task.isCancelled else { return }
        let generation = UUID()
        homeGeneration = generation
        activePartialHomeGeneration = generation
        defer {
            if activePartialHomeGeneration == generation {
                activePartialHomeGeneration = nil
            }
        }
        await source.partialHomePublisher?.sink { @Sendable partialHome in
            Task { @MainActor in
                guard homeGeneration == generation, activePartialHomeGeneration == generation else { return }
                withAnimation {
                    self.home = partialHome
                    if headerListingSelection == 0 {
                        loading = false
                    }
                }
            }
        }
        guard !Task.isCancelled, homeGeneration == generation else {
            if homeGeneration == generation {
                activePartialHomeGeneration = nil
                await source.partialHomePublisher?.removeSink()
            }
            return
        }
        do {
            let home = try await source.getHome()
            if activePartialHomeGeneration == generation {
                activePartialHomeGeneration = nil
            }
            guard !Task.isCancelled, homeGeneration == generation else {
                if homeGeneration == generation {
                    await source.partialHomePublisher?.removeSink()
                }
                return
            }
            withAnimation {
                self.home = home
            }

            // update stored component types for skeleton loading
            let storedComponentsKey = "\(source.key).homeComponents"
            let storedComponents = UserDefaults.standard.array(forKey: storedComponentsKey)
            let componentCount = storedComponents.flatMap { $0.count / 2 } ?? 0
            if componentCount != home.components.count {
                let result = home.components.flatMap {
                    switch $0.value {
                        case let .mangaList(_, pageSize, entries, _):
                            return [3, min(pageSize ?? .max, entries.count)]
                        case let .mangaChapterList(pageSize, entries, _):
                            return [4, min(pageSize ?? .max, entries.count)]
                        default:
                            return [$0.value.intValue, 0]
                    }
                }
                UserDefaults.standard.set(result, forKey: storedComponentsKey)
            }
        } catch {
            guard homeGeneration == generation else { return }
            activePartialHomeGeneration = nil
            if !Task.isCancelled {
                self.home = nil
                if headerListingSelection == 0 {
                    withAnimation {
                        self.error = error
                    }
                }
            }
        }
        guard homeGeneration == generation else { return }
        await source.partialHomePublisher?.removeSink()
        guard !Task.isCancelled, homeGeneration == generation else { return }

        withAnimation {
            if headerListingSelection == 0 {
                loading = false
            }
            homeFullyLoaded = true
        }
    }

    func loadListing() async {
        page = 1
        await loadEntries(initial: true)
    }

    func loadEntries(initial: Bool = false) async {
        guard !Task.isCancelled, initial || listingLoadState != .loading else { return }
        let generation = listingGeneration
        let selection = listingSelection
        let initialCount = initial ? 0 : entries.count
        canContinueListing = false
        defer {
            if listingGeneration == generation, listingSelection == selection, listingLoadState == .loading {
                listingLoadState = .notLoading
            }
        }
        do {
            guard let listing = currentListing
            else { return }

            listingLoadState = .loading

            // Try to get Home-like layout first
            if initial {
                let home = try await source.getListingHome(listing: listing)
                guard !Task.isCancelled, listingGeneration == generation, listingSelection == selection else { return }
                if let home {
                    // Source provides custom Home-like layout for this
                    // listing. The selection already flipped when the
                    // switch started; only the layout lands here, in
                    // the same short fade as a regular swap.
                    withAnimation(.easeInOut(duration: 0.2)) {
                        listingHome = home
                        entries = []
                        loading = false
                    }

                    listingLoadState = .allLoaded
                    return
                } else {
                    // No custom layout, use default pagination; any old
                    // listingHome is cleared when the results land below
                }
            } else if listingHome != nil {
                // If we have a listing home (Home-like layout), we shouldn't paginate
                // This prevents loading more when scrolling in Home-like view
                return
            }

            // Bound empty/duplicate-page skipping so a source with an
            // incorrect hasNextPage flag cannot keep the view busy forever.
            for attempt in 0..<3 {
                let requestedPage = page
                let result = try await source.getMangaList(listing: listing, page: requestedPage)
                guard !Task.isCancelled, listingGeneration == generation, listingSelection == selection else { return }

                let bookmarkedKeys: [String] = await CoreDataManager.shared.container.performBackgroundTask { context in
                    var keys: [String] = []
                    for manga in result.entries where CoreDataManager.shared.hasLibraryManga(
                        mangaId: manga.identifier,
                        context: context
                    ) {
                        keys.append(manga.key)
                    }
                    return keys
                }
                guard !Task.isCancelled, listingGeneration == generation, listingSelection == selection else { return }
                var keys = initial && attempt == 0 ? Set<String>() : Set(entries.map(\.key))
                let newEntries = result.entries.filter { keys.insert($0.key).inserted }
                var prepared = PreparedWaterfallCovers()
                if listing.kind == .default, AppSettings.appearance.layout.get() == .waterfall {
                    prepared = await CoverAspectPreloader.prepare(
                        urls: newEntries.map(\.cover),
                        source: source,
                        downsampleWidth: 400
                    )
                }
                guard !Task.isCancelled, listingGeneration == generation, listingSelection == selection else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    bookmarkedItems.formUnion(bookmarkedKeys)
                    // A bookmark notification during preloading wins over the database snapshot.
                    for (key, inLibrary) in bookmarkOverrides {
                        if inLibrary {
                            bookmarkedItems.insert(key)
                        } else {
                            bookmarkedItems.remove(key)
                        }
                    }
                    hasMore = result.hasNextPage
                    page = requestedPage + 1
                    if initial && attempt == 0 {
                        listingHome = nil
                        preparedWaterfallCovers = prepared
                        entries = newEntries
                    } else {
                        preparedWaterfallCovers.merge(prepared)
                        entries += newEntries
                    }
                }
                if !newEntries.isEmpty || !hasMore { break }
            }
            canContinueListing = hasMore && entries.count == initialCount
            listingLoadState = hasMore ? .notLoading : .allLoaded
            loading = false
        } catch {
            guard !Task.isCancelled, listingGeneration == generation, listingSelection == selection else { return }
            listingLoadState = .notLoading

            // the selection already flipped when the switch started,
            // so the error view's retry targets the right listing
            loading = false
            withAnimation {
                self.error = error
            }
        }
    }
}
