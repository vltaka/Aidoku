//
//  CarouselTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing
import UIKit

@MainActor
struct CarouselTests {
    @Test
    func scrollingAnEmptyCarouselDoesNotDivideByZero() {
        let layout = UICollectionViewFlowLayout()
        let carousel = CarouselCollectionView(frame: .zero, collectionViewFlowLayout: layout)
        carousel.scrollViewDidScroll(carousel)
        #expect(carousel.currentPage == 0)
    }

    @Test
    func realPageNumbersExcludeTheLeadingDuplicate() {
        let source = CarouselFixture()
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 100, height: 100)
        let carousel = CarouselCollectionView(
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            collectionViewFlowLayout: layout
        )
        carousel.carouselDataSource = source
        carousel.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        carousel.reloadData()
        carousel.layoutIfNeeded()
        for (fakePage, realPage) in [(1, 0), (2, 1), (3, 2), (4, 0), (0, 2)] {
            carousel.fakeCurrentPage = fakePage
            carousel.scrollViewDidScroll(carousel)
            #expect(source.lastPage == realPage)
        }
        carousel.fakeCurrentPage = 4
        carousel.scrollViewDidEndDecelerating(carousel)
        #expect(carousel.fakeCurrentPage == 1)
    }
}

@MainActor
private final class CarouselFixture: CarouselCollectionViewDataSource {
    let numberOfItems = 3
    var lastPage: Int?

    func carouselCollectionView(
        _ carouselCollectionView: CarouselCollectionView,
        cellForItemAt index: Int,
        fakeIndexPath: IndexPath
    ) -> UICollectionViewCell {
        carouselCollectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: fakeIndexPath)
    }

    func pageDidChange(_ page: Int) {
        lastPage = page
    }
}
