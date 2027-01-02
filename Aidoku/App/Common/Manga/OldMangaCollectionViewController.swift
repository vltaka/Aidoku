//
//  OldMangaCollectionViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/1/22.
//

import UIKit

class OldMangaCollectionViewController: BaseCollectionViewController {
    static let itemSpacing: CGFloat = 12
    static let sectionSpacing: CGFloat = 6 // extra spacing betweeen sections

    var usesListLayout = false

    lazy var dataSource = makeDataSource()

    private var focusedIndexPath: IndexPath? {
        didSet {
            if let oldValue, let cell = collectionView.cellForItem(at: oldValue) {
                setCellHighlight(cell, on: false)
            }
            if let focusedIndexPath, let cell = collectionView.cellForItem(at: focusedIndexPath) {
                setCellHighlight(cell, on: true)
            }
        }
    }

    /// The dark overlay is only the keyboard-focus indicator (and the
    /// flash that shows where you were when coming back from a detail
    /// page). It is deliberately not driven by touch highlighting any
    /// more: a long press used to sit under the black overlay for the
    /// whole press before the context menu even appeared.
    private func setCellHighlight(_ cell: UICollectionViewCell, on: Bool) {
        if let cell = cell as? MangaGridCell {
            if on { cell.highlight() } else { cell.unhighlight() }
        } else if let cell = cell as? MangaListCell {
            if on { cell.highlight() } else { cell.unhighlight() }
        } else if let cell = cell as? MangaWaterfallCell {
            if on { cell.highlight() } else { cell.unhighlight() }
        }
    }

    /// Whether this controller should use the waterfall layout right now.
    /// By default it follows the global appearance layout; the library
    /// overrides this to use its own display mode instead.
    var usesWaterfallLayout: Bool {
        !usesListLayout && AppSettings.appearance.layout.get() == .waterfall
    }

    /// Whether waterfall cells should carry a source name badge in their
    /// top-right corner. Only the library mixes sources on one page in a
    /// way that needs it, so only it turns this on.
    var waterfallCellsShowSourceBadge: Bool { false }

    /// Column counts for this controller's grid and waterfall layouts.
    /// Nil follows the global appearance settings; the library overrides
    /// this with its own stored counts so its pages size independently
    /// of the global rows.
    var gridRowsOverride: (portrait: Int, landscape: Int)? { nil }

    override func configure() {
        super.configure()
        collectionView.register(MangaGridCell.self, forCellWithReuseIdentifier: "MangaGridCell")
        collectionView.register(MangaListCell.self, forCellWithReuseIdentifier: "MangaListCell")
        collectionView.register(MangaWaterfallCell.self, forCellWithReuseIdentifier: "MangaWaterfallCell")
        collectionView.dataSource = dataSource
        collectionView.contentInset = UIEdgeInsets(
            top: 0,
            left: 0,
            bottom: 10,
            right: 0
        )
    }

    override func observe() {
        addObserver(forName: AppSettings.appearance.layout.key) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // a controller with its own rows (the library) has its
                // own display mode too: rebuilding its layout when the
                // global layout changes throws away the waterfall
                // layout object — and its pinned heights with it —
                // for a setting that doesn't govern this page at all
                guard self.gridRowsOverride == nil else { return }
                self.collectionView.collectionViewLayout = self.makeCollectionViewLayout()
            }
        }
        let keys = [
            AppSettings.appearance.customPortraitRows.key,
            AppSettings.appearance.customLandscapeRows.key
        ]
        for key in keys {
            addObserver(forName: key) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.gridRowsOverride == nil else { return }
                    self.collectionView.collectionViewLayout.invalidateLayout()
                }
            }
        }
        addObserver(forName: CoverAspectCache.didUpdateNotification) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleWaterfallRelayout()
            }
        }
        // reload only when a stored translation actually changes (a
        // displayed title can differ afterwards), not on translation
        // start/finish: a reload resets every visible cell's cover to
        // the placeholder and restarts its image load, so reloading on
        // start made the cover of the manga being translated vanish
        // until the translation finished
        addObserver(forName: TitleTranslationStore.contentDidChangeNotification) { [weak self] notification in
            Task { @MainActor in
                guard let self else { return }
                self.refreshTranslatedTitles(
                    changedKeys: notification.userInfo?["changedKeys"] as? Set<String>
                )
            }
        }
    }


    private var waterfallRelayoutWorkItem: DispatchWorkItem?

    /// Coalesce cover aspect ratio updates into a single waterfall relayout,
    /// so a page of covers loading at once doesn't cause repeated layout passes.
    /// The layout pins each item to its column, so the relayout only
    /// revises heights within a column — items never swap places.
    func scheduleWaterfallRelayout() {
        guard collectionView.collectionViewLayout is MangaWaterfallLayout else { return }
        waterfallRelayoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.collectionView.collectionViewLayout is MangaWaterfallLayout else { return }
            if self.collectionView.isDragging || self.collectionView.isDecelerating {
                // don't shift cells mid-scroll; retry once scrolling settles
                self.scheduleWaterfallRelayout()
                return
            }
            self.collectionView.collectionViewLayout.invalidateLayout()
        }
        waterfallRelayoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    // MARK: Cell Registration
    func configure(cell: MangaGridCell, info: MangaInfo, indexPath: IndexPath) {
        cell.identifier = info.id
        cell.title = TitleTranslationStore.shared.translatedTitle(
            sourceKey: info.id.sourceKey,
            mangaKey: info.id.mangaKey
        ) ?? info.title
        cell.setTranslateBadge(
            sourceKey: info.id.sourceKey,
            mangaKey: info.id.mangaKey,
            originalTitle: info.title ?? ""
        )

        let identifier = cell.identifier
        Task {
            guard cell.identifier == identifier else { return }
            await cell.loadImage(url: info.coverUrl)
        }

        cell.setSelected(cell.isSelected, animated: false)

        if indexPath == focusedIndexPath {
            cell.highlight()
        }
    }

    func configure(cell: MangaListCell, info: MangaInfo, indexPath: IndexPath) {
        cell.configure(with: info)
        cell.setSelected(cell.isSelected, animated: false)

        if indexPath == focusedIndexPath {
            cell.highlight()
        }
    }

    func configure(cell: MangaWaterfallCell, info: MangaInfo, indexPath: IndexPath) {
        cell.identifier = info.id
        let cellSource = SourceManager.shared.store.source(for: info.id.sourceKey)
        cell.setContent(
            title: TitleTranslationStore.shared.translatedTitle(
                sourceKey: info.id.sourceKey,
                mangaKey: info.id.mangaKey
            ) ?? info.title,
            tags: info.tags ?? [],
            language: CoverLanguageBadge.text(for: cellSource),
            aspectRatio: CoverAspectCache.shared.aspectRatio(for: info.coverUrl?.absoluteString, sourceKey: info.id.sourceKey) ?? (2.0 / 3.0),
            bookmarked: false,
            sourceName: waterfallCellsShowSourceBadge ? cellSource?.name : nil,
            translation: (info.id.sourceKey, info.id.mangaKey, info.title ?? "")
        )

        let identifier = cell.identifier
        Task {
            guard cell.identifier == identifier else { return }
            await cell.loadImage(url: info.coverUrl)
        }

        cell.setSelected(cell.isSelected, animated: false)

        if indexPath == focusedIndexPath {
            cell.highlight()
        }
    }

    // MARK: Collection View Layout
    override func makeCollectionViewLayout() -> UICollectionViewLayout {
        if usesWaterfallLayout {
            let layout = MangaWaterfallLayout()
            layout.delegate = self
            layout.rowsOverride = gridRowsOverride
            return layout
        }
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self else { return nil }
            switch Section(rawValue: sectionIndex) {
                case .pinned, .regular:
                    if self.usesListLayout {
                        return Self.makeListLayoutSection(environment: environment)
                    } else {
                        return Self.makeGridLayoutSection(environment: environment, rowsOverride: self.gridRowsOverride)
                    }
                case nil:
                    return nil
            }
        }
        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.interSectionSpacing = Self.itemSpacing + Self.sectionSpacing
        layout.configuration = config
        return layout
    }
}

extension OldMangaCollectionViewController {
    static func makeListLayoutSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let itemHeight: CGFloat = 100
        let spacing: CGFloat = 10

        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1),
            heightDimension: .absolute(itemHeight)
        ))

        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .absolute(itemHeight)
            ),
            subitems: [item]
        )
        group.interItemSpacing = .fixed(spacing)

        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        section.interGroupSpacing = spacing

        return section
    }

    static func makeGridLayoutSection(
        environment: NSCollectionLayoutEnvironment,
        rowsOverride: (portrait: Int, landscape: Int)? = nil
    ) -> NSCollectionLayoutSection {
        let layout = AppSettings.appearance.layout.get()
        let containerWidth = environment.container.contentSize.width
        let isLandscape = containerWidth > environment.container.contentSize.height

        let itemsPerRow = if let rowsOverride {
            isLandscape ? rowsOverride.landscape : rowsOverride.portrait
        } else {
            getGridItemsPerRow(
                containerWidth: containerWidth,
                isLandscape: isLandscape,
                layout: layout
            )
        }

        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1 / CGFloat(itemsPerRow)),
            heightDimension: .fractionalWidth(3 / (2 * CGFloat(itemsPerRow)))
        ))

        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .estimated(containerWidth * 3 / (2 * CGFloat(itemsPerRow)))
            ),
            subitem: item,
            count: itemsPerRow
        )
        group.interItemSpacing = .fixed(itemSpacing)

        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        section.interGroupSpacing = itemSpacing

        return section
    }

    static func getGridItemsPerRow(
        containerWidth: CGFloat,
        isLandscape: Bool,
        layout: AppearanceSettings.Layout
    ) -> Int {
        switch layout {
            case .standard:
                let idealWidth: CGFloat = 180
                return max(1, Int(floor(containerWidth / idealWidth)))
            case .compact:
                let idealWidth: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 150 : 120
                return max(1, Int(floor(containerWidth / idealWidth)))
            case .custom, .waterfall:
                return if isLandscape {
                    AppSettings.appearance.customLandscapeRows.get()
                } else {
                    AppSettings.appearance.customPortraitRows.get()
                }
        }
    }
}

// MARK: - Collection View Delegate
extension OldMangaCollectionViewController {
    // no didHighlightItemAt/didUnhighlightItemAt: touches must not paint
    // the dark overlay over the cover (see setCellHighlight above). The
    // context menu's targeted preview is the only press feedback now.

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let info = dataSource.itemIdentifier(for: indexPath) else { return }
        openInfoView(info: info)
    }

    func openInfoView(info: MangaInfo, zoom: Bool = true) {
        let viewController = MangaViewController(manga: info, parent: self)
        if zoom, #available(iOS 18.0, *) {
            viewController.preferredTransition = .zoom { context in
                guard
                    let detailViewController = context.zoomedViewController as? MangaViewController,
                    let info = detailViewController.mangaInfo,
                    let indexPath = self.dataSource.indexPath(for: info),
                    let cell = self.collectionView.cellForItem(at: indexPath)
                else {
                    return nil
                }
                if let cell = cell as? MangaListCell {
                    return cell.coverImageView
                } else {
                    return cell.contentView
                }
            }
        }
        navigationController?.pushViewController(viewController, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) else { return nil }

        if cell is MangaListCell {
            // add some padding to list cell
            let parameters = UIPreviewParameters()
            let padding: CGFloat = 8
            let rect = cell.bounds.insetBy(dx: -padding, dy: -padding)
            parameters.visiblePath = UIBezierPath(roundedRect: rect, cornerRadius: 12)

            return UITargetedPreview(view: cell.contentView, parameters: parameters)
        } else if cell is MangaGridCell {
            // round the grid cell corners correctly
            let parameters = UIPreviewParameters()
            parameters.visiblePath = UIBezierPath(
                roundedRect: cell.bounds,
                cornerRadius: cell.contentView.layer.cornerRadius
            )
            return UITargetedPreview(view: cell.contentView, parameters: parameters)
        } else {
            return nil
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        self.collectionView(
            collectionView,
            contextMenuConfiguration: configuration,
            highlightPreviewForItemAt: indexPath
        )
    }
}

// MARK: - Data Source
extension OldMangaCollectionViewController {
    enum Section: Int, CaseIterable {
        case pinned
        case regular
    }

    /// A stored translation changed. When the change names the
    /// titles it touched, refresh only those cells: a full reload
    /// rebuilds every cell, resetting each cover to its placeholder
    /// and popping every badge back in — the whole grid flashed
    /// whenever the auto-translate queue stored another title, even
    /// for manga that aren't in this collection at all. A change
    /// with no keys is global (auto-translate switch, clear all),
    /// where any displayed title can differ, so reload everything.
    func refreshTranslatedTitles(changedKeys: Set<String>?) {
        guard let changedKeys, !changedKeys.isEmpty else {
            collectionView.reloadData()
            if collectionView.collectionViewLayout is MangaWaterfallLayout {
                collectionView.collectionViewLayout.invalidateLayout()
            }
            return
        }
        let affected = dataSource.snapshot().itemIdentifiers.filter {
            changedKeys.contains(
                TitleTranslationStore.key(sourceKey: $0.id.sourceKey, mangaKey: $0.id.mangaKey)
            )
        }
        guard !affected.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reloadItems(affected)
        dataSource.apply(snapshot, animatingDifferences: false)
        if collectionView.collectionViewLayout is MangaWaterfallLayout {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    func makeDataSource() -> UICollectionViewDiffableDataSource<Section, MangaInfo> {
        UICollectionViewDiffableDataSource(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            // swiftlint:disable force_cast
            if self?.usesListLayout ?? false {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: "MangaListCell",
                    for: indexPath
                ) as! MangaListCell
                self?.configure(cell: cell, info: item, indexPath: indexPath)
                return cell
            } else if collectionView.collectionViewLayout is MangaWaterfallLayout {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: "MangaWaterfallCell",
                    for: indexPath
                ) as! MangaWaterfallCell
                self?.configure(cell: cell, info: item, indexPath: indexPath)
                return cell
            } else {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: "MangaGridCell",
                    for: indexPath
                ) as! MangaGridCell
                self?.configure(cell: cell, info: item, indexPath: indexPath)
                return cell
            }
            // swiftlint:enable force_cast
        }
    }
}

// MARK: - Keyboard Shortcuts
extension OldMangaCollectionViewController {
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                title: NSLocalizedString("FOCUS_ITEM_LEFT"),
                action: #selector(arrowKeyPressed(_:)),
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: [],
                alternates: [],
                attributes: [],
                state: .off
            ),
            UIKeyCommand(
                title: NSLocalizedString("FOCUS_ITEM_RIGHT"),
                action: #selector(arrowKeyPressed(_:)),
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: [],
                alternates: [],
                attributes: [],
                state: .off
            ),
            UIKeyCommand(
                title: NSLocalizedString("FOCUS_ITEM_ABOVE"),
                action: #selector(arrowKeyPressed(_:)),
                input: UIKeyCommand.inputUpArrow,
                modifierFlags: [],
                alternates: [],
                attributes: [],
                state: .off
            ),
            UIKeyCommand(
                title: NSLocalizedString("FOCUS_ITEM_BELOW"),
                action: #selector(arrowKeyPressed(_:)),
                input: UIKeyCommand.inputDownArrow,
                modifierFlags: [],
                alternates: [],
                attributes: [],
                state: .off
            ),
            UIKeyCommand(
                title: NSLocalizedString("OPEN_FOCUS_ITEM"),
                action: #selector(enterKeyPressed),
                input: "\r",
                modifierFlags: [],
                alternates: [],
                attributes: [],
                state: .off
            ),
            UIKeyCommand(
                title: NSLocalizedString("RESET_FOCUS"),
                action: #selector(escapeKeyPressed),
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                alternates: [],
                attributes: [],
                state: .off
            )
        ]
    }

    @objc func escapeKeyPressed() {
        focusedIndexPath = nil
    }

    @objc func enterKeyPressed() {
        guard let focusedIndexPath else { return }
        collectionView.delegate?.collectionView?(collectionView, didSelectItemAt: focusedIndexPath)
    }

    @objc func arrowKeyPressed(_ sender: UIKeyCommand) {
        guard let focusedIndexPath else {
            self.focusedIndexPath = IndexPath(item: 0, section: 0)
            return
        }

        var position = focusedIndexPath.row
        var section = focusedIndexPath.section
        let itemsPerRow = if usesListLayout {
            1
        } else {
            if UIScreen.main.bounds.width > UIScreen.main.bounds.height {
                AppSettings.appearance.customLandscapeRows.get()
            } else {
                AppSettings.appearance.customPortraitRows.get()
            }
        }
        switch sender.input {
            case UIKeyCommand.inputLeftArrow: position -= 1
            case UIKeyCommand.inputRightArrow: position += 1
            case UIKeyCommand.inputUpArrow: position -= itemsPerRow
            case UIKeyCommand.inputDownArrow: position += itemsPerRow
            default: return
        }
        if position < 0 {
            guard section > 0 else { return }
            section -= 1
            let itemsInPrevSection = collectionView.numberOfItems(inSection: section)
            position += itemsInPrevSection / itemsPerRow * itemsPerRow
            if position < itemsInPrevSection - itemsPerRow {
                position += itemsPerRow
            }
        } else if position >= collectionView.numberOfItems(inSection: section) {
            guard section < collectionView.numberOfSections - 1 else { return }
            section += 1
            position -= collectionView.numberOfItems(inSection: section - 1) / itemsPerRow * itemsPerRow
            if position >= itemsPerRow {
               position -= itemsPerRow
            }
        }

        position = min(position, collectionView.numberOfItems(inSection: section) - 1)
        let newFocusedndexPath = IndexPath(row: position, section: section)

        self.collectionView.scrollToItem(at: newFocusedndexPath, at: .centeredVertically, animated: true)
        self.focusedIndexPath = newFocusedndexPath
    }
}

// MARK: - Waterfall Layout Delegate
extension OldMangaCollectionViewController: MangaWaterfallLayoutDelegate {
    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        aspectRatioForItemAt indexPath: IndexPath
    ) -> CGFloat {
        let info = dataSource.itemIdentifier(for: indexPath)
        return CoverAspectCache.shared.aspectRatio(
            for: info?.coverUrl?.absoluteString,
            sourceKey: info?.id.sourceKey
        ) ?? (2.0 / 3.0)
    }

    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        textHeightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        guard let info = dataSource.itemIdentifier(for: indexPath) else { return 0 }
        return WaterfallItemMetrics.textHeight(
            title: TitleTranslationStore.shared.translatedTitle(
                sourceKey: info.id.sourceKey,
                mangaKey: info.id.mangaKey
            ) ?? info.title ?? "",
            tags: info.tags ?? [],
            width: width
        )
    }

    func waterfallLayout(
        _ layout: MangaWaterfallLayout,
        itemIdentifierAt indexPath: IndexPath
    ) -> AnyHashable? {
        dataSource.itemIdentifier(for: indexPath).map {
            AnyHashable("\($0.id.sourceKey)|\($0.id.mangaKey)|\($0.coverUrl?.absoluteString ?? "")")
        }
    }
}
