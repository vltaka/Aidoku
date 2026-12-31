//
//  SourceHomeContentView.swift
//  Aidoku
//
//  Created by Skitty on 4/28/25.
//

import AidokuRunner
import Nuke
import SwiftUI

struct SourceHomeContentView: View {
    let source: AidokuRunner.Source

    @Binding var listings: [AidokuRunner.Listing]
    @Binding var headerListingSelection: Int // used only for listing header

    // new browse home layout (glak): hero carousel above the home
    // sections, and a callback for the page background tint
    var showsCarousel: Bool = false
    // browse-home: scroll-content top inset clearing the
    // container's glass top bar, which the content scrolls
    // under; 0 in the old layout (no-op)
    var topContentInset: CGFloat = 0
    var onTintChange: ((UIColor?, Bool) -> Void)?

    @State private var carouselItems: [AidokuRunner.Manga] = []
    @State private var carouselFingerprint: Int = 0
    @State private var carouselSeed: Int = 0
    // horizontal carousel drag in flight: lock page scrolling
    // so the two gestures don't fight (glak)
    @State private var carouselDragging = false
    @State private var carouselDetailTask: Task<(), Never>?
    // the full pool the current 8 were drawn from, kept so a
    // cover that definitively fails to load can be swapped for
    // another pool item instead of sitting white (glak)
    @State private var carouselPoolItems: [AidokuRunner.Manga] = []
    @State private var carouselFailedCoverKeys: Set<String> = []

    @State private var home: Home?
    @State private var listingHome: Home? // Home-like layout for current listing
    @State private var entries: [AidokuRunner.Manga] = []
    @State private var containerWidth: CGFloat = 0

    @State private var hasLoaded = false
    @State private var loading = true
    @State private var homeFullyLoaded = false
    @State private var listingSelection = 0
    @State private var page = 1
    @State private var hasMore = false
    @State private var bookmarkedItems: Set<String> = .init()

    @State private var error: Error?

    @State private var loadTask: Task<(), Never>?
    @State private var loadListingTask: Task<(), Never>?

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
        headerListingSelection: Binding<Int>,
        showsCarousel: Bool = false,
        topContentInset: CGFloat = 0,
        onTintChange: ((UIColor?, Bool) -> Void)? = nil
    ) {
        self.source = source
        self._listings = listings
        self._headerListingSelection = headerListingSelection
        self.showsCarousel = showsCarousel
        self.topContentInset = topContentInset
        self.onTintChange = onTintChange
        self._path = StateObject(wrappedValue: NavigationCoordinator(rootViewController: holdingViewController))
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { reader in
                ScrollView {
                    VStack {}.id(0) // indicator to scroll to the top

                    // height net of the top safe area: the
                    // viewport reaches the page top in
                    // browse-home mode, and downstream sizing
                    // (carousel) expects the old content height
                    scrollContent(containerSize: CGSize(
                        width: geometry.size.width,
                        height: max(0, geometry.size.height - geometry.safeAreaInsets.top)
                    ))
                        .frame(maxWidth: .infinity)
                        .opacity(error != nil ? 0 : 1)
                }
                // in browse-home mode the container paints the
                // carousel-tinted background behind us
                .scrollBackgroundHiddenPlease()
                // first row rests below the glass top bar while
                // scrolled content passes under it; 0 (old
                // layout) is a no-op. Scroll-content margin, not
                // a safe-area inset, so nothing else shifts
                .contentMarginsPlease(.top, topContentInset)
                .scrollDisabledPlease(carouselDragging)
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
                        // viewport now reaches the page top;
                        // keep the error centered where it was
                        .padding(.top, topContentInset)
                    }
                }
                .refreshable {
                    // re-randomize the hero carousel on pull-to-refresh
                    carouselSeed += 1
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
                    listingSwitchInFlight = true
                    loadListingTask?.cancel()
                    loadListingTask = Task {
                        defer { listingSwitchInFlight = false }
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
                        await reload()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .init("refresh-content"))) { _ in
                loadTask?.cancel()
                loadTask = Task {
                    guard !Task.isCancelled else { return }
                    await reload()
                    // reload home page even if we're not on it
                    if source.features.providesHome && listingSelection != 0 {
                        await loadHome()
                    }
                }
            }
            .task {
                guard !hasLoaded else { return }
                hasLoaded = true
                await reload(initial: true)
            }
            .onChange(of: carouselSeed) { _ in
                updateCarousel(force: true)
            }
            .environmentObject(path)
            .onAppear {
                containerWidth = geometry.size.width
            }
            .onDisappear {
                carouselDetailTask?.cancel()
            }
            .onChange(of: geometry.size.width) { width in
                containerWidth = width
            }
        }
    }

    @ContentBuilder
    private func scrollContent(containerSize: CGSize) -> some View {
        if loading {
            // loading skeleton
            loadingView(width: containerSize.width).transition(.opacity)
        } else if let home, listingSelection == 0 {
            // home page
            homeView(for: home, partial: !homeFullyLoaded, containerSize: containerSize)
        } else if listingSelection > 0 || !source.features.providesHome, let listing = currentListing {
            // listing page - check if source provides custom Home-like layout
            if let listingHome {
                homeView(for: listingHome, partial: false, containerSize: containerSize)
                    .transition(.opacity)
            } else {
                // Display listing with listing.kind
                VStack(spacing: 24) {
                    // sources without a home page still get the hero
                    // carousel, above their first listing
                    if showsCarousel && !source.features.providesHome && listingSelection == 0 && !carouselItems.isEmpty {
                        HeroCarouselView(
                            source: source,
                            items: carouselItems,
                            // viewport reaches the page top now;
                            // deduct the top inset so the carousel
                            // sizes exactly as before (iPhone cap)
                            containerSize: carouselContainerSize(containerSize),
                            onTintChange: onTintChange,
                            onCoverFailure: handleCarouselCoverFailure,
                            isDraggingBinding: $carouselDragging
                        )
                        .padding(.top, 8)
                    }
                    Group {
                    switch listing.kind {
                        case .default:
                            HomeGridView(
                                source: source,
                                entries: entries,
                                containerWidth: containerWidth,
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
                                component: .init(title: nil, value: .mangaList(entries: entries.map { $0.intoLink() }))
                            ) {
                                if hasMore && listingLoadState != .loading {
                                    await loadEntries()
                                }
                            }
                            .id(listingSelection) // Force recreation on listing change
                            .padding(.bottom)
                    }
                    }
                    .frame(maxWidth: .infinity)
                }
                // clear the floating tab capsule / aggregate button
                .padding(.bottom, showsCarousel ? 120 : 16)
                .transition(.opacity)
            }
        } else {
            loadingView(width: containerSize.width).frame(height: 200).hidden()
        }
    }

    private func carouselContainerSize(_ containerSize: CGSize) -> CGSize {
        CGSize(
            width: containerSize.width,
            height: max(0, containerSize.height - topContentInset)
        )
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
    private func homeView(for home: Home, partial: Bool, containerSize: CGSize) -> some View {
        VStack(spacing: showsCarousel ? 12 : 24) {
            if showsCarousel && listingSelection == 0 && !carouselItems.isEmpty {
                HeroCarouselView(
                    source: source,
                    items: carouselItems,
                    containerSize: carouselContainerSize(containerSize),
                    onTintChange: onTintChange,
                    onCoverFailure: handleCarouselCoverFailure,
                    isDraggingBinding: $carouselDragging
                )
                .padding(.top, 8)
            }
            // in browse-home mode the whole page carries the
            // carousel cover's tone; sections stay transparent
            // so the tone shows through below the carousel too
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
            .frame(maxWidth: .infinity)
        }
        // clear the floating tab capsule / aggregate button
        .padding(.bottom, showsCarousel ? 120 : 16)
    }
}

extension SourceHomeContentView {
    func reload(initial: Bool = false) async {
        if listingSwitchInFlight {
            // a listing switch is mid-flight; cancelling it here would
            // strand the page on the old listing while the chip bar
            // already shows the new one — let it land first
            await loadListingTask?.value
        } else {
            loadListingTask?.cancel()
        }
        if error != nil {
            withAnimation {
                loading = true
                error = nil
            }
        }
        // only load listings when actually reloading
        // they're loaded in ListingsHeaderView initially
        if !initial {
            // don't fail the entire home screen if listings fail to load
            if let newListings = try? await source.getListings() {
                // browse-home synthesizes a listing for the
                // local-files source (it has none of its own);
                // a reload after importing must not wipe it back
                // to the blank page
                if !(showsCarousel && newListings.isEmpty && source.key == LocalSourceRunner.sourceKey) {
                    listings = newListings
                }
            }
            guard !Task.isCancelled else { return }
        }
        homeFullyLoaded = false
        if source.features.providesHome && listingSelection == 0 {
            await loadHome()
        } else {
            await loadListing()
        }
    }

    func loadHome() async {
        await source.partialHomePublisher?.sink { @Sendable partialHome in
            Task { @MainActor in
                withAnimation {
                    self.home = partialHome
                    if headerListingSelection == 0 {
                        loading = false
                    }
                }
                // feed the carousel from the partial home too; it
                // shouldn't sit empty until the full home lands
                // (the fingerprint keeps it stable if the pool
                // doesn't change when the full home arrives)
                self.updateCarousel()
            }
        }
        do {
            let home = try await source.getHome()
            withAnimation {
                self.home = home
            }
            updateCarousel()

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
            self.home = nil
            withAnimation {
                self.error = error
            }
        }
        await source.partialHomePublisher?.removeSink()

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
        do {
            guard let listing = currentListing
            else { return }

            listingLoadState = .loading

            // Try to get Home-like layout first
            if initial {
                if let home = try await source.getListingHome(listing: listing) {
                    // Source provides custom Home-like layout for this
                    // listing. The selection already flipped when the
                    // switch started; only the layout lands here, in
                    // the same short fade as a regular swap.
                    withAnimation(.easeInOut(duration: 0.2)) {
                        listingHome = home
                        entries = []
                        loading = false
                    }
                    // a no-home source whose first listing uses the
                    // Home-like layout still gets its carousel,
                    // fed from that listing's sections
                    updateCarousel()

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

            // start loading listing items. While this is in flight the
            // screen holds either the incoming listing's skeleton (on
            // a switch) or the current content (on a reload); the
            // results land in one step below.
            let resultTask = Task {
                try await source.getMangaList(listing: listing, page: page)
            }

            hasMore = false

            // load new results
            let result = try await resultTask.value

            guard !Task.isCancelled else { return }

            // a load-more that started before a listing switch must not
            // land: its page bump would skip a page of the new listing
            guard initial || !listingSwitchInFlight else { return }

            hasMore = result.hasNextPage
            listingLoadState = hasMore ? .notLoading : .allLoaded
            page += 1

            // load bookmark icons for stuff that's in our library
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
            bookmarkedItems.formUnion(bookmarkedKeys)

            // hide loading view (only ever shown when there was no
            // previous content to keep on screen)
            loading = false

            guard !Task.isCancelled else { return }

            if initial {
                // the one-step swap: the new entries land in a single
                // short fade. The selection already flipped when the
                // switch started, so what appears is only ever the new
                // listing's own content.
                withAnimation(.easeInOut(duration: 0.2)) {
                    listingHome = nil
                    entries = result.entries
                }
                updateCarousel()
            } else {
                // append to existing entries
                withAnimation(.easeIn(duration: 0.2)) {
                    entries += result.entries
                }
            }
        } catch {
            guard !Task.isCancelled else { return }

            // the selection already flipped when the switch started,
            // so the error view's retry targets the right listing
            loading = false
            withAnimation {
                self.error = error
            }
        }
    }

    // MARK: Hero carousel (new browse home layout)

    /// A cover the carousel can actually load: present, non-blank
    /// and a parseable URL. Pool entries failing this (some home
    /// sections carry manga with no cover at all, and enlarging
    /// the pool across sections pulled those in) rendered as
    /// white placeholders in the middle of the carousel (glak).
    static func hasUsableCover(_ manga: AidokuRunner.Manga) -> Bool {
        guard let cover = manga.cover?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cover.isEmpty,
              URL(string: cover) != nil
        else { return false }
        return true
    }

    /// Picks the carousel pool: sections named like 今日热门/今日排行
    /// first, then any 热门/排行 section, then the remaining
    /// sections in home order, filled across sections up to 100
    /// and de-duplicated (for sources without a home page, the
    /// first listing's entries). Randomly draws 8 from that pool.
    /// Re-runs only when the pool actually changes, unless forced
    /// (pull-to-refresh).
    func updateCarousel(force: Bool = false) {
        guard showsCarousel else { return }
        // only manga with a loadable cover enter the pool, on
        // every path (home sections and listing entries alike),
        // de-duplicated by key
        var seen: Set<String> = []
        let pool = carouselPool().filter {
            Self.hasUsableCover($0) && seen.insert($0.key).inserted
        }
        var hasher = Hasher()
        hasher.combine(carouselSeed)
        for manga in pool {
            hasher.combine(manga.key)
        }
        let fingerprint = hasher.finalize()
        guard force || fingerprint != carouselFingerprint else { return }
        carouselFingerprint = fingerprint
        carouselPoolItems = Array(pool.prefix(100))
        carouselFailedCoverKeys = []
        carouselItems = Array(carouselPoolItems.shuffled().prefix(8))
        backfillCarouselDetails(fingerprint: fingerprint)
    }

    /// A carousel cover definitively failed to load (after the
    /// image view's own retry): swap that item for another pool
    /// item with a cover, so the carousel never keeps a white
    /// placeholder. Failed keys are remembered so a replacement
    /// is never another known-bad cover; when the pool runs out
    /// the item stays (nothing better to show).
    private func handleCarouselCoverFailure(key: String) {
        guard let index = carouselItems.firstIndex(where: { $0.key == key }) else { return }
        carouselFailedCoverKeys.insert(key)
        let currentKeys = Set(carouselItems.map { $0.key })
        let candidates = carouselPoolItems.filter {
            !currentKeys.contains($0.key)
                && !carouselFailedCoverKeys.contains($0.key)
                && Self.hasUsableCover($0)
        }
        guard let replacement = candidates.randomElement() else { return }
        carouselItems[index] = replacement
        backfillCarouselDetails(fingerprint: carouselFingerprint)
    }

    /// Home list entries carry no real status/authors/synopsis
    /// (zh.wnacg fills description with date+page count), so the
    /// carousel backfills each of its (at most 8) items from the
    /// detail endpoint, asynchronously and without blocking the
    /// home page; failures keep the title-only item. A new pool
    /// (source switch, pull-to-refresh) cancels the old fetch,
    /// and results only land if the pool is still current.
    private func backfillCarouselDetails(fingerprint: Int) {
        carouselDetailTask?.cancel()
        let items = carouselItems
        guard !items.isEmpty else { return }
        let source = source
        carouselDetailTask = Task {
            // covers first, details after: building a cover
            // request goes through the source's image-request
            // hook, which shares the source runner's serial
            // queue with the detail fetches below. When the
            // backfill ran first, the 8 detail fetches occupied
            // that queue and the carousel covers' requests were
            // never built — white placeholders until entering a
            // detail page cancelled the backfill and freed the
            // queue, at which point every cover appeared at
            // once (glak's recording). Prefetching here also
            // means the cover views find the request and image
            // already cached instead of relying on their own
            // onAppear to start the load.
            await Self.prefetchCarouselCovers(source: source, items: items)
            for item in items {
                if Task.isCancelled { return }
                guard let fetched = try? await source.getMangaUpdate(
                    manga: item,
                    needsDetails: true,
                    needsChapters: false
                ) else { continue }
                if Task.isCancelled { return }
                guard carouselFingerprint == fingerprint,
                      let index = carouselItems.firstIndex(where: { $0.key == item.key })
                else { continue }
                // keep the home-list cover: swapping in the
                // detail cover (different URL, or nil) made
                // already-shown covers reload from the white
                // placeholder, or stay white if it failed
                var merged = carouselItems[index].copy(from: fetched)
                if let cover = carouselItems[index].cover, !cover.isEmpty {
                    merged.cover = cover
                }
                withAnimation(.easeInOut(duration: 0.25)) {
                    carouselItems[index] = merged
                }
            }
        }
    }

    /// Builds each carousel cover's image request (through the
    /// source, exactly as SourceImageView would) and loads the
    /// image into the shared caches, so all 8 covers are
    /// requested on entry whether or not their views' onAppear
    /// ever fires. Requests are built one at a time (the source
    /// runner serializes them anyway); the downloads then run
    /// through the pipeline. Failures are ignored here — the
    /// cover view's own retry and the swap-on-failure path
    /// still handle a definitively bad cover.
    private static func prefetchCarouselCovers(
        source: AidokuRunner.Source,
        items: [AidokuRunner.Manga]
    ) async {
        var pending: [(cover: String, request: ImageRequest)] = []
        for item in items {
            if Task.isCancelled { return }
            guard let cover = item.cover, !cover.isEmpty,
                  let url = URL(string: cover)
            else { continue }
            // already in the memory cache the cover view reads:
            // nothing to request
            if CoverImageMemoryCache.shared.image(for: cover, downsampleWidth: 500) != nil {
                continue
            }
            let urlRequest: URLRequest
            if let fileUrl = url.toAidokuFileUrl() {
                urlRequest = URLRequest(url: fileUrl)
            } else if url.isFileURL {
                urlRequest = URLRequest(url: url)
            } else {
                urlRequest = await source.getModifiedImageRequest(url: url, context: nil)
            }
            if Task.isCancelled { return }
            // hand the built request to the cover views through
            // the shared cache, so they don't have to build it
            // again through the source queue
            CoverRequestCache.shared.store(
                ImageRequest(
                    urlRequest: urlRequest,
                    userInfo: [.processesKey: source.features.processesCovers]
                ),
                sourceKey: source.key,
                url: cover
            )
            var processors: [ImageProcessing] = [DownsampleProcessor(width: 500)]
            if source.features.processesCovers {
                processors.append(CoverInterceptorProcessor(source: source))
            }
            pending.append((cover, ImageRequest(
                urlRequest: urlRequest,
                processors: processors,
                userInfo: [.processesKey: source.features.processesCovers]
            )))
        }
        // downloads concurrently; only the request building
        // above had to go through the source queue
        await withTaskGroup(of: Void.self) { group in
            for (cover, request) in pending {
                group.addTask {
                    guard let image = try? await ImagePipeline.shared.image(for: request)
                    else { return }
                    CoverImageMemoryCache.shared.store(
                        image,
                        for: cover,
                        downsampleWidth: 500
                    )
                    CoverAspectCache.shared.record(url: cover, size: image.size)
                }
            }
        }
    }

    private func carouselPool() -> [AidokuRunner.Manga] {
        if let home, source.features.providesHome {
            return Self.carouselPool(from: home)
        }
        // no home page: the first listing feeds the carousel,
        // whether it renders as a grid (entries) or with a
        // Home-like layout (listingHome sections); listings beyond
        // the first don't feed it
        if !source.features.providesHome && listingSelection == 0 {
            if let listingHome {
                return Self.carouselPool(from: listingHome)
            }
            return entries
        }
        return carouselItems
    }

    private static func carouselPool(from home: Home) -> [AidokuRunner.Manga] {
        // (name, manga) for every home component that has manga
        var sections: [(name: String, manga: [AidokuRunner.Manga])] = []
        for component in home.components {
            let manga = mangaEntries(of: component)
            guard !manga.isEmpty else { continue }
            sections.append((name: component.title ?? "", manga: manga))
        }
        guard !sections.isEmpty else { return [] }
        let todayKeywords = ["今日热门", "今日排行", "今日热", "today"]
        let hotKeywords = ["热门", "排行", "hot", "popular", "ranking", "trending"]
        func tier(of section: (name: String, manga: [AidokuRunner.Manga])) -> Int {
            if todayKeywords.contains(where: { section.name.localizedCaseInsensitiveContains($0) }) {
                return 0
            }
            if hotKeywords.contains(where: { section.name.localizedCaseInsensitiveContains($0) }) {
                return 1
            }
            return 2
        }
        // Fill the pool up to 100 across sections, best sections
        // first (today hot/ranking, then hot/ranking, then the
        // rest in home order), de-duplicated by manga key, so the
        // random draw isn't limited to one small section.
        let ordered = sections.enumerated().sorted { lhs, rhs in
            let lhsTier = tier(of: lhs.element)
            let rhsTier = tier(of: rhs.element)
            if lhsTier != rhsTier { return lhsTier < rhsTier }
            return lhs.offset < rhs.offset
        }
        // Only entries with a loadable cover count toward the
        // pool: sections beyond the first (which the enlarged
        // pool now draws from) can carry coverless manga, and
        // those showed as white placeholders. A manga seen
        // first without a cover doesn't block its later
        // occurrence with one.
        var pool: [AidokuRunner.Manga] = []
        var pooledKeys: Set<String> = []
        for section in ordered {
            for manga in section.element.manga
            where hasUsableCover(manga) && pooledKeys.insert(manga.key).inserted {
                pool.append(manga)
                if pool.count >= 100 { return pool }
            }
        }
        return pool
    }

    private static func mangaEntries(of component: HomeComponent) -> [AidokuRunner.Manga] {
        switch component.value {
            case let .scroller(entries, _):
                return entries.compactMap { entry in
                    if case .manga(let manga) = entry.value {
                        return manga
                    }
                    return nil
                }
            case let .bigScroller(entries, _):
                return entries
            case let .mangaList(_, _, entries, _):
                return entries.compactMap { entry in
                    if case .manga(let manga) = entry.value {
                        return manga
                    }
                    return nil
                }
            case let .mangaChapterList(_, entries, _):
                return entries.map { $0.manga }
            default:
                return []
        }
    }
}
