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

    // continuous scroll position: integer = a cover centered,
    // fraction = mid-swipe. Offset/scale/tilt/title/tint are
    // all functions of it, so a small swipe moves everything
    // together instead of dragging then snapping (glak)
    @State private var position: Double = 0
    @State private var dragStartPosition: Double?
    @State private var isDragging = false
    // translation.x where the drag turned horizontal-dominant;
    // subtracting it stops the covers jumping when a diagonal
    // swipe crosses into horizontal territory
    @State private var dragStartX: CGFloat?
    @State private var autoAdvancePausedUntil: Date = .distantPast
    @State private var isVisible = false

    @ObservedObject private var titleStore = TitleTranslationStore.shared
    @EnvironmentObject private var path: NavigationCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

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
                                autoAdvancePausedUntil = Date().addingTimeInterval(15)
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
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
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            if abs(value.translation.width) > abs(value.translation.height) {
                                if dragStartX == nil {
                                    dragStartX = value.translation.width
                                    dragStartPosition = position
                                    isDragging = true
                                }
                                // small finger travel per cover
                                // (~0.55 step) so a light swipe
                                // carries to the next cover, but
                                // one swipe moves at most one
                                // cover (glak: fast swipes skipped
                                // one) — clamp the drag itself so
                                // the covers never travel two steps
                                // and snap back
                                let travel = value.translation.width - (dragStartX ?? 0)
                                let start = dragStartPosition ?? position
                                position = min(
                                    max(start - Double(travel / (step * 0.55)), start - 1),
                                    start + 1
                                )
                            }
                        }
                        .onEnded { value in
                            dragStartX = nil
                            isDragging = false
                            autoAdvancePausedUntil = Date().addingTimeInterval(15)
                            let start = dragStartPosition ?? position
                            dragStartPosition = nil
                            guard abs(value.translation.width) > abs(value.translation.height) else {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                                    position = start.rounded()
                                }
                                return
                            }
                            // settle on the nearest cover to the
                            // predicted landing spot, at most ONE
                            // cover per swipe however hard the
                            // flick; seamless loop via
                            // wrappedDistance
                            let predicted = start
                                - Double(value.predictedEndTranslation.width / (step * 0.55))
                            let target = min(max(predicted.rounded(), start.rounded() - 1),
                                             start.rounded() + 1)
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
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
                    }
                    .padding(.horizontal, 24)
                    .frame(minHeight: 52, alignment: .top)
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
        .onReceive(timer) { _ in
            // don't advance (or burn tint reports) while off screen:
            // another tab, a pushed detail page, or backgrounded
            guard isVisible, scenePhase == .active,
                  items.count > 1, Date() >= autoAdvancePausedUntil else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                position += 1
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
        coverWidth(containerSize: containerSize) * 3 / 2 + 18 + 52 + 18 + 24 + 7
    }

    private var carouselHeight: CGFloat {
        let coverHeight = Self.coverWidth(containerSize: containerSize) * 3 / 2
        return coverHeight + 18 + 52 + 18 + 24 + 7
    }

    private func subtitleText(for manga: AidokuRunner.Manga) -> String {
        var parts: [String] = []
        if manga.status != .unknown {
            parts.append(manga.status.title)
        }
        if let authors = manga.authors, !authors.isEmpty {
            parts.append(authors.joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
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
