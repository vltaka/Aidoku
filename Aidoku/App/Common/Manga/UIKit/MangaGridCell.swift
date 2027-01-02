//
//  MangaGridCell.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 7/24/22.
//

import AidokuRunner
import Gifu
import Nuke
import UIKit

class MangaGridCell: UICollectionViewCell {
    var identifier: MangaIdentifier?

    var title: String? {
        get {
            titleLabel.text
        }
        set {
            titleLabel.text = newValue ?? NSLocalizedString("UNTITLED")
        }
    }

    var showsBookmark: Bool {
        get {
            !bookmarkView.isHidden
        }
        set {
            bookmarkView.isHidden = !newValue
        }
    }

    var badgeNumber: Int {
        get { badgeView.badgeNumber }
        set { badgeView.badgeNumber = newValue }
    }
    var badgeNumber2: Int {
        get { badgeView.badgeNumber2 }
        set { badgeView.badgeNumber2 = newValue }
    }

    let imageView = GIFImageView()
    private let titleLabel = UILabel()
    private let overlayView = UIView()
    private let gradient = CAGradientLayer()

    private lazy var badgeView = DoubleBadgeView()

    private let bookmarkView = UIImageView()
    private let highlightView = UIView()

    private var url: String?
    private var imageUrl: URL?
    private var downsampleWidth: CGFloat = 0
    private var imageTask: ImageTask?
    // bumped on every new load and on reuse, so a load that resumes
    // after the cell moved on to another cover can tell it is stale
    // even when the manga identity stayed the same (cover changed)
    private var loadGeneration = 0
    // identity the running load belongs to: the same
    // cover url under a different manga/source is a
    // different load, not a joinable one
    private var loadingIdentifier: MangaIdentifier?
    var isEditing = false

    // shadow shown when in selection mode
    private lazy var shadowOverlayView: UIView = {
        let shadowOverlayView = UIView()
        shadowOverlayView.alpha = 0
        shadowOverlayView.backgroundColor = UIColor(white: 0, alpha: 0.5)
        shadowOverlayView.layer.cornerRadius = layer.cornerRadius
        shadowOverlayView.translatesAutoresizingMaskIntoConstraints = false
        return shadowOverlayView
    }()

    private lazy var selectionView = SelectionCheckView(style: .bordered)

    private let translateBadge = TitleTranslateBadgeButton()
    private var hasTranslateBadge = false
    private var titleTrailingConstraint: NSLayoutConstraint?

    private var badgeConstraints: [NSLayoutConstraint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
        constrain()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure() {
        contentView.clipsToBounds = true
        contentView.layer.cornerRadius = 5
        contentView.layer.borderWidth = 1
        contentView.layer.borderColor = UIColor.quaternarySystemFill.cgColor

        imageView.image = UIImage(named: "MangaPlaceholder")
        imageView.contentMode = .scaleAspectFill
        contentView.addSubview(imageView)

        gradient.frame = bounds
        gradient.locations = [0.6, 1]
        gradient.colors = [
            UIColor(white: 0, alpha: 0).cgColor,
            UIColor(white: 0, alpha: 0.7).cgColor
        ]
        gradient.cornerRadius = layer.cornerRadius
        gradient.needsDisplayOnBoundsChange = true

        overlayView.layer.insertSublayer(gradient, at: 0)
        overlayView.layer.cornerRadius = layer.cornerRadius
        contentView.addSubview(overlayView)

        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        contentView.addSubview(titleLabel)

        contentView.addSubview(badgeView)

        bookmarkView.isHidden = true
        bookmarkView.image = UIImage(named: "bookmark")
        bookmarkView.contentMode = .scaleAspectFit
        contentView.addSubview(bookmarkView)

        highlightView.alpha = 0
        highlightView.backgroundColor = UIColor(white: 0, alpha: 0.5)
        highlightView.layer.cornerRadius = layer.cornerRadius
        contentView.addSubview(highlightView)

        translateBadge.cellHidden = true
        contentView.addSubview(translateBadge)

        selectionView.isHidden = true

        contentView.addSubview(shadowOverlayView)
        contentView.addSubview(selectionView)
    }

    func constrain() {
        imageView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        bookmarkView.translatesAutoresizingMaskIntoConstraints = false
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        selectionView.translatesAutoresizingMaskIntoConstraints = false
        translateBadge.translatesAutoresizingMaskIntoConstraints = false

        titleTrailingConstraint = titleLabel.trailingAnchor.constraint(
            equalTo: contentView.trailingAnchor,
            constant: -8
        )

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            overlayView.topAnchor.constraint(equalTo: contentView.topAnchor),
            overlayView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            overlayView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            titleTrailingConstraint!,
            titleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),

            translateBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            translateBadge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            translateBadge.widthAnchor.constraint(equalToConstant: 24),
            translateBadge.heightAnchor.constraint(equalToConstant: 24),

            badgeView.heightAnchor.constraint(equalToConstant: 20),
            badgeView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            badgeView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 5),

            bookmarkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            bookmarkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            bookmarkView.widthAnchor.constraint(equalToConstant: 17),
            bookmarkView.heightAnchor.constraint(equalToConstant: 27),

            highlightView.topAnchor.constraint(equalTo: contentView.topAnchor),
            highlightView.leftAnchor.constraint(equalTo: contentView.leftAnchor),
            highlightView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            highlightView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            shadowOverlayView.topAnchor.constraint(equalTo: contentView.topAnchor),
            shadowOverlayView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shadowOverlayView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            shadowOverlayView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            selectionView.rightAnchor.constraint(equalTo: contentView.rightAnchor, constant: -10),
            selectionView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            selectionView.widthAnchor.constraint(equalToConstant: 24),
            selectionView.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = contentView.bounds

        // reload the cover if the cell got bigger than it was downsampled for (e.g. when changing the row count)
        if let imageUrl, bounds.width > downsampleWidth {
            downsampleWidth = bounds.width
            // bump before cancelling: the cancelled task's
            // failure completion must be stale, or it
            // evicts the shared request and runs recovery
            // for a cover that never failed
            loadGeneration += 1
            imageTask?.cancel()
            imageTask = nil
            let generation = loadGeneration
            let expectedIdentifier = identifier
            Task {
                // the cell may have been reused (or a newer
                // load started) meanwhile; that load owns
                // the cover now, at its own width
                guard self.imageUrl == imageUrl,
                      self.loadGeneration == generation,
                      self.identifier == expectedIdentifier
                else { return }
                await loadImage(url: imageUrl)
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadGeneration += 1
        imageView.stopAnimatingGIF()
        imageView.image = UIImage(named: "MangaPlaceholder")
        imageUrl = nil
        imageTask?.cancel()
        imageTask = nil
        url = nil
        identifier = nil
        loadingIdentifier = nil
        highlightView.alpha = 0
        setTranslateBadge(sourceKey: nil, mangaKey: nil, originalTitle: nil)
    }

    /// Wire the translate badge in the cover's bottom-right corner (or
    /// clear it with nils). While it is shown, the title gives up the
    /// corner's width so the two never overlap.
    func setTranslateBadge(sourceKey: String?, mangaKey: String?, originalTitle: String?) {
        hasTranslateBadge = sourceKey != nil && mangaKey != nil
        translateBadge.configure(sourceKey: sourceKey, mangaKey: mangaKey, originalTitle: originalTitle)
        translateBadge.cellHidden = !hasTranslateBadge || isEditing
        titleTrailingConstraint?.constant = hasTranslateBadge ? -40 : -8
    }
}

extension MangaGridCell {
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

extension MangaGridCell {
    func loadImage(url: URL?) async {
        guard let url else {
            loadGeneration += 1
            imageTask?.cancel()
            imageTask = nil
            imageUrl = nil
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

        // the same cover is already loading; a different cover must
        // not be blocked by the previous cover's task
        if let imageTask, imageTask.state == .running, imageUrl == url,
           loadingIdentifier == expectedIdentifier {
            return
        }
        loadGeneration += 1
        let generation = loadGeneration
        loadingIdentifier = expectedIdentifier
        imageTask?.cancel()
        imageTask = nil

        imageUrl = url
        // a cell that hasn't been laid out yet has no width; fall
        // back to a sane cover width instead of downsampling to ~0
        downsampleWidth = bounds.width > 0 ? bounds.width : 400

        self.imageView.stopAnimatingGIF()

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

        var processors: [ImageProcessing] = [DownsampleProcessor(width: downsampleWidth)]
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
                        // the cell may have been reused while this
                        // hopped to the main actor
                        guard generation == self.loadGeneration, response.request.imageID == self.url else { return }
                        if cached {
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
