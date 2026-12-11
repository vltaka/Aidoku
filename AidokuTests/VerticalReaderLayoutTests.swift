//
//  VerticalReaderLayoutTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing
import UIKit

@MainActor
struct VerticalReaderLayoutTests {
    @Test(arguments: [CGFloat(1), CGFloat(1.5), CGFloat(2)])
    func indexedQueriesMatchFramesAndSectionHeights(scale: CGFloat) {
        let fixture = VerticalReaderFixture(counts: [180, 80])
        let layout = FixtureVerticalReaderLayout()
        layout.spacing = 15
        layout.setScale(scale)
        let collection = UICollectionView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            collectionViewLayout: layout
        )
        collection.dataSource = fixture
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        collection.reloadData()
        layout.prepare()

        let all = fixture.counts.enumerated().flatMap { section, count in
            (0..<count).compactMap { item in
                layout.layoutAttributesForItem(at: IndexPath(item: item, section: section))
            }
        }
        #expect(all.count == 260)
        for step in 0..<80 {
            let rect = CGRect(
                x: step.isMultiple(of: 2) ? 0 : 100,
                y: CGFloat(step) / 80 * layout.collectionViewContentSize.height - 30,
                width: 200,
                height: 800
            )
            let expected = Set(all.filter { $0.frame.intersects(rect) }.map(\.indexPath))
            let actual = Set((layout.layoutAttributesForElements(in: rect) ?? []).map(\.indexPath))
            #expect(actual == expected)
        }
        for section in fixture.counts.indices {
            let expected = (0..<fixture.counts[section]).reduce(CGFloat.zero) { total, item in
                total + (layout.getHeight(for: IndexPath(item: item, section: section)) + 15) * scale
            }
            #expect(abs(layout.getHeightFor(section: section) - expected) < 0.001)
        }
        let expectedRange = (1..<4).reduce(CGFloat.zero) { total, item in
            total + (layout.getHeight(for: IndexPath(item: item, section: 1)) + 15) * scale
        }
        #expect(abs(layout.getHeightFor(section: 1, range: 1..<4) - expectedRange) < 0.001)
    }

    @Test func emptyZoomedLayoutHasNoVisibleItems() {
        let layout = FixtureVerticalReaderLayout()
        let fixture = VerticalReaderFixture(counts: [0])
        let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.dataSource = fixture
        layout.setScale(2)
        layout.prepare()
        #expect(layout.collectionViewContentSize == .zero)
        #expect(layout.layoutAttributesForElements(in: .zero)?.isEmpty == true)
    }
}

@MainActor
private final class FixtureVerticalReaderLayout: VerticalContentOffsetPreservingLayout {
    override func getHeight(for indexPath: IndexPath) -> CGFloat {
        // Include zero-height cells and sections with different height patterns.
        CGFloat((indexPath.item + indexPath.section) % 11) * 37
    }
}

@MainActor
private final class VerticalReaderFixture: NSObject, UICollectionViewDataSource {
    let counts: [Int]
    init(counts: [Int]) { self.counts = counts }
    func numberOfSections(in collectionView: UICollectionView) -> Int { counts.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { counts[section] }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
    }
}
