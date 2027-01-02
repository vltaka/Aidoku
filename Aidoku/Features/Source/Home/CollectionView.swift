//
//  CollectionView.swift
//  Aidoku
//
//  Created by Skitty on 1/1/25.
//

import SwiftUI

struct CollectionViewSection {
    let items: [AnyView]
}

struct CollectionView: UIViewControllerRepresentable {
    let sections: [CollectionViewSection]
    let layout: UICollectionViewCompositionalLayout
    // identifies the layout's parameters (e.g. the cover height); when it
    // changes, the live collection view swaps its layout in place instead
    // of the whole view being recreated
    var layoutToken: AnyHashable?
    // identifies the items themselves; when neither it nor the layout
    // token changed, reloading would only reconfigure every visible cell
    // for nothing, so the reload is skipped
    var itemsToken: AnyHashable?
    let collectionViewController: UICollectionViewController

    init(sections: [CollectionViewSection], layout: UICollectionViewCompositionalLayout, layoutToken: AnyHashable? = nil, itemsToken: AnyHashable? = nil) {
        self.sections = sections
        self.layout = layout
        self.layoutToken = layoutToken
        self.itemsToken = itemsToken
        self.collectionViewController = UICollectionViewController(collectionViewLayout: layout)
    }

    func makeUIViewController(context: Context) -> UICollectionViewController {
        collectionViewController.collectionView.isScrollEnabled = false
        // transparent: page tint must show through sections
        collectionViewController.collectionView.backgroundColor = .clear
        collectionViewController.collectionView.dataSource = context.coordinator
        collectionViewController.collectionView.register(UIHostingCollectionViewCell<AnyView>.self, forCellWithReuseIdentifier: "Cell")
        return collectionViewController
    }

    func updateUIViewController(_ uiViewController: UICollectionViewController, context: Context) {
        context.coordinator.parent = self
        // Reloading while a navigation transition is animating can shuffle
        // the hosted cells (they get reconfigured against mid-transition
        // geometry); defer the reload until the transition completes.
        if let transitionCoordinator = uiViewController.transitionCoordinator
            ?? uiViewController.navigationController?.transitionCoordinator {
            transitionCoordinator.animate(alongsideTransition: nil) { [weak uiViewController] _ in
                guard let uiViewController else { return }
                context.coordinator.apply(to: uiViewController)
            }
        } else {
            context.coordinator.apply(to: uiViewController)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UICollectionViewDataSource {
        var parent: CollectionView
        private var appliedLayoutToken: AnyHashable?
        private var appliedItemsToken: AnyHashable?
        private var hasAppliedItems = false
        init(_ parent: CollectionView) {
            self.parent = parent
            self.appliedLayoutToken = parent.layoutToken
        }

        private var pendingApplyViewController: UICollectionViewController?
        private var observingActivation = false
        func apply(to viewController: UICollectionViewController) {
            // Reloading while the app is inactive (app switcher, being
            // backgrounded) runs the layout against the switcher's
            // transient geometry and can bake wrong sizes and shuffled
            // cells into the snapshot the user comes back to. Nothing is
            // visible then anyway; hold the reload until the app is
            // active again and apply the latest data then.
            guard UIApplication.shared.applicationState == .active else {
                pendingApplyViewController = viewController
                if !observingActivation {
                    observingActivation = true
                    NotificationCenter.default.addObserver(
                        self,
                        selector: #selector(applicationDidBecomeActive),
                        name: UIApplication.didBecomeActiveNotification,
                        object: nil
                    )
                }
                return
            }
            let collectionView = viewController.collectionView
            // swap the layout in place when its parameters changed (e.g. the
            // cover height) instead of recreating the whole view, keeping
            // the scroll position
            var layoutChanged = false
            if
                let collectionView,
                let token = parent.layoutToken,
                token != appliedLayoutToken
            {
                appliedLayoutToken = token
                layoutChanged = true
                let offset = collectionView.contentOffset
                collectionView.setCollectionViewLayout(parent.layout, animated: false)
                collectionView.contentOffset = offset
            }
            // skip the reload when neither the layout nor the items
            // changed: reconfiguring every visible cell anyway makes the
            // cells flash (they fade back in) whenever something unrelated
            // re-renders the parent, e.g. a sheet being presented
            if
                !layoutChanged,
                let itemsToken = parent.itemsToken,
                hasAppliedItems,
                itemsToken == appliedItemsToken
            {
                return
            }
            appliedItemsToken = parent.itemsToken
            hasAppliedItems = true
            collectionView?.reloadData()
        }

        @objc private func applicationDidBecomeActive() {
            guard let viewController = pendingApplyViewController else { return }
            pendingApplyViewController = nil
            apply(to: viewController)
        }

        func numberOfSections(in collectionView: UICollectionView) -> Int {
            parent.sections.count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            guard
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "Cell", for: indexPath)
                    as? UIHostingCollectionViewCell<AnyView>
            else { return UICollectionViewCell() }
            // sections can shrink while a reload is deferred
            // (navigation transition / inactive app): the
            // collection view may still ask for a cell at an
            // index the new data no longer has
            guard parent.sections.indices.contains(indexPath.section),
                  parent.sections[indexPath.section].items.indices.contains(indexPath.item)
            else { return cell }
            cell.configure(with: parent.sections[indexPath.section].items[indexPath.item])
            return cell
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            guard parent.sections.indices.contains(section) else { return 0 }
            return parent.sections[section].items.count
        }
    }
}

// MARK: - Layouts

typealias GetSection = (NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection

extension CollectionView {
    static func mangaListLayout(
        itemsPerPage: Int,
        totalItems: Int,
        itemHeight: CGFloat = 100,
        itemWidth: CGFloat? = nil
    ) -> (GetSection, CGFloat) {
        let spacing: CGFloat = 10

        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1),
            heightDimension: .fractionalHeight(1)
        ))

        let itemsPerPage = min(itemsPerPage, totalItems)
        // an empty section made this negative
        // (0 * height - spacing), which then went into a
        // frame height and a compositional group height
        let viewHeight = max(
            0,
            CGFloat(itemsPerPage) * itemHeight
                + CGFloat(itemsPerPage - 1) * spacing
        )

        let getSection: (NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection = { environment in
            // with a fixed item width the groups pack at that width,
            // so the gap between neighbouring items stays the
            // inter-group spacing at any cover size; without one a
            // group takes a fraction of the screen width, which
            // spreads narrow items far apart
            let groupWidth: NSCollectionLayoutDimension
            if let itemWidth {
                groupWidth = .absolute(itemWidth)
            } else {
                let columnsToFit = floor(environment.container.effectiveContentSize.width / 340)
                groupWidth = .fractionalWidth(0.9 / max(1, columnsToFit))
            }

            let regularGroup = NSCollectionLayoutGroup.vertical(
                layoutSize: NSCollectionLayoutSize(
                    widthDimension: groupWidth,
                    heightDimension: .absolute(viewHeight)
                ),
                subitem: item,
                // a group count of 0 is invalid even when
                // the section has no items to show
                count: max(1, itemsPerPage)
            )
            regularGroup.interItemSpacing = .fixed(spacing)
            regularGroup.edgeSpacing = .init(leading: .none, top: .none, trailing: .none, bottom: .none)

            let section = NSCollectionLayoutSection(group: regularGroup)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 40)
            section.orthogonalScrollingBehavior = totalItems > itemsPerPage ? .groupPaging : .none // disable paging if there are not enough items

            return section
        }

        return (getSection, viewHeight)
    }
}
