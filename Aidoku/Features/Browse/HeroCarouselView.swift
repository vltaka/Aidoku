//
//  HeroCarouselView.swift
//  Aidoku
//
//  Hero coverflow carousel for the new browse home layout (glak):
//  large covers overlapping, center largest, sides progressively
//  smaller and dimmed, with the current item's title and
//  status · author below, plus dot indicators.
//

import AidokuRunner
import Combine
import SwiftUI

struct HeroCarouselView: View {
    let source: AidokuRunner.Source
    let items: [AidokuRunner.Manga]
    // the page container's size (not the screen's: split view and
    // narrow windows must size the carousel to the space it has)
    var containerSize: CGSize = .zero
    // called with the average color of the centered cover (nil when
    // it can't be determined yet) so the page background can tint
    // (color, animated): animated=false while dragging so the
    // tint tracks the finger frame by frame
    var onTintChange: ((UIColor?, Bool) -> Void)?
    // called with the manga key when a cover definitively
    // failed to load, so the owner can swap in another item
    // instead of leaving a white placeholder (glak)
    var onCoverFailure: ((String) -> Void)?
    // true while a horizontal drag is locked, so the page can
    // disable its own scrolling for the duration
    var isDraggingBinding: Binding<Bool>?
    // bumped by the owner only on a genuine redraw (home
    // pull-to-refresh / new pool), which restarts from the
    // first cover. Item changes alone must not reset: a
    // cover-failure swap on the home carousel and the
    // listing carousel's item swaps both replace items in
    // place and keep the current index
    // instead of snapping back to the first cover (glak)
    var resetID: Int = 0

    // continuous scroll position: integer = a cover centered,
    // fraction = mid-swipe. Offset/scale/tilt/title/tint are
    // all functions of it, so a small swipe moves everything
    // together instead of dragging then snapping (glak)
    @State private var position: Double = 0
    // gesture layer is a paging UIScrollView (page = one
    // step): hand-rolled pan judging kept trading one
    // requirement against another (fast flick one cover /
    // slow drag continuous / light swipe advances, glak),
    // while system paging does all three natively. Covers,
    // tint and title are driven by contentOffset via
    // `position` below
    // programmatic scroll commands for the paging overlay
    // (auto-advance, side-cover tap, item reset); manual
    // swipes are owned entirely by the UIScrollView
    @State private var scrollCommand: CarouselPagingOverlay.Command?
    @State private var scrollCommandID = 0
    @State private var isDragging = false
    // bumped on manual swipe/tap to restart the 5s auto-advance
    // timer from that moment (glak: fixed 5s, manual swipe
    // pauses and re-times, no long pause)
    @State private var timerResetID = 0
    @State private var isVisible = false
    // manga key a tint retry chain is already running for,
    // so repeated reportTint calls don't stack chains
    @State private var tintRetryKey: String?
    // bumped whenever a retry chain starts or the carousel
    // disappears, so a chain scheduled before disappearing
    // can never report afterwards and overwrite the tint of
    // whatever replaced this carousel
    @State private var tintRetryGeneration = 0
    // last position the tint was reported for, to tell a
    // scroll-driven frame (tint tracks it unanimated) from a
    // discrete jump (reset / item-count change, tint fades)
    @State private var lastTintPosition: Double = 0
    // average cover colors by cover URL: reportTint runs on
    // every scroll frame, and re-deriving a cover's average
    // color (a 1x1 draw of the downsampled image) twice per
    // frame is pure repeat work for the same two covers
    @State private var tintColorCache: [String: UIColor] = [:]

    @ObservedObject private var titleStore = TitleTranslationStore.shared
    // reserved title-block height, scaled with Dynamic Type:
    // two title3 lines (~48) + subtitle + synopsis + spacing
    // is ~96 at the default size. The old 72 reservation let
    // a long (two-line) title with subtitle and synopsis
    // overflow the carousel's fixed height and draw over
    // the dots and the section below
    @ScaledMetric(relativeTo: .title3) private var titleBlockHeight: CGFloat = 98
    @EnvironmentObject private var path: NavigationCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private var clampedIndex: Int {
        guard items.count > 0 else { return 0 }
        let nearest = Int(position.rounded())
        return ((nearest % items.count) + items.count) % items.count
    }

    // shortest signed distance around the ring, so advancing
    // from the last cover to the first slides one step instead
    // of sweeping the whole row backwards
    private func wrappedDistance(offset: Int) -> CGFloat {
        // a single cover is always centered: position can hold
        // a stale value from a previous multi-cover source, and
        // offset - position then parked the only cover one step
        // left and shrunk it (local files, glak)
        guard items.count > 1 else { return 0 }
        var raw = Double(offset) - position
        let count = Double(items.count)
        raw = raw.truncatingRemainder(dividingBy: count)
        if raw > count / 2 {
            raw -= count
        } else if raw < -count / 2 {
            raw += count
        }
        return CGFloat(raw)
    }

    // opacity by ring distance: center 1, sides barely dimmed
    // (0.96 / 0.92 / 0.88), fourth cover fades to 0 by |d| = 4
    static func coverOpacity(distance: CGFloat) -> CGFloat {
        let d = abs(distance)
        if d <= 3 {
            return 1 - d * 0.04
        }
        return max(0, (4 - d)) * 0.88
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            // center cover sized from the reference app: on iPad
            // 23% of the width (measured); sides scale down from it
            // and run to both screen edges
            let coverWidth = Self.coverWidth(containerSize: CGSize(width: width, height: containerSize.height))
            let coverHeight = coverWidth * 3 / 2
            // horizontal distance between neighboring cover centers;
            // smaller than the cover width so covers overlap
            let step = coverWidth * 0.57

            VStack(spacing: Self.sectionSpacing) {
                ZStack {
                    // identity by manga key, not position: a
                    // redrawn/replaced item gets a fresh cover
                    // view whose onAppear actually starts its
                    // load, instead of reusing the previous
                    // item's view state at that offset
                    ForEach(Array(items.enumerated()), id: \.element.key) { offset, item in
                        let distance = wrappedDistance(offset: offset)
                        let scale = max(0.50, 1 - abs(distance) * 0.145)
                        MangaCoverView(
                            source: source,
                            coverImage: item.cover ?? "",
                            width: coverWidth,
                            height: coverHeight,
                            downsampleWidth: 500,
                            onLoadFailure: { _ in onCoverFailure?(item.key) },
                            languageBadgeText: CoverLanguageBadge.text(for: source)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                        .scaleEffect(scale)
                        // side covers nearly face-on with a
                        // slight tilt (~7° per step, capped),
                        // center cover face-on; continuous in
                        // position so they turn as you swipe
                        .rotation3DEffect(
                            .degrees(Double(max(-21, min(21, -distance * 7)))),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.4
                        )
                        // three covers visible on each side,
                        // heights ~87% / 71% / 56% (measured),
                        // barely dimmed; only the fourth fades
                        // out. Visible covers keep a high opacity
                        // floor: a multiplicative fade here once
                        // left the center/right covers washed
                        // white against the page background
                        .opacity(Self.coverOpacity(distance: distance))
                        .offset(x: distance * step)
                        .zIndex(-abs(Double(distance)))
                    }
                }
                .frame(width: width, height: coverHeight)
                .overlay {
                    // paging scroll layer over the covers only
                    // (title/dots below stay untouched), one
                    // page = one step wide, hit area expanded
                    // to the full width so side covers are
                    // tappable/draggable too. It owns tap
                    // dispatch: center tap opens detail, side
                    // tap slides that cover to center
                    CarouselPagingOverlay(
                        step: step,
                        hitWidth: width,
                        itemCount: items.count,
                        command: scrollCommand,
                        onPosition: { position = $0 },
                        onDragState: { dragging in
                            isDragging = dragging
                            isDraggingBinding?.wrappedValue = dragging
                        },
                        onManualEnd: { timerResetID += 1 },
                        onTap: { relativeX in
                            handleTap(relativeX: relativeX, step: step, coverWidth: coverWidth)
                        }
                    )
                    .frame(width: step, height: coverHeight)
                }
                if let current = items[safe: clampedIndex] {
                    VStack(spacing: 4) {
                        Text(titleStore.displayTitle(sourceKey: source.key, manga: current))
                            .font(.title3.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        let subtitle = subtitleText(for: current)
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        // one-line synopsis like the reference;
                        // filled by the detail backfill in
                        // SourceHomeContentView (home list data
                        // carries no real description). Page
                        // count prefix stripped here and shown
                        // in the subtitle instead (glak)
                        if let synopsis = Self.parsedDescription(current.description).synopsis {
                            Text(synopsis)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 40)
                        }
                    }
                    .padding(.horizontal, 24)
                    .frame(minHeight: titleBlockHeight, alignment: .top)
                    // title cross-fades with swipe progress
                    .opacity(max(0, 1 - abs(position - position.rounded()) * 1.6))
                }

                if items.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(items.indices, id: \.self) { offset in
                            Circle()
                                .fill(offset == clampedIndex ? Color.primary : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                        }
                    }
                    // no extra top padding: the title block's
                    // reserved height now covers the long-title
                    // case, and the stack spacing is the gap
                    // below it (the old +24 only balanced the
                    // too-small 72pt reservation)
                }
            }
            .frame(width: width)
        }
        // geometry height: cover + title block + dots; the inner
        // geometry reader needs a fixed height from outside
        .frame(height: carouselHeight)
        // fixed 5s auto-advance; a manual swipe/tap bumps
        // timerResetID, restarting this task so the next
        // advance lands a full 5s after release (glak)
        // the id carries the item count and scene phase too:
        // a task closure captures the view values from when it
        // started, so a carousel that grows from one cover to
        // many (or backgrounds) would otherwise keep judging
        // auto-advance by the stale count/phase forever
        .task(id: "\(timerResetID)|\(items.count)|\(scenePhase)") {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                // don't advance while off screen, backgrounded,
                // or mid-drag
                guard isVisible, scenePhase == .active,
                      items.count > 1, !isDragging else { continue }
                scrollCommandID += 1
                scrollCommand = .init(id: scrollCommandID, action: .advance(1))
            }
        }
        .onChange(of: position) { newPosition in
            // scroll-driven frames (drag, auto-advance and
            // side-tap animations alike) move in small steps,
            // including across the ring wrap: the tint tracks
            // them unanimated instead of starting a fresh
            // 0.45s fade on every frame. A discrete jump
            // (reset, item-count normalization) still fades
            var delta = abs(newPosition - lastTintPosition)
            if items.count > 1, delta <= Double(items.count) {
                delta = min(delta, Double(items.count) - delta)
            }
            lastTintPosition = newPosition
            reportTint(animated: delta > 0.5)
        }
        .onChange(of: resetID) { _ in
            position = 0
            scrollCommandID += 1
            scrollCommand = .init(id: scrollCommandID, action: .reset)
            reportTint()
        }
        .onChange(of: items.count) { count in
            guard count > 0 else {
                position = 0
                tintRetryKey = nil
                tintRetryGeneration += 1
                onTintChange?(nil, true)
                return
            }
            // the ring size changed under the current
            // position (a smaller listing, ...): fold the
            // position into
            // the new ring and re-sync the paging overlay to
            // it. Leaving either side stale put the overlay
            // offset outside its new content size or on a
            // different cover than the one rendered
            var normalized = position.truncatingRemainder(
                dividingBy: Double(count)
            )
            if normalized < 0 {
                normalized += Double(count)
            }
            if count == 1 {
                normalized = 0
            }
            position = normalized
            scrollCommandID += 1
            scrollCommand = .init(
                id: scrollCommandID,
                action: .sync(normalized)
            )
        }
        .onChange(of: items.map { $0.key }) { _ in
            reportTint()
        }
        .onAppear {
            isVisible = true
            reportTint()
        }
        .onDisappear {
            isVisible = false
            // kill any pending tint retry: it must not fire
            // after this carousel is gone and overwrite the
            // replacement page's tint. onAppear reports (and
            // re-arms the retry) again on return
            tintRetryKey = nil
            tintRetryGeneration += 1
            // never leave the page scroll locked if the
            // carousel goes away mid-drag
            if isDragging {
                isDragging = false
                isDraggingBinding?.wrappedValue = false
            }
        }
    }


    private func handleTap(relativeX: CGFloat, step: CGFloat, coverWidth: CGFloat) {
        guard step > 0, items.count > 0 else { return }
        // the center cover is on top and wider than one
        // step, so its whole visible width counts as a
        // center tap; beyond it, nearest cover center wins
        let delta = abs(relativeX) <= coverWidth / 2
            ? 0
            : Int((relativeX / step).rounded())
        // only the visible covers (center ±3) are tappable,
        // and only within that cover's own width
        guard abs(delta) <= 3,
              abs(relativeX - CGFloat(delta) * step) <= coverWidth / 2
        else { return }
        if delta == 0 {
            path.push(MangaViewController(
                source: source,
                manga: items[clampedIndex],
                parent: path.rootViewController
            ))
        } else {
            timerResetID += 1
            scrollCommandID += 1
            scrollCommand = .init(id: scrollCommandID, action: .advance(delta))
        }
    }

    // iPad: 23% of container width (measured on the reference
    // app), capped for very wide windows; iPhone: 58% of width, with
    // the cover height capped against the container height so
    // landscape doesn't push the title/dots off screen
    static func coverWidth(containerSize: CGSize) -> CGFloat {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return min(containerSize.width * 0.23, 320)
        }
        var width = min(containerSize.width * 0.58, 240)
        if containerSize.height > 0 {
            width = min(width, containerSize.height * 0.58 * 2 / 3)
        }
        return width
    }

    // gap between cover, title block and dots
    static let sectionSpacing: CGFloat = 18

    // cover + spacing + title block (98 at default Dynamic
    // Type; the live view scales it) + spacing + dots
    static func totalHeight(
        containerSize: CGSize,
        titleBlockHeight: CGFloat = 98
    ) -> CGFloat {
        coverWidth(containerSize: containerSize) * 3 / 2
            + sectionSpacing + titleBlockHeight + sectionSpacing + 7
    }

    private var carouselHeight: CGFloat {
        Self.totalHeight(
            containerSize: containerSize,
            titleBlockHeight: titleBlockHeight
        )
    }

    // status · author · page count on one line (glak)
    private func subtitleText(for manga: AidokuRunner.Manga) -> String {
        var parts: [String] = []
        if manga.status != .unknown {
            parts.append(manga.status.title)
        }
        if let authors = manga.authors, !authors.isEmpty {
            parts.append(authors.joined(separator: ", "))
        }
        if let pages = Self.parsedDescription(manga.description).pages {
            parts.append(pages)
        }
        return parts.joined(separator: " · ")
    }

    // zh.wnacg detail description mixes page count with the
    // synopsis ("頁數：74P" plus "簡介：…" in either order,
    // newline separated); home list data is date + page count
    // only. Split them: pages go to the subtitle, the cleaned
    // synopsis gets its own line, absent synopsis = no line
    static func parsedDescription(
        _ description: String?
    ) -> (pages: String?, synopsis: String?) {
        guard let description else { return (nil, nil) }
        var pages: String?
        var lines: [String] = []
        for rawLine in description.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            // page count segment, wherever it sits in the line
            if let range = line.range(
                of: #"(頁數|页数)[:：]\s*([0-9]+)\s*(P|頁|页|張照片|张照片)?"#,
                options: .regularExpression
            ) {
                let segment = String(line[range])
                if let digits = segment.range(of: "[0-9]+", options: .regularExpression) {
                    pages = "\(segment[digits])P"
                }
                line.removeSubrange(range)
                line = line.trimmingCharacters(in: .whitespaces)
            }
            // synopsis label
            for label in ["簡介：", "簡介:", "简介：", "简介:"] where line.hasPrefix(label) {
                line = String(line.dropFirst(label.count))
                    .trimmingCharacters(in: .whitespaces)
            }
            // home-list leftovers that aren't a synopsis:
            // creation date lines
            if line.hasPrefix("創建於") || line.hasPrefix("创建于") {
                continue
            }
            if !line.isEmpty {
                lines.append(line)
            }
        }
        let synopsis = lines.first
        return (pages, synopsis)
    }

    private func reportTint(animated: Bool = true) {
        guard let onTintChange else { return }
        guard items.count > 0 else {
            // no carousel, no tint: clear whatever a previous
            // carousel left on the page
            tintRetryKey = nil
            tintRetryGeneration += 1
            onTintChange(nil, animated)
            return
        }
        // interpolate between the two covers the position sits
        // between, so the page tint moves with the swipe
        let lower = Int(position.rounded(.down))
        let fraction = position - Double(lower)
        func color(at rawIndex: Int) -> UIColor? {
            let idx = ((rawIndex % items.count) + items.count) % items.count
            let cover = items[idx].cover ?? ""
            // source in the key, like the image caches:
            // the same cover url from another source can
            // be a different image with a different tint
            let cacheKey = "\(source.key)|\(cover)"
            if let cached = tintColorCache[cacheKey] {
                return cached
            }
            guard let color = CoverImageMemoryCache.shared
                .image(for: cover, sourceKey: source.key, downsampleWidth: 500)?.averageColor
            else { return nil }
            if tintColorCache.count > 32 {
                tintColorCache.removeAll()
            }
            tintColorCache[cacheKey] = color
            return color
        }
        if fraction < 0.01 || items.count == 1 {
            if let color = color(at: lower) {
                tintRetryKey = nil
                onTintChange(color, animated)
            } else {
                retryTint(animated: animated)
            }
            return
        }
        if let first = color(at: lower), let second = color(at: lower + 1) {
            tintRetryKey = nil
            onTintChange(first.blendedToward(second, fraction: CGFloat(fraction)), animated)
        } else if let color = color(at: clampedIndex) {
            tintRetryKey = nil
            onTintChange(color, animated)
        } else {
            retryTint(animated: animated)
        }
    }

    private func retryTint(animated: Bool) {
        // cover not in memory cache yet. On a cold start the
        // centered cover can take seconds to load, and the
        // old single retry at 0.8s usually fired before it
        // landed — after that nothing ever reported again,
        // so the page sat on the plain (black in dark mode)
        // background until the user swiped. Keep retrying
        // until the cover is in, unless the carousel has
        // moved on meanwhile
        guard let mangaKey = items[safe: clampedIndex]?.key,
              tintRetryKey != mangaKey
        else { return }
        tintRetryKey = mangaKey
        tintRetryGeneration += 1
        scheduleTintRetry(
            key: mangaKey,
            animated: animated,
            attempt: 0,
            generation: tintRetryGeneration
        )
    }

    private func scheduleTintRetry(
        key: String,
        animated: Bool,
        attempt: Int,
        generation: Int
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            // a chain from before a disappear (or superseded
            // by a newer chain) never reports
            guard tintRetryKey == key,
                  tintRetryGeneration == generation
            else { return }
            guard items[safe: clampedIndex]?.key == key else {
                tintRetryKey = nil
                return
            }
            let cover = items[safe: clampedIndex]?.cover ?? ""
            if CoverImageMemoryCache.shared.image(
                for: cover, sourceKey: source.key, downsampleWidth: 500
            ) != nil {
                tintRetryKey = nil
                reportTint(animated: animated)
            } else if attempt < 120 {
                scheduleTintRetry(
                    key: key,
                    animated: animated,
                    attempt: attempt + 1,
                    generation: generation
                )
            } else {
                tintRetryKey = nil
            }
        }
    }
}


// MARK: - Paging scroll overlay

/// Transparent paging UIScrollView over the covers, one page
/// = one cover step. System paging gives all three feels at
/// once (glak): a fast flick lands exactly one cover over, a
/// finger-held slow drag runs continuously through covers
/// with no stall, and a light flick still advances. The
/// hand-rolled pan judging before this kept fixing one by
/// breaking another. contentOffset drives `position`, so
/// cover scale/tilt/opacity, title and tint all track the
/// finger frame by frame. Infinite loop: the content is many
/// copies of the item ring starting in the middle copy, so
/// neither direction reaches an end in practice; position is
/// reported modulo the ring.
private struct CarouselPagingOverlay: UIViewRepresentable {
    struct Command: Equatable {
        enum Action: Equatable {
            case advance(Int)
            case reset
            // re-center the overlay on this ring position
            // after the item count changed under it
            case sync(Double)
        }
        let id: Int
        let action: Action
    }

    var step: CGFloat
    var hitWidth: CGFloat
    var itemCount: Int
    var command: Command?
    var onPosition: (Double) -> Void
    var onDragState: (Bool) -> Void
    var onManualEnd: () -> Void
    // tap x relative to the carousel center
    var onTap: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onPosition: onPosition,
            onDragState: onDragState,
            onManualEnd: onManualEnd,
            onTap: onTap
        )
    }

    func makeUIView(context: Context) -> PagingScrollView {
        let scrollView = PagingScrollView()
        scrollView.backgroundColor = .clear
        scrollView.isPagingEnabled = true
        // fast deceleration: a flick settles on the next page
        // with a short ease-out tail instead of gliding
        // through several (measured reference tail ~0.35s)
        scrollView.decelerationRate = .fast
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        // vertical page scroll stays with the page: lock to
        // the axis the drag starts on
        scrollView.isDirectionalLockEnabled = true
        scrollView.delaysContentTouches = false
        scrollView.delegate = context.coordinator
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.delegate = context.coordinator
        scrollView.addGestureRecognizer(tap)
        context.coordinator.scrollView = scrollView
        return scrollView
    }

    func updateUIView(_ scrollView: PagingScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPosition = onPosition
        coordinator.onDragState = onDragState
        coordinator.onManualEnd = onManualEnd
        coordinator.onTap = onTap
        scrollView.hitWidth = hitWidth
        coordinator.configure(scrollView, step: step, itemCount: itemCount)
        if let command, command.id != coordinator.lastCommandID,
           coordinator.execute(command.action, in: scrollView) {
            // only consume the command once it actually ran:
            // one issued before the overlay was configured
            // (zero step) must still apply on the update that
            // configures it, or a reset/sync is silently lost
            // and the overlay sits on a different cover than
            // the one rendered
            coordinator.lastCommandID = command.id
        }
    }

    /// Scroll view one page (step) wide whose hit area spans
    /// the full carousel width, so drags/taps starting on the
    /// side covers reach it.
    final class PagingScrollView: UIScrollView {
        var hitWidth: CGFloat = 0

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            let extra = max(0, (hitWidth - bounds.width) / 2)
            return bounds.insetBy(dx: -extra, dy: 0).contains(point)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var onPosition: (Double) -> Void
        var onDragState: (Bool) -> Void
        var onManualEnd: () -> Void
        var onTap: (CGFloat) -> Void
        weak var scrollView: PagingScrollView?
        var lastCommandID = 0

        // copies of the ring in the content; starting in the
        // middle one leaves ~50 rings each way, unreachable
        // by dragging or by hours of 5s auto-advance
        private static let copies = 101
        private var step: CGFloat = 0
        private var itemCount = 0
        private var configured = false
        private var lastReportedPosition: Double?

        init(
            onPosition: @escaping (Double) -> Void,
            onDragState: @escaping (Bool) -> Void,
            onManualEnd: @escaping () -> Void,
            onTap: @escaping (CGFloat) -> Void
        ) {
            self.onPosition = onPosition
            self.onDragState = onDragState
            self.onManualEnd = onManualEnd
            self.onTap = onTap
        }

        private var middlePage: Int {
            (Self.copies / 2) * itemCount
        }

        func configure(_ scrollView: PagingScrollView, step: CGFloat, itemCount: Int) {
            guard step > 0 else { return }
            guard itemCount > 0 else {
                // no items: stop scrolling the previous ring's
                // content and forget the configuration, so the
                // next non-empty draw re-centers from scratch
                scrollView.isScrollEnabled = false
                self.itemCount = 0
                configured = false
                lastReportedPosition = nil
                return
            }
            scrollView.isScrollEnabled = itemCount > 1
            let sizeChanged = step != self.step || itemCount != self.itemCount
            guard !configured || sizeChanged else { return }
            // preserve the current page across resize/rotation.
            // A count change is different: the raw page belongs
            // to the old ring (its middle copy sits elsewhere,
            // and the page can fall outside the new content
            // size entirely), so carry over the ring position
            // folded into the new count and re-center on the
            // new middle copy, matching the position the
            // SwiftUI side normalizes to
            let page: CGFloat
            if configured, self.step > 0, self.itemCount > 0,
               itemCount != self.itemCount {
                let raw = scrollView.contentOffset.x / self.step
                    - CGFloat(middlePage)
                let oldCount = CGFloat(self.itemCount)
                var position = raw.truncatingRemainder(dividingBy: oldCount)
                if position < 0 {
                    position += oldCount
                }
                if itemCount == 1 {
                    position = 0
                } else if position >= CGFloat(itemCount) {
                    position = position.truncatingRemainder(
                        dividingBy: CGFloat(itemCount)
                    )
                }
                page = CGFloat(middlePageFor(itemCount)) + position
                lastReportedPosition = Double(position)
            } else if configured, self.step > 0 {
                page = CGFloat(
                    Int((scrollView.contentOffset.x / self.step).rounded())
                )
            } else {
                page = CGFloat(middlePageFor(itemCount))
            }
            self.step = step
            self.itemCount = itemCount
            scrollView.contentSize = CGSize(
                width: step * CGFloat(itemCount * Self.copies),
                height: scrollView.bounds.height
            )
            // never leave the offset outside the content
            let maxPage = CGFloat(itemCount * Self.copies - 1)
            let target = CGPoint(x: min(max(page, 0), maxPage) * step, y: 0)
            if scrollView.contentOffset != target {
                // set without delegate noise: same visual
                // position, and reporting it mid-update would
                // write SwiftUI state during a view update
                let delegate = scrollView.delegate
                scrollView.delegate = nil
                scrollView.contentOffset = target
                scrollView.delegate = delegate
            }
            configured = true
        }

        private func middlePageFor(_ count: Int) -> Int {
            (Self.copies / 2) * count
        }

        @discardableResult
        func execute(_ action: Command.Action, in scrollView: PagingScrollView) -> Bool {
            // reset must also run for a single item, or the
            // overlay keeps the previous source's offset
            guard configured, step > 0, itemCount > 0 else { return false }
            if itemCount == 1, case .advance(_) = action { return true }
            switch action {
            case .advance(let delta):
                // the ring copies are finite: 5s auto-advance
                // reaches the last copy in ~35 minutes, after
                // which the offset clamps and the carousel
                // sticks on one cover. Re-center on the middle
                // copy (same ring position, invisible) whenever
                // the target would leave the safe middle range
                recenterIfNeeded(in: scrollView, targetDelta: delta)
                let page = Int((scrollView.contentOffset.x / step).rounded()) + delta
                scrollView.setContentOffset(
                    CGPoint(x: CGFloat(page) * step, y: 0),
                    animated: true
                )
            case .reset:
                let delegate = scrollView.delegate
                scrollView.delegate = nil
                scrollView.contentOffset = CGPoint(x: CGFloat(middlePage) * step, y: 0)
                scrollView.delegate = delegate
                lastReportedPosition = 0
            case .sync(let position):
                let count = Double(itemCount)
                var normalized = position.truncatingRemainder(dividingBy: count)
                if normalized < 0 {
                    normalized += count
                }
                if itemCount == 1 {
                    normalized = 0
                }
                let delegate = scrollView.delegate
                scrollView.delegate = nil
                scrollView.contentOffset = CGPoint(
                    x: (CGFloat(middlePage) + CGFloat(normalized)) * step,
                    y: 0
                )
                scrollView.delegate = delegate
                lastReportedPosition = normalized
            }
            return true
        }

        /// Jump back to the middle copy of the ring when the
        /// current (or targeted) page drifts toward either
        /// end of the finite copies. The ring position is
        /// preserved exactly, so nothing on screen moves.
        private func recenterIfNeeded(
            in scrollView: PagingScrollView,
            targetDelta: Int = 0
        ) {
            guard configured, step > 0, itemCount > 1 else { return }
            let page = scrollView.contentOffset.x / step
            let margin = CGFloat(itemCount * 10)
            let maxPage = CGFloat(itemCount * Self.copies - 1)
            guard page + CGFloat(targetDelta) < margin
                || page + CGFloat(targetDelta) > maxPage - margin
            else { return }
            let count = CGFloat(itemCount)
            var position = (page - CGFloat(middlePage))
                .truncatingRemainder(dividingBy: count)
            if position < 0 {
                position += count
            }
            let delegate = scrollView.delegate
            scrollView.delegate = nil
            scrollView.contentOffset = CGPoint(
                x: (CGFloat(middlePage) + position) * step,
                y: 0
            )
            scrollView.delegate = delegate
            lastReportedPosition = Double(position)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            // both points in the scroll view's own (content)
            // coordinate system: the visible center sits at
            // contentOffset + half the frame width, and the
            // tap location extrapolates fine outside the
            // one-page-wide frame. Do NOT mix window
            // conversions here: convert(_:to: nil) yields
            // window *base* coordinates (unrotated), whose x
            // axis is the interface's vertical axis in
            // landscape, so a side-cover tap at the same
            // height as the center computed relativeX ≈ 0
            // and every tap opened the centered manga
            let centerX = scrollView.contentOffset.x + scrollView.bounds.width / 2
            onTap(gesture.location(in: scrollView).x - centerX)
        }

        // MARK: UIScrollViewDelegate

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard configured, step > 0, itemCount > 0 else { return }
            let page = Double(scrollView.contentOffset.x / step)
            // report position normalized into the ring [0, count):
            // the raw page sits ~50 rings out, and if itemCount
            // changed since configure, middlePage no longer
            // matches the offset's ring, so an unnormalized
            // position fed distance/opacity/title math a value
            // far outside the item range. Wrapped distance,
            // title fade and tint are all modulo-based, so the
            // wrap discontinuity is invisible.
            let count = Double(itemCount)
            var position = (page - Double(middlePage))
                .truncatingRemainder(dividingBy: count)
            if position < 0 {
                position += count
            }
            if let last = lastReportedPosition, abs(position - last) < 0.0001 {
                return
            }
            lastReportedPosition = position
            onPosition(position)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            onDragState(true)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            // manual swipe: auto-advance re-times from release
            onManualEnd()
            if !decelerate {
                onDragState(false)
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            onDragState(false)
            if let scrollView = scrollView as? PagingScrollView {
                recenterIfNeeded(in: scrollView)
            }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            onDragState(false)
            if let scrollView = scrollView as? PagingScrollView {
                recenterIfNeeded(in: scrollView)
            }
        }

        // MARK: UIGestureRecognizerDelegate

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // tap never runs alongside the scroll pan, so a
            // drag can't also fire a tap on release
            false
        }
    }
}

extension UIColor {
    func blendedToward(_ other: UIColor, fraction: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * fraction,
            green: g1 + (g2 - g1) * fraction,
            blue: b1 + (b2 - b1) * fraction,
            alpha: 1
        )
    }
}

extension UIImage {
    /// Average color of the image, sampled by drawing it into a
    /// single pixel. Used for the browse home background tint.
    var averageColor: UIColor? {
        guard let cgImage else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(
            red: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: 1
        )
    }
}
