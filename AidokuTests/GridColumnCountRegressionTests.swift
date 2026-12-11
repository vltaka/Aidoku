//
//  GridColumnCountRegressionTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing
import UIKit

@Suite(.serialized)
@MainActor
struct GridColumnCountRegressionTests {
    private let samples: [(input: Int, expected: Int)] = [
        (Int.min, 1), (-7, 1), (0, 1), (1, 1), (15, 15), (16, 15), (Int.max, 15)
    ]

    @Test func normalizationBoundsImportedCountsAndPreservesEveryValidCount() {
        for sample in samples {
            #expect(OldMangaCollectionViewController.normalizedGridItemsPerRow(sample.input) == sample.expected)
        }
        for count in 1...15 {
            #expect(OldMangaCollectionViewController.normalizedGridItemsPerRow(count) == count)
        }
    }

    @Test func customAndWaterfallSettingsAreBoundedInBothOrientations() {
        let portrait = AppSettings.appearance.customPortraitRows
        let landscape = AppSettings.appearance.customLandscapeRows
        let previousPortrait = UserDefaults.standard.object(forKey: portrait.key)
        let previousLandscape = UserDefaults.standard.object(forKey: landscape.key)
        defer {
            UserDefaults.standard.set(previousPortrait, forKey: portrait.key)
            UserDefaults.standard.set(previousLandscape, forKey: landscape.key)
        }

        for layout in [AppearanceSettings.Layout.custom, .waterfall] {
            for sample in samples {
                portrait.set(sample.input)
                landscape.set(8)
                #expect(OldMangaCollectionViewController.getGridItemsPerRow(
                    containerWidth: 390, isLandscape: false, layout: layout
                ) == sample.expected)
                #expect(OldMangaCollectionViewController.getGridItemsPerRow(
                    containerWidth: 844, isLandscape: true, layout: layout
                ) == 8)

                portrait.set(3)
                landscape.set(sample.input)
                #expect(OldMangaCollectionViewController.getGridItemsPerRow(
                    containerWidth: 390, isLandscape: false, layout: layout
                ) == 3)
                #expect(OldMangaCollectionViewController.getGridItemsPerRow(
                    containerWidth: 844, isLandscape: true, layout: layout
                ) == sample.expected)
            }
        }
    }

    @Test func automaticLayoutsKeepOneColumnForZeroAndNarrowContainers() {
        for layout in [AppearanceSettings.Layout.standard, .compact] {
            for width in [CGFloat(0), 1, 119] {
                #expect(OldMangaCollectionViewController.getGridItemsPerRow(
                    containerWidth: width, isLandscape: false, layout: layout
                ) == 1)
            }
        }
        #expect(OldMangaCollectionViewController.getGridItemsPerRow(
            containerWidth: 540, isLandscape: false, layout: .standard
        ) == 3)
        let compactWidth: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 150 : 120
        #expect(OldMangaCollectionViewController.getGridItemsPerRow(
            containerWidth: compactWidth * 3, isLandscape: false, layout: .compact
        ) == 3)
    }

    @Test func compositionalGridBoundsOverridesBeforeMakingGroups() throws {
        for sample in samples {
            for isLandscape in [false, true] {
                let rows = isLandscape ? (portrait: 3, landscape: sample.input) : (portrait: sample.input, landscape: 8)
                let layout = UICollectionViewCompositionalLayout { _, environment in
                    OldMangaCollectionViewController.makeGridLayoutSection(environment: environment, rowsOverride: rows)
                }
                try checkFirstRow(layout: layout, isLandscape: isLandscape, expectedColumns: sample.expected)
            }
        }
    }

    @Test func waterfallBoundsOverridesBeforeAllocatingColumns() throws {
        for sample in samples {
            for isLandscape in [false, true] {
                let layout = MangaWaterfallLayout()
                layout.rowsOverride = isLandscape
                    ? (portrait: 3, landscape: sample.input)
                    : (portrait: sample.input, landscape: 8)
                try checkFirstRow(layout: layout, isLandscape: isLandscape, expectedColumns: sample.expected)
            }
        }
    }

    private func checkFirstRow(
        layout: UICollectionViewLayout,
        isLandscape: Bool,
        expectedColumns: Int
    ) throws {
        let size = isLandscape ? CGSize(width: 2000, height: 1600) : CGSize(width: 1600, height: 2000)
        let collectionView = UICollectionView(frame: CGRect(origin: .zero, size: size), collectionViewLayout: layout)
        let dataSource = GridColumnDataSource()
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        collectionView.dataSource = dataSource
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        layout.prepare()

        try withExtendedLifetime(dataSource) {
            let frames = try (0..<16).map { item in
                try #require(layout.layoutAttributesForItem(at: IndexPath(item: item, section: 0))).frame
            }
            let first = try #require(frames.first)
            #expect(first.width.isFinite && first.width > 0)
            #expect(first.height.isFinite && first.height > 0)
            #expect(frames.filter { abs($0.minY - first.minY) < 0.01 }.count == expectedColumns)
        }
    }
}

@MainActor
private final class GridColumnDataSource: NSObject, UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 16 }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
    }
}
