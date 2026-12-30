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
    // drag state lives in @GestureState so the system resets it
    // when the gesture ends OR is cancelled (page scroll or a
    // cover tap stealing it); plain @State left a stale start
    // behind and the next swipe froze (glak)
    struct DragState: Equatable {
        var startX: CGFloat?
        var startPosition: Double?
        var locked = false
        // for flick detection (frame-measured from the
        // reference: a quick flick always lands exactly one
        // cover over, ~0.45s ease-out settle, no bounce)
        var startTime: Date?
        var lastTime: Date?
        var lastX: CGFloat = 0
        var prevTime: Date?
        var prevX: CGFloat = 0
        // fastest signed sample-to-sample velocity seen during
        // the gesture: a real flick decelerates before the
        // finger lifts, so release velocity alone misses it
        // (8 of 9 flicks bounced back on device, glak)
        var peakVelocity: CGFloat = 0
    }
    @GestureState private var dragState = DragState()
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
                        .onTapGesture {
                            if offset == clampedIndex {
                                path.push(MangaViewController(
                                    source: source,
                                    manga: items[offset],
                                    parent: path.rootViewController
                                ))
                            } else {
                                timerResetID += 1
                                withAnimation(.easeOut(duration: 0.42)) {
                                    position += Double(wrappedDistance(offset: offset))
                                }
                            }
                        }
                    }
                }
                .frame(width: width, height: coverHeight)
                .contentShape(Rectangle())
                // simultaneous, horizontal-dominant only: a plain
                // DragGesture here swallows vertical drags and the
                // page can't scroll when the finger starts on the
                // carousel
                .simultaneousGesture(
                    // global coordinates: the page scrolling under
                    // the finger must not pollute the translation
                    // (local height grew with scroll and flipped
                    // the horizontal test mid-drag, freezing the
                    // carousel after one cover — glak)
                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .updating($dragState) { value, state, _ in
                            if state.startTime == nil {
                                state.startTime = value.time
                            }
                            state.prevTime = state.lastTime
                            state.prevX = state.lastX
                            state.lastTime = value.time
                            state.lastX = value.translation.width
                            if let prevTime = state.prevTime {
                                let dt = value.time.timeIntervalSince(prevTime)
                                if dt >= 0.008, dt < 0.1 {
                                    let sample = (value.translation.width - state.prevX) / CGFloat(dt)
                                    if abs(sample) > abs(state.peakVelocity) {
                                        state.peakVelocity = sample
                                    }
                                }
                            }
                            // horizontal lock: once a drag turns
                            // horizontal-dominant it stays locked;
                            // height is never re-judged, so a
                            // slight vertical drift can't kill a
                            // continuous multi-cover drag
                            if !state.locked,
                               abs(value.translation.width) > abs(value.translation.height) {
                                state.locked = true
                                state.startX = value.translation.width
                                state.startPosition = position
                            }
                        }
                        .onChanged { value in
                            guard dragState.locked,
                                  let startX = dragState.startX,
                                  let start = dragState.startPosition,
                                  step > 0 else { return }
                            if !isDragging {
                                isDragging = true
                                isDraggingBinding?.wrappedValue = true
                            }
                            // 1:1 finger tracking (frame-measured:
                            // the old 0.55-step gain moved covers
                            // ~1.8x the finger, so a flick itself
                            // dragged past several covers)
                            let travel = value.translation.width - startX
                            var next = start - Double(travel / step)
                            // while the gesture could still be a
                            // flick (<350ms), soft-clamp the
                            // visual position to start ±1 so the
                            // cover never runs ahead of the
                            // one-cover landing; excess movement
                            // is damped, not hard-stopped, so
                            // there's no stuck feeling. A held
                            // slow drag passes 350ms and the
                            // clamp lifts for continuous
                            // multi-cover dragging
                            let elapsed = dragState.startTime
                                .map { value.time.timeIntervalSince($0) } ?? 1
                            if elapsed < 0.35 {
                                let delta = next - start
                                if abs(delta) > 1 {
                                    next = start + (delta > 0 ? 1 : -1)
                                        + (delta - (delta > 0 ? 1 : -1)) * 0.12
                                }
                            }
                            position = next
                        }
                        .onEnded { value in
                            isDragging = false
                            isDraggingBinding?.wrappedValue = false
                            // manual swipe: auto-advance re-times
                            // 5s from release
                            timerResetID += 1
                            guard dragState.locked,
                                  dragState.startX != nil,
                                  let start = dragState.startPosition,
                                  step > 0 else {
                                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42)) {
                                    position = position.rounded()
                                }
                                return
                            }
                            // full travel from touch-down, not
                            // from the lock point: subtracting the
                            // lock offset (~8-12pt) shrank a real
                            // ~25pt flick below every threshold
                            let travel = value.translation.width
                            let duration = dragState.startTime
                                .map { value.time.timeIntervalSince($0) } ?? 1
                            // release velocity from the last two
                            // samples (pt/s, finger space)
                            var velocity: CGFloat = 0
                            if let lastTime = dragState.lastTime,
                               let prevTime = dragState.prevTime {
                                let dt = lastTime.timeIntervalSince(prevTime)
                                if dt > 0.005 {
                                    velocity = (dragState.lastX - dragState.prevX) / CGFloat(dt)
                                }
                            }
                            let averageVelocity = duration > 0
                                ? travel / CGFloat(duration) : 0
                            if velocity == 0 {
                                velocity = averageVelocity
                            }
                            // system velocity projection: how far
                            // the finger would coast past release
                            let predictedDelta = value.predictedEndTranslation.width
                                - value.translation.width
                            // flick = short gesture with any one
                            // clear signal (peak speed, average
                            // speed, coast projection, or plain
                            // distance). The old AND of <250ms
                            // with >500pt/s end velocity or
                            // >30pt post-lock travel missed real
                            // flicks: the finger decelerates
                            // before lifting, so end velocity
                            // reads near zero (glak, 8/9 bounce)
                            let isFlick = abs(travel) >= 10 && (
                                (duration < 0.35 && (
                                    abs(dragState.peakVelocity) > 250
                                        || abs(averageVelocity) > 100
                                        || abs(predictedDelta) > 15
                                        || abs(travel) > 24
                                )) || abs(velocity) > 350
                            )
                            let target: Double
                            if isFlick {
                                // quick flick: exactly one cover
                                // in the flick direction, however
                                // far/fast it was — and no
                                // distance threshold, a light
                                // flick still advances instead of
                                // bouncing back (glak)
                                let direction: Double = travel < 0 ? 1 : -1
                                target = start.rounded() + direction
                            } else if abs(velocity) > 150 {
                                // slow drag released with some
                                // speed: direction wins early —
                                // past a quarter cover in the
                                // release direction advances,
                                // instead of needing half
                                if velocity < 0 {
                                    target = (position + 0.75).rounded(.down)
                                } else {
                                    target = (position - 0.75).rounded(.up)
                                }
                            } else {
                                // slow drag, gentle release:
                                // settle on the nearest cover
                                target = position.rounded()
                            }
                            // one shared settle: strong ease-out
                            // decay, no overshoot, no uniform
                            // drift back (measured reference
                            // tail ~0.35s, velocity decaying
                            // every frame)
                            let settleDistance = abs(target - position)
                            let settleDuration = min(0.45, max(0.32, 0.32 + settleDistance * 0.13))
                            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: settleDuration)) {
                                position = target
                            }
                        }
                )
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
        .onChange(of: dragState.locked) { locked in
            // gesture cancelled without onEnded: GestureState
            // reset flips locked back, releasing the page scroll
            if !locked, isDragging {
                isDragging = false
                isDraggingBinding?.wrappedValue = false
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
