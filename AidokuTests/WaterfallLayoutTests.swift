//
//  WaterfallLayoutTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing
import UIKit

@MainActor
struct WaterfallLayoutTests {
    @Test
    func indexedVisibleItemsMatchFullScanAcrossColumnsAndSections() {
        let fixture = WaterfallFixture(counts: [600, 200])
        let layout = MangaWaterfallLayout()
        layout.rowsOverride = (portrait: 3, landscape: 3)
        layout.headerHeight = 52
        layout.delegate = fixture
        let collection = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), collectionViewLayout: layout)
        collection.dataSource = fixture
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        collection.reloadData()
        layout.prepare()

        let allAttributes = fixture.counts.enumerated().flatMap { section, count in
            (0..<count).compactMap { item in
                layout.layoutAttributesForItem(at: IndexPath(item: item, section: section))
            }
        }
        #expect(allAttributes.count == 800)
        let contentHeight = layout.collectionViewContentSize.height
        for step in 0..<80 {
            // Include narrow queries, long covers, the header, and section boundaries.
            let rect = CGRect(
                x: step.isMultiple(of: 2) ? 0 : 135,
                y: contentHeight * CGFloat(step) / 80 - 40,
                width: step.isMultiple(of: 2) ? 390 : 120,
                height: 800
            )
            let expected = Set(allAttributes.filter { $0.frame.intersects(rect) }.map(\.indexPath))
            let visible = layout.layoutAttributesForElements(in: rect) ?? []
            let actual = Set(visible.filter { $0.representedElementCategory == .cell }.map(\.indexPath))
            #expect(actual == expected)
        }
    }

    @Test
    func emptyLayoutCanAnswerVisibleQueries() {
        let fixture = WaterfallFixture(counts: [0])
        let layout = MangaWaterfallLayout()
        layout.rowsOverride = (portrait: 3, landscape: 3)
        let collection = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), collectionViewLayout: layout)
        collection.dataSource = fixture
        layout.prepare()
        #expect(layout.layoutAttributesForElements(in: collection.bounds)?.isEmpty == true)
    }
}

@MainActor
private final class WaterfallFixture: NSObject, UICollectionViewDataSource, MangaWaterfallLayoutDelegate {
    let counts: [Int]

    init(counts: [Int]) {
        self.counts = counts
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { counts.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { counts[section] }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
    }

    func waterfallLayout(_ layout: MangaWaterfallLayout, aspectRatioForItemAt indexPath: IndexPath) -> CGFloat {
        indexPath.item.isMultiple(of: 7) ? 0.2 : CGFloat(indexPath.item % 9 + 1) / 5
    }
}
