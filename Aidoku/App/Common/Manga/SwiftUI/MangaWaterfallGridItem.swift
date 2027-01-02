//
//  MangaWaterfallGridItem.swift
//  Aidoku
//
//  A grid item that keeps its cover's original aspect ratio instead of
//  cropping it into a uniform 2:3 frame, for use in waterfall layouts.
//  The title and tag chips sit below the cover (nhentai-style), with an
//  optional language badge on the cover's top-left corner and an
//  optional source badge on its top-right corner (history only).
//

import AidokuRunner
import Foundation
import SwiftUI

/// Shared metrics for waterfall items with text below the cover. Every
/// waterfall surface (SwiftUI and UIKit) derives its item heights from
/// these numbers, so heights are known before anything renders and the
/// layout never has to reflow once text appears.
enum WaterfallItemMetrics {
    static let textTopSpacing: CGFloat = 6
    static let titleFont = UIFont.systemFont(ofSize: 15, weight: .medium)
    static let titleLineHeight: CGFloat = 20
    static let titleMaxLines = 3
    static let tagsTopSpacing: CGFloat = 4
    static let tagFont = UIFont.systemFont(ofSize: 11)
    static let tagChipHeight: CGFloat = 21
    static let tagRowSpacing: CGFloat = 4
    static let tagChipSpacing: CGFloat = 6
    static let tagChipHorizontalPadding: CGFloat = 16 // 8 on each side
    static let tagMaxRows = 2

    // text measurement is the same cost every time for the same text at
    // the same width, so measure once and remember (AENHT's CardMetrics
    // does the same); bounded so a long session can't grow these forever
    private static var titleLineCache: [String: Int] = [:]
    private static var tagRowsCache: [String: [[String]]] = [:]
    private static let cacheLock = NSLock()

    // the source listing grid can scale its text with a user setting;
    // every other surface calls with the default scale of 1 and gets
    // exactly the shipped metrics
    static func scaledTitleFont(scale: CGFloat) -> UIFont {
        scale == 1 ? titleFont : UIFont.systemFont(ofSize: 15 * scale, weight: .medium)
    }

    static func scaledTagFont(scale: CGFloat) -> UIFont {
        scale == 1 ? tagFont : UIFont.systemFont(ofSize: 11 * scale)
    }

    static func titleLineCount(title: String, width: CGFloat, scale: CGFloat = 1) -> Int {
        guard width > 0 else { return 1 }
        guard !title.isEmpty else { return 0 }
        let cacheKey = "\(width)|\(scale)|\(title)"
        cacheLock.lock()
        let cached = titleLineCache[cacheKey]
        cacheLock.unlock()
        if let cached { return cached }
        let font = scaledTitleFont(scale: scale)
        let rect = (title as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        let lines = Int(ceil(rect.height / font.lineHeight))
        let result = min(max(lines, 1), titleMaxLines)
        cacheLock.lock()
        if titleLineCache.count > 4096 { titleLineCache.removeAll() }
        titleLineCache[cacheKey] = result
        cacheLock.unlock()
        return result
    }

    /// Greedy packing of tag chips into at most `tagMaxRows` rows.
    static func tagRows(tags: [String], width: CGFloat, scale: CGFloat = 1) -> [[String]] {
        guard !tags.isEmpty, width > 0 else { return [] }
        let cacheKey = "\(width)|\(scale)|\(tags.joined(separator: "\u{1}"))"
        cacheLock.lock()
        let cached = tagRowsCache[cacheKey]
        cacheLock.unlock()
        if let cached { return cached }
        let result = packTagRows(tags: tags, width: width, scale: scale)
        cacheLock.lock()
        if tagRowsCache.count > 4096 { tagRowsCache.removeAll() }
        tagRowsCache[cacheKey] = result
        cacheLock.unlock()
        return result
    }

    private static func packTagRows(tags: [String], width: CGFloat, scale: CGFloat = 1) -> [[String]] {
        var rows: [[String]] = []
        var current: [String] = []
        var currentWidth: CGFloat = 0
        let font = scaledTagFont(scale: scale)
        for tag in tags {
            let chipWidth = ceil((tag as NSString).size(withAttributes: [.font: font]).width)
                + tagChipHorizontalPadding
            let needed = current.isEmpty ? chipWidth : currentWidth + tagChipSpacing + chipWidth
            if needed <= width {
                current.append(tag)
                currentWidth = needed
            } else {
                // only close out the row if it holds anything: when the
                // first tag alone is wider than the column, the old code
                // appended the empty row anyway — a phantom blank row
                // that also burned one of the capped rows, dropping the
                // tags that followed it
                if !current.isEmpty {
                    rows.append(current)
                    if rows.count == tagMaxRows { return rows }
                }
                current = [tag]
                currentWidth = chipWidth
            }
        }
        if !current.isEmpty, rows.count < tagMaxRows {
            rows.append(current)
        }
        return rows
    }

    /// Height of the text block (title + tag chips) below a cover of the
    /// given width. Zero when there is nothing to show.
    static func textHeight(title: String, tags: [String], width: CGFloat, scale: CGFloat = 1) -> CGFloat {
        var height: CGFloat = 0
        let lines = titleLineCount(title: title, width: width, scale: scale)
        if lines > 0 {
            height += textTopSpacing + CGFloat(lines) * titleLineHeight * scale
        }
        let rows = tagRows(tags: tags, width: width, scale: scale).count
        if rows > 0 {
            height += tagsTopSpacing + CGFloat(rows) * tagChipHeight * scale + CGFloat(rows - 1) * tagRowSpacing
        }
        return height
    }
}

/// Language badge text for a cover. Manga data has no per-manga language
/// field, so a badge is only shown when the language is unambiguous:
/// either a chapter's own language, or a source that declares exactly
/// one language. Display form is the primary code, uppercased (ZH, EN…).
enum CoverLanguageBadge {
    static func text(forLanguageCode code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        let primary = code.split(separator: "-").first.map(String.init) ?? code
        return primary.uppercased()
    }

    static func text(for source: AidokuRunner.Source?) -> String? {
        guard let source, source.languages.count == 1 else { return nil }
        return text(forLanguageCode: source.languages.first)
    }
}

struct MangaWaterfallGridItem: View {
    var source: AidokuRunner.Source?
    let title: String
    let coverImage: String
    var bookmarked: Bool = false
    let aspectRatio: CGFloat // width / height
    var tags: [String] = []
    var language: String?
    var sourceBadge: String?
    var itemWidth: CGFloat = 0
    // only the source listing grid passes sizes (its own setting);
    // other surfaces keep the shipped 15/caption2
    var titleFontSize: CGFloat = 15
    var tagFontSize: CGFloat?
    // when all three are set, a translate badge sits on the cover's
    // bottom-right corner; surfaces that don't pass them get no badge
    var translateSourceKey: String? = nil
    var translateMangaKey: String? = nil
    var translateOriginalTitle: String? = nil
    var translateTranslated: Bool = false
    var translateBusy: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            coverView

            if !title.isEmpty {
                Text(title)
                    .foregroundStyle(.primary)
                    .font(.system(size: titleFontSize, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .lineLimit(WaterfallItemMetrics.titleMaxLines)
                    .padding(.top, WaterfallItemMetrics.textTopSpacing)
            }

            if !tags.isEmpty {
                tagChips
            }
        }
    }

    @ViewBuilder
    private var coverView: some View {
        let view = Rectangle()
            .fill(Color.clear)
            .aspectRatio(min(max(aspectRatio, 0.2), 5), contentMode: .fill)
            .background {
                SourceImageView(
                    source: source,
                    imageUrl: coverImage,
                    downsampleWidth: 400
                )
            }
            .overlay(
                languageBadgeView,
                alignment: .topLeading
            )
            .overlay(
                trailingBadgeView,
                alignment: .topTrailing
            )
            .overlay(
                translateBadgeView,
                alignment: .bottomTrailing
            )
            .contentShape(RoundedRectangle(cornerRadius: 5))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: 1)
            )
        // no drawingGroup: rasterizing every cover offscreen as it scrolls
        // into view is what made waterfall scrolling stutter and heat up
        view
    }

    @ViewBuilder
    private var languageBadgeView: some View {
        if let language, !language.isEmpty {
            Text(language.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(5)
        }
    }

    @ViewBuilder
    private var trailingBadgeView: some View {
        if let sourceBadge, !sourceBadge.isEmpty {
            Text(sourceBadge)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(5)
        } else if bookmarked {
            Image("bookmark")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.tint)
                .frame(width: 17, height: 27, alignment: .topTrailing)
                .padding(.trailing, 8)
        }
    }

    @ViewBuilder
    private var translateBadgeView: some View {
        if let translateSourceKey, let translateMangaKey, let translateOriginalTitle {
            TitleTranslateButton(
                sourceKey: translateSourceKey,
                mangaKey: translateMangaKey,
                originalTitle: translateOriginalTitle,
                translated: translateTranslated,
                busy: translateBusy
            )
            .equatable()
            .padding(5)
        }
    }

    private var tagChips: some View {
        let rows = WaterfallItemMetrics.tagRows(
            tags: tags,
            width: itemWidth,
            scale: titleFontSize / 15
        )
        return VStack(alignment: .leading, spacing: WaterfallItemMetrics.tagRowSpacing) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: WaterfallItemMetrics.tagChipSpacing) {
                    ForEach(rows[row], id: \.self) { tag in
                        LabelView(text: tag, fontSize: tagFontSize)
                    }
                }
            }
        }
        .padding(.top, WaterfallItemMetrics.tagsTopSpacing)
    }
}

/// Greedy shortest-column distribution for SwiftUI waterfall layouts.
enum WaterfallDistributor {
    static func distribute(
        count: Int,
        columns: Int,
        heightForItem: (Int) -> CGFloat
    ) -> [[Int]] {
        guard columns > 0 else { return [] }
        var result = [[Int]](repeating: [], count: columns)
        var heights = [CGFloat](repeating: 0, count: columns)
        for index in 0..<count {
            var column = 0
            for candidate in 1..<columns where heights[candidate] < heights[column] {
                column = candidate
            }
            result[column].append(index)
            heights[column] += heightForItem(index)
        }
        return result
    }
}

/// Memoizes waterfall distributions so that late-arriving cover aspect
/// ratios (or other view updates) don't reshuffle items that are already
/// on screen. A distribution is recomputed only when its signature
/// changes (entries or column count).
final class WaterfallDistributionCache {
    /// Shared by every SwiftUI waterfall surface, so a distribution
    /// survives its view being torn down and rebuilt (e.g. when a sheet
    /// is presented over the page and dismissed again).
    static let shared = WaterfallDistributionCache()

    private var distributions: [String: [[Int]]] = [:]
    private var signatures: [String: String] = [:]
    private var storedValues: [String: [String: CGFloat]] = [:]
    private var pinnedColumns: [String: [String: Int]] = [:]
    private var pinnedSignatures: [String: String] = [:]

    /// Distribute items into columns, pinning each item (by key) to the
    /// column it first lands in. Later calls — a cover's real aspect
    /// ratio arriving, another page appending — keep every pinned item
    /// in its column and only place new items into the currently
    /// shortest column, so nothing on screen ever swaps places; a
    /// revised height only shifts items within their own column. The
    /// signature scopes the pins: when it changes (column count or
    /// item width), items are redistributed from scratch.
    func pinnedDistribution(
        key: String,
        signature: String,
        itemKeys: [String],
        columns: Int,
        heightForItem: (Int) -> CGFloat
    ) -> [[Int]] {
        guard columns > 0 else { return [] }
        if pinnedSignatures[key] != signature {
            pinnedColumns[key] = [:]
            pinnedSignatures[key] = signature
        }
        var pins = pinnedColumns[key] ?? [:]
        if pins.count > 20000 { pins = [:] }
        var result = [[Int]](repeating: [], count: columns)
        var heights = [CGFloat](repeating: 0, count: columns)
        // pinned items first, so new items balance against real totals
        for (index, itemKey) in itemKeys.enumerated() {
            guard let column = pins[itemKey], column < columns else { continue }
            result[column].append(index)
            heights[column] += heightForItem(index)
        }
        for (index, itemKey) in itemKeys.enumerated() where pins[itemKey] == nil {
            var column = 0
            for candidate in 1..<columns where heights[candidate] < heights[column] {
                column = candidate
            }
            pins[itemKey] = column
            result[column].append(index)
            heights[column] += heightForItem(index)
        }
        // pinned items were collected before new ones; restore the
        // original order inside each column
        for column in result.indices { result[column].sort() }
        pinnedColumns[key] = pins
        return result
    }

    func distribution(key: String, signature: String, compute: () -> [[Int]]) -> [[Int]] {
        if signatures[key] == signature, let cached = distributions[key] {
            return cached
        }
        let result = compute()
        distributions[key] = result
        signatures[key] = signature
        return result
    }

    /// Aspect ratios captured when a distribution was computed, so items
    /// render with the exact ratios their placement assumed.
    func setValues(_ values: [String: CGFloat], for key: String) {
        storedValues[key] = values
    }

    func values(for key: String) -> [String: CGFloat]? {
        storedValues[key]
    }
}
