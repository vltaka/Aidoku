//
//  Carousel.swift
//  Aidoku
//
//  Created by Skitty on 10/14/23.
//

import SwiftUI

struct Carousel<Data: RandomAccessCollection, Content: View>: UIViewRepresentable {
    let data: Data
    let content: (Int, Data.Element) -> Content
    let autoScrollInterval: TimeInterval?
    let itemsToken: AnyHashable?
    @Binding var currentPage: Int
    @Binding var autoScrollPaused: Bool

    private let layout: UICollectionViewFlowLayout

    init(
        _ data: Data,
        autoScrollInterval: TimeInterval? = nil,
        itemWidth: CGFloat? = nil,
        itemHeight: CGFloat? = nil,
        itemsToken: AnyHashable? = nil,
        currentPage: Binding<Int> = .constant(0),
        autoScrollPaused: Binding<Bool> = .constant(false),
        content: @escaping (Int, Data.Element) -> Content
    ) {
        self.data = data
        self.content = content
        self.autoScrollInterval = autoScrollInterval
        self.itemsToken = itemsToken
        self._currentPage = currentPage
        self._autoScrollPaused = autoScrollPaused
        self.layout = CarouselScreenSizingCollectionViewLayout(
            itemWidth: itemWidth,
            itemHeight: itemHeight
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> CarouselCollectionView {
        let collectionView = CarouselCollectionView(frame: .zero, collectionViewFlowLayout: layout)
        // transparent so the browse-home page tint shows through
        // instead of a white block (glak: 日排行整块纯白)
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.register(
            UIHostingCollectionViewCell<Content>.self,
            forCellWithReuseIdentifier: "UIHostingCollectionViewCell"
        )
        collectionView.carouselDataSource = context.coordinator
        collectionView.isScrollEnabled = data.count > 1
        if let autoScrollInterval, autoScrollInterval > 0, data.count > 1 {
            collectionView.isAutoScrollEnabled = true
            collectionView.autoScrollInterval = autoScrollInterval
        }
        return collectionView
    }

    func updateUIView(_ uiView: CarouselCollectionView, context: Context) {
        context.coordinator.parent = self
        // count/interval can change under the same view
        // identity (a section that first lands with one
        // entry, then many): scrollability and auto-scroll
        // must follow the current data, not the data the
        // view was created with. A non-positive interval
        // from a source would fire the timer constantly
        uiView.isScrollEnabled = data.count > 1
        if let autoScrollInterval {
            uiView.isAutoScrollEnabled = autoScrollInterval > 0
                && data.count > 1 && !autoScrollPaused
        }
        // skip the reload when nothing the cells display changed:
        // reconfiguring every cell anyway makes the big cells flash
        // and re-measure on any unrelated parent re-render
        if let itemsToken {
            if context.coordinator.hasAppliedItems, itemsToken == context.coordinator.appliedItemsToken {
                return
            }
            context.coordinator.appliedItemsToken = itemsToken
            context.coordinator.hasAppliedItems = true
        }
        uiView.reloadData()
    }

    @MainActor
    class Coordinator: NSObject, CarouselCollectionViewDataSource {
        var parent: Carousel
        var appliedItemsToken: AnyHashable?
        var hasAppliedItems = false

        var numberOfItems: Int {
            parent.data.count
        }

        init(_ parent: Carousel) {
            self.parent = parent
        }

        func carouselCollectionView(
            _ carouselCollectionView: CarouselCollectionView,
            cellForItemAt index: Int,
            fakeIndexPath: IndexPath
        ) -> UICollectionViewCell {
            // swiftlint:disable force_cast
            let cell = carouselCollectionView.dequeueReusableCell(
                withReuseIdentifier: "UIHostingCollectionViewCell",
                for: fakeIndexPath
            ) as! UIHostingCollectionViewCell<Content>
            // the data can shrink under a reload that was
            // skipped/deferred: never index past its end
            guard index >= 0, index < parent.data.count else {
                return cell
            }
            cell.configure(with: parent.content(index, parent.data[index as! Data.Index]))
            return cell
            // swiftlint:enable force_cast
        }

        func pageDidChange(_ page: Int) {
            parent.currentPage = page
        }
    }
}

class UIHostingCollectionViewCell<Content: View>: UICollectionViewCell {
    var hostingController: UIHostingController<Content>?

    override init(frame: CGRect) {
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with view: Content) {
        if let hostingController {
            hostingController.rootView = view
        } else {
            let hostingController = UIHostingController(rootView: view, ignoreSafeArea: true)
            self.hostingController = hostingController
            hostingController.view.backgroundColor = .clear
            backgroundColor = .clear
            contentView.backgroundColor = .clear
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(hostingController.view)

            NSLayoutConstraint.activate([
                hostingController.view.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
                hostingController.view.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
                hostingController.view.widthAnchor.constraint(equalTo: contentView.widthAnchor),
                hostingController.view.heightAnchor.constraint(equalTo: contentView.heightAnchor)
            ])
        }
    }
}

@MainActor
protocol CarouselCollectionViewDataSource: AnyObject {
    var numberOfItems: Int { get }

    func carouselCollectionView(
        _ carouselCollectionView: CarouselCollectionView,
        cellForItemAt index: Int,
        fakeIndexPath: IndexPath
    ) -> UICollectionViewCell

    func pageDidChange(_ page: Int)
}

class CarouselScreenSizingCollectionViewLayout: UICollectionViewFlowLayout {
    let itemWidth: CGFloat?
    let itemHeight: CGFloat?

    init(itemWidth: CGFloat?, itemHeight: CGFloat?) {
        self.itemWidth = itemWidth
        self.itemHeight = itemHeight
        super.init()
        itemSize = CGSize(
            width: itemWidth ?? UIScreen.main.bounds.size.width,
            height: itemHeight ?? UIScreen.main.bounds.size.height
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateItemSize() {
        let width: CGFloat = {
            if let width = self.itemWidth {
                return width
            } else {
                guard let window = UIApplication.shared.firstKeyWindow else {
                    return UIScreen.main.bounds.width
                }
                let leftPadding = window.safeAreaInsets.left
                let rightPadding = window.safeAreaInsets.right
                return window.bounds.width - leftPadding - rightPadding
            }
        }()
        let height: CGFloat = {
            if let height = self.itemHeight {
                return height
            } else {
                guard let window = UIApplication.shared.firstKeyWindow else {
                    return UIScreen.main.bounds.height
                }
                let topPadding = window.safeAreaInsets.top
                let bottomPadding = window.safeAreaInsets.bottom
                return window.bounds.height - topPadding - bottomPadding
            }
        }()
        itemSize = CGSize(width: width, height: height)
    }
}

class CarouselCollectionView: UICollectionView {
    weak var carouselDataSource: CarouselCollectionViewDataSource?

    let flowLayout: UICollectionViewFlowLayout
    var autoScrollInterval: TimeInterval = 0

    var isAutoScrollEnabled: Bool = false {
        didSet {
            if isAutoScrollEnabled {
                scheduleTimer()
            } else {
                stopTimer()
            }
        }
    }

    var currentPage: Int {
        get {
            let center = CGPoint(x: contentOffset.x + (frame.width / 2), y: frame.height / 2)
            if let fakeIndexPath = indexPathForItem(at: center) {
                return getRealIndex(fakeIndexPath)
            } else {
                return 0
            }
        }
        set {
            assert((0..<numberOfItems).contains(newValue))
            setFakePage(newValue + 1)
        }
    }

    var fakeCurrentPage: Int {
        get {
            guard flowLayout.itemSize.width > 0 else { return 0 }
            return Int(ceil(contentOffset.x / flowLayout.itemSize.width))
        }
        set {
            setFakePage(newValue, animated: false)
        }
    }

    private var hasInitializedFirstPage = false
    private var autoScrollTimer: Timer?

    private var numberOfItems: Int {
        carouselDataSource?.numberOfItems ?? 0
    }

    private var fakeNumberOfItems: Int {
        if let realNumberOfItems = carouselDataSource?.numberOfItems,
           realNumberOfItems > 0
        {
            return realNumberOfItems + 2
        } else {
            return 0
        }
    }

    init(frame: CGRect, collectionViewFlowLayout layout: UICollectionViewFlowLayout) {
        flowLayout = layout
        super.init(frame: frame, collectionViewLayout: layout)
        delegate = self
        dataSource = self
        isPagingEnabled = true
        flowLayout.scrollDirection = .horizontal
        flowLayout.minimumLineSpacing = 0
        flowLayout.minimumInteritemSpacing = 0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func getRealIndex(_ fakeIndexPath: IndexPath) -> Int {
        guard let realNumberOfItems = carouselDataSource?.numberOfItems else {
            return 0
        }

        if fakeIndexPath.row == realNumberOfItems + 1 {
            return 0
        }

        if fakeIndexPath.row == 0 {
            return realNumberOfItems - 1
        }

        return fakeIndexPath.row - 1
    }

    private func setFakePage(_ fakePage: Int, animated: Bool = false) {
        guard
            numberOfItems > 0,
            (0..<fakeNumberOfItems).contains(fakePage)
        else { return }
        let newContentOffset = CGPoint(x: flowLayout.itemSize.width * CGFloat(fakePage), y: 0)
        setContentOffset(newContentOffset, animated: animated)
    }

//    func setCurrentPage(_ page: Int, animated: Bool = false) {
//        precondition((0..<numberOfItems).contains(page))
//        setFakePage(page + 1, animated: animated)
//    }

    private func loopItems() {
        // exact-end only: the duplicate pages at both ends
        // are identical to the real page jumped to, so the
        // jump is invisible. The old check compared the
        // ceil'd page against fakeNumberOfItems, which the
        // resting offset on the trailing duplicate
        // (fakeNumberOfItems - 1) never reaches — swiping
        // right past the last item stuck on the duplicate
        // with nowhere further to go, unlike the left end
        guard fakeNumberOfItems > 2, flowLayout.itemSize.width > 0 else { return }
        if contentOffset.x <= 0 {
            setFakePage(fakeNumberOfItems - 2)
        } else if contentOffset.x
            >= CGFloat(fakeNumberOfItems - 1) * flowLayout.itemSize.width {
            setFakePage(1)
        }
    }

    // MARK: Autoscrolling

    private func scheduleTimer(delay: TimeInterval = 0) {
        guard isAutoScrollEnabled else { return }
        autoScrollTimer?.invalidate()
        autoScrollTimer = Timer.scheduledTimer(
            withTimeInterval: autoScrollInterval + delay,
            repeats: false
        ) {  [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.scrollToNextElement()
            }
        }
    }

    private func stopTimer() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    private func scrollToNextElement() {
        guard fakeNumberOfItems > 0 else { return }
        if fakeCurrentPage == fakeNumberOfItems - 1 {
            setFakePage(1)
        }
        setFakePage(fakeCurrentPage + 1, animated: true)
        scheduleTimer()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        guard let flowLayout = flowLayout as? CarouselScreenSizingCollectionViewLayout else { return }
        let page = fakeCurrentPage
        flowLayout.updateItemSize()
        setFakePage(page)
    }
}

extension CarouselCollectionView: UIScrollViewDelegate, UICollectionViewDelegate {
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        loopItems()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        loopItems()
        scheduleTimer()
        // numberOfItems can be 0 (empty section): the modulo
        // below divided by it. The reported page is the
        // nearest real index — fake page 1 is real item 0,
        // which the old fakeCurrentPage % count got wrong
        // by one (and ceil reported the next page early)
        guard numberOfItems > 0, flowLayout.itemSize.width > 0 else { return }
        let fakePage = Int((contentOffset.x / flowLayout.itemSize.width).rounded())
        let realPage = ((fakePage - 1) % numberOfItems + numberOfItems) % numberOfItems
        carouselDataSource?.pageDidChange(realPage)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        scheduleTimer(delay: 3)
    }
}

extension CarouselCollectionView: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if fakeNumberOfItems > 0 && !hasInitializedFirstPage {
            currentPage = 0
            hasInitializedFirstPage = true
        }
        return fakeNumberOfItems
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let carouselDataSource else { return UICollectionViewCell() }
        let index = getRealIndex(indexPath)
        return carouselDataSource.carouselCollectionView(self, cellForItemAt: index, fakeIndexPath: indexPath)
    }
}
