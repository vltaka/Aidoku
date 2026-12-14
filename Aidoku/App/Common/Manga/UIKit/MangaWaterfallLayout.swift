//
//  MangaWaterfallLayout.swift
//  Aidoku
//
//  A masonry (waterfall) collection view layout: items keep the aspect
//  ratio of their cover image instead of being cropped into a uniform
//  grid. Frames for every item are computed once per layout pass and
//  cached, so scrolling performs no per-frame work.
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
    /// When provided, the layout pins the height it computes for that
    /// item (per column width) and keeps serving the pin while the
    /// inputs stay the same, so an unrelated relayout can't move items
    /// that are already placed. When the inputs genuinely change —
    /// the cover's real aspect ratio arriving after the first layout
    /// measured with the default, or the displayed title changing —
    /// the pin is revised to match, because the cell renders from the
    /// current inputs and a frozen height leaves its title tucked
    /// under the next cover or spilling over it.
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        itemIdentifierAt indexPath: IndexPath
    ) -> AnyHashable?
}

extension MangaWaterfallLayoutDelegate {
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
    weak var delegate: MangaWaterfallLayoutDelegate? {
        didSet {
            if oldValue !== delegate { invalidateLayout() }
        }
    }

    var itemSpacing: CGFloat = OldMangaCollectionViewController.itemSpacing {
        didSet {
            if oldValue != itemSpacing { invalidateLayout() }
        }
    }
    var sectionInset: UIEdgeInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16) {
        didSet {
            if oldValue != sectionInset { invalidateLayout() }
        }
    }
    var headerHeight: CGFloat = 0 {
        didSet {
            if oldValue != headerHeight { invalidateLayout() }
        }
    }

    /// Column counts supplied by the owning controller. Nil follows the
    /// global custom rows; the library sets its own counts so its
    /// waterfall sizes independently of the global setting.
    var rowsOverride: (portrait: Int, landscape: Int)? {
        didSet {
            if oldValue?.portrait != rowsOverride?.portrait || oldValue?.landscape != rowsOverride?.landscape {
                invalidateLayout()
            }
        }
    }

    private struct Geometry: Equatable {
        let collectionViewID: ObjectIdentifier
        let boundsSize: CGSize
        let columns: Int
        let itemSpacing: CGFloat
        let sectionInset: UIEdgeInsets
        let headerHeight: CGFloat
        let portraitRows: Int?
        let landscapeRows: Int?
        let itemCounts: [Int]
    }

    private var needsRebuild = true
    private var preparedGeometry: Geometry?
    private var cellAttributes: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var columnAttributes: [[UICollectionViewLayoutAttributes]] = []
    private var headerAttributes: UICollectionViewLayoutAttributes?
    private var contentHeight: CGFloat = 0

    /// Total item heights pinned by item identifier (and column width),
    /// revised only when the inputs they were computed from change.
    /// `pinOrder` tracks insertion order so a full cache evicts its
    /// oldest entries instead of clearing everything at once.
    private var pinnedHeights: [AnyHashable: CGFloat] = [:]
    private var pinOrder: [AnyHashable] = []

    override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0, height: contentHeight)
    }

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }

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
        let columns = OldMangaCollectionViewController.normalizedGridItemsPerRow(unclampedColumns)
        let itemCounts = (0..<collectionView.numberOfSections).map {
            collectionView.numberOfItems(inSection: $0)
        }
        let geometry = Geometry(
            collectionViewID: ObjectIdentifier(collectionView),
            boundsSize: collectionView.bounds.size,
            columns: columns,
            itemSpacing: itemSpacing,
            sectionInset: sectionInset,
            headerHeight: headerHeight,
            portraitRows: rowsOverride?.portrait,
            landscapeRows: rowsOverride?.landscape,
            itemCounts: itemCounts
        )
        guard needsRebuild || preparedGeometry != geometry else { return }
        // Clear before delegate calls so an invalidation during measurement
        // remains pending for the next pass.
        needsRebuild = false
        cellAttributes.removeAll()
        headerAttributes = nil

        let contentWidth = width - sectionInset.left - sectionInset.right
        let columnWidth = max(1, (contentWidth - CGFloat(columns - 1) * itemSpacing) / CGFloat(columns))
        columnAttributes = Array(repeating: [], count: columns)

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

        for section in itemCounts.indices {
            if section > 0 {
                let start = (columnHeights.max() ?? sectionInset.top) + itemSpacing
                columnHeights = [CGFloat](repeating: start, count: columns)
            }
            for item in 0..<itemCounts[section] {
                let indexPath = IndexPath(item: item, section: section)
                let pinKey = delegate?.waterfallLayout(self, itemIdentifierAt: indexPath)
                    .map { AnyHashable("\($0)|\(Int(columnWidth.rounded()))") }
                let ratio = delegate?.waterfallLayout(self, aspectRatioForItemAt: indexPath) ?? (2.0 / 3.0)
                let textHeight = delegate?.waterfallLayout(
                    self,
                    textHeightForItemAt: indexPath,
                    width: columnWidth
                ) ?? 0
                let computed = columnWidth / min(max(ratio, 0.2), 5) + textHeight
                let height: CGFloat
                if let pinKey, let pinned = pinnedHeights[pinKey], abs(pinned - computed) < 1 {
                    // inputs unchanged: keep the pin, so this relayout
                    // doesn't move an already-placed item
                    height = pinned
                } else {
                    height = computed
                    if let pinKey {
                        if pinnedHeights[pinKey] == nil {
                            pinOrder.append(pinKey)
                        }
                        pinnedHeights[pinKey] = computed
                        if pinnedHeights.count > 20000 {
                            let evictCount = min(5000, pinOrder.count)
                            for key in pinOrder.prefix(evictCount) {
                                pinnedHeights.removeValue(forKey: key)
                            }
                            pinOrder.removeFirst(evictCount)
                        }
                    }
                }

                var column = 0
                for index in 1..<columns where columnHeights[index] < columnHeights[column] {
                    column = index
                }

                let x = sectionInset.left + CGFloat(column) * (columnWidth + itemSpacing)
                let y = columnHeights[column]
                let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                attributes.frame = CGRect(x: x, y: y, width: columnWidth, height: height)
                cellAttributes[indexPath] = attributes
                columnAttributes[column].append(attributes)
                columnHeights[column] = y + height + itemSpacing
            }
        }

        let maxHeight = columnHeights.max() ?? sectionInset.top
        contentHeight = if cellAttributes.isEmpty {
            maxHeight
        } else {
            maxHeight - itemSpacing + sectionInset.bottom
        }
        preparedGeometry = geometry
    }

    override func invalidateLayout() {
        needsRebuild = true
        super.invalidateLayout()
    }

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        // Even a targeted invalidation can change a title or cover height,
        // which affects every subsequent placement in its column.
        needsRebuild = true
        super.invalidateLayout(with: context)
    }

    override func prepare(forCollectionViewUpdates updateItems: [UICollectionViewUpdateItem]) {
        // Moves and reloads can change item identity or height without
        // changing section counts (including diffable snapshot updates).
        needsRebuild = true
        super.prepare(forCollectionViewUpdates: updateItems)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        // Items in each column never overlap and are ordered vertically.
        // Jump to the first possible match rather than scanning every loaded
        // manga on every scroll frame.
        var result: [UICollectionViewLayoutAttributes] = []
        for column in columnAttributes {
            var lower = 0
            var upper = column.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if column[middle].frame.maxY < rect.minY {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }
            for index in lower..<column.count {
                let attributes = column[index]
                if attributes.frame.minY > rect.maxY { break }
                if attributes.frame.intersects(rect) {
                    result.append(attributes)
                }
            }
        }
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
