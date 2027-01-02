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
    // browse-home listing filters (glak): applied to the
    // current non-home listing in place; empty = plain listing.
    // A Binding, not a plain value: onChange/Task closures
    // capture this struct by value, so a plain property read
    // inside them is the previous render's selection — every
    // filter change reloaded with the one before it (点今年
    // 出默认, 点重置今年才出). The binding reads the
    // container's current value from any captured copy
    @Binding var listingFilters: [FilterValue]
    // bumped by the container when the filter definition
    // lands/changes under an already-showing filtered
    // listing: the request that produced the current grid
    // may have gone out marker-only (no definition yet, so
    // no scope constraint and no default normalization),
    // and only a reload makes the grid match the menu.
    // Binding for the same stale-capture reason as above
    @Binding var listingReloadToken: Int
    // browse-home: scroll-content top inset clearing the
    // container's glass top bar, which the content scrolls
    // under; 0 in the old layout (no-op)
    var topContentInset: CGFloat = 0
    var onTintChange: ((UIColor?, Bool) -> Void)?

    @State private var carouselItems: [AidokuRunner.Manga] = []
    @State private var carouselFingerprint: Int = 0
    @State private var carouselSeed: Int = 0
    // bumped only on a genuine home redraw (new pool /
    // pull-to-refresh) so the carousel restarts at the first
    // cover; a cover-failure swap replaces one item without
    // bumping it and keeps the current position (glak)
    @State private var carouselResetID: Int = 0
    // keys whose detail backfill already landed (or failed)
    // for the current draw, so resuming a cancelled backfill
    // only fetches what's still missing
    @State private var carouselDetailedKeys: Set<String> = []
    @State private var carouselDetailInFlightKeys: Set<String> = []
    @State private var carouselDetailInFlightFingerprint: Int?
    @State private var carouselDetailGeneration: Int = 0
    // set when onDisappear cancels carousel work, consumed by
    // onAppear to resume it on return
    @State private var suspendedHomeCarouselDetail = false
    @State private var suspendedListingCarousel = false
    // horizontal carousel drag in flight: lock page scrolling
    // so the two gestures don't fight (glak)
    @State private var carouselDragging = false
    @State private var carouselDetailTask: Task<(), Never>?
    // the full pool the current 8 were drawn from, kept so a
    // cover that definitively fails to load can be swapped for
    // another pool item instead of sitting white (glak)
    @State private var carouselPoolItems: [AidokuRunner.Manga] = []
    @State private var carouselFailedCoverKeys: Set<String> = []

    // listing carousel (glak): every non-home listing gets the
    // hero carousel too, drawn from that listing's first 100
    // entries (with the listing filters applied, when set).
    // Separate from the home carousel above so switching back
    // to home never redraws it. Like the home carousel it
    // only appears once its pool is complete — the full
    // first 100, or the whole listing when it has fewer —
    // never with a provisional draw that later gets replaced
    // in front of the user (glak). Speed comes from reusing
    // the entries already on screen as the walk's seed,
    // fetching the missing pages one at a time through
    // the app-side queue (a switch drops the rest), and
    // caching the completed pool for the session, so
    // re-entering a listing draws instantly
    @State private var listingCarouselItems: [AidokuRunner.Manga] = []
    @State private var listingCarouselPool: [AidokuRunner.Manga] = []
    // true only when the pool really is the first 100 (or
    // the whole listing, when it has fewer) — the only state
    // in which the carousel is drawn. A walk that errored or
    // hit the page cap short of 100 is not complete, shows
    // no carousel, and is never cached as complete, so
    // re-entering refetches it
    @State private var listingCarouselPoolComplete = false
    // the pool walk has ended, complete or not. Only a
    // complete walk draws the carousel (and starts its
    // detail backfill); settled-but-incomplete means no
    // carousel this entry and a refetch on the next
    @State private var listingCarouselPoolSettled = false
    @State private var listingCarouselPoolRunning = false
    @State private var listingCarouselPoolGeneration: Int = 0
    @State private var listingCarouselDetailedKeys: Set<String> = []
    @State private var listingCarouselDetailInFlightKeys: Set<String> = []
    @State private var listingCarouselDetailInFlightKey: String?
    @State private var listingCarouselDetailGeneration: Int = 0
    @State private var listingCarouselKey: String = ""
    @State private var listingCarouselFailedCoverKeys: Set<String> = []
    @State private var listingCarouselTask: Task<(), Never>?
    @State private var listingCarouselDetailTask: Task<(), Never>?
    // pools already fetched this session, keyed like
    // listingCarouselKey, so re-entering a listing draws
    // instantly instead of refetching its first 100
    @State private var listingCarouselPools: [String: [AidokuRunner.Manga]] = [:]
    // entering a listing (switch / filter change / first
    // load) holds its content back until the carousel pool
    // settles, so carousel and grid appear together (glak:
    // no reserved space, no carousel skeleton above an
    // already-shown grid). Cleared the moment the pool
    // settles — complete (carousel drawn) or not (grid
    // alone rather than holding the page forever).
    // Pull-to-refresh does not set it: the old carousel and
    // grid stay up until the new pair is ready
    @State private var listingContentHeldForCarousel = false
    // first pages already fetched this session, keyed like
    // the carousel pool: returning to a listing/filter set
    // already seen (e.g. clearing a sort back to the
    // default) restores its entries instead of refetching.
    // The refetch is what blanked the page (glak: 韩漫
    // 本月 -> 最新/重置必现空白, switching category away
    // and back worked): it lands right after the pool walk
    // and detail backfill flooded the source, and the
    // source answers that one request with an empty page
    @State private var listingEntriesCache: [String: [AidokuRunner.Manga]] = [:]
    @State private var listingEntriesHasMoreCache: [String: Bool] = [:]
    // entries on screen before a filter reload cleared
    // them: if the reload's fetch (and its retries) all
    // come back empty — the source answering empty right
    // after the previous filter's pool/detail flood, the
    // 韩漫 本月 -> 最新 case — these land again instead
    // of 无结果 over a listing that plainly has content.
    // Keyed by listing id+name so a switch never restores
    // another listing's entries
    @State private var fallbackEntries: [AidokuRunner.Manga] = []
    @State private var fallbackListingId: String = ""
    @State private var fallbackListingName: String = ""
    // the switch/filter generation the fallback snapshot
    // belongs to: it may only land for that one reload,
    // never for a later visit that happens to be empty,
    // and landing (or a real result landing instead)
    // consumes it
    @State private var fallbackSwitchGeneration = -1

    @State private var home: Home?
    @State private var listingHome: Home? // Home-like layout for current listing
    @State private var entries: [AidokuRunner.Manga] = []
    @State private var containerWidth: CGFloat = 0

    @State private var hasLoaded = false
    // the initial load was cancelled by disappearing
    // (detail page, tab switch) before it landed: the
    // skeleton/hold it left up must not sit forever on
    // return, so onAppear reloads it. hasLoaded stays
    // true meanwhile so listings/filter changes do not
    // race a second initial load in the background
    @State private var initialLoadInterrupted = false
    @State private var initialLoadInFlight = false
    @State private var initialLoadGeneration = 0
    @State private var viewIsAppeared = false
    @State private var loading = true
    @State private var homeFullyLoaded = false
    @State private var listingSelection = 0
    @State private var page = 1
    @State private var hasMore = false
    // consecutive load-more attempts that came back
    // empty (claiming a next page) or failed: the grid's
    // bottom spacer re-triggers load-more on its own, so
    // without a cap a deterministically empty/failing
    // page refetches forever. Reset by an initial load
    // and by any load-more that lands
    @State private var loadMoreFailureCount = 0
    @State private var bookmarkedItems: Set<String> = .init()

    @State private var error: Error?

    @State private var loadTask: Task<(), Never>?
    @State private var loadListingTask: Task<(), Never>?
    // a reload already in flight coalesces later reload
    // calls instead of racing a second fetch of the same
    // page (listings landing during the initial load, a
    // double-tapped retry, refresh-content landing on a
    // pull-to-refresh). A coalesced call is only replayed
    // when the in-flight reload was cancelled, so a
    // refresh that cancelled the initial load still runs
    @State private var reloadInFlight = false
    @State private var reloadInFlightWasInitial = false
    @State private var reloadCoalesced = false
    // load-more fetch, kept so disappearing can cancel it
    // instead of leaving it occupying the source queue
    // behind whatever page replaced this one
    @State private var loadMoreTask: Task<(), Never>?
    @State private var loadMoreTaskGeneration = 0
    // app-side request queue for this browse page (glak
    // 提速方案): one request at a time goes into the
    // source, the rest wait here where a switch can drop
    // them instead of leaving them queued inside the
    // source ahead of the incoming page. Priorities:
    // first page > cover > carousel pool > detail
    // backfill. The generation bumps on every switch /
    // filter change / reload; queued requests from an
    // older generation are dropped, never submitted
    @State private var browseQueue = BrowseRequestQueue()
    @State private var browseQueueGeneration = 0
    // bumped by every initial listing load: a load-more that
    // started before a reload/refresh of the same listing
    // (same listing, same filters, so the identity checks
    // below cannot tell it apart) must not append its old
    // page onto the refreshed entries or advance the new
    // load's page counter past a page never fetched
    @State private var listingLoadGeneration = 0
    // same idea for home loads racing each other (pull-to-
    // refresh vs a refresh-content reload vs a switch back
    // home): only the newest load may land its home, its
    // partials, or its error
    @State private var homeLoadGeneration = 0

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
    // token of the newest switch/filter load: a superseded
    // load's defer must not clear the flag while its
    // replacement is still pending, or a reload in that
    // window cancels the replacement switch and strands
    // the page on the old listing under the new menu state
    @State private var listingSwitchGeneration = 0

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
        listingFilters: Binding<[FilterValue]> = .constant([]),
        listingReloadToken: Binding<Int> = .constant(0),
        topContentInset: CGFloat = 0,
        onTintChange: ((UIColor?, Bool) -> Void)? = nil
    ) {
        self.source = source
        self._listings = listings
        self._headerListingSelection = headerListingSelection
        self.showsCarousel = showsCarousel
        self._listingFilters = listingFilters
        self._listingReloadToken = listingReloadToken
        // start on the listing the container already
        // selected (an in-place source update preserves it
        // and selects it before this view exists): starting
        // at 0 showed home/the first listing while the menu,
        // filter bar and its lock all pointed at the
        // preserved listing, and no onChange ever fired to
        // reconcile them. An out-of-range preserved index
        // is reset by the listings onChange once they land
        self._listingSelection = State(initialValue: headerListingSelection.wrappedValue)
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
                    clearBrowseQueue(reason: "listing switch")
                    listingSwitchInFlight = true
                    listingSwitchGeneration += 1
                    let switchGeneration = listingSwitchGeneration
                    loadListingTask?.cancel()
                    // the outgoing page's carousel work dies
                    // with the switch: a pool walk or detail
                    // backfill left running would occupy the
                    // source queue behind the incoming page
                    // (and land its draw/backfill under it).
                    // Listing items clear too, so no stale
                    // carousel or tint survives the switch;
                    // returning redraws from the cached pool
                    // or refetches an incomplete one
                    cancelListingCarouselWork(clearItems: true)
                    cancelHomeCarouselDetail()
                    loadListingTask = Task {
                        defer {
                            if listingSwitchGeneration == switchGeneration {
                                listingSwitchInFlight = false
                            }
                        }
                        // superseded before it even ran (rapid
                        // switching): flipping to its listing
                        // now would put the old page under the
                        // newest menu selection
                        guard listingSwitchGeneration == switchGeneration else { return }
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
                            listingContentHeldForCarousel = showsCarousel
                            // no carousel until the new pool
                            // draws: drop the old tint now
                            clearTintIfNoCarousel()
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
                            listingContentHeldForCarousel = false
                            listingSelection = value
                            // a home without a carousel must not
                            // keep the listing's tint
                            clearTintIfNoCarousel()
                            reader.scrollTo(0)

                            if home == nil {
                                loading = true
                                homeFullyLoaded = false
                                await loadHome()
                                backfillCarouselDetails(
                                    fingerprint: carouselFingerprint
                                )
                            } else {
                                loading = false
                                // the home may have been refreshed
                                // in the background while a listing
                                // was showing (its carousel redraw
                                // is deferred to here, so it never
                                // competes with the listing's pool
                                // walk for the source queue)
                                updateCarousel()
                                if !homeFullyLoaded {
                                    // only a partial home ever
                                    // landed (its full load was
                                    // cancelled/discarded): show
                                    // it, but refetch the full
                                    // home instead of leaving its
                                    // empty sections shimmering
                                    await loadHome()
                                }
                                // resume the detail backfill
                                // cancelled when leaving home;
                                // already-detailed items are
                                // skipped inside
                                backfillCarouselDetails(
                                    fingerprint: carouselFingerprint
                                )
                            }
                        }
                    }
                }
            }
            .onChange(of: listings) { value in
                // listings landing before the initial load runs
                // are picked up by that load; reloading here too
                // would race two loads of the same page
                guard hasLoaded else { return }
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
            // bookmark ribbons follow library changes made
            // elsewhere (detail page, library tab): the grid's
            // set was only ever unioned into on page loads, so
            // a removal elsewhere left the ribbon up here
            .onReceive(NotificationCenter.default.publisher(for: .addToLibrary)) { notification in
                guard let id = notification.object as? MangaIdentifier,
                      id.sourceKey == source.key else { return }
                bookmarkedItems.insert(id.mangaKey)
            }
            .onReceive(NotificationCenter.default.publisher(for: .removeFromLibrary)) { notification in
                guard let id = notification.object as? MangaIdentifier,
                      id.sourceKey == source.key else { return }
                bookmarkedItems.remove(id.mangaKey)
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
                if showsCarousel,
                   !source.features.providesHome || listingSelection != 0 {
                    listingContentHeldForCarousel = true
                }
                // unstructured (stored in loadTask) so
                // onDisappear can cancel it and onAppear
                // can resume it; a plain .task body that
                // is cancelled mid-load left loading/hold
                // up with hasLoaded already true, so
                // nothing ever reloaded on return
                startInitialLoad()
            }
            .onChange(of: carouselSeed) { _ in
                updateCarousel(force: true)
                // pull-to-refresh redraws the listing carousel
                // from its pool too (reload() refetches the pool)
                drawListingCarousel()
            }
            .onChange(of: listingFilters) { newFilters in
                // the new value is taken from the parameter
                // and handed to the reload explicitly: this
                // closure captures the previous render's
                // struct, so reading the property here (or
                // in the reload's Task) applied the previous
                // selection — 今年 showed the default order
                // and 重置 then showed 今年
                // every filter write logs, reset included:
                // a reset that never reached the reload used
                // to leave no trace at all (glak repeated
                // 汉化->今年->重置, the log showed no reset)
                LogManager.logger.info(
                    "[Listing] filters changed to "
                        + Self.describeFilters(newFilters)
                        + " header=\(headerListingSelection)"
                        + " listing=\(listingSelection)"
                        + " hasLoaded=\(hasLoaded)"
                )
                // filters apply to the current listing in place;
                // on home they are hidden and only take effect
                // when a listing is entered (loadEntries reads
                // them then), so nothing reloads here. Judged
                // by the header selection, not the internal
                // one: a switch home may not have flipped the
                // internal selection yet, and reloading the
                // outgoing listing here would cancel that
                // switch and strand it under the home menu
                guard showsCarousel,
                      !source.features.providesHome || headerListingSelection != 0,
                      hasLoaded
                else {
                    LogManager.logger.info(
                        "[Listing] filter change ignored: home/not-loaded"
                    )
                    return
                }
                // a listing switch is still pending: it reads
                // the newest filters when it runs, so there
                // is nothing to reload — and cancelling it
                // here (a definition landing and pruning
                // mid-switch does exactly this) would load
                // the outgoing listing under the incoming
                // listing's menu and lock
                guard headerListingSelection == listingSelection else {
                    LogManager.logger.info(
                        "[Listing] filter change deferred: switch pending"
                    )
                    return
                }
                // ranking listings never carry the filters:
                // a prune landing while one shows must not
                // reload it (skeleton, pool redraw) for a
                // selection that only applies elsewhere
                if let listing = currentListing,
                   Self.isRankingListing(listing) {
                    return
                }
                reloadCurrentListingForFilters(filters: newFilters)
            }
            .onChange(of: listingReloadToken) { _ in
                // the filter definition landed/changed under
                // a filtered listing (see listingReloadToken);
                // same pending-switch rule as a filter change.
                // listingFilters is a binding, so this read is
                // the container's current selection even from
                // this captured struct; pass it explicitly so
                // the reload's Task cannot drift from it
                guard showsCarousel, hasLoaded,
                      !source.features.providesHome || headerListingSelection != 0,
                      headerListingSelection == listingSelection
                else { return }
                reloadCurrentListingForFilters(filters: listingFilters)
            }
            .environmentObject(path)
            .onAppear {
                viewIsAppeared = true
                containerWidth = geometry.size.width
                if initialLoadInterrupted {
                    resumeInitialLoadIfNeeded()
                } else {
                    resumeCarouselWorkAfterAppear()
                }
            }
            .onDisappear {
                viewIsAppeared = false
                // remember what was in flight so returning
                // (from a detail page, another tab, ...) resumes
                // it instead of leaving the carousel pool walk
                // or detail backfill unfinished
                suspendedHomeCarouselDetail = showsCarousel
                    && source.features.providesHome
                    && listingSelection == 0
                    && !carouselItems.isEmpty
                suspendedListingCarousel = showsCarousel
                    && (!source.features.providesHome || listingSelection != 0)
                    && (listingCarouselPoolRunning
                        || listingContentHeldForCarousel
                        || (listingCarouselPoolSettled
                            && !listingCarouselItems.isEmpty))
                cancelHomeCarouselDetail()
                cancelListingCarouselWork()
                // a load-more left running off screen keeps
                // occupying the source queue behind the page
                // that replaced this one; cancelling restores
                // its paging state, and the grid's bottom
                // spacer re-triggers it on return
                loadMoreTask?.cancel()
                loadMoreTask = nil
                if initialLoadInFlight
                    || loading
                    || listingContentHeldForCarousel
                    || (source.features.providesHome
                        && listingSelection == 0
                        && !homeFullyLoaded
                        && error == nil) {
                    // disappearing before the first screen
                    // landed (initial load, listing switch,
                    // filter reload alike): mark it
                    // interrupted before cancelling, so the
                    // skeleton/hold it leaves behind gets an
                    // onAppear reload instead of sitting
                    // forever, and cancel the fetch itself
                    // rather than leaving it queued in the
                    // source ahead of the incoming page
                    initialLoadInterrupted = true
                    loadTask?.cancel()
                    loadListingTask?.cancel()
                }
            }
            .onChange(of: geometry.size.width) { width in
                containerWidth = width
            }
        }
    }

    @ContentBuilder
    private func scrollContent(containerSize: CGSize) -> some View {
        if loading || listingContentHeldForCarousel {
            // plain loading skeleton only: a non-home listing
            // waits for its carousel pool here, then carousel
            // and grid appear together — no reserved carousel
            // space and no carousel skeleton (glak)
            loadingView(width: containerSize.width).transition(.opacity)
        } else if let home, listingSelection == 0 {
            // home page
            homeView(for: home, partial: !homeFullyLoaded, containerSize: containerSize)
        } else if listingSelection > 0 || !source.features.providesHome, let listing = currentListing {
            // listing page - check if source provides custom Home-like layout
            if let listingHome {
                homeView(for: listingHome, partial: false, containerSize: containerSize)
                    .transition(.opacity)
            } else if entries.isEmpty, !loading {
                // a genuinely empty result must say so and
                // offer a retry, not sit as a blank page
                VStack(spacing: 12) {
                    Image(systemName: "tray")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(NSLocalizedString("NO_RESULTS"))
                        .foregroundStyle(.secondary)
                    Button(NSLocalizedString("RETRY")) {
                        Task { await reload() }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 120)
                .transition(.opacity)
            } else {
                // Display listing with listing.kind
                VStack(spacing: 24) {
                    // every non-home listing gets the hero
                    // carousel (glak), drawn from its first 100
                    if showsCarousel && !listingCarouselItems.isEmpty {
                        HeroCarouselView(
                            source: source,
                            items: listingCarouselItems,
                            // viewport reaches the page top now;
                            // deduct the top inset so the carousel
                            // sizes exactly as before (iPhone cap)
                            containerSize: carouselContainerSize(containerSize),
                            onTintChange: onTintChange,
                            onCoverFailure: handleListingCarouselCoverFailure,
                            isDraggingBinding: $carouselDragging
                            // no resetID: item swaps (cover
                            // failure, detail backfill) keep the
                            // current index; the draw itself is
                            // only ever made once, from the
                            // completed pool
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
                                // nil at the end of the listing:
                                // a closure that just returns
                                // would leave the grid's bottom
                                // spacer re-triggering it every
                                // 1.5s for as long as it is on
                                // screen
                                loadMore: hasMore ? {
                                    if listingLoadState != .loading {
                                        await loadMoreEntries()
                                    }
                                } : nil
                            )
                            .id(listingSelection) // Force recreation on listing change
                        case .list:
                            HomeListView(
                                source: source,
                                component: .init(title: nil, value: .mangaList(entries: entries.map { $0.intoLink() })),
                                // nil at the end, like the grid
                                loadMore: hasMore ? {
                                    if listingLoadState != .loading {
                                        await loadMoreEntries()
                                    }
                                } : nil
                            )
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
            if showsCarousel && listingSelection == 0 && source.features.providesHome && !carouselItems.isEmpty {
                HeroCarouselView(
                    source: source,
                    items: carouselItems,
                    containerSize: carouselContainerSize(containerSize),
                    onTintChange: onTintChange,
                    onCoverFailure: handleCarouselCoverFailure,
                    isDraggingBinding: $carouselDragging,
                    resetID: carouselResetID
                )
                .padding(.top, 8)
            } else if showsCarousel
                && (!source.features.providesHome || listingSelection != 0)
                && !listingCarouselItems.isEmpty {
                // a listing with a Home-like layout gets the
                // listing carousel above its sections (glak)
                HeroCarouselView(
                    source: source,
                    items: listingCarouselItems,
                    containerSize: carouselContainerSize(containerSize),
                    onTintChange: onTintChange,
                    onCoverFailure: handleListingCarouselCoverFailure,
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
    // MARK: App-side request queue (glak 提速方案)

    /// Switch / filter change / reload: everything the
    /// outgoing page still has queued in the app is
    /// dropped unsubmitted, and the request already
    /// running inside the source is cancelled directly
    /// (glak: 已经没有用了) instead of being waited out —
    /// the incoming first page never sits behind the
    /// previous page's pool walk, detail backfill, or
    /// its one in-flight request
    private func clearBrowseQueue(reason: String) {
        browseQueueGeneration += 1
        let cleared = browseQueue.clearQueued(
            keepingGeneration: browseQueueGeneration
        )
        LogManager.logger.info(
            "[Listing] queue clear reason=\(reason)"
                + " generation=\(browseQueueGeneration)"
                + " dropped=\(cleared.dropped)"
                + " cancelledInFlight=\(cleared.cancelledInFlight)"
        )
    }

    private func runQueued<T>(
        priority: Int,
        generation: Int,
        label: String,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await Self.runQueued(
            queue: browseQueue,
            priority: priority,
            generation: generation,
            label: label,
            operation: operation
        )
    }

    /// A first-screen request that never answers: the
    /// skeleton/hold gives up and the error page (with
    /// retry) takes over instead of sitting forever
    struct FirstPageTimeoutError: Error {}

    /// Run one source request through the app-side queue.
    /// Throws CancellationError when the request is
    /// dropped while queued (switch / filter change /
    /// task cancellation) — it was never submitted to the
    /// source. A first-page request that waits over 8s
    /// (a stuck in-flight request ahead of it) bypasses
    /// the gate and submits anyway, as it would have
    /// before the queue existed, rather than holding the
    /// page forever. Once submitted, a first-page request
    /// is also bounded (20s, like the search/listing
    /// pages): the queue bypass only bounded the wait for
    /// the gate, and a source call stuck inside the
    /// source held the first screen's skeleton forever
    private static func runQueued<T>(
        queue: BrowseRequestQueue,
        priority: Int,
        generation: Int,
        label: String,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        let enqueuedAt = Date()
        let timeout: UInt64? = priority <= BrowseRequestQueue.Priority.page
            ? 8 : nil
        let result = await queue.acquire(
            priority: priority,
            generation: generation,
            label: label,
            timeoutSeconds: timeout
        )
        let waitedMs = Int(Date().timeIntervalSince(enqueuedAt) * 1000)
        switch result {
            case .dropped:
                LogManager.logger.info(
                    "[Listing] queue dropped label=\(label)"
                        + " priority=\(priority) waitedMs=\(waitedMs)"
                )
                throw CancellationError()
            case .bypassed:
                LogManager.logger.info(
                    "[Listing] queue bypass label=\(label)"
                        + " priority=\(priority) waitedMs=\(waitedMs)"
                )
                return try await runOperation(
                    queue: queue, generation: generation,
                    priority: priority, label: label, operation: operation
                )
            case .granted:
                if waitedMs >= 50
                    || priority == BrowseRequestQueue.Priority.firstPage {
                    LogManager.logger.info(
                        "[Listing] queue wait label=\(label)"
                            + " priority=\(priority) waitedMs=\(waitedMs)"
                    )
                }
                defer { queue.release() }
                if Task.isCancelled { throw CancellationError() }
                return try await runOperation(
                    queue: queue, generation: generation,
                    priority: priority, label: label, operation: operation
                )
        }
    }

    /// Submit one queued request. The operation runs in
    /// its own task registered with the queue, so a
    /// switch / filter change cancels that exact request
    /// directly (clearQueued) instead of relying on the
    /// caller's task being cancelled — some callers run
    /// in unstructured tasks whose cancellation never
    /// reached the request, leaving it occupying the
    /// source (and this queue's gate) for a page that no
    /// longer exists. Cancellation resumes the waiter at
    /// once and releases the gate even if the source
    /// call itself ignores cancellation; its late result
    /// is discarded. First-page requests keep their 20s
    /// bound. The race uses the pool timeout's
    /// resume-once shape: a task group would still wait
    /// for the losing child
    private static func runOperation<T>(
        queue: BrowseRequestQueue,
        generation: Int,
        priority: Int,
        label: String,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        let id = UUID()
        defer { queue.unregisterInFlight(id: id) }
        let result: Result<T, Error>? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let box = PoolTimeoutResumeOnce(continuation)
                // register before submitting: if a switch
                // already superseded this generation (it
                // landed between the grant and here), the
                // request is never submitted at all
                let handle = OperationCancelHandle()
                let registered = queue.registerInFlight(
                    id: id, generation: generation
                ) {
                    handle.cancel()
                    box.resume(.failure(CancellationError()))
                }
                guard registered, !Task.isCancelled else {
                    box.resume(.failure(CancellationError()))
                    return
                }
                handle.set(Task {
                    do {
                        box.resume(.success(try await operation()))
                    } catch {
                        box.resume(.failure(error))
                    }
                })
                if priority == BrowseRequestQueue.Priority.firstPage {
                    box.setTimeoutTask(Task {
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                        guard !Task.isCancelled else { return }
                        handle.cancel()
                        box.resume(nil)
                    })
                }
            }
        } onCancel: {
            queue.cancelInFlight(id: id)
        }
        guard let result else {
            LogManager.logger.error(
                "[Listing] first-page timeout label=\(label)"
            )
            throw FirstPageTimeoutError()
        }
        return try result.get()
    }

    /// Reset / return to the default listing restored the
    /// cached first page instantly; refresh it in the
    /// background at the queue's lowest priority (never
    /// ahead of the pool walk that reveals the page) and
    /// land it silently.
    /// Only lands while the page still shows exactly that
    /// cached first page (no load-more appended, no
    /// switch since): anything else keeps what is on
    /// screen. An empty or failed refresh keeps the cache
    private func refreshDefaultFirstPageInBackground(
        listing: AidokuRunner.Listing,
        selection: [FilterValue],
        cacheKey: String,
        cachedCount: Int,
        queueGeneration: Int
    ) {
        Task {
            let result = try? await fetchListingPage(
                listing: listing, page: 1, selection: selection,
                priority: BrowseRequestQueue.Priority.detail,
                queueGeneration: queueGeneration
            )
            guard queueGeneration == browseQueueGeneration,
                  currentListing?.id == listing.id,
                  currentListing?.name == listing.name,
                  normalizedListingFilters(
                      for: listing, selection: listingFilters
                  ).isEmpty
            else {
                LogManager.logger.info(
                    "[Listing] background refresh discarded"
                        + " listing=\(listing.id)/\(listing.name)"
                )
                return
            }
            guard let result, !result.entries.isEmpty else {
                LogManager.logger.info(
                    "[Listing] background refresh empty/failed, cache kept"
                        + " listing=\(listing.id)/\(listing.name)"
                )
                return
            }
            guard page == 2, entries.count == cachedCount else {
                LogManager.logger.info(
                    "[Listing] background refresh skipped (paged on)"
                        + " listing=\(listing.id)/\(listing.name)"
                        + " page=\(page) entries=\(entries.count)"
                )
                return
            }
            var seen: Set<String> = []
            let deduped = result.entries.filter {
                seen.insert($0.key).inserted
            }
            listingEntriesCache[cacheKey] = deduped
            listingEntriesHasMoreCache[cacheKey] = result.hasNextPage
            hasMore = result.hasNextPage
            listingLoadState = hasMore ? .notLoading : .allLoaded
            if deduped.map({ $0.key }) != entries.map({ $0.key }) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    entries = deduped
                }
            }
            LogManager.logger.info(
                "[Listing] background refresh landed entries=\(deduped.count)"
                    + " listing=\(listing.id)/\(listing.name)"
            )
        }
    }

    // MARK: Initial-load interruption / fallback lifetime

    /// Whether a cancelled initial load still owes the
    /// page content: skeleton or carousel hold still up,
    /// or a home that only ever landed partially
    private var initialLoadStillOwed: Bool {
        error == nil
            && (loading
                || listingContentHeldForCarousel
                || (source.features.providesHome
                    && listingSelection == 0
                    && !homeFullyLoaded))
    }

    private func startInitialLoad() {
        initialLoadGeneration += 1
        let generation = initialLoadGeneration
        initialLoadInFlight = true
        loadTask = Task {
            await reload(initial: true)
            finishInitialLoad(
                generation: generation,
                cancelled: Task.isCancelled
            )
        }
    }

    private func finishInitialLoad(generation: Int, cancelled: Bool) {
        // a newer initial load (resumed on a quick return)
        // owns the state now; this completion must not
        // clear its in-flight flag or re-mark it
        guard generation == initialLoadGeneration else { return }
        initialLoadInFlight = false
        guard cancelled, initialLoadStillOwed else {
            initialLoadInterrupted = false
            return
        }
        // only a disappearance-caused cancellation (marked
        // in onDisappear, or still disappeared) owes a
        // resume; a load cancelled while on screen by a
        // refresh/switch is owned by whatever replaced it
        guard initialLoadInterrupted || !viewIsAppeared else { return }
        initialLoadInterrupted = true
        // returned before the cancelled load unwound:
        // onAppear already passed, so resume from here
        if viewIsAppeared {
            resumeInitialLoadIfNeeded()
        }
    }

    private func resumeInitialLoadIfNeeded() {
        guard initialLoadInterrupted else { return }
        initialLoadInterrupted = false
        guard error == nil else { return }
        if !loading,
           !source.features.providesHome || listingSelection != 0,
           !entries.isEmpty || listingHome != nil {
            // the listing itself landed before the
            // cancellation; only its carousel pool was
            // cut off, which the normal resume restarts
            resumeCarouselWorkAfterAppear()
            return
        }
        // nothing (or only a partial home) landed: reload
        // the initial page instead of leaving its
        // skeleton/hold up forever. Carousel work the
        // resume would have restarted is superseded by
        // this reload, which starts its own
        suspendedHomeCarouselDetail = false
        suspendedListingCarousel = false
        cancelListingCarouselWork()
        cancelHomeCarouselDetail()
        startInitialLoad()
    }

    private func clearFallbackEntries() {
        fallbackEntries = []
        fallbackListingId = ""
        fallbackListingName = ""
        fallbackSwitchGeneration = -1
    }

    /// A real (or cached) result landing for the reload
    /// the fallback was snapshot for consumes it: keeping
    /// it would let a later, unrelated empty load restore
    /// entries from before this reload
    private func consumeFallbackIfCurrent() {
        if fallbackSwitchGeneration == listingSwitchGeneration {
            clearFallbackEntries()
        }
    }

    /// Reload the showing listing in place after its
    /// filters (or their definition) changed: skeleton,
    /// held for the carousel pool, exactly like a switch
    /// to the same listing
    func reloadCurrentListingForFilters(filters: [FilterValue]) {
        clearBrowseQueue(reason: "filter change")
        listingSwitchInFlight = true
        // was the existing snapshot made for the load this
        // reload supersedes? Only then may it carry over
        let fallbackWasCurrent =
            fallbackSwitchGeneration == listingSwitchGeneration
        listingSwitchGeneration += 1
        let switchGeneration = listingSwitchGeneration
        // remember what is on screen before clearing: an
        // all-empty reload restores it (see fallbackEntries)
        if !entries.isEmpty, let listing = currentListing {
            fallbackEntries = entries
            fallbackListingId = listing.id
            fallbackListingName = listing.name
            fallbackSwitchGeneration = switchGeneration
        } else if fallbackWasCurrent,
                  let listing = currentListing,
                  fallbackListingId == listing.id,
                  fallbackListingName == listing.name,
                  !fallbackEntries.isEmpty {
            // rapid second filter change while the first
            // reload is still loading (entries already
            // cleared): the same snapshot now belongs to
            // this reload instead of expiring with the
            // superseded one
            fallbackSwitchGeneration = switchGeneration
        } else {
            // a snapshot from an older switch/reload is
            // stale; never let it land under this one
            clearFallbackEntries()
        }
        // cancel the outgoing work, but never wait for it
        // to drain: a detail backfill stuck in the source's
        // serial queue does not answer cancellation, and
        // awaiting it held 重置 on the skeleton with no
        // load ever starting (韩漫·合集 本月 -> 重置慢，
        // log shows no load start after the tap). The new
        // fetch queues behind at most the requests already
        // submitted; a transient empty answer is covered
        // by the empty-page retries and fallback below
        loadListingTask?.cancel()
        // same as a listing switch: the unfiltered
        // pool/backfill must not land under the
        // filtered listing
        cancelListingCarouselWork(clearItems: true)
        cancelHomeCarouselDetail()
        loadListingTask = Task {
            defer {
                if listingSwitchGeneration == switchGeneration {
                    listingSwitchInFlight = false
                }
            }
            guard listingSwitchGeneration == switchGeneration else { return }
            error = nil
            entries = []
            listingHome = nil
            loading = true
            listingContentHeldForCarousel = showsCarousel
            clearTintIfNoCarousel()
            LogManager.logger.info(
                "[Listing] filter reload fetch filters="
                    + Self.describeFilters(filters)
            )
            guard listingSwitchGeneration == switchGeneration,
                  !Task.isCancelled
            else { return }
            await loadListing(filters: filters)
        }
    }

    /// Load-more through a stored task so onDisappear can
    /// cancel it; a second trigger while one runs joins
    /// nothing and fetches nothing
    private func loadMoreEntries() async {
        guard loadMoreTask == nil else { return }
        loadMoreTaskGeneration += 1
        let generation = loadMoreTaskGeneration
        let task = Task {
            await loadEntries()
        }
        loadMoreTask = task
        await task.value
        if loadMoreTaskGeneration == generation {
            loadMoreTask = nil
        }
    }

    func reload(initial: Bool = false) async {
        if reloadInFlight {
            reloadCoalesced = true
            LogManager.logger.info(
                "[Listing] reload coalesced initial=\(initial)"
            )
            return
        }
        reloadInFlight = true
        reloadInFlightWasInitial = initial
        defer {
            reloadInFlight = false
            if reloadCoalesced {
                reloadCoalesced = false
                // a cancelled reload owes the coalesced call
                // a replay (refresh-content cancelling the
                // initial load), and so does an initial load
                // (listings landing under it may have
                // changed what it should show; the replay
                // runs after it, never concurrently). A
                // completed non-initial reload already
                // fetched the page the coalesced call wanted
                if Task.isCancelled || reloadInFlightWasInitial {
                    // owned by loadTask so disappearing can
                    // cancel the replay like any other load
                    loadTask = Task {
                        await reload()
                    }
                }
            }
            reloadInFlightWasInitial = false
        }
        await reloadBody(initial: initial)
    }

    private func reloadBody(initial: Bool = false) async {
        if listingSwitchInFlight {
            // a listing switch is mid-flight; cancelling it here would
            // strand the page on the old listing while the chip bar
            // already shows the new one — let it land first
            await loadListingTask?.value
        } else {
            loadListingTask?.cancel()
        }
        clearBrowseQueue(reason: initial ? "initial load" : "reload")
        if !initial {
            // a reload refetches the pool / redraws the home
            // carousel below; the previous walk/backfill must
            // not keep running (or land) across it. Items stay
            // on screen meanwhile
            cancelListingCarouselWork()
            cancelHomeCarouselDetail()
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
            let queueGeneration = browseQueueGeneration
            if let newListings = try? await runQueued(
                priority: BrowseRequestQueue.Priority.firstPage,
                generation: queueGeneration,
                label: "listings"
            ) { try await source.getListings() } {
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
        // homeFullyLoaded is reset by loadHome itself: a
        // listing reload must not mark the cached home
        // partial, or returning home shows placeholder
        // shimmer for its empty sections indefinitely
        if source.features.providesHome && listingSelection == 0 {
            await loadHome()
            // if the pool didn't change, updateCarousel didn't
            // redraw or restart the backfill cancelled above
            backfillCarouselDetails(fingerprint: carouselFingerprint)
        } else {
            if !initial {
                // pull-to-refresh: the listing's first 100 may
                // have changed; drop its cached carousel pool
                listingCarouselPools.removeValue(forKey: listingCarouselPoolKey())
                listingEntriesCache.removeValue(forKey: listingCarouselPoolKey())
                listingEntriesHasMoreCache.removeValue(forKey: listingCarouselPoolKey())
            }
            await loadListing()
        }
    }

    func loadHome() async {
        homeLoadGeneration += 1
        let generation = homeLoadGeneration
        homeFullyLoaded = false
        // only a full home that actually lands may mark
        // the page fully loaded: a discarded one (cancelled
        // or superseded after a partial landed) used to
        // mark the partial home fully loaded, so its empty
        // sections never shimmered and nothing refetched it
        var landedFullHome = false
        await source.partialHomePublisher?.sink { @Sendable partialHome in
            Task { @MainActor in
                // a superseded load's partial must not land
                // over the newer load's home
                guard generation == self.homeLoadGeneration,
                      // an empty partial is not a home yet:
                      // landing it blanked the page (and its
                      // carousel) until the full home arrived
                      !partialHome.components.isEmpty
                else { return }
                withAnimation {
                    self.home = partialHome
                    if headerListingSelection == 0 {
                        loading = false
                    }
                }
                // feed the carousel from the partial home too; it
                // shouldn't sit empty until the full home lands
                // (the fingerprint keeps it stable if the pool
                // doesn't change when the full home arrives).
                // updateCarousel itself defers while a listing
                // is showing, so this never competes with the
                // listing's pool walk for the source queue
                self.updateCarousel()
            }
        }
        do {
            let queueGeneration = browseQueueGeneration
            let home = try await runQueued(
                priority: BrowseRequestQueue.Priority.firstPage,
                generation: queueGeneration,
                label: "home"
            ) { try await source.getHome() }
            // a cancelled or superseded load landing late
            // (the source queue does not always honour
            // cancellation) must not overwrite the current
            // page's home or restart its carousel work
            if !Task.isCancelled, generation == homeLoadGeneration {
                if home.components.isEmpty {
                    // an empty home is the transient empty
                    // answer in home shape: landing it left
                    // a blank page with no retry and the
                    // previous tint. Surface it as an error
                    // (retry reloads) and drop the carousel
                    // drawn from the previous home
                    carouselItems = []
                    carouselPoolItems = []
                    withAnimation {
                        self.home = nil
                        self.error = SourceError.message("NO_RESULTS")
                    }
                    clearTintIfNoCarousel()
                } else {
                    landedFullHome = true
                    withAnimation {
                        self.home = home
                    }
                    updateCarousel()
                }

                // update stored component types for skeleton
                // loading (never from an empty home: it would
                // erase the stored skeleton shape)
                if !home.components.isEmpty {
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
                }
            }
        } catch {
            // cancellation is not an error page: switching to
            // a listing mid-home-load used to land a
            // CancellationError over the listing (and wipe
            // the cached home) when the fetch honoured it
            if !Task.isCancelled, !(error is CancellationError),
               generation == homeLoadGeneration {
                if error is FirstPageTimeoutError, self.home != nil {
                    // a partial home already landed and is on
                    // screen: a timeout waiting for the full
                    // home must not wipe it into an error
                    // page. It stays marked partial, so
                    // returning home (or pull-to-refresh)
                    // refetches the full home
                    LogManager.logger.info(
                        "[Listing] home timeout, keeping partial home"
                    )
                } else {
                    self.home = nil
                    withAnimation {
                        self.error = error
                    }
                    clearTintIfNoCarousel()
                }
            }
        }
        // only the current load removes the sink: a stale
        // load finishing must not detach the newer load's
        if generation == homeLoadGeneration {
            await source.partialHomePublisher?.removeSink()
        }
        guard generation == homeLoadGeneration else { return }
        guard landedFullHome else {
            // cancelled, discarded, or failed: whatever
            // partial home is cached stays marked partial
            // (it is not the full home), and a cancelled
            // load leaves loading/hold as they are for the
            // onAppear initial-load resume / the incoming
            // page that owns them now
            homeFullyLoaded = false
            if !Task.isCancelled, headerListingSelection == 0 {
                // a real failure lands the error page;
                // don't leave the skeleton up behind it
                withAnimation {
                    loading = false
                }
            }
            return
        }

        withAnimation {
            if headerListingSelection == 0 {
                loading = false
            }
            homeFullyLoaded = true
        }
    }

    func loadListing(filters: [FilterValue]? = nil) async {
        // a (re)load with nothing on screen — first entry, a
        // switch/filter change (entries already cleared), or
        // the error page's retry — holds for the carousel pool
        // so carousel and grid appear together; a pull-to-
        // refresh with content up keeps showing it instead
        if showsCarousel, entries.isEmpty, listingHome == nil {
            listingContentHeldForCarousel = true
        }
        page = 1
        await loadEntries(initial: true, filters: filters)
    }

    func loadEntries(initial: Bool = false, filters: [FilterValue]? = nil) async {
        if initial {
            // invalidate any load-more still in flight from
            // before this (re)load, even of the same listing
            listingLoadGeneration += 1
            loadMoreFailureCount = 0
        }
        let generation = listingLoadGeneration
        // restored if a load-more fails, so it stays retryable
        let previousHasMore = hasMore
        guard let listing = currentListing
        else {
            // no listing to load: never leave the hold (or
            // the skeleton) up waiting for a pool walk that
            // will never start
            if initial {
                loading = false
                listingContentHeldForCarousel = false
            }
            return
        }
        // a load that started under another listing/filter
        // set must not land under the current one: the
        // initial load is not in loadListingTask, so a
        // switch/filter change cannot cancel it, and its
        // landing (or error) would otherwise overwrite the
        // new listing's entries, clear its hold, or start
        // its pool walk from the old listing's pages
        // explicit filters from the filter-change reload
        // win over the property: the caller captured the
        // onChange new value, while a struct captured
        // before the write still holds the old selection.
        // Other entries (switch, refresh, load-more) read
        // the binding, which is always the current value
        let loadFilters = filters ?? listingFilters
        func isCurrentLoad() -> Bool {
            // name too: a source can reuse one id across
            // subcategories, and those are different listings
            generation == listingLoadGeneration
                && currentListing?.id == listing.id
                && currentListing?.name == listing.name
                && listingFilters == loadFilters
        }
        // a cancelled load-more consumed hasMore/state
        // before fetching; restore them so paging stays
        // retryable — but only while this load is still
        // the current one, or the restore would overwrite
        // the incoming load's paging state
        func restoreLoadMorePagingAfterCancellation() {
            guard !initial, isCurrentLoad() else { return }
            hasMore = previousHasMore
            listingLoadState = hasMore ? .notLoading : .allLoaded
        }
        // an empty/failing load-more page: retryable a
        // bounded number of times, then paging stops
        // instead of the grid's bottom spacer refetching
        // the same page forever
        func registerLoadMoreFailure() {
            loadMoreFailureCount += 1
            if loadMoreFailureCount >= 3 {
                hasMore = false
                listingLoadState = .allLoaded
                LogManager.logger.info(
                    "[Listing] load-more stopped after"
                        + " \(loadMoreFailureCount) empty/failed attempts"
                        + " listing=\(listing.id)/\(listing.name)"
                        + " page=\(page)"
                )
            } else {
                hasMore = previousHasMore
                listingLoadState = hasMore ? .notLoading : .allLoaded
            }
        }
        LogManager.logger.info(
            "[Listing] load start initial=\(initial) source=\(source.key)"
                + " listing=\(listing.id)/\(listing.name) page=\(page)"
                + " filters=\(Self.describeFilters(loadFilters))"
                + " entriesOnScreen=\(entries.count)"
        )
        let loadQueueGeneration = browseQueueGeneration
        let loadNormalizedFilters = normalizedListingFilters(
            for: listing, selection: loadFilters
        )
        let loadCacheKey = listingCacheKey(
            listing: listing, filters: loadNormalizedFilters
        )
        do {
            listingLoadState = .loading

            // a listing/filter set already fetched this
            // session restores from cache with no source
            // request at all — the default (unfiltered)
            // combination included (glak 提速方案: 重置先出
            // 缓存, 后台再刷新第一页; it used to refetch
            // behind the previous filter's pool/backfill
            // queue, which is why reset was slower than
            // entering the listing fresh). Pull-to-refresh
            // drops the cache entry first, so it still
            // refetches in the foreground. Checked before
            // getListingHome: that call alone queued ahead
            // of the restore and delayed it for nothing
            if initial, !Task.isCancelled, isCurrentLoad(),
               let cached = listingEntriesCache[loadCacheKey],
               !cached.isEmpty {
                LogManager.logger.info(
                    "[Listing] cache restore entries=\(cached.count) key=\(loadCacheKey)"
                )
                hasMore = listingEntriesHasMoreCache[loadCacheKey] ?? false
                listingLoadState = hasMore ? .notLoading : .allLoaded
                page = 2
                loading = false
                withAnimation(.easeInOut(duration: 0.2)) {
                    listingHome = nil
                    entries = cached
                }
                consumeFallbackIfCurrent()
                startListingCarouselPool(listing: listing, selection: loadFilters)
                if loadNormalizedFilters.isEmpty {
                    refreshDefaultFirstPageInBackground(
                        listing: listing,
                        selection: loadFilters,
                        cacheKey: loadCacheKey,
                        cachedCount: cached.count,
                        queueGeneration: loadQueueGeneration
                    )
                }
                return
            }

            // Try to get Home-like layout first. With listing
            // filters applied there is no Home-like layout to
            // filter, so go straight to the filtered grid
            if initial && normalizedListingFilters(for: listing, selection: loadFilters).isEmpty {
                // an empty Home-like layout is the same
                // transient empty answer in another shape:
                // landing it shows a blank page with no
                // retry, so fall through to the plain
                // listing (cache, then fetch with retries)
                if let home = try await runQueued(
                    priority: BrowseRequestQueue.Priority.firstPage,
                    generation: loadQueueGeneration,
                    label: "listing home"
                ) { try await source.getListingHome(listing: listing) },
                   !home.components.isEmpty {
                    guard !Task.isCancelled, isCurrentLoad() else { return }
                    // Source provides custom Home-like layout for this
                    // listing. The selection already flipped when the
                    // switch started; only the layout lands here, in
                    // the same short fade as a regular swap.
                    consumeFallbackIfCurrent()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        listingHome = home
                        entries = []
                        loading = false
                    }
                    // the listing carousel pool comes from the
                    // listing's own first 100, fetched behind
                    // the Home-like layout
                    startListingCarouselPool(listing: listing, selection: loadFilters)

                    listingLoadState = .allLoaded
                    return
                } else {
                    // No custom layout, use default pagination; any old
                    // listingHome is cleared when the results land below
                }
            } else if listingHome != nil,
                      !initial || normalizedListingFilters(for: listing, selection: loadFilters).isEmpty {
                // If we have a listing home (Home-like layout), we shouldn't paginate
                // This prevents loading more when scrolling in Home-like view.
                // An initial load WITH filters falls through instead:
                // the layout on screen is the unfiltered one, and
                // returning here would leave it up under the
                // filtered menu with only the pool walk filtered
                listingLoadState = .allLoaded
                if initial {
                    // the layout is already up; the pool walk is
                    // what releases a held page, so it must run
                    // even on this path
                    startListingCarouselPool(listing: listing, selection: loadFilters)
                }
                return
            }

            // the getListingHome await above can outlive a
            // switch/filter change (cancellation is not
            // always honoured): a stale load must not fetch
            // or start a pool for a combination that is no
            // longer showing
            guard !Task.isCancelled, isCurrentLoad() else { return }

            // start loading listing items. While this is in flight the
            // screen holds either the incoming listing's skeleton (on
            // a switch) or the current content (on a reload); the
            // results land in one step below.
            let fetchPage = page
            let resultTask = Task {
                try await fetchListingPage(
                    listing: listing, page: fetchPage, selection: loadFilters,
                    priority: initial
                        ? BrowseRequestQueue.Priority.firstPage
                        : BrowseRequestQueue.Priority.page,
                    queueGeneration: loadQueueGeneration
                )
            }

            hasMore = false

            // load new results
            var result = try await resultTask.value
            // true when the result below is the fallback
            // snapshot rather than this combination's own
            // page: it must not be written into this
            // combination's entries cache or seed/cache
            // its carousel pool
            var landedFallback = false
            // an empty first page right after a filter change
            // is usually transient (the source queue was still
            // draining the previous filter's pool pages and
            // answered with an empty page): retry before
            // landing an empty grid, which reads as a blank
            // page with no loading and no explanation (glak)
            // an empty page claiming a next page is the
            // same transient answer, not a real first page
            if result.entries.isEmpty, initial || result.hasNextPage {
                // short backoff: the empty answer can follow
                // the pool/detail flood, but a genuinely empty
                // listing must not sit through 7s of sleeps
                // plus three fetches before 无结果 shows. A load-more
                // empty page claiming a next page is the same
                // transient answer; landing it would advance
                // past a page never shown
                // with a cache/fallback to land, retrying
                // only holds the skeleton (and the next tap,
                // e.g. 重置, behind it) for ~4s over an
                // answer the source gives deterministically
                // (韩漫·汉化 今年 search is always empty):
                // land the fallback now, retry only when
                // there is nothing to show
                // a stale/cancelled load must not consume
                // the fallback: the reload that superseded
                // it may still need the same snapshot
                let hasFallback = initial
                    && !Task.isCancelled
                    && isCurrentLoad()
                    && (!(listingEntriesCache[loadCacheKey]?.isEmpty ?? true)
                        || (fallbackSwitchGeneration == listingSwitchGeneration
                            && fallbackListingId == listing.id
                            && fallbackListingName == listing.name
                            && !fallbackEntries.isEmpty))
                // log the decision actually taken: with a
                // cache/fallback to land no retry runs, and
                // claiming "retrying" here sent debugging
                // after fetches that never happened
                LogManager.logger.info(
                    "[Listing] empty page listing=\(listing.id)/\(listing.name)"
                        + " page=\(page) hasNext=\(result.hasNextPage)"
                        + " filters=\(Self.describeFilters(loadFilters))"
                        + (hasFallback
                            ? " landing cache/fallback without retry"
                            : Task.isCancelled || !isCurrentLoad()
                                ? " stale/cancelled, no retry"
                                : " retrying up to 3 times")
                )
                var retryAttempts = 0
                for delay in (hasFallback ? [] : [0.5, 1, 2]) as [Double] {
                    if Task.isCancelled || !isCurrentLoad() { break }
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if Task.isCancelled || !isCurrentLoad() { break }
                    retryAttempts += 1
                    if let retry = try? await fetchListingPage(
                        listing: listing, page: page, selection: loadFilters,
                        priority: initial
                            ? BrowseRequestQueue.Priority.firstPage
                            : BrowseRequestQueue.Priority.page,
                        queueGeneration: loadQueueGeneration
                    ),
                       !retry.entries.isEmpty {
                        result = retry
                        break
                    }
                }
                // an earlier visit this session may have
                // cached this combination: restore it instead
                // of landing the empty page
                if initial, result.entries.isEmpty,
                   let cached = listingEntriesCache[loadCacheKey],
                   !cached.isEmpty {
                    result = AidokuRunner.MangaPageResult(
                        entries: cached,
                        hasNextPage: listingEntriesHasMoreCache[loadCacheKey] ?? false
                    )
                }
                // still empty and no cache for this exact
                // combination (e.g. the source was just
                // updated in place, preserving 本月, so the
                // default was never fetched this session):
                // restore what this same listing showed
                // before the reload cleared it, rather than
                // landing 无结果 over a listing with content
                if initial, result.entries.isEmpty {
                    LogManager.logger.info(
                        "[Listing] still empty retryAttempts=\(retryAttempts)"
                            + " listing=\(listing.id)/\(listing.name)"
                            + " cache=\(listingEntriesCache[loadCacheKey]?.count ?? 0)"
                            + " fallback=\(fallbackEntries.count)"
                            + " fallbackListing=\(fallbackListingId)/\(fallbackListingName)"
                    )
                }
                if initial, result.entries.isEmpty,
                   !Task.isCancelled, isCurrentLoad(),
                   fallbackSwitchGeneration == listingSwitchGeneration,
                   fallbackListingId == listing.id,
                   fallbackListingName == listing.name,
                   !fallbackEntries.isEmpty {
                    result = AidokuRunner.MangaPageResult(
                        entries: fallbackEntries,
                        hasNextPage: false
                    )
                    landedFallback = true
                    // one-time: consumed by this landing,
                    // never restored again by a later load
                    clearFallbackEntries()
                }
            }

            guard !Task.isCancelled, isCurrentLoad() else {
                LogManager.logger.info(
                    "[Listing] stale load discarded listing=\(listing.id)/\(listing.name)"
                        + " cancelled=\(Task.isCancelled)"
                        + " current=\(currentListing?.id ?? "none")/\(currentListing?.name ?? "none")"
                        + " currentFilters=\(Self.describeFilters(listingFilters))"
                )
                if Task.isCancelled {
                    restoreLoadMorePagingAfterCancellation()
                }
                return
            }
            LogManager.logger.info(
                "[Listing] landing entries=\(result.entries.count)"
                    + " hasNext=\(result.hasNextPage) initial=\(initial)"
                    + " listing=\(listing.id)/\(listing.name)"
            )

            // a load-more that started before a listing switch must not
            // land: its page bump would skip a page of the new listing
            guard initial || !listingSwitchInFlight else { return }

            if !initial, result.entries.isEmpty, result.hasNextPage {
                // still empty after the retries: keep the
                // page unadvanced instead of skipping it,
                // and let the grid's bottom spacer retry —
                // but only up to the failure cap, after
                // which paging stops rather than refetching
                // this page forever
                registerLoadMoreFailure()
                return
            }

            guard !Task.isCancelled, isCurrentLoad() else {
                if Task.isCancelled {
                    restoreLoadMorePagingAfterCancellation()
                }
                return
            }
            if !initial {
                // a load-more that lands clears the
                // consecutive empty/failed count
                loadMoreFailureCount = 0
            }

            // paging state only advances once the result is
            // really landing: advancing before the bookmark
            // await let a load that went stale in between
            // skip a page the grid never showed
            hasMore = result.hasNextPage
            listingLoadState = hasMore ? .notLoading : .allLoaded
            page += 1
            loading = false

            if initial {
                // the one-step swap: the new entries land in a single
                // short fade. The selection already flipped when the
                // switch started, so what appears is only ever the new
                // listing's own content.
                // de-duplicated by key: a source page that
                // repeats a manga would otherwise give the
                // grid two rows with one identity
                var seen: Set<String> = []
                let deduped = result.entries.filter {
                    seen.insert($0.key).inserted
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    listingHome = nil
                    entries = deduped
                }
                if landedFallback {
                    // the fallback is the previous
                    // combination's entries, not this one's:
                    // writing it into this combination's
                    // entries cache (or seeding/caching a
                    // carousel pool from it) would poison
                    // both for the rest of the session.
                    // Reveal the grid alone instead of
                    // holding it for a pool walk seeded
                    // with entries that are not this
                    // listing/filter set's first pages
                    withAnimation(.easeInOut(duration: 0.2)) {
                        listingContentHeldForCarousel = false
                    }
                    clearTintIfNoCarousel()
                } else {
                    // a real result landing consumes any
                    // fallback snapshot for this reload
                    consumeFallbackIfCurrent()
                    if deduped.isEmpty {
                        // empty first screen: never seed a
                        // carousel pool from it. The walk
                        // would start past page 1 (page has
                        // already advanced), fetch later
                        // pages, and cache that as the
                        // listing's first-100 pool — poisoning
                        // every later entry with a pool
                        // missing its first page, drawn over
                        // a NO_RESULTS grid that shows no
                        // carousel at all. Reveal the empty
                        // result alone and clear the tint;
                        // a pool cached from an earlier,
                        // non-empty entry is left untouched
                        cancelListingCarouselWork(clearItems: true)
                        withAnimation(.easeInOut(duration: 0.2)) {
                            listingContentHeldForCarousel = false
                        }
                        clearTintIfNoCarousel()
                    } else {
                        listingEntriesCache[loadCacheKey] = deduped
                        listingEntriesHasMoreCache[loadCacheKey] = hasMore
                        startListingCarouselPool(listing: listing, selection: loadFilters)
                    }
                }
            } else {
                // append only what is not already on screen:
                // pages overlap when new entries push the
                // listing down between fetches, and the
                // repeated tail used to show twice (with a
                // duplicate grid identity)
                var seen = Set(entries.map { $0.key })
                let appended = result.entries.filter {
                    seen.insert($0.key).inserted
                }
                withAnimation(.easeIn(duration: 0.2)) {
                    entries += appended
                }
            }
            // bookmark icons load after the entries land:
            // the per-entry library lookup used to sit on
            // the critical path to revealing the grid
            let landedEntries = result.entries
            Task {
                let bookmarkedKeys: [String] = await CoreDataManager.shared.container.performBackgroundTask { context in
                    var keys: [String] = []
                    for manga in landedEntries where CoreDataManager.shared.hasLibraryManga(
                        mangaId: manga.identifier,
                        context: context
                    ) {
                        keys.append(manga.key)
                    }
                    return keys
                }
                // a switch/filter change while this ran
                // makes these keys the old listing's: unioning
                // them badges same-key entries of the new
                // listing (keys are only unique per source)
                guard isCurrentLoad() else { return }
                bookmarkedItems.formUnion(bookmarkedKeys)
            }
        } catch is CancellationError {
            // dropped from the app-side queue by a switch /
            // filter change, or the task itself cancelled.
            // A superseded load's incoming replacement owns
            // the page; a load-more cancelled while still
            // current (disappear, queue clear) must hand
            // back the paging state it consumed, or
            // hasMore=false/.loading blocks paging for good.
            // Cancellation is not a failure: it does not
            // count toward the load-more failure cap
            restoreLoadMorePagingAfterCancellation()
            return
        } catch {
            // a stale load's error is not the current
            // listing's: it must not clear the new listing's
            // hold or replace it with the error page. A
            // load-more whose task was cancelled but whose
            // fetch threw something else still restores
            // its paging state when it is current
            guard !Task.isCancelled, isCurrentLoad() else {
                if Task.isCancelled {
                    restoreLoadMorePagingAfterCancellation()
                }
                return
            }

            loading = false
            if initial {
                // the error page replaces the held content;
                // never leave the hold stuck behind it
                listingContentHeldForCarousel = false
                hasMore = false
                listingLoadState = .notLoading
                // the selection already flipped when the switch
                // started, so the error view's retry targets the
                // right listing
                withAnimation {
                    self.error = error
                }
                clearTintIfNoCarousel()
            } else {
                // load-more failed: keep the entries on screen
                // (no full-page error) and restore the paging
                // state the fetch consumed — hasMore was set
                // false and the state left at .loading above,
                // which together blocked every retry. The page
                // never advanced, so the next scroll trigger
                // refetches the same page — up to the failure
                // cap, after which paging stops instead of
                // the bottom spacer refetching it forever
                registerLoadMoreFailure()
            }
        }
    }

    // MARK: Carousel work cancellation / tint / resume

    private func cancelHomeCarouselDetail() {
        carouselDetailTask?.cancel()
        carouselDetailTask = nil
        carouselDetailGeneration += 1
        carouselDetailInFlightKeys = []
        carouselDetailInFlightFingerprint = nil
    }

    private func cancelListingCarouselWork(clearItems: Bool = false) {
        listingCarouselTask?.cancel()
        listingCarouselTask = nil
        listingCarouselDetailTask?.cancel()
        listingCarouselDetailTask = nil
        listingCarouselPoolGeneration += 1
        listingCarouselPoolRunning = false
        listingCarouselDetailGeneration += 1
        listingCarouselDetailInFlightKeys = []
        listingCarouselDetailInFlightKey = nil
        if clearItems {
            listingCarouselItems = []
            listingCarouselPool = []
            listingCarouselKey = ""
            listingCarouselPoolComplete = false
            listingCarouselPoolSettled = false
            listingCarouselFailedCoverKeys = []
            listingCarouselDetailedKeys = []
        }
    }

    /// A page with no carousel carries no tint: clear whatever
    /// the previous listing/home left behind instead of
    /// keeping its color under a carousel-less page. Judged
    /// by the carousel actually on screen, not by items
    /// merely existing: an error page, a NO_RESULTS page,
    /// and an empty home all replace the carousel in the
    /// hierarchy while its items still exist, and the old
    /// check kept the previous cover's tint under them.
    /// The carousel re-reports its tint on appear, so
    /// clearing here never strands a returning carousel
    private func clearTintIfNoCarousel() {
        guard showsCarousel else { return }
        let hasVisibleCarousel: Bool
        if error != nil {
            hasVisibleCarousel = false
        } else if source.features.providesHome && listingSelection == 0 {
            hasVisibleCarousel = home != nil && !carouselItems.isEmpty
        } else {
            hasVisibleCarousel = (listingHome != nil || !entries.isEmpty)
                && !listingCarouselItems.isEmpty
        }
        if !hasVisibleCarousel {
            onTintChange?(nil, true)
        }
    }

    /// onDisappear cancels carousel work; returning resumes
    /// exactly what was suspended: a pool walk restarts (an
    /// incomplete pool was never cached), a settled draw only
    /// resumes its missing detail backfill
    private func resumeCarouselWorkAfterAppear() {
        guard showsCarousel, hasLoaded else { return }
        if suspendedHomeCarouselDetail {
            suspendedHomeCarouselDetail = false
            if listingSelection == 0 {
                backfillCarouselDetails(fingerprint: carouselFingerprint)
            }
        }
        if suspendedListingCarousel {
            suspendedListingCarousel = false
            guard !source.features.providesHome || listingSelection != 0,
                  let listing = currentListing
            else { return }
            if listingCarouselPoolSettled, !listingCarouselItems.isEmpty {
                backfillListingCarouselDetails(key: listingCarouselKey)
            } else if !loading {
                // walk was cancelled mid-flight, or settled
                // incomplete with no carousel drawn: (re)fetch
                // the pool. While the listing's own first fetch
                // is still in flight (disappeared before it
                // landed) that fetch starts the pool when it
                // lands; starting here too would fetch the same
                // pages twice on the source queue and could
                // reveal the carousel over a still-empty grid
                startListingCarouselPool(listing: listing, selection: listingFilters)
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
        // the home carousel only; listings have their own
        // (startListingCarouselPool) and must not redraw this.
        // While a listing is showing the redraw (and its
        // detail backfill) is deferred to the switch back
        // home, so it never occupies the source queue ahead
        // of the listing's own pool walk / grid pages
        guard showsCarousel, source.features.providesHome,
              listingSelection == 0 else { return }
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
        carouselDetailedKeys = []
        carouselItems = Array(carouselPoolItems.shuffled().prefix(8))
        // a genuine redraw restarts at the first cover; the
        // cover-failure swap below does not bump this
        carouselResetID += 1
        clearTintIfNoCarousel()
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
        // home carousel only, and only while home is showing
        // (see updateCarousel); returning home resumes it
        guard listingSelection == 0 else { return }
        // only what's still missing: resuming after a cancel
        // (switch away and back, disappear and return) must
        // not refetch details that already landed, and a
        // resume while the same fetch is in flight is a no-op
        let items = carouselItems.filter {
            !carouselDetailedKeys.contains($0.key)
        }
        guard !items.isEmpty else { return }
        if carouselDetailInFlightFingerprint == fingerprint {
            // a fetch for this draw is already running: a
            // cover-failure swap landing meanwhile must not
            // cancel it and refetch every undetailed item
            // (duplicate calls on the source queue). The
            // running fetch chains into a follow-up for
            // whatever is still missing when it finishes
            return
        }
        carouselDetailTask?.cancel()
        carouselDetailGeneration += 1
        let generation = carouselDetailGeneration
        let queueGeneration = browseQueueGeneration
        carouselDetailInFlightKeys = Set(items.map { $0.key })
        carouselDetailInFlightFingerprint = fingerprint
        let source = source
        carouselDetailTask = Task {
            defer {
                if carouselDetailGeneration == generation {
                    carouselDetailInFlightKeys = []
                    carouselDetailInFlightFingerprint = nil
                }
            }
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
            await Self.prefetchCarouselCovers(
                source: source, items: items,
                queue: browseQueue, queueGeneration: queueGeneration
            )
            // details last (glak 提速方案): give the grid /
            // carousel covers a window to build their
            // requests first, then fetch at the queue's
            // lowest priority, one at a time; a switch
            // drops whatever is still queued unsubmitted
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            for item in items {
                if Task.isCancelled { return }
                let fetched = try? await runQueued(
                    priority: BrowseRequestQueue.Priority.detail,
                    generation: queueGeneration,
                    label: "carousel detail"
                ) {
                    try await source.getMangaUpdate(
                        manga: item,
                        needsDetails: true,
                        needsChapters: false
                    )
                }
                if Task.isCancelled { return }
                guard carouselDetailGeneration == generation,
                      carouselFingerprint == fingerprint,
                      let index = carouselItems.firstIndex(where: { $0.key == item.key })
                else { continue }
                // attempted either way: a failed detail keeps
                // the title-only item and isn't retried on
                // every resume
                carouselDetailedKeys.insert(item.key)
                guard let fetched else { continue }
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
            // pick up anything swapped in while this fetch
            // ran (see the in-flight guard above)
            if carouselDetailGeneration == generation,
               carouselItems.contains(where: {
                   !carouselDetailedKeys.contains($0.key)
               }) {
                carouselDetailInFlightKeys = []
                carouselDetailInFlightFingerprint = nil
                backfillCarouselDetails(fingerprint: fingerprint)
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
        items: [AidokuRunner.Manga],
        queue: BrowseRequestQueue,
        queueGeneration: Int
    ) async {
        var pending: [(cover: String, request: ImageRequest)] = []
        for item in items {
            if Task.isCancelled { return }
            guard let cover = item.cover, !cover.isEmpty,
                  let url = URL(string: cover)
            else { continue }
            // already in the memory cache the cover view reads:
            // nothing to request
            if CoverImageMemoryCache.shared.image(for: cover, sourceKey: source.key, downsampleWidth: 500) != nil {
                continue
            }
            let urlRequest: URLRequest
            if let fileUrl = url.toAidokuFileUrl() {
                urlRequest = URLRequest(url: fileUrl)
            } else if url.isFileURL {
                urlRequest = URLRequest(url: url)
            } else {
                // cover priority: ahead of pool pages and
                // detail backfill, behind the first page.
                // Dropped by a switch = skip this cover; the
                // incoming page builds its own requests
                let built: URLRequest
                do {
                    built = try await Self.runQueued(
                        queue: queue,
                        priority: BrowseRequestQueue.Priority.cover,
                        generation: queueGeneration,
                        label: "carousel cover request",
                        operation: {
                            await source.getModifiedImageRequest(url: url, context: nil)
                        }
                    )
                } catch {
                    continue
                }
                urlRequest = built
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
                        sourceKey: source.key,
                        downsampleWidth: 500
                    )
                    CoverAspectCache.shared.record(url: cover, sourceKey: source.key, size: image.size)
                }
            }
        }
    }


    // MARK: Listing filters + listing carousel (glak)

    /// Ranking listings （日排行/周排行/月排行/排行榜…) are
    /// already ordered by the source; the search filters
    /// (sort above all) do not take effect on them — wnacg
    /// keeps its ranking interface and ignores the sort.
    /// Showing buttons that change nothing is worse than
    /// showing none (glak), so the browse top bar hides the
    /// filter buttons on these listings and the request
    /// below never carries a selection made elsewhere into
    /// them. The selection itself is kept, so returning to
    /// a category restores it. Name/id based: the protocol
    /// has no "filters don't apply here" flag to read
    static func isRankingListing(_ listing: AidokuRunner.Listing) -> Bool {
        let name = listing.name
        if name.contains("排行") || name.contains("榜单")
            || name.contains("ランキング") {
            return true
        }
        let loweredName = name.lowercased()
        let loweredId = listing.id.lowercased()
        return loweredName.contains("ranking")
            || loweredId.contains("ranking")
    }

    /// Filters as they apply to the current listing: none
    /// on a ranking listing (see isRankingListing)
    private var effectiveListingFilters: [FilterValue] {
        guard let listing = currentListing else { return listingFilters }
        return normalizedListingFilters(for: listing, selection: listingFilters)
    }

    /// The selection with default-valued entries removed:
    /// the buttons write no entry for a default, but a
    /// selection carried in from elsewhere (preserved
    /// across a source rebuild, pruned against refreshed
    /// definitions) can still carry one explicitly. Left
    /// in, "sort = 最新 (the default)" keys and fetches as
    /// a different combination from "no filters", misses
    /// the entries cache, and refetches into the empty
    /// page; normalized, both are the plain listing.
    /// Duplicate ids collapse to the first entry, the one
    /// the menu shows (the buttons replace in place, so a
    /// duplicate tail is a ghost, not the selection).
    /// Once a definition is known — including an empty
    /// one, a source that defines no filters at all —
    /// entries it cannot account for (unknown id, changed
    /// type, vanished option) drop here too, so the
    /// request never sends a ghost the bar cannot show or
    /// clear while waiting for the prune reload. With no
    /// definition cached yet there is nothing to judge
    /// against, and the selection passes through; the
    /// definition landing prunes and reloads then.
    /// `selection` is explicit so a load fetches and keys
    /// by the filters it started with, never by whatever
    /// the user picked while it was in flight
    private func normalizedListingFilters(
        for listing: AidokuRunner.Listing,
        selection: [FilterValue]
    ) -> [FilterValue] {
        if Self.isRankingListing(listing) { return [] }
        var seenIds = Set<String>()
        let deduped = selection.filter { seenIds.insert($0.id).inserted }
        guard let definitions = SearchFilterCache.cached(for: source) else {
            return deduped
        }
        return FilterHeaderView.prunedFilters(deduped, against: definitions, scene: .listing)
    }

    /// One page of the current listing, filters applied.
    ///
    /// The source protocol has no listing+filters call:
    /// getMangaList(listing:page:) takes no filters, and
    /// filters only exist on getSearchMangaList. A filtered
    /// listing therefore goes through search ONLY when the
    /// listing's scope can be expressed exactly as a filter
    /// value synthesized from the definitions (see
    /// listingScopeConstraint). No exact scope, no search:
    /// the plain listing is returned and the filters simply
    /// do not take effect on this listing. Wrong-scope
    /// (site-wide) results are never an acceptable fallback.
    /// Alongside the synthesized constraint, an
    /// `aidoku.listing` select marker carrying the listing
    /// id is always sent (source authoring rule): a source
    /// that recognizes it can lock the filters to exactly
    /// this listing; a source that ignores it is still
    /// scoped by the name-matched constraint. The
    /// synthesized constraint also wins over a user
    /// selection on the same filter, so picking another
    /// subclass/sort in the buttons cannot escape the
    /// listing the user is standing in; the remaining
    /// filters apply inside that scope. The filter bar
    /// mirrors this: it receives the same constraint as
    /// its lockedFilterValue, so that filter's menu shows
    /// the locked value checked and disabled instead of a
    /// selection this request would override.
    /// Filter values as one loggable string (id=value pairs)
    static func describeFilters(_ filters: [FilterValue]) -> String {
        if filters.isEmpty { return "[]" }
        return "[" + filters.map { filter in
            switch filter {
                case let .sort(value): return "sort=\(value)"
                case let .select(id, value): return "\(id)=\(value)"
                case let .multiselect(id, included, excluded):
                    return "\(id)=+\(included)/-\(excluded)"
                case let .check(id, value): return "\(id)=\(value)"
                case let .text(id, value): return "\(id)=\(value)"
                case let .range(id, fromValue, toValue):
                    return "\(id)=\(fromValue ?? 0)..\(toValue ?? 0)"
                default: return "\(filter.id)=?"
            }
        }.joined(separator: ", ") + "]"
    }

    private func fetchListingPage(
        listing: AidokuRunner.Listing,
        page: Int,
        selection: [FilterValue],
        priority: Int,
        queueGeneration: Int
    ) async throws -> AidokuRunner.MangaPageResult {
        // ranking listings never carry filters, even a
        // selection kept from another listing; a selection
        // that is only defaults is the plain listing too.
        // The selection is the caller's captured one: reading
        // the live property here sent the newest pick with
        // the outgoing listing when a load outlived a switch
        let activeFilters = normalizedListingFilters(for: listing, selection: selection)
        // diagnostic log (glak): every listing request with
        // its exact parameters and the source's answer, so
        // an empty page can be told apart from a wrong
        // request in the exported log file
        let requestDescription = "source=\(source.key) v\(source.version)"
            + " listing=\(listing.id)/\(listing.name) page=\(page)"
            + " selection=\(Self.describeFilters(selection))"
            + " active=\(Self.describeFilters(activeFilters))"
        guard !activeFilters.isEmpty
        else {
            LogManager.logger.info("[Listing] request plain \(requestDescription)")
            do {
                let result = try await runQueued(
                    priority: priority,
                    generation: queueGeneration,
                    label: "listing page \(page)"
                ) { try await source.getMangaList(listing: listing, page: page) }
                LogManager.logger.info(
                    "[Listing] result plain entries=\(result.entries.count)"
                        + " hasNext=\(result.hasNextPage) \(requestDescription)"
                )
                return result
            } catch {
                LogManager.logger.error(
                    "[Listing] error plain \(error) \(requestDescription)"
                )
                throw error
            }
        }
        // the marker is the authoritative scope (source
        // authoring rule: a source must recognize it and lock
        // filters to this listing); the name-matched constraint
        // rides along when one exists, for sources that scope
        // by filter value. Without either, results would be
        // site-wide — but the marker is always sent, so a
        // rule-abiding source never returns those
        let constraint = SearchFilterCache.cached(for: source).flatMap {
            Self.listingScopeConstraint(definitions: $0, listingName: listing.name)
        }
        let marker = FilterValue.select(id: "aidoku.listing", value: listing.id)
        let filters = (constraint.map { [$0] } ?? [])
            + activeFilters.filter {
                $0.id != constraint?.id && $0.id != marker.id
            }
            + [marker]
        LogManager.logger.info(
            "[Listing] request search filters=\(Self.describeFilters(filters))"
                + " constraint=\(constraint.map { Self.describeFilters([$0]) } ?? "none")"
                + " \(requestDescription)"
        )
        do {
            let result = try await runQueued(
                priority: priority,
                generation: queueGeneration,
                label: "listing search page \(page)"
            ) {
                try await source.getSearchMangaList(
                    query: nil,
                    page: page,
                    filters: filters
                )
            }
            LogManager.logger.info(
                "[Listing] result search entries=\(result.entries.count)"
                    + " hasNext=\(result.hasNextPage) \(requestDescription)"
            )
            return result
        } catch {
            LogManager.logger.error(
                "[Listing] error search \(error) \(requestDescription)"
            )
            throw error
        }
    }

    /// The filter value that pins search results to exactly
    /// this listing, or nil when that cannot be proven from
    /// the definitions. Cases, all exact-name only:
    /// - "大类·子类": a select/multiselect titled 大类 with a
    ///   子类 option. If such a filter exists but has no 子类
    ///   option, nil — never fall through to a same-named
    ///   option elsewhere, which would scope to something
    ///   else. Duplicate titled filters are ambiguous: nil.
    /// - plain name matching a filter title: its 全部/All
    ///   option (the whole category).
    /// - plain name matching an option (incl. a sort option,
    ///   e.g. 日排行 in the sort filter): that option, but
    ///   only when exactly one filter in the whole set has
    ///   it; two matches could mean two different scopes.
    /// Anything else (更新 vs a sort option named 最新, a
    /// ranking with no matching option, no definitions):
    /// nil, and the caller keeps the plain listing.
    static func listingScopeConstraint(
        definitions: [AidokuRunner.Filter],
        listingName: String
    ) -> FilterValue? {
        guard !definitions.isEmpty else { return nil }
        let name = listingName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }

        func options(of filter: AidokuRunner.Filter) -> [String]? {
            switch filter.value {
                case let .select(selectFilter):
                    return selectFilter.options
                case let .multiselect(multiSelectFilter):
                    return multiSelectFilter.options
                case let .sort(_, sortOptions, _):
                    return sortOptions
                default:
                    return nil
            }
        }
        func value(filter: AidokuRunner.Filter, option: String) -> FilterValue? {
            switch filter.value {
                case let .select(selectFilter):
                    guard let index = selectFilter.options.firstIndex(of: option)
                    else { return nil }
                    return .select(
                        id: filter.id,
                        value: selectFilter.ids?[safe: index] ?? option
                    )
                case let .multiselect(multiSelectFilter):
                    guard let index = multiSelectFilter.options.firstIndex(of: option)
                    else { return nil }
                    return .multiselect(
                        id: filter.id,
                        included: [multiSelectFilter.ids?[safe: index] ?? option],
                        excluded: []
                    )
                case let .sort(_, sortOptions, _):
                    guard let index = sortOptions.firstIndex(of: option)
                    else { return nil }
                    return .sort(.init(id: filter.id, index: index, ascending: false))
                default:
                    return nil
            }
        }
        func titled(_ title: String) -> [AidokuRunner.Filter] {
            definitions.filter {
                ($0.title ?? "").trimmingCharacters(in: .whitespaces) == title
                    || $0.id == title
            }
        }

        if let separator = name.firstIndex(of: "·") {
            let category = String(name[..<separator])
                .trimmingCharacters(in: .whitespaces)
            let subclass = String(name[name.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
            let matches = titled(category).filter { options(of: $0) != nil }
            guard matches.count == 1, let filter = matches.first else { return nil }
            // exact category filter found: only its subclass
            // option scopes correctly; missing option = nil
            return value(filter: filter, option: subclass)
        }

        let titledMatches = titled(name).filter { options(of: $0) != nil }
        if titledMatches.count == 1, let filter = titledMatches.first {
            for allOption in ["全部", "All", "all"] {
                if let constraint = value(filter: filter, option: allOption) {
                    return constraint
                }
            }
            // titled category without an "all" option cannot
            // be expressed; do not guess a subclass
            return nil
        }
        guard titledMatches.isEmpty else { return nil }

        var optionMatches: [FilterValue] = []
        for filter in definitions {
            if let constraint = value(filter: filter, option: name) {
                optionMatches.append(constraint)
            }
        }
        return optionMatches.count == 1 ? optionMatches.first : nil
    }

    private func listingCarouselPoolKey() -> String {
        listingCacheKey(listing: currentListing, filters: effectiveListingFilters)
    }

    /// Cache identity of one listing/filter combination.
    /// Filters sort by id: the same set toggled back in a
    /// different order is the same combination and must
    /// hit the same cache entry, not refetch. The listing
    /// name rides along with its id (a source can reuse an
    /// id across subcategories), and the source version
    /// keeps a just-updated source from restoring the old
    /// version's entries or pool
    private func listingCacheKey(
        listing: AidokuRunner.Listing?,
        filters: [FilterValue]
    ) -> String {
        let filterKey = filters
            .sorted { $0.id < $1.id }
            .map { value in
                // multiselect option order is not part of
                // the combination: the same set toggled back
                // in a different order must hit this entry,
                // not refetch into the empty page
                if case let .multiselect(_, included, excluded) = value {
                    return "\(value.id)=+\(included.sorted().joined(separator: ","))"
                        + "-\(excluded.sorted().joined(separator: ","))"
                }
                return "\(value.id)=\(value)"
            }
            .joined(separator: "&")
        return "\(source.key)@\(source.version)|\(listing?.id ?? "")|\(listing?.name ?? "")|\(filterKey)"
    }

    /// Tops the listing carousel pool up to the listing's
    /// first 100 entries (filters applied) while the
    /// listing content is held back, and only then draws
    /// the carousel and reveals the grid with it
    /// — same as the home carousel, no provisional draw that
    /// gets replaced once the pool completes (glak). Seeded
    /// with the entries already on screen so only the
    /// missing pages are requested, one page at a time
    /// through the app-side queue at pool priority, so a
    /// switch drops the unsubmitted pages instead of
    /// leaving them queued inside the source.
    /// A pool fetched earlier this session draws immediately.
    /// A listing/filter switch cancels the fetch, and
    /// results only land if the key is still current.
    private func startListingCarouselPool(listing: AidokuRunner.Listing, selection: [FilterValue]) {
        guard showsCarousel else { return }
        // keyed by the listing/selection this walk belongs
        // to, not by whatever is current when it starts:
        // a stale start must not cache its pool under the
        // incoming listing's key
        let key = listingCacheKey(
            listing: listing,
            filters: normalizedListingFilters(for: listing, selection: selection)
        )
        if key == listingCarouselKey, !listingCarouselItems.isEmpty,
           listingCarouselPools[key] != nil {
            // already settled from the cached pool; only a
            // cancelled detail backfill may need resuming.
            // Same reveal animation as a walk that just
            // settled, so carousel and grid always arrive in
            // one pass, however the pool completed
            withAnimation(.easeInOut(duration: 0.2)) {
                listingContentHeldForCarousel = false
            }
            backfillListingCarouselDetails(key: key)
            return
        }
        // pull-to-refresh of the same listing keeps the old
        // carousel up with the old grid until the new pool
        // draws; entering a listing (held, items cleared by
        // the switch) starts from nothing
        let keptItems = key == listingCarouselKey && !listingContentHeldForCarousel
            ? listingCarouselItems : []
        cancelListingCarouselWork()
        let generation = listingCarouselPoolGeneration
        listingCarouselKey = key
        listingCarouselItems = keptItems
        listingCarouselPool = []
        listingCarouselPoolComplete = false
        listingCarouselPoolSettled = false
        listingCarouselFailedCoverKeys = []
        listingCarouselDetailedKeys = []

        if let cached = listingCarouselPools[key] {
            listingCarouselPool = cached
            listingCarouselPoolComplete = true
            listingCarouselPoolSettled = true
            withAnimation(.easeInOut(duration: 0.2)) {
                drawListingCarousel()
                listingContentHeldForCarousel = false
            }
            clearTintIfNoCarousel()
            return
        }
        // no carousel until the pool completes: no tint either
        // (a kept refresh carousel keeps its tint)
        if keptItems.isEmpty {
            clearTintIfNoCarousel()
        }

        let seed = entries
        let startPage = max(page, 1)
        if seed.isEmpty, listingHome == nil, startPage > 1 {
            // an empty first page already landed and page
            // advanced past it: walking from here would
            // build (and cache) a first-100 pool missing
            // page 1. Settle incomplete instead; the empty
            // result reveals alone, nothing is cached
            listingCarouselPoolSettled = true
            withAnimation(.easeInOut(duration: 0.2)) {
                listingCarouselItems = []
                listingContentHeldForCarousel = false
            }
            clearTintIfNoCarousel()
            return
        }
        // with entries fetched, hasMore already knows whether
        // another page exists; an empty grid whose first page
        // already landed (page advanced past 1, no next page)
        // is a known-empty listing, not an unknown one — only
        // the Home-like layout (no entries fetched yet) leaves
        // the end for the walk itself to find
        let seedKnownExhausted = !hasMore
            && (!seed.isEmpty || (listingHome == nil && page > 1))
        let seedHasMore = !seedKnownExhausted
        // seed from what's already fetched: those entries
        // are the listing's first pages, so
        // the walk only requests the pages still missing.
        // Entries on screen may already cover the whole pool
        // (scrolled deep, or a one-page listing): then the
        // pool is complete and the carousel draws at once
        var seedPool: [AidokuRunner.Manga] = []
        var seedSeen: Set<String> = []
        for manga in seed where Self.hasUsableCover(manga) {
            if seedSeen.insert(manga.key).inserted {
                seedPool.append(manga)
            }
        }
        // the pool is the listing's first 100; entries beyond
        // twice that are only walked to replace coverless or
        // duplicate entries, and a listing where most entries
        // are unusable would otherwise hold the page for the
        // full 120-page walk. Past 200 examined entries the
        // usable pool on hand is the pool (drawn and cached
        // like a completed one); ordinary listings reach 100
        // usable long before this
        if seedPool.count >= 100 || seed.count >= 200
            || (!seedHasMore && !seedPool.isEmpty) {
            listingCarouselPool = Array(seedPool.prefix(100))
            listingCarouselPoolComplete = true
            listingCarouselPoolSettled = true
            if !listingCarouselPool.isEmpty {
                listingCarouselPools[key] = listingCarouselPool
            }
            withAnimation(.easeInOut(duration: 0.2)) {
                drawListingCarousel()
                listingContentHeldForCarousel = false
            }
            clearTintIfNoCarousel()
            return
        }
        if !seedHasMore {
            // known-exhausted with no usable cover at all
            // (empty listing, or every entry coverless):
            // settle now instead of fetching pages past the
            // end to discover the same thing; grid alone, no
            // carousel, nothing cached as complete
            listingCarouselPoolSettled = true
            withAnimation(.easeInOut(duration: 0.2)) {
                listingCarouselItems = []
                listingContentHeldForCarousel = false
            }
            clearTintIfNoCarousel()
            return
        }
        listingCarouselPoolRunning = true
        let poolQueueGeneration = browseQueueGeneration
        // overall deadline while the grid is held behind
        // this walk: the per-page bound alone allowed
        // 121 pages x 30s of skeleton. Past 12s the walk
        // settles incomplete and the grid reveals alone.
        // A pull-to-refresh walk (old carousel/grid still
        // up, nothing held) keeps only the per-page bound,
        // so a slow-but-progressing refresh is not cut off
        let poolDeadline = listingContentHeldForCarousel
            ? Date().addingTimeInterval(12)
            : nil
        listingCarouselTask = Task {
            defer {
                if listingCarouselPoolGeneration == generation {
                    listingCarouselPoolRunning = false
                }
            }
            // no let-the-grid-go-first delay: the grid is
            // held back until this pool settles, so the walk
            // is the critical path to showing anything
            var pool = seedPool
            var seen = seedSeen
            var nextPage = startPage
            // the listing is known to have no more pages:
            // only this (or reaching 100) makes a short pool
            // complete. An error, an empty page claiming a
            // next page, or the page cap all end the walk
            // short of 100 without completing it
            var exhausted = !seedHasMore
            var failed = false
            // entries examined so far, usable or not; see the
            // 200-entry bound at the seed settle above
            var examined = seed.count
            var examinedCapped = false
            // the walk stops at 100, at the listing's end,
            // or after a sane number of pages (small-page
            // listings, e.g. 3-per-page rankings, need ~34
            // pages for 100)
            // one page at a time (glak 提速方案): a batch
            // submitted together sat inside the source's
            // queue where a switch could not recall it;
            // page by page through the app-side queue, each
            // page checks it is still the current listing
            // before it is even submitted, and a switch
            // drops the rest unsubmitted
            while !exhausted, !failed, !examinedCapped,
                  pool.count < 100,
                  nextPage <= startPage + 120 {
                if Task.isCancelled { return }
                guard listingCarouselKey == key,
                      listingCarouselPoolGeneration == generation
                else { return }
                // the page wait is bounded: a source call
                // stuck in its serial queue never answers
                // and does not respond to cancellation, and
                // with the grid held behind this walk that
                // would hold the page forever — on timeout
                // the walk settles incomplete and the grid
                // reveals alone (the stuck call itself may
                // still land later; its result is discarded).
                // While held, the page bound is also capped
                // by the walk's overall 12s deadline
                var pageTimeout: TimeInterval = 30
                if let poolDeadline {
                    let remaining = poolDeadline.timeIntervalSinceNow
                    if remaining <= 0 {
                        LogManager.logger.info(
                            "[Listing] carousel pool deadline exceeded,"
                                + " revealing grid without carousel"
                                + " listing=\(listing.id)/\(listing.name)"
                                + " pool=\(pool.count)"
                        )
                        failed = true
                        break
                    }
                    pageTimeout = min(30, remaining)
                }
                let pageToFetch = nextPage
                let pageResult = await Self.withPoolTimeout(seconds: pageTimeout) {
                    try? await fetchListingPage(
                        listing: listing,
                        page: pageToFetch,
                        selection: selection,
                        priority: BrowseRequestQueue.Priority.pool,
                        queueGeneration: poolQueueGeneration
                    )
                }
                if Task.isCancelled { return }
                guard let result = pageResult ?? nil else {
                    // timeout, page error, or dropped from
                    // the queue by a switch: the walk ends
                    // incomplete, like the old walk breaking
                    failed = true
                    break
                }
                examined += result.entries.count
                for manga in result.entries where Self.hasUsableCover(manga) {
                    if seen.insert(manga.key).inserted {
                        pool.append(manga)
                    }
                }
                nextPage += 1
                if !result.hasNextPage {
                    exhausted = true
                } else if result.entries.isEmpty {
                    // empty page claiming a next page: the
                    // walk cannot progress past it and the
                    // pool stays incomplete
                    failed = true
                }
                if examined >= 200 {
                    examinedCapped = true
                }
            }
            guard !Task.isCancelled, listingCarouselKey == key,
                  listingCarouselPoolGeneration == generation
            else { return }
            let firstHundred = Array(pool.prefix(100))
            listingCarouselPool = firstHundred
            // settled either way, but only a full 100, an
            // exhausted listing, or the 200-examined bound is
            // complete: drawn and cached. An error, timeout,
            // or page-cap-shortened pool shows no carousel
            // and stays uncached, so re-entering the listing
            // refetches it
            listingCarouselPoolComplete = pool.count >= 100
                || exhausted || examinedCapped
            // animated either way, and only now that the
            // walk has actually ended: a completed pool
            // reveals carousel and held grid together; an
            // incomplete or empty pool reveals the grid
            // alone (and drops a kept refresh carousel,
            // which no longer matches the listing) instead
            // of holding the page forever
            withAnimation(.easeInOut(duration: 0.2)) {
                listingCarouselPoolSettled = true
                if listingCarouselPoolComplete, !firstHundred.isEmpty {
                    listingCarouselPools[key] = firstHundred
                    drawListingCarousel()
                } else {
                    listingCarouselItems = []
                }
                listingContentHeldForCarousel = false
            }
            clearTintIfNoCarousel()
        }
    }

    /// Race an operation against a deadline, returning nil
    /// on timeout, without a task group: a group would still
    /// wait for the losing child, and a source call stuck in
    /// its serial queue does not respond to cancellation, so
    /// the timeout would never fire (same shape as
    /// MangaListViewController.withTimeout). On timeout the
    /// operation task is cancelled too: a page still queued
    /// in the app-side queue is dropped unsubmitted instead
    /// of later occupying the source ahead of the revealed
    /// grid's own requests (a call already inside the
    /// source may still ignore cancellation; its result is
    /// discarded either way)
    private static func withPoolTimeout<T>(
        seconds: TimeInterval,
        operation: @escaping () async -> T
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let box = PoolTimeoutResumeOnce(continuation)
            let operationTask = Task {
                box.resume(await operation())
            }
            let timeoutTask = Task {
                try? await Task.sleep(
                    nanoseconds: UInt64(max(0, seconds) * 1_000_000_000)
                )
                guard !Task.isCancelled else { return }
                operationTask.cancel()
                box.resume(nil)
            }
            box.setTimeoutTask(timeoutTask)
        }
    }

    private func drawListingCarousel() {
        // only a completed pool ever draws: the pull-to-
        // refresh redraw reaches here with whatever pool is
        // on hand, and an incomplete one (previous walk
        // failed short of 100) must not flash a provisional
        // carousel before the refetch replaces it
        guard listingCarouselPoolComplete,
              !listingCarouselPool.isEmpty,
              // a pull-to-refresh on the home page bumps the
              // seed that reaches here: redrawing the listing
              // carousel (and restarting its detail backfill)
              // behind the home page only competes with the
              // home load for the source queue
              !source.features.providesHome || listingSelection != 0
        else { return }
        listingCarouselFailedCoverKeys = []
        listingCarouselDetailedKeys = []
        withAnimation(.easeInOut(duration: 0.2)) {
            listingCarouselItems = Array(listingCarouselPool.shuffled().prefix(8))
        }
        // the draw only happens from a completed pool, so
        // the detail backfill's 8 source calls never sit in
        // front of pool-walk pages on the source queue
        if listingCarouselPoolSettled {
            backfillListingCarouselDetails(key: listingCarouselKey)
        }
    }

    private func handleListingCarouselCoverFailure(key: String) {
        guard let index = listingCarouselItems.firstIndex(where: { $0.key == key })
        else { return }
        listingCarouselFailedCoverKeys.insert(key)
        let currentKeys = Set(listingCarouselItems.map { $0.key })
        let candidates = listingCarouselPool.filter {
            !currentKeys.contains($0.key)
                && !listingCarouselFailedCoverKeys.contains($0.key)
                && Self.hasUsableCover($0)
        }
        guard let replacement = candidates.randomElement() else { return }
        listingCarouselItems[index] = replacement
        if listingCarouselPoolSettled {
            backfillListingCarouselDetails(key: listingCarouselKey)
        }
    }

    /// Same cover-first detail backfill as the home carousel,
    /// for the listing carousel's items.
    private func backfillListingCarouselDetails(key: String) {
        // same resume semantics as the home backfill: only
        // missing details, no duplicate in-flight fetch
        let items = listingCarouselItems.filter {
            !listingCarouselDetailedKeys.contains($0.key)
        }
        guard !items.isEmpty else { return }
        if listingCarouselDetailInFlightKey == key {
            // same as the home backfill: never cancel and
            // refetch for a swap-in; the running fetch
            // chains into a follow-up when it finishes
            return
        }
        listingCarouselDetailTask?.cancel()
        listingCarouselDetailGeneration += 1
        let generation = listingCarouselDetailGeneration
        let queueGeneration = browseQueueGeneration
        listingCarouselDetailInFlightKeys = Set(items.map { $0.key })
        listingCarouselDetailInFlightKey = key
        let source = source
        listingCarouselDetailTask = Task {
            defer {
                if listingCarouselDetailGeneration == generation {
                    listingCarouselDetailInFlightKeys = []
                    listingCarouselDetailInFlightKey = nil
                }
            }
            await Self.prefetchCarouselCovers(
                source: source, items: items,
                queue: browseQueue, queueGeneration: queueGeneration
            )
            // details last, same as the home backfill above
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            for item in items {
                if Task.isCancelled { return }
                let fetched = try? await runQueued(
                    priority: BrowseRequestQueue.Priority.detail,
                    generation: queueGeneration,
                    label: "listing carousel detail"
                ) {
                    try await source.getMangaUpdate(
                        manga: item,
                        needsDetails: true,
                        needsChapters: false
                    )
                }
                if Task.isCancelled { return }
                guard listingCarouselDetailGeneration == generation,
                      listingCarouselKey == key,
                      let index = listingCarouselItems.firstIndex(
                          where: { $0.key == item.key }
                      )
                else { continue }
                listingCarouselDetailedKeys.insert(item.key)
                guard let fetched else { continue }
                var merged = listingCarouselItems[index].copy(from: fetched)
                if let cover = listingCarouselItems[index].cover, !cover.isEmpty {
                    merged.cover = cover
                }
                withAnimation(.easeInOut(duration: 0.25)) {
                    listingCarouselItems[index] = merged
                }
            }
            if listingCarouselDetailGeneration == generation,
               listingCarouselItems.contains(where: {
                   !listingCarouselDetailedKeys.contains($0.key)
               }) {
                listingCarouselDetailInFlightKeys = []
                listingCarouselDetailInFlightKey = nil
                backfillListingCarouselDetails(key: key)
            }
        }
    }

    private func carouselPool() -> [AidokuRunner.Manga] {
        if let home, source.features.providesHome {
            return Self.carouselPool(from: home)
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


/// App-side priority queue for one browse page's source
/// requests (glak 提速方案): at most one request is
/// submitted into the source at a time; the rest wait
/// here, where a listing/filter switch drops them
/// unsubmitted instead of leaving them queued inside the
/// source ahead of the incoming page. Priority order:
/// first page > load-more page > cover request >
/// carousel pool page > detail backfill; FIFO within a
/// priority. Thread-safe; continuations resume outside
/// the lock
final class BrowseRequestQueue: @unchecked Sendable {
    enum Priority {
        static let firstPage = 0
        static let page = 1
        static let cover = 2
        static let pool = 3
        static let detail = 4
    }

    enum AcquireResult {
        case granted
        case bypassed
        case dropped
    }

    private struct Waiter {
        let id: UUID
        let priority: Int
        let generation: Int
        let sequence: Int
        let continuation: CheckedContinuation<AcquireResult, Never>
    }

    private let lock = NSLock()
    private var busy = false
    private var waiters: [Waiter] = []
    private var nextSequence = 0
    // generation floor set by clearQueued: a request from
    // an older generation that only reaches the queue
    // after the clear (its task started before the switch
    // but enqueued after it) is dropped on arrival instead
    // of being granted behind the incoming page
    private var minimumGeneration = 0
    // requests already granted and running inside the
    // source, by id: a switch cancels these directly
    // instead of waiting them out
    private var inFlight: [UUID: (generation: Int, cancel: () -> Void)] = [:]

    func acquire(
        priority: Int,
        generation: Int,
        label: String,
        timeoutSeconds: UInt64?
    ) async -> AcquireResult {
        let id = UUID()
        if let timeoutSeconds {
            Task { [weak self] in
                try? await Task.sleep(
                    nanoseconds: timeoutSeconds * 1_000_000_000
                )
                self?.expireWaiter(id: id)
            }
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.lock()
                if Task.isCancelled || generation < minimumGeneration {
                    lock.unlock()
                    continuation.resume(returning: .dropped)
                } else if !busy, waiters.isEmpty {
                    busy = true
                    lock.unlock()
                    continuation.resume(returning: .granted)
                } else {
                    waiters.append(Waiter(
                        id: id,
                        priority: priority,
                        generation: generation,
                        sequence: nextSequence,
                        continuation: continuation
                    ))
                    nextSequence += 1
                    lock.unlock()
                }
            }
        } onCancel: { [weak self] in
            self?.removeWaiter(id: id, result: .dropped)
        }
    }

    /// The granted request finished: hand the gate to the
    /// highest-priority waiter (FIFO within a priority),
    /// or free it when nobody waits
    func release() {
        lock.lock()
        guard !waiters.isEmpty else {
            busy = false
            lock.unlock()
            return
        }
        var bestIndex = 0
        for index in waiters.indices.dropFirst() {
            let candidate = waiters[index]
            let best = waiters[bestIndex]
            if candidate.priority < best.priority
                || (candidate.priority == best.priority
                    && candidate.sequence < best.sequence) {
                bestIndex = index
            }
        }
        let waiter = waiters.remove(at: bestIndex)
        lock.unlock()
        waiter.continuation.resume(returning: .granted)
    }

    /// Register a granted request before it is submitted
    /// so a switch can cancel it directly. Returns false
    /// when its generation was already superseded: the
    /// caller must not submit it at all
    func registerInFlight(
        id: UUID,
        generation: Int,
        cancel: @escaping () -> Void
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard generation >= minimumGeneration else { return false }
        inFlight[id] = (generation, cancel)
        return true
    }

    func unregisterInFlight(id: UUID) {
        lock.lock()
        inFlight.removeValue(forKey: id)
        lock.unlock()
    }

    /// Cancel one running request (its caller's task was
    /// cancelled): same direct cancellation a switch
    /// applies, for this request only
    func cancelInFlight(id: UUID) {
        lock.lock()
        let entry = inFlight.removeValue(forKey: id)
        lock.unlock()
        entry?.cancel()
    }

    /// Drop every queued request from an older generation
    /// (a switch happened), cancel the older generation's
    /// request already running inside the source, and
    /// raise the generation floor so older requests
    /// arriving later drop on arrival
    func clearQueued(
        keepingGeneration generation: Int
    ) -> (dropped: Int, cancelledInFlight: Int) {
        lock.lock()
        minimumGeneration = max(minimumGeneration, generation)
        let dropped = waiters.filter { $0.generation < minimumGeneration }
        waiters.removeAll { $0.generation < minimumGeneration }
        let stale = inFlight.filter { $0.value.generation < minimumGeneration }
        for id in stale.keys {
            inFlight.removeValue(forKey: id)
        }
        lock.unlock()
        for waiter in dropped {
            waiter.continuation.resume(returning: .dropped)
        }
        for entry in stale.values {
            entry.cancel()
        }
        return (dropped.count, stale.count)
    }

    private func expireWaiter(id: UUID) {
        removeWaiter(id: id, result: .bypassed)
    }

    private func removeWaiter(id: UUID, result: AcquireResult) {
        lock.lock()
        guard let index = waiters.firstIndex(where: { $0.id == id })
        else {
            lock.unlock()
            return
        }
        let waiter = waiters.remove(at: index)
        lock.unlock()
        waiter.continuation.resume(returning: result)
    }
}

/// Holds a running request's task so it can be cancelled
/// directly, including a cancellation that lands before
/// the task is stored (the task is then cancelled the
/// moment it is set, never left running unowned)
private final class OperationCancelHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<(), Never>?
    private var cancelled = false

    func set(_ task: Task<(), Never>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            task.cancel()
            return
        }
        self.task = task
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
}

/// Resumes a pool-page timeout continuation exactly once,
/// whichever of the batch and the deadline lands first
private final class PoolTimeoutResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var timeoutTask: Task<(), Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    func setTimeoutTask(_ task: Task<(), Never>) {
        lock.lock()
        if continuation == nil {
            // already resumed before the timeout task was
            // stored: stop it now instead of letting it
            // sleep out the full bound
            lock.unlock()
            task.cancel()
            return
        }
        timeoutTask = task
        lock.unlock()
    }

    func resume(_ value: T?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let timeoutTask = self.timeoutTask
        self.timeoutTask = nil
        lock.unlock()
        timeoutTask?.cancel()
        continuation?.resume(returning: value)
    }
}
