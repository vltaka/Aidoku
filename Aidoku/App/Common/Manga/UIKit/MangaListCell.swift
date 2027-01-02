//
//  MangaListCell.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import Gifu
import Nuke
import UIKit

class MangaListCell: UICollectionViewCell {
    private var identifier: MangaIdentifier?
    private var url: String?
    private var requestedCoverUrl: URL?
    private var imageTask: ImageTask?
    // bumped on every new load and on reuse, so a load that resumes
    // after the cell moved on to another cover can tell it is stale
    // even when the manga identity stayed the same (cover changed)
    private var loadGeneration = 0
    private var loadingIdentifier: MangaIdentifier?

    private var isEditing = false

    var badgeNumber: Int {
        get { badgeView.badgeNumber }
        set {
            badgeView.badgeNumber = newValue
            if newValue > 0 {
                setBadgeVisible(!isEditing)
            } else if badgeNumber2 <= 0 {
                setBadgeVisible(false)
            }
            badgeWidthConstraint?.constant = badgeView.intrinsicContentSize.width
        }
    }
    var badgeNumber2: Int {
        get { badgeView.badgeNumber2 }
        set {
            badgeView.badgeNumber2 = newValue
            if newValue > 0 {
                setBadgeVisible(!isEditing)
            } else if badgeNumber <= 0 {
                setBadgeVisible(false)
            }
            badgeWidthConstraint?.constant = badgeView.intrinsicContentSize.width
        }
    }

    lazy var coverImageView = {
        let imageView = GIFImageView()
        imageView.image = UIImage(named: "MangaPlaceholder")
        imageView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.layer.cornerRadius = 5
        imageView.layer.borderWidth = 1
        imageView.layer.borderColor = UIColor.quaternarySystemFill.cgColor
        return imageView
    }()

    private lazy var bookmarkImageView = {
        let bookmarkImageView = UIImageView()
        bookmarkImageView.contentMode = .scaleAspectFit
        return bookmarkImageView
    }()

    private lazy var titleStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.alignment = .leading
        stackView.spacing = 4
        return stackView
    }()

    private lazy var titleLabel = {
        let titleLabel = UILabel()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        titleLabel.numberOfLines = 2
        titleLabel.textAlignment = .left
        return titleLabel
    }()

    private lazy var subtitleLabel  = {
        let subtitleLabel = UILabel()
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.font = UIFont.preferredFont(forTextStyle: .body)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.textAlignment = .left
        return subtitleLabel
    }()

    private lazy var tagScrollView = TagScrollView()
    private lazy var selectionView = SelectionCheckView()
    private lazy var badgeView = DoubleBadgeView()

    private let translateBadge = TitleTranslateBadgeButton()
    private var hasTranslateBadge = false

    private var coverLeadingConstraint: NSLayoutConstraint?
    private var textTrailingConstraint: NSLayoutConstraint?
    private var badgeWidthConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
        constrain()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure() {
        selectionView.isHidden = true // not editing by default

        coverImageView.addSubview(bookmarkImageView)

        // the translate badge sits on the cover's bottom-right corner;
        // the cover needs interaction enabled for the button to take
        // taps (taps elsewhere on the cover still select the cell)
        coverImageView.isUserInteractionEnabled = true
        translateBadge.cellHidden = true
        coverImageView.addSubview(translateBadge)

        titleStackView.addArrangedSubview(titleLabel)
        titleStackView.addArrangedSubview(subtitleLabel)
        titleStackView.addArrangedSubview(tagScrollView)

        contentView.addSubview(selectionView)
        contentView.addSubview(coverImageView)
        contentView.addSubview(titleStackView)
        contentView.addSubview(badgeView)
    }

    func constrain() {
        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        bookmarkImageView.translatesAutoresizingMaskIntoConstraints = false
        titleStackView.translatesAutoresizingMaskIntoConstraints = false
        selectionView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.translatesAutoresizingMaskIntoConstraints = false

        coverLeadingConstraint = coverImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        textTrailingConstraint = titleStackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        badgeWidthConstraint = badgeView.widthAnchor.constraint(equalToConstant: badgeView.intrinsicContentSize.width)
        translateBadge.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            selectionView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            selectionView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            selectionView.widthAnchor.constraint(equalToConstant: 21),
            selectionView.heightAnchor.constraint(equalToConstant: 21),

            coverLeadingConstraint!,
            coverImageView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            coverImageView.widthAnchor.constraint(equalToConstant: 100 * 2/3),
            coverImageView.heightAnchor.constraint(equalToConstant: 100),

            bookmarkImageView.trailingAnchor.constraint(equalTo: coverImageView.trailingAnchor, constant: -8),
            bookmarkImageView.topAnchor.constraint(equalTo: coverImageView.topAnchor),
            bookmarkImageView.widthAnchor.constraint(equalToConstant: 17),
            bookmarkImageView.heightAnchor.constraint(equalToConstant: 27),

            translateBadge.trailingAnchor.constraint(equalTo: coverImageView.trailingAnchor, constant: -4),
            translateBadge.bottomAnchor.constraint(equalTo: coverImageView.bottomAnchor, constant: -4),
            translateBadge.widthAnchor.constraint(equalToConstant: 22),
            translateBadge.heightAnchor.constraint(equalToConstant: 22),

            textTrailingConstraint!,
            titleStackView.leadingAnchor.constraint(equalTo: coverImageView.trailingAnchor, constant: 12),
            titleStackView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            badgeWidthConstraint!,
            badgeView.heightAnchor.constraint(equalToConstant: 20),
            badgeView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            badgeView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadGeneration += 1
        coverImageView.stopAnimatingGIF()
        coverImageView.image = UIImage(named: "MangaPlaceholder")
        imageTask?.cancel()
        imageTask = nil
        url = nil
        requestedCoverUrl = nil
        identifier = nil
        loadingIdentifier = nil
        setBadgeVisible(false)
        alpha = 1
        hasTranslateBadge = false
        translateBadge.configure(sourceKey: nil, mangaKey: nil, originalTitle: nil)
        translateBadge.cellHidden = true
    }

    /// Point the translate badge at a manga and swap the shown title
    /// for its translation when one is remembered.
    private func updateTranslateBadge(sourceKey: String, mangaKey: String, originalTitle: String) {
        hasTranslateBadge = true
        titleLabel.text = TitleTranslationStore.shared.translatedTitle(
            sourceKey: sourceKey,
            mangaKey: mangaKey
        ) ?? originalTitle
        translateBadge.configure(sourceKey: sourceKey, mangaKey: mangaKey, originalTitle: originalTitle)
        translateBadge.cellHidden = isEditing
    }

    private func setBadgeVisible(_ visible: Bool) {
        badgeView.isHidden = !visible
        if visible {
            textTrailingConstraint?.isActive = false
            textTrailingConstraint = titleStackView.trailingAnchor.constraint(lessThanOrEqualTo: badgeView.leadingAnchor, constant: -10)
            textTrailingConstraint?.isActive = true
        } else {
            textTrailingConstraint?.isActive = false
            textTrailingConstraint = titleStackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
            textTrailingConstraint?.isActive = true
        }
    }
}

extension MangaListCell {
    func highlight() {
        alpha = 0.5
    }

    func unhighlight(animated: Bool = true) {
        UIView.animate(withDuration: animated ? CATransaction.animationDuration() : 0) {
            self.alpha = 1
        }
    }

    func setEditing(_ editing: Bool, animated: Bool = true) {
        guard isEditing != editing else { return }
        isEditing = editing
        translateBadge.cellHidden = !hasTranslateBadge || editing
        if editing {
            selectionView.setSelected(false, animated: false)
        }
        let shouldShowBadge = editing ? false : badgeView.badgeNumber > 0 || badgeView.badgeNumber2 > 0
        if animated {
            if editing {
                self.selectionView.isHidden = false
            }
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                self.setBadgeVisible(shouldShowBadge)
                self.coverImageView.alpha = editing ? 0.5 : 1
                self.coverLeadingConstraint?.constant = editing ? 40 : 0
                self.layoutIfNeeded()
            } completion: { _ in
                if !editing {
                    self.selectionView.isHidden = true
                }
            }
        } else {
            self.setBadgeVisible(shouldShowBadge)
            self.coverImageView.alpha = editing ? 0.5 : 1
            self.coverLeadingConstraint?.constant = editing ? 40 : 0
            self.selectionView.isHidden = !editing
        }
    }

    func setSelected(_ selected: Bool, animated: Bool = true) {
        guard isEditing else { return }
        selectionView.setSelected(selected, animated: animated)
        if animated {
            UIView.animate(withDuration: CATransaction.animationDuration()) {
                self.coverImageView.alpha = selected ? 1 : 0.5
            }
        } else {
            self.coverImageView.alpha = selected ? 1 : 0.5
        }
    }
}

extension MangaListCell {
    func configure(with manga: AidokuRunner.Manga, isBookmarked: Bool = false) {
        identifier = MangaIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key)
        titleLabel.text = manga.title
        updateTranslateBadge(sourceKey: manga.sourceKey, mangaKey: manga.key, originalTitle: manga.title)
        subtitleLabel.text = manga.authors?.joined(separator: ", ")
        subtitleLabel.isHidden = subtitleLabel.text?.isEmpty ?? true
        setBookmarked(isBookmarked)

        if let tags = manga.tags, !tags.isEmpty {
            tagScrollView.tags = tags
            tagScrollView.isHidden = false
        } else {
            tagScrollView.isHidden = true
        }

        let expectedIdentifier = identifier
        Task {
            guard self.identifier == expectedIdentifier else { return }
            await loadImage(url: manga.cover.flatMap { URL(string: $0) })
        }
    }

    /// Toggle the bookmark icon in place, without reconfiguring the cell
    /// (a reconfigure resets the cover to the placeholder and re-fetches it).
    func setBookmarked(_ bookmarked: Bool) {
        bookmarkImageView.image = bookmarked ? UIImage(systemName: "bookmark.fill") : nil
    }

    func configure(with info: MangaInfo) {
        identifier = info.id
        titleLabel.text = info.title
        updateTranslateBadge(sourceKey: info.id.sourceKey, mangaKey: info.id.mangaKey, originalTitle: info.title ?? "")
        subtitleLabel.text = info.author
        subtitleLabel.isHidden = subtitleLabel.text?.isEmpty ?? true

        let expectedIdentifier = identifier
        Task {
            guard self.identifier == expectedIdentifier else { return }
            await loadImage(url: info.coverUrl)
        }
    }
}

extension MangaListCell {
    private func loadImage(url: URL?) async {
        guard let url else {
            loadGeneration += 1
            imageTask?.cancel()
            imageTask = nil
            requestedCoverUrl = nil
            self.url = nil
            coverImageView.stopAnimatingGIF()
            coverImageView.image = UIImage(named: "MangaPlaceholder")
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

        self.coverImageView.stopAnimatingGIF()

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

        // downsample to the cover thumbnail's width, not the whole
        // cell's: the cell is several times wider than the cover it
        // shows, so this used to decode and cache covers at list-row
        // width for a 67pt thumbnail
        let coverWidth = max(coverImageView.bounds.width, 100 * 2 / 3)
        var processors: [ImageProcessing] = [DownsampleProcessor(width: coverWidth)]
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
                    Task { @MainActor in
                        // the cell may have been reused while this
                        // hopped to the main actor
                        guard generation == self.loadGeneration, response.request.imageID == self.url else { return }
                        if cached {
                            self.coverImageView.image = response.image
                        } else {
                            UIView.transition(
                                with: self.coverImageView,
                                duration: CATransaction.animationDuration(),
                                options: .transitionCrossDissolve
                            ) {
                                self.coverImageView.image = response.image
                            }
                        }
                        if response.container.type == .gif, let data = response.container.data {
                            self.coverImageView.animate(withGIFData: data)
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

private class TagScrollView: UIView {
    var tags: [String] = [] {
        didSet {
            stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for text in tags {
                let labelView = TagLabelView(text: text)
                labelView.isUserInteractionEnabled = false
                stackView.addArrangedSubview(labelView)
            }
        }
    }

    private let stackView = {
        let stackView = UIStackView()
        stackView.axis = .horizontal
        stackView.spacing = 4
        stackView.alignment = .leading
        return stackView
    }()

    private lazy var scrollView = {
        let scrollView = UIScrollView()
        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        return scrollView
    }()

    private let fadeView = {
        let fadeView = FadeView()
        fadeView.isUserInteractionEnabled = false
        return fadeView
    }()

    override var intrinsicContentSize: CGSize {
        stackView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    }

    init() {
        super.init(frame: .zero)
        configure()
        constrain()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure() {
        scrollView.addSubview(stackView)
        addSubview(scrollView)
        addSubview(fadeView)
    }

    func constrain() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        fadeView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stackView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.heightAnchor),

            fadeView.trailingAnchor.constraint(equalTo: trailingAnchor),
            fadeView.topAnchor.constraint(equalTo: topAnchor),
            fadeView.bottomAnchor.constraint(equalTo: bottomAnchor),
            fadeView.widthAnchor.constraint(equalToConstant: 32)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stackView.layoutIfNeeded()
        scrollView.layoutIfNeeded()
        updateFadeVisibility()
    }

    private func updateFadeVisibility() {
        let maxOffset = scrollView.contentSize.width - scrollView.bounds.width
        let isAtEnd = scrollView.contentOffset.x >= maxOffset - 1
        fadeView.isHidden = isAtEnd || maxOffset <= 0
    }
}

extension TagScrollView: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateFadeVisibility()
    }
}

private class FadeView: UIView {
    override class var layerClass: AnyClass {
        CAGradientLayer.self
    }

    init() {
        super.init(frame: .zero)
        configure()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            configure()
        }
    }

    func configure() {
        guard let gradient = self.layer as? CAGradientLayer else { return }
        let backgroundColor = UIColor.systemBackground.resolvedColor(with: self.traitCollection)
        gradient.colors = [
            backgroundColor.withAlphaComponent(0).cgColor,
            backgroundColor.cgColor
        ]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
    }
}

private class TagLabelView: UIView {
    private lazy var label = {
        let label = UILabel()
        label.adjustsFontForContentSizeCategory = true
        label.font = UIFont.preferredFont(forTextStyle: .caption2)
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        return label
    }()

    init(text: String) {
        super.init(frame: .zero)
        label.text = text
        configure()
        constrain()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure() {
        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = 6
        layer.masksToBounds = true

        addSubview(label)
    }

    func constrain() {
        label.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }
}
