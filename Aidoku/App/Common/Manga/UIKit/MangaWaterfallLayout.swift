//
//  MangaWaterfallLayout.swift
//  Aidoku
//
//  A masonry (waterfall) collection view layout: items keep the real
//  aspect ratio of their cover, so heights stagger like a waterfall.
//  Source data carries no cover size, so a cover first lays out at the
//  default 2:3 and its height is revised once the image loads and the
//  real ratio is known. Each item is pinned to the column it first
//  lands in, so that revision only shifts items within their own
//  column — nothing ever swaps columns or places. Frames are cached
//  per layout pass, so scrolling performs no per-frame work.
//

import UIKit

protocol MangaWaterfallLayoutDelegate: AnyObject {
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        aspectRatioForItemAt indexPath: IndexPath
    ) -> CGFloat

    /// Height of the text block (title + tag chips) shown below the cover
    /// for the item at the given width. Zero for cover-only items.
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        textHeightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat

    /// A stable identifier for the item, if the data source has one.
    /// When provided, the layout pins the item to the column it first
    /// lands in (per column count): when the cover's real aspect ratio
    /// arrives and heights are revised, the item only moves within
    /// that column, never swaps places with another item.
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        itemIdentifierAt indexPath: IndexPath
    ) -> AnyHashable?
}

extension MangaWaterfallLayoutDelegate {
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        aspectRatioForItemAt indexPath: IndexPath
    ) -> CGFloat {
        2.0 / 3.0
    }

    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        textHeightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        0
    }

    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        itemIdentifierAt indexPath: IndexPath
    ) -> AnyHashable? {
        nil
    }
}

final class MangaWaterfallLayout: UICollectionViewLayout {
    weak var delegate: MangaWaterfallLayoutDelegate?

    var itemSpacing: CGFloat = OldMangaCollectionViewController.itemSpacing
    var sectionInset: UIEdgeInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    var headerHeight: CGFloat = 0

    /// Column counts supplied by the owning controller. Nil follows the
    /// global custom rows; the library sets its own counts so its
    /// waterfall sizes independently of the global setting.
    var rowsOverride: (portrait: Int, landscape: Int)?

    private var cellAttributes: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var headerAttributes: UICollectionViewLayoutAttributes?
    private var contentHeight: CGFloat = 0

    /// Column each item first landed in, keyed by item identifier and
    /// column count (rotating or changing the column count reassigns).
    private var pinnedColumns: [AnyHashable: Int] = [:]


    override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0, height: contentHeight)
    }

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        cellAttributes.removeAll()
        headerAttributes = nil

        let width = collectionView.bounds.width
        let isLandscape = width > collectionView.bounds.height
        let unclampedColumns = if let rowsOverride {
            isLandscape ? rowsOverride.landscape : rowsOverride.portrait
        } else {
            OldMangaCollectionViewController.getGridItemsPerRow(
                containerWidth: width,
                isLandscape: isLandscape,
                layout: .custom
            )
        }
        let columns = max(1, unclampedColumns)
        let contentWidth = width - sectionInset.left - sectionInset.right
        // AENHT's GalleryList floors the card width to a half point, so
        // every column is the same width and frames land on exact
        // half-point boundaries instead of accumulating fractions
        let columnWidth = max(
            1,
            floor(((contentWidth - CGFloat(columns - 1) * itemSpacing) / CGFloat(columns)) * 2) / 2
        )

        var columnHeights = [CGFloat](repeating: sectionInset.top, count: columns)

        if headerHeight > 0 {
            let attributes = UICollectionViewLayoutAttributes(
                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                with: IndexPath(item: 0, section: 0)
            )
            attributes.frame = CGRect(x: 0, y: 0, width: width, height: headerHeight)
            headerAttributes = attributes
            columnHeights = [CGFloat](repeating: headerHeight, count: columns)
        }

        for section in 0..<collectionView.numberOfSections {
            if section > 0 {
                let start = (columnHeights.max() ?? sectionInset.top) + itemSpacing
                columnHeights = [CGFloat](repeating: start, count: columns)
            }
            for item in 0..<collectionView.numberOfItems(inSection: section) {
                let indexPath = IndexPath(item: item, section: section)
                let textHeight = delegate?.waterfallLayout(
                    self,
                    textHeightForItemAt: indexPath,
                    width: columnWidth
                ) ?? 0
                // real cover ratio (default 2:3 until the cover loads)
                // + the full measured title/tag block, rounded up: the
                // frame always contains the whole title, and the next
                // item in the column starts below it
                let ratio = delegate?.waterfallLayout(self, aspectRatioForItemAt: indexPath) ?? (2.0 / 3.0)
                let height = ceil(columnWidth / min(max(ratio, 0.2), 5) + textHeight)

                let pinKey = delegate?.waterfallLayout(self, itemIdentifierAt: indexPath)
                    .map { AnyHashable("\($0)|\(columns)") }
                let column: Int
                if let pinKey, let pinned = pinnedColumns[pinKey], pinned < columns {
                    // already placed once: stay in this column even if
                    // a revised height would now fit better elsewhere
                    column = pinned
                } else {
                    var shortest = 0
                    for index in 1..<columns where columnHeights[index] < columnHeights[shortest] {
                        shortest = index
                    }
                    column = shortest
                    if let pinKey {
                        if pinnedColumns.count > 20000 { pinnedColumns.removeAll() }
                        pinnedColumns[pinKey] = column
                    }
                }

                let x = sectionInset.left + CGFloat(column) * (columnWidth + itemSpacing)
                let y = columnHeights[column]
                let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                attributes.frame = CGRect(x: x, y: y, width: columnWidth, height: height)
                cellAttributes[indexPath] = attributes
                columnHeights[column] = y + height + itemSpacing
            }
        }

        let maxHeight = columnHeights.max() ?? sectionInset.top
        contentHeight = if cellAttributes.isEmpty {
            maxHeight
        } else {
            maxHeight - itemSpacing + sectionInset.bottom
        }
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var result = cellAttributes.values.filter { $0.frame.intersects(rect) }
        if let headerAttributes, headerAttributes.frame.intersects(rect) {
            result.append(headerAttributes)
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        cellAttributes[indexPath]
    }

    override func layoutAttributesForSupplementaryView(
        ofKind elementKind: String,
        at indexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        elementKind == UICollectionView.elementKindSectionHeader ? headerAttributes : nil
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let oldBounds = collectionView?.bounds else { return false }
        return oldBounds.width != newBounds.width || oldBounds.height != newBounds.height
    }
}
