//
//  MangaWaterfallCell.swift
//  Aidoku
//
//  A waterfall (masonry) cell in the nhentai style: the cover keeps its
//  original aspect ratio, and the title and tag chips sit below it in
//  the page's normal text colors. Item heights come from
//  WaterfallItemMetrics, shared with the SwiftUI waterfall surfaces.
//  An optional language badge sits on the cover's top-left corner.
//

import AidokuRunner
import Gifu
import Nuke
import UIKit

private final class PaddedLabel: UILabel {
    var insets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(
            width: size.width + insets.left + insets.right,
            height: size.height + insets.top + insets.bottom
        )
    }
}

private final class TagChipsView: UIView {
    private var chipLabels: [PaddedLabel] = []

    var tags: [String] = [] {
        didSet {
            for label in chipLabels {
                label.removeFromSuperview()
            }
            chipLabels = tags.map { tag in
                let label = PaddedLabel()
                label.text = tag
                label.font = WaterfallItemMetrics.tagFont
                label.textColor = .secondaryLabel
                label.backgroundColor = .tertiarySystemFill
                label.layer.cornerRadius = 6
                label.layer.masksToBounds = true
                label.lineBreakMode = .byTruncatingTail
                addSubview(label)
                return label
            }
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rows = WaterfallItemMetrics.tagRows(tags: tags, width: bounds.width)
        var labelIndex = 0
        for (rowIndex, row) in rows.enumerated() {
            var x: CGFloat = 0
            let y = CGFloat(rowIndex) * (WaterfallItemMetrics.tagChipHeight + WaterfallItemMetrics.tagRowSpacing)
            for tag in row {
                guard labelIndex < chipLabels.count else { return }
                let label = chipLabels[labelIndex]
                labelIndex += 1
                let textWidth = ceil((tag as NSString).size(withAttributes: [.font: WaterfallItemMetrics.tagFont]).width)
                let width = min(
                    textWidth + WaterfallItemMetrics.tagChipHorizontalPadding,
                    bounds.width - x
                )
                label.frame = CGRect(x: x, y: y, width: width, height: WaterfallItemMetrics.tagChipHeight)
                x += width + WaterfallItemMetrics.tagChipSpacing
            }
        }
        // hide any chips that didn't fit into the capped rows
        for index in labelIndex..<chipLabels.count {
            chipLabels[index].frame = .zero
        }
    }
}

class MangaWaterfallCell: UICollectionViewCell {
    var identifier: MangaIdentifier?

    var showsBookmark: Bool {
        get { !bookmarkView.isHidden }
        set { bookmarkView.isHidden = !newValue }
    }

    var badgeNumber: Int {
        get { badgeView.badgeNumber }
        set {
            badgeView.badgeNumber = newValue
            setNeedsLayout()
        }
    }
    var badgeNumber2: Int {
        get { badgeView.badgeNumber2 }
        set {
            badgeView.badgeNumber2 = newValue
            setNeedsLayout()
        }
    }

    let imageView = GIFImageView()
    private let coverContainer = UIView()
    private let titleLabel = UILabel()
    private let chipsView = TagChipsView()
    private lazy var badgeView = DoubleBadgeView()
    private let bookmarkView = UIImageView()
    private let languageBadge = PaddedLabel()
    private let sourceBadge = PaddedLabel()
    private let highlightView = UIView()
    private let translateBadge = TitleTranslateBadgeButton()
    private var hasTranslateBadge = false

    private lazy var shadowOverlayView: UIView = {
        let shadowOverlayView = UIView()
        shadowOverlayView.alpha = 0
        shadowOverlayView.backgroundColor = UIColor(white: 0, alpha: 0.5)
        shadowOverlayView.layer.cornerRadius = 5
        shadowOverlayView.translatesAutoresizingMaskIntoConstraints = false
        return shadowOverlayView
    }()

    private lazy var selectionView = SelectionCheckView(style: .bordered)

    private var aspectRatio: CGFloat = 2.0 / 3.0
    private var title: String?
    private var tags: [String] = []

    private var url: String?
    private var requestedCoverUrl: URL?
    private var downsampleWidth: CGFloat = 0
    private var imageTask: ImageTask?
    // bumped on every new load and on reuse, so a load that resumes
    // after the cell moved on to another cover can tell it is stale
    // even when the manga identity stayed the same (cover changed)
    private var loadGeneration = 0
    private var loadingIdentifier: MangaIdentifier?
    var isEditing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure() {
        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerRadius = 5
        coverContainer.layer.borderWidth = 1
        coverContainer.layer.borderColor = UIColor.quaternarySystemFill.cgColor
        contentView.addSubview(coverContainer)

        imageView.image = UIImage(named: "MangaPlaceholder")
        imageView.contentMode = .scaleAspectFill
        coverContainer.addSubview(imageView)

        coverContainer.addSubview(badgeView)

        bookmarkView.isHidden = true
        bookmarkView.image = UIImage(named: "bookmark")
        bookmarkView.contentMode = .scaleAspectFit
        coverContainer.addSubview(bookmarkView)

        languageBadge.isHidden = true
        languageBadge.font = .systemFont(ofSize: 10, weight: .bold)
        languageBadge.textColor = .white
        languageBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        languageBadge.layer.cornerRadius = 4
        languageBadge.layer.masksToBounds = true
        languageBadge.insets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
        coverContainer.addSubview(languageBadge)

        sourceBadge.isHidden = true
        sourceBadge.font = .systemFont(ofSize: 10, weight: .bold)
        sourceBadge.textColor = .white
        sourceBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        sourceBadge.layer.cornerRadius = 4
        sourceBadge.layer.masksToBounds = true
        sourceBadge.insets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
        coverContainer.addSubview(sourceBadge)

        translateBadge.cellHidden = true
        coverContainer.addSubview(translateBadge)

        titleLabel.font = WaterfallItemMetrics.titleFont
        titleLabel.textColor = .label
        titleLabel.numberOfLines = WaterfallItemMetrics.titleMaxLines
        contentView.addSubview(titleLabel)

        contentView.addSubview(chipsView)

        highlightView.alpha = 0
        highlightView.backgroundColor = UIColor(white: 0, alpha: 0.5)
        highlightView.layer.cornerRadius = 5
        contentView.addSubview(highlightView)

        selectionView.isHidden = true
        contentView.addSubview(shadowOverlayView)
        contentView.addSubview(selectionView)
    }

    func setContent(
        title: String?,
        tags: [String],
        language: String?,
        aspectRatio: CGFloat,
        bookmarked: Bool,
        sourceName: String? = nil,
        translation: (sourceKey: String, mangaKey: String, originalTitle: String)? = nil
    ) {
        self.title = title
        self.tags = tags
        self.aspectRatio = aspectRatio
        titleLabel.text = title ?? NSLocalizedString("UNTITLED")
        hasTranslateBadge = translation != nil
        if let translation {
            translateBadge.configure(
                sourceKey: translation.sourceKey,
                mangaKey: translation.mangaKey,
                originalTitle: translation.originalTitle
            )
        } else {
            translateBadge.configure(sourceKey: nil, mangaKey: nil, originalTitle: nil)
        }
        translateBadge.cellHidden = !hasTranslateBadge || isEditing
        chipsView.tags = tags
        chipsView.isHidden = tags.isEmpty
        if let language, !language.isEmpty {
            languageBadge.text = language.uppercased()
            languageBadge.isHidden = false
        } else {
            languageBadge.isHidden = true
        }
        if let sourceName, !sourceName.isEmpty {
            sourceBadge.text = sourceName
            sourceBadge.isHidden = false
        } else {
            sourceBadge.isHidden = true
        }
        showsBookmark = bookmarked
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        // reload the cover if the cell got wider than it was
        // downsampled for (e.g. fewer columns), like the grid cell
        if let requestedCoverUrl, width > downsampleWidth, downsampleWidth > 0 {
            downsampleWidth = width
            loadGeneration += 1
            imageTask?.cancel()
            imageTask = nil
            let generation = loadGeneration
            let expectedIdentifier = identifier
            Task {
                guard self.requestedCoverUrl == requestedCoverUrl,
                      self.loadGeneration == generation,
                      self.identifier == expectedIdentifier
                else { return }
                await loadImage(url: requestedCoverUrl)
            }
        }
        // the cover takes whatever height the layout gave the cell
        // minus the full measured title/tag block, so the title always
        // sits complete inside the cell even when this cell was
        // configured with the default ratio and the layout has since
        // revised the height to the cover's real ratio
        let textHeight = WaterfallItemMetrics.textHeight(
            title: title ?? "",
            tags: tags,
            width: width
        )
        let coverHeight = contentView.bounds.height > textHeight
            ? contentView.bounds.height - textHeight
            : width / min(max(aspectRatio, 0.2), 5)
        coverContainer.frame = CGRect(x: 0, y: 0, width: width, height: coverHeight)
        imageView.frame = coverContainer.bounds
        // the badge width must come from intrinsicContentSize, which is
        // the one that includes the label's insets; sizeToFit() measures
        // the bare text, leaving the frame one inset-pair too narrow and
        // truncating the badge text (ZH showed as Z)
        let languageBadgeHeight = WaterfallItemMetrics.tagChipHeight - 2
        languageBadge.frame = CGRect(
            x: 5,
            y: 5,
            width: languageBadge.intrinsicContentSize.width,
            height: languageBadgeHeight
        )
        // the count badges stack under the language badge when it is
        // shown, and sit in the corner by themselves when it isn't
        let badgeSize = badgeView.intrinsicContentSize
        badgeView.frame = CGRect(
            x: 5,
            y: languageBadge.isHidden ? 5 : 5 + languageBadgeHeight + 4,
            width: badgeSize.width,
            height: 20
        )
        translateBadge.frame = CGRect(x: width - 5 - 24, y: coverHeight - 5 - 24, width: 24, height: 24)
        bookmarkView.frame = CGRect(x: width - 8 - 17, y: 0, width: 17, height: 27)
        let sourceBadgeWidth = sourceBadge.intrinsicContentSize.width
        sourceBadge.frame = CGRect(
            x: width - sourceBadgeWidth - 5 - (bookmarkView.isHidden ? 0 : 25),
            y: 5,
            width: sourceBadgeWidth,
            height: languageBadgeHeight
        )

        var y = coverHeight
        if let title, !title.isEmpty {
            y += WaterfallItemMetrics.textTopSpacing
            let lines = WaterfallItemMetrics.titleLineCount(title: title, width: width)
            titleLabel.frame = CGRect(
                x: 0,
                y: y,
                width: width,
                height: CGFloat(lines) * WaterfallItemMetrics.titleLineHeight
            )
            y += CGFloat(lines) * WaterfallItemMetrics.titleLineHeight
        } else {
            titleLabel.frame = .zero
        }
        if !tags.isEmpty {
            y += WaterfallItemMetrics.tagsTopSpacing
            let rows = WaterfallItemMetrics.tagRows(tags: tags, width: width).count
            chipsView.frame = CGRect(
                x: 0,
                y: y,
                width: width,
                height: CGFloat(rows) * WaterfallItemMetrics.tagChipHeight
                    + CGFloat(max(0, rows - 1)) * WaterfallItemMetrics.tagRowSpacing
            )
        } else {
            chipsView.frame = .zero
        }

        highlightView.frame = contentView.bounds
        shadowOverlayView.frame = contentView.bounds
        selectionView.frame = CGRect(
            x: contentView.bounds.width - 10 - 24,
            y: contentView.bounds.height - 10 - 24,
            width: 24,
            height: 24
        )
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadGeneration += 1
        imageView.stopAnimatingGIF()
        imageView.image = UIImage(named: "MangaPlaceholder")
        imageTask?.cancel()
        imageTask = nil
        url = nil
        requestedCoverUrl = nil
        downsampleWidth = 0
        identifier = nil
        loadingIdentifier = nil
        highlightView.alpha = 0
        titleLabel.text = nil
        chipsView.tags = []
        languageBadge.isHidden = true
        sourceBadge.isHidden = true
        sourceBadge.text = nil
        badgeView.badgeNumber = 0
        badgeView.badgeNumber2 = 0
        hasTranslateBadge = false
        translateBadge.configure(sourceKey: nil, mangaKey: nil, originalTitle: nil)
        translateBadge.cellHidden = true
    }
}

extension MangaWaterfallCell {
    func highlight() {
        highlightView.alpha = 1
    }

    func unhighlight(animated: Bool = true) {
        UIView.animate(withDuration: animated ? 0.3 : 0) {
            self.highlightView.alpha = 0
        }
    }

    func setEditing(_ editing: Bool, animated: Bool = true) {
        guard isEditing != editing else { return }
        isEditing = editing
        translateBadge.cellHidden = !hasTranslateBadge || editing
        if editing {
            selectionView.setSelected(false, animated: false)
        }
        if animated {
            if editing {
                self.selectionView.isHidden = false
            }
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                self.shadowOverlayView.alpha = editing ? 1 : 0
            } completion: { _ in
                if !editing {
                    self.selectionView.isHidden = true
                }
            }
        } else {
            self.shadowOverlayView.alpha = editing ? 1 : 0
            self.selectionView.isHidden = !editing
        }
    }

    func setSelected(_ selected: Bool, animated: Bool = true) {
        guard isEditing else { return }
        selectionView.setSelected(selected, animated: animated)
        if animated {
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                self.shadowOverlayView.alpha = selected ? 0 : 1
            }
        } else {
            self.shadowOverlayView.alpha = selected ? 0 : 1
        }
    }
}

extension MangaWaterfallCell {
    func loadImage(url: URL?) async {
        guard let url else {
            loadGeneration += 1
            imageTask?.cancel()
            imageTask = nil
            requestedCoverUrl = nil
            self.url = nil
            imageView.stopAnimatingGIF()
            imageView.image = UIImage(named: "MangaPlaceholder")
            return
        }
        let coverUrlString = url.absoluteString
        // the identity this load belongs to. prepareForReuse can't
        // cancel a load that's suspended at one of the awaits below,
        // so when it resumes after the cell was reused for another
        // manga it must stand down instead of overwriting the new
        // cell's url/task — which painted the previous manga's cover
        // into the reused cell and discarded the new cell's own load.
        // The generation covers the same-manga case (cover url
        // changed while a load was in flight), which the identity
        // alone can't tell apart.
        let expectedIdentifier = identifier
        // a cell that hasn't been laid out yet has no width; fall
        // back to a sane cover width instead of downsampling to ~0
        let cacheWidth = bounds.width > 0 ? bounds.width : 400
        // Recreated cells can appear during an iPad foreground relayout.
        // Show the last displayed cover before any asynchronous source work.
        let displayedImage = CoverImageMemoryCache.shared.image(for: coverUrlString, sourceKey: identifier?.sourceKey, downsampleWidth: cacheWidth)
        if let displayedImage {
            imageView.image = displayedImage
        }

        // the same cover is already loading; a different cover must
        // not be blocked by the previous cover's task
        if let imageTask, imageTask.state == .running, requestedCoverUrl == url,
           loadingIdentifier == expectedIdentifier {
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        loadingIdentifier = expectedIdentifier
        imageTask?.cancel()
        imageTask = nil
        requestedCoverUrl = url
        downsampleWidth = cacheWidth

        self.imageView.stopAnimatingGIF()
        if let displayedImage {
            imageView.image = displayedImage
        }

        let source: AidokuRunner.Source? = if let sourceKey = identifier?.sourceKey {
            await SourceManager.shared.source(for: sourceKey)
        } else {
            nil
        }
        guard generation == loadGeneration, identifier == expectedIdentifier else { return }

        var urlRequest = URLRequest(url: url)
        var cached = ImagePipeline.shared.cache.containsCachedImage(for: .init(urlRequest: urlRequest))

        if let sharedRequest = CoverRequestCache.shared.request(
            sourceKey: expectedIdentifier?.sourceKey,
            url: coverUrlString
        ), let sharedUrlRequest = sharedRequest.urlRequest {
            // another surface already built this cover's request;
            // rebuilding it would queue behind the source's serial
            // work for no benefit
            urlRequest = sharedUrlRequest
        } else if !cached {
            if let fileUrl = url.toAidokuFileUrl() {
                urlRequest = URLRequest(url: fileUrl)
            } else if let source, !url.isFileURL {
                urlRequest = await source.getModifiedImageRequest(url: url, context: nil)
            }
            CoverRequestCache.shared.store(
                ImageRequest(urlRequest: urlRequest),
                sourceKey: expectedIdentifier?.sourceKey,
                url: coverUrlString
            )
        }

        guard generation == loadGeneration, identifier == expectedIdentifier else { return }

        self.url = (urlRequest.url ?? url).absoluteString

        var processors: [ImageProcessing] = [DownsampleProcessor(width: cacheWidth)]
        if let source, source.features.processesCovers {
            processors.append(CoverInterceptorProcessor(source: source))
        }

        let request = ImageRequest(
            urlRequest: urlRequest,
            processors: processors,
            userInfo: [.processesKey: source?.features.processesCovers ?? false]
        )

        cached = cached || ImagePipeline.shared.cache.containsCachedImage(for: request)

        imageTask = ImagePipeline.shared.loadImage(with: request) { [weak self] result in
            guard let self, generation == self.loadGeneration else { return }
            switch result {
                case .success(let response):
                    if response.request.imageID != self.url {
                        return
                    }
                    CoverAspectCache.shared.record(url: coverUrlString, sourceKey: expectedIdentifier?.sourceKey, size: response.image.size)
                    Task { @MainActor in
                        guard generation == self.loadGeneration, self.identifier == expectedIdentifier, response.request.imageID == self.url else { return }
                        CoverImageMemoryCache.shared.store(response.image, for: coverUrlString, sourceKey: expectedIdentifier?.sourceKey, downsampleWidth: cacheWidth)
                        if cached || displayedImage != nil {
                            self.imageView.image = response.image
                        } else {
                            UIView.transition(with: self.imageView, duration: 0.3, options: .transitionCrossDissolve) {
                                self.imageView.image = response.image
                            }
                        }
                        if response.container.type == .gif, let data = response.container.data {
                            self.imageView.animate(withGIFData: data)
                        }
                    }
                case .failure(let error):
                    self.imageTask = nil
                    // the failed cover's shared request must not be
                    // handed to the next cell (expired signatures)
                    CoverRequestCache.shared.evict(
                        sourceKey: expectedIdentifier?.sourceKey,
                        url: coverUrlString
                    )
                    guard let expectedIdentifier else { return }
                    Task { @MainActor [weak self] in
                        guard
                            let newUrl = await CoverRecovery.recover(from: error, identifier: expectedIdentifier),
                            let self,
                            generation == self.loadGeneration,
                            self.identifier == expectedIdentifier
                        else { return }
                        await self.loadImage(url: newUrl)
                    }
            }
        }
    }
}
