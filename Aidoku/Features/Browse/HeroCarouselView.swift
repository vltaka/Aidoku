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
    var onTintChange: ((UIColor?) -> Void)?

    @State private var index: Int = 0
    @State private var dragOffset: CGFloat = 0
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
        min(max(index, 0), max(items.count - 1, 0))
    }

    // shortest signed distance around the ring, so advancing
    // from the last cover to the first slides one step instead
    // of sweeping the whole row backwards
    private func wrappedDistance(offset: Int) -> CGFloat {
        guard items.count > 1 else { return CGFloat(offset - clampedIndex) }
        var raw = offset - clampedIndex
        if raw > items.count / 2 {
            raw -= items.count
        } else if raw < -items.count / 2 {
            raw += items.count
        }
        return CGFloat(raw)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            // center cover sized from the reference app: on iPad
            // about 22.5% of the width; sides scale down from it
            // and run to both screen edges
            let coverWidth = Self.coverWidth(containerSize: CGSize(width: width, height: containerSize.height))
            let coverHeight = coverWidth * 3 / 2
            // horizontal distance between neighboring cover centers;
            // smaller than the cover width so covers overlap
            let step = coverWidth * 0.72

            VStack(spacing: 14) {
                ZStack {
                    ForEach(items.indices, id: \.self) { offset in
                        // finger left (dragOffset < 0) moves covers left and
                        // brings the next cover in from the right
                        let distance = wrappedDistance(offset: offset) + dragOffset / step
                        let scale = max(0.55, 1 - abs(distance) * 0.13)
                        MangaCoverView(
                            source: source,
                            coverImage: items[offset].cover ?? "",
                            width: coverWidth,
                            height: coverHeight,
                            downsampleWidth: 500,
                            languageBadgeText: CoverLanguageBadge.text(for: source)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .scaleEffect(scale)
                        // covers run to both screen edges like the
                        // reference app: three-plus visible on each
                        // side, scaling 87% / 74% / 61% and dimming
                        // outward; the farthest fades at the edge
                        .opacity(max(0, 1 - abs(distance) * 0.16)
                            * min(1, max(0, (3.9 - abs(distance)) / 0.7)))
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
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    index = offset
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
                                }
                                dragOffset = value.translation.width - (dragStartX ?? 0)
                            }
                        }
                        .onEnded { value in
                            dragStartX = nil
                            guard abs(value.translation.width) > abs(value.translation.height) else {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    dragOffset = 0
                                }
                                return
                            }
                            autoAdvancePausedUntil = Date().addingTimeInterval(15)
                            let predicted = value.predictedEndTranslation.width
                            // seamless loop both ways: last -> first
                            // and first -> last slide one step
                            // (wrappedDistance keeps it one step,
                            // never a sweep across the whole row)
                            var newIndex = clampedIndex
                            if predicted < -40, items.count > 1 {
                                newIndex = (clampedIndex + 1) % items.count
                            } else if predicted > 40, items.count > 1 {
                                newIndex = (clampedIndex - 1 + items.count) % items.count
                            }
                            withAnimation(.easeInOut(duration: 0.35)) {
                                index = newIndex
                                dragOffset = 0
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
                    .frame(minHeight: 58, alignment: .top)
                }

                if items.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(items.indices, id: \.self) { offset in
                            Circle()
                                .fill(offset == clampedIndex ? Color.primary : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                        }
                    }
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
                index = (clampedIndex + 1) % items.count
            }
        }
        .onChange(of: clampedIndex) { _ in
            reportTint()
        }
        .onChange(of: items.map { $0.key }) { _ in
            index = 0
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
            return min(containerSize.width * 0.225, 320)
        }
        var width = min(containerSize.width * 0.58, 240)
        if containerSize.height > 0 {
            width = min(width, containerSize.height * 0.58 * 2 / 3)
        }
        return width
    }

    static func totalHeight(containerSize: CGSize) -> CGFloat {
        coverWidth(containerSize: containerSize) * 3 / 2 + 10 + 48 + 10 + 7
    }

    private var carouselHeight: CGFloat {
        let coverHeight = Self.coverWidth(containerSize: containerSize) * 3 / 2
        return coverHeight + 14 + 58 + 14 + 7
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

    private func reportTint() {
        guard let onTintChange, let current = items[safe: clampedIndex] else { return }
        let cover = current.cover ?? ""
        let mangaKey = current.key
        // the cover is usually already in the memory cache from the
        // carousel cell itself; if not, retry once shortly after
        if let image = CoverImageMemoryCache.shared.image(for: cover, downsampleWidth: 500) {
            onTintChange(image.averageColor)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                // the carousel may have moved on (auto-advance,
                // swipe, source switch) while waiting; a stale
                // cover's tint must not overwrite the current one
                guard items[safe: clampedIndex]?.key == mangaKey,
                      (items[safe: clampedIndex]?.cover ?? "") == cover else { return }
                if let image = CoverImageMemoryCache.shared.image(for: cover, downsampleWidth: 500) {
                    onTintChange(image.averageColor)
                }
            }
        }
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
