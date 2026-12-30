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
    // true while a horizontal drag is locked, so the page can
    // disable its own scrolling for the duration
    var isDraggingBinding: Binding<Bool>?

    // continuous scroll position: integer = a cover centered,
    // fraction = mid-swipe. Offset/scale/tilt/title/tint are
    // all functions of it, so a small swipe moves everything
    // together instead of dragging then snapping (glak)
    @State private var position: Double = 0
    // pan state for the UIKit overlay below: SwiftUI
    // DragGesture + simultaneous + cover taps kept losing
    // small swipes (light flicks bounced back even with every
    // threshold at 1pt, glak), so the gesture layer is a
    // UIPanGestureRecognizer reading translation/velocity
    // directly in window coordinates
    @State private var panStartPosition: Double?
    @State private var isDragging = false
    // bumped on manual swipe/tap to restart the 5s auto-advance
    // timer from that moment (glak: fixed 5s, manual swipe
    // pauses and re-times, no long pause)
    @State private var timerResetID = 0
    @State private var isVisible = false

    @ObservedObject private var titleStore = TitleTranslationStore.shared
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
        guard items.count > 1 else { return CGFloat(Double(offset) - position) }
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

            VStack(spacing: 18) {
                ZStack {
                    ForEach(items.indices, id: \.self) { offset in
                        let distance = wrappedDistance(offset: offset)
                        let scale = max(0.50, 1 - abs(distance) * 0.145)
                        MangaCoverView(
                            source: source,
                            coverImage: items[offset].cover ?? "",
                            width: coverWidth,
                            height: coverHeight,
                            downsampleWidth: 500,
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
                        // barely dimmed; the fourth fades out
                        .opacity(max(0, 1 - abs(distance) * 0.05)
                            * min(1, max(0, (3.5 - abs(distance)) / 0.5)))
                        .offset(x: distance * step)
                        .zIndex(-abs(Double(distance)))
                    }
                }
                .frame(width: width, height: coverHeight)
                .overlay {
                    // UIKit pan/tap layer over the covers only
                    // (title/dots below stay untouched). It owns
                    // tap dispatch too, since it covers the
                    // SwiftUI covers: center tap opens detail,
                    // side tap slides that cover to center
                    CarouselPanOverlay(
                        onPan: { event in
                            handlePan(event, step: step)
                        },
                        onTap: { relativeX in
                            handleTap(relativeX: relativeX, step: step, coverWidth: coverWidth)
                        }
                    )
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
                    .frame(minHeight: 72, alignment: .top)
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
                    .padding(.top, 24)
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
        .task(id: timerResetID) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                // don't advance while off screen, backgrounded,
                // or mid-drag
                guard isVisible, scenePhase == .active,
                      items.count > 1, !isDragging else { continue }
                withAnimation(.easeInOut(duration: 0.45)) {
                    position += 1
                }
            }
        }
        .onChange(of: position) { _ in
            reportTint(animated: !isDragging)
        }
        .onChange(of: items.map { $0.key }) { _ in
            position = 0
            reportTint()
        }
        .onAppear {
            isVisible = true
            reportTint()
        }
        .onDisappear {
            isVisible = false
            // never leave the page scroll locked if the
            // carousel goes away mid-drag
            if isDragging {
                isDragging = false
                isDraggingBinding?.wrappedValue = false
            }
            panStartPosition = nil
        }
    }


    private func handlePan(_ event: CarouselPanOverlay.PanEvent, step: CGFloat) {
        switch event {
        case .began:
            panStartPosition = position
        case .changed(let translation, _, _):
            guard let start = panStartPosition, step > 0 else { return }
            if !isDragging {
                isDragging = true
                isDraggingBinding?.wrappedValue = true
            }
            // 1:1 finger tracking (frame-measured: the old
            // 0.55-step gain moved covers ~1.8x the finger).
            // No visual clamp: the old start ±1 soft clamp
            // (excess damped x0.12 inside the 500ms flick
            // window) made a continuous finger-held drag
            // stall passing the first cover into the second
            // (glak, 2026-12-31). A light flick only travels
            // ~25pt against a ~179pt step, so its visual
            // position never nears ±1 anyway; the one-cover
            // flick landing is enforced at release below.
            position = start - Double(translation.x / step)
        case .ended(let translation, let velocity, let elapsed):
            isDragging = false
            isDraggingBinding?.wrappedValue = false
            // manual swipe: auto-advance re-times 5s from release
            timerResetID += 1
            defer {
                panStartPosition = nil
            }
            guard let start = panStartPosition, step > 0 else {
                settle(to: position.rounded())
                return
            }
            let travel = translation.x
            // light flick: >=5pt travel or >=50pt/s release
            // velocity with a clear direction advances exactly
            // one cover (glak: light swipe must get through)
            // ...but a finger-held drag that already carried
            // the carousel past 1.5 covers is a continuous
            // drag, not a flick, even if released inside
            // 500ms: locking it to start ±1 would snap it
            // back. It settles on the nearest cover instead
            let isFlick = elapsed < 0.5
                && abs(position - start) < 1.5
                && (abs(travel) >= 5 || abs(velocity.x) >= 50)
            let target: Double
            if isFlick {
                let direction: Double
                if abs(travel) >= 5 {
                    direction = travel < 0 ? 1 : -1
                } else {
                    direction = velocity.x < 0 ? 1 : -1
                }
                target = start.rounded() + direction
            } else {
                // slow drag: continuous multi-cover, settle on
                // the nearest cover — but a light slow swipe
                // that moved >=5pt still advances one instead
                // of bouncing back
                var nearest = position.rounded()
                if nearest == start.rounded(), abs(travel) >= 5 {
                    nearest += travel < 0 ? 1 : -1
                }
                target = nearest
            }
            settle(to: target)
        case .cancelled:
            // system cancellation / vertical pass-through:
            // settle where we are, release the page scroll,
            // drop all pan state so the next swipe is clean
            isDragging = false
            isDraggingBinding?.wrappedValue = false
            panStartPosition = nil
            settle(to: position.rounded())
        }
    }

    private func settle(to target: Double) {
        // one shared settle: ease-out, no overshoot
        // (measured reference tail ~0.35-0.45s)
        withAnimation(.easeOut(duration: 0.42)) {
            position = target
        }
    }

    private func handleTap(relativeX: CGFloat, step: CGFloat, coverWidth: CGFloat) {
        guard step > 0, items.count > 0 else { return }
        let delta = Int((relativeX / step).rounded())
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
            settle(to: position.rounded() + Double(delta))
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

    static func totalHeight(containerSize: CGSize) -> CGFloat {
        coverWidth(containerSize: containerSize) * 3 / 2 + 18 + 72 + 18 + 24 + 7
    }

    private var carouselHeight: CGFloat {
        let coverHeight = Self.coverWidth(containerSize: containerSize) * 3 / 2
        return coverHeight + 18 + 72 + 18 + 24 + 7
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
        guard let onTintChange, items.count > 0 else { return }
        // interpolate between the two covers the position sits
        // between, so the page tint moves with the swipe
        let lower = Int(position.rounded(.down))
        let fraction = position - Double(lower)
        func color(at rawIndex: Int) -> UIColor? {
            let idx = ((rawIndex % items.count) + items.count) % items.count
            let cover = items[idx].cover ?? ""
            return CoverImageMemoryCache.shared.image(for: cover, downsampleWidth: 500)?.averageColor
        }
        if fraction < 0.01 || items.count == 1 {
            if let color = color(at: lower) {
                onTintChange(color, animated)
            } else {
                retryTint(animated: animated)
            }
            return
        }
        if let first = color(at: lower), let second = color(at: lower + 1) {
            onTintChange(first.blendedToward(second, fraction: CGFloat(fraction)), animated)
        } else if let color = color(at: clampedIndex) {
            onTintChange(color, animated)
        }
    }

    private func retryTint(animated: Bool) {
        // cover not in memory cache yet; retry once shortly,
        // unless the carousel has moved on meanwhile
        let mangaKey = items[safe: clampedIndex]?.key
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard items[safe: clampedIndex]?.key == mangaKey else { return }
            reportTint(animated: animated)
        }
    }
}


// MARK: - UIKit pan overlay

/// Transparent layer over the carousel covers owning pan and
/// tap. SwiftUI DragGesture (simultaneous with the page
/// ScrollView, competing with cover taps) kept dropping
/// small swipes entirely, so this reads UIPanGestureRecognizer
/// translation/velocity in window coordinates instead — the
/// page scrolling under the finger can't pollute them.
private struct CarouselPanOverlay: UIViewRepresentable {
    enum PanEvent {
        case began
        case changed(translation: CGPoint, velocity: CGPoint, elapsed: TimeInterval)
        case ended(translation: CGPoint, velocity: CGPoint, elapsed: TimeInterval)
        case cancelled
    }

    var onPan: (PanEvent) -> Void
    // tap x relative to the overlay center
    var onTap: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPan: onPan, onTap: onTap)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        context.coordinator.pan = pan
        context.coordinator.tap = tap
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // closures capture fresh step/coverWidth each render
        context.coordinator.onPan = onPan
        context.coordinator.onTap = onTap
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        // never leave the page scroll frozen behind us
        coordinator.restoreScroll()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onPan: (PanEvent) -> Void
        var onTap: (CGFloat) -> Void
        weak var pan: UIPanGestureRecognizer?
        weak var tap: UITapGestureRecognizer?

        private var locked = false
        private var verticalPassThrough = false
        private var startTime: Date?
        private weak var scrollView: UIScrollView?
        private var startOffset: CGPoint?
        private var didFreezeScroll = false

        init(onPan: @escaping (PanEvent) -> Void, onTap: @escaping (CGFloat) -> Void) {
            self.onPan = onPan
            self.onTap = onTap
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            // window coordinates: immune to the page (and this
            // overlay) moving under the finger
            let translation = gesture.translation(in: nil)
            let velocity = gesture.velocity(in: nil)
            let elapsed = startTime.map { Date().timeIntervalSince($0) } ?? 0
            switch gesture.state {
            case .began:
                locked = false
                verticalPassThrough = false
                startTime = Date()
                scrollView = Self.ancestorScrollView(of: gesture.view)
                startOffset = scrollView?.contentOffset
                onPan(.began)
            case .changed:
                if !locked, !verticalPassThrough {
                    if abs(translation.x) > abs(translation.y), abs(translation.x) >= 2 {
                        // horizontal lock: freeze the page where
                        // the touch started and kill its pan so
                        // it can't steal the rest of the drag
                        locked = true
                        freezeScroll()
                    } else if abs(translation.y) > abs(translation.x),
                              abs(translation.y) >= 6 {
                        // vertical-dominant: page scrolls as
                        // usual, carousel stays out of it
                        verticalPassThrough = true
                    }
                }
                if locked {
                    onPan(.changed(translation: translation, velocity: velocity, elapsed: elapsed))
                }
            case .ended:
                if locked {
                    onPan(.ended(translation: translation, velocity: velocity, elapsed: elapsed))
                } else {
                    onPan(.cancelled)
                }
                finish()
            case .cancelled, .failed:
                onPan(.cancelled)
                finish()
            default:
                break
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard !locked, let view = gesture.view else { return }
            let x = gesture.location(in: view).x - view.bounds.width / 2
            onTap(x)
        }

        private func finish() {
            restoreScroll()
            locked = false
            verticalPassThrough = false
            startTime = nil
            scrollView = nil
            startOffset = nil
        }

        private func freezeScroll() {
            guard let scrollView else { return }
            if let startOffset {
                scrollView.setContentOffset(startOffset, animated: false)
            }
            scrollView.panGestureRecognizer.isEnabled = false
            didFreezeScroll = true
        }

        func restoreScroll() {
            if didFreezeScroll {
                scrollView?.panGestureRecognizer.isEnabled = true
                didFreezeScroll = false
            }
        }

        private static func ancestorScrollView(of view: UIView?) -> UIScrollView? {
            var current = view?.superview
            while let candidate = current {
                if let scrollView = candidate as? UIScrollView {
                    return scrollView
                }
                current = candidate.superview
            }
            return nil
        }

        // MARK: UIGestureRecognizerDelegate

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // track alongside the page ScrollView's pan until
            // direction is decided; horizontal lock then
            // disables it. Tap never runs with pan, so a drag
            // can't also fire a tap on release
            if otherGestureRecognizer === tap || gestureRecognizer === tap {
                return false
            }
            return otherGestureRecognizer.view is UIScrollView
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === tap {
                return !locked
            }
            return true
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
