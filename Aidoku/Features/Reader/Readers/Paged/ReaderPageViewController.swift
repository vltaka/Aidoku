//
//  ReaderPageViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/15/22.
//

import AidokuRunner
import UIKit

class ReaderPageViewController: BaseObservingViewController {
    enum InfoPageType {
        case previous
        case next
    }

    enum PageType {
        case info(InfoPageType)
        case page
    }

    let type: PageType

    weak var delegate: ReaderHoldingDelegate?

    private var infoView: ReaderInfoPageView?
    private(set) var zoomView: ZoomableScrollView?
    private(set) var pageView: ReaderPageView?

    private lazy var reloadButton = {
        let reloadButton = UIButton(type: .roundedRect)
        reloadButton.isHidden = true
        reloadButton.setTitle(NSLocalizedString("RELOAD"), for: .normal)
        reloadButton.addTarget(self, action: #selector(reload), for: .touchUpInside)
        reloadButton.configuration = .borderless()
        reloadButton.configuration?.contentInsets = .init(top: 15, leading: 15, bottom: 15, trailing: 15)
        reloadButton.translatesAutoresizingMaskIntoConstraints = false
        return reloadButton
    }()

    var currentChapter: AidokuRunner.Chapter? {
        get { infoView?.currentChapter }
        set { infoView?.currentChapter = newValue }
    }
    var previousChapter: AidokuRunner.Chapter? {
        get { infoView?.previousChapter }
        set { infoView?.previousChapter = newValue }
    }
    var nextChapter: AidokuRunner.Chapter? {
        get { infoView?.nextChapter }
        set { infoView?.nextChapter = newValue }
    }

    var page: Page?
    private var pageSet = false
    // bumped on every setPage/clearPage: a load finishing
    // after a clear + re-set of the same page must not
    // apply its (cancelled) result over the new load —
    // page equality alone can't tell the two apart
    private var pageLoadGeneration = 0
    private var didLoadPageSuccessfully = false
    private var sourceId: String?
    private var imageAspectRatio: CGFloat? // Aspect ratio of the image, > 1 means wide image
    private var pageBackground: PageBackground?

    // disable auto page background in double page controller
    var isInDoublePageController = false {
        didSet {
            loadPageBackground()
            if isInDoublePageController {
                zoomView?.zoomEnabled = false
            }
        }
    }
    var doublePageRestorationConstraints: [NSLayoutConstraint] = []

    /// Callback when image aspect ratio is updated
    var onAspectRatioUpdated: (() -> Void)?

    /// Callback when image loading is complete and wide image status is determined
    var onImageisWideImage: ((Bool) -> Void)?

    init(
        type: PageType,
        delegate: ReaderHoldingDelegate?,
        temporaryPageStore: ReaderTemporaryPageStore? = nil
    ) {
        self.type = type
        self.delegate = delegate
        super.init()

        // need this so the page / chapters can be set before the rest of the views are loaded
        switch type {
            case .info(let infoPageType):
                infoView = ReaderInfoPageView(type: infoPageType == .previous ? .previous : .next)
            case .page:
                guard let temporaryPageStore else {
                    fatalError("ReaderPageViewController with type page requires a temporary page store")
                }
                pageView = ReaderPageView(parent: self, temporaryPageStore: temporaryPageStore)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func configure() {
        switch type {
            case .info:
                // info view
                guard let infoView else { return }
                infoView.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(infoView)

            case .page:
                // zoom view
                let zoomView = ZoomableScrollView(frame: view.bounds)
                zoomView.zoomEnabled = didLoadPageSuccessfully && !isInDoublePageController
                zoomView.translatesAutoresizingMaskIntoConstraints = false
                self.zoomView = zoomView
                updateDoubleTapZoomSetting()
                view.addSubview(zoomView)

                // page view
                guard let pageView else { return }
                pageView.translatesAutoresizingMaskIntoConstraints = false
                zoomView.addSubview(pageView)
                zoomView.zoomView = pageView
                // hide live text button when zoomed in
                zoomView.onZoomScaleChanged = { [weak self] scale in
                    self?.pageView?.setLiveTextHidden(scale != 1 || (self?.delegate?.barsHidden ?? false))
                }
                view.addSubview(reloadButton)
        }
    }

    override func constrain() {
        if let infoView {
            NSLayoutConstraint.activate([
                infoView.topAnchor.constraint(equalTo: view.topAnchor),
                infoView.leftAnchor.constraint(equalTo: view.leftAnchor),
                infoView.rightAnchor.constraint(equalTo: view.rightAnchor),
                infoView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
        } else if let zoomView, let pageView {
            NSLayoutConstraint.activate([
                zoomView.topAnchor.constraint(equalTo: view.topAnchor),
                zoomView.leftAnchor.constraint(equalTo: view.leftAnchor),
                zoomView.rightAnchor.constraint(equalTo: view.rightAnchor),
                zoomView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                pageView.widthAnchor.constraint(equalTo: zoomView.widthAnchor),
                pageView.heightAnchor.constraint(equalTo: zoomView.heightAnchor),

                reloadButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                reloadButton.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        }
    }

    override func observe() {
        addObserver(forName: "Reader.backgroundColor") { [weak self] _ in
            self?.loadPageBackground()
        }
        addObserver(forName: .orientationDidChange) { [weak self] _ in
            self?.loadPageBackground(forceReload: true)
        }
        for key in [
            "Reader.disableDoubleTap",
            AppSettings.dictionary.enable.key,
            AppSettings.dictionary.lookupGesture.key,
            AppSettings.dictionary.restrictOCRLanguages.key,
            AppSettings.dictionary.restrictedOCRLanguages.key
        ] {
            addObserver(forName: key) { [weak self] _ in
                self?.updateDoubleTapZoomSetting()
            }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        loadPageBackground() // fix page background resetting on system appearance change
    }

    func setPage(_ page: Page, sourceId: String? = nil, skipProcessing: Bool = false) {
        guard !pageSet, let pageView else { return }
        pageSet = true
        pageLoadGeneration += 1
        let generation = pageLoadGeneration
        self.page = page
        self.sourceId = sourceId
        didLoadPageSuccessfully = false
        pageBackground = nil
        updateDoubleTapZoomSetting()
        reloadButton.isHidden = true
        zoomView?.zoomEnabled = false
        Task {
            let result = await pageView.setPage(page, sourceId: sourceId, skipProcessing: skipProcessing)
            guard generation == pageLoadGeneration, self.page == page else { return }

            didLoadPageSuccessfully = result
            zoomView?.zoomEnabled = result && !isInDoublePageController
            reloadButton.isHidden = result

            // Update aspect ratio
            let oldAspectRatio = imageAspectRatio
            if result, let image = pageView.imageView.image {
                imageAspectRatio = image.size.width / image.size.height
            } else {
                imageAspectRatio = nil
            }

            // Notify if aspect ratio changed and became wide image
            if oldAspectRatio != imageAspectRatio && isWideImage {
                onAspectRatioUpdated?()
            }

            // Notify when image loading is complete with wide image status
            onImageisWideImage?(isWideImage)

            // determine page background color
            loadPageBackground()
        }
    }

    private func loadPageBackground(forceReload: Bool = false) {
        // ensure no old gradients are left
        view.layer.sublayers?.removeAll(where: { $0 is CAGradientLayer })

        if
            UserDefaults.standard.string(forKey: "Reader.backgroundColor") == "auto",
            !isInDoublePageController,
            pageBackground != nil || pageView?.imageView.image != nil
        {
            let background = if !forceReload, let pageBackground {
                pageBackground
            } else if let image = pageView?.imageView.image {
                PageBackground.choose(for: image, isLandscape: {
                    let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                    let orientation = if #available(iOS 16.0, *) {
                        scene?.effectiveGeometry.interfaceOrientation
                    } else {
                        scene?.interfaceOrientation
                    }
                    return orientation?.isLandscape ?? false
                }())
            } else {
                PageBackground.color(.clear)
            }
            pageBackground = background
            switch background {
                case .color(let color):
                    view.backgroundColor = color
                case .gradient(let gradient):
                    gradient.frame = view.bounds
                    view.layer.insertSublayer(gradient, at: 0)
            }
        } else {
            view.backgroundColor = nil
        }
    }

    @objc func reload() {
        guard let page else { return }
        pageSet = false
        reloadButton.isHidden = true
        pageView?.progressView.setProgress(value: 0, withAnimation: false)
        pageView?.progressView.isHidden = false
        setPage(page, sourceId: sourceId)
    }

    func clearPage() {
        page = nil
        pageSet = false
        pageLoadGeneration += 1
        didLoadPageSuccessfully = false
        // the cleared page's background must not tint
        // whatever page this controller is reused for
        pageBackground = nil
        viewIfLoaded?.layer.sublayers?.removeAll(where: { $0 is CAGradientLayer })
        viewIfLoaded?.backgroundColor = nil
        // cancel the load and its waiters, stop the GIF,
        // and clear image/text/progress: nil-ing the image
        // alone let an in-flight load repaint the cleared
        // page when it landed
        pageView?.clearPage()
        reloadButton.isHidden = true
        zoomView?.zoomEnabled = false
        imageAspectRatio = nil
    }

    /// Check if this is a wide image (aspect ratio > 1)
    var isWideImage: Bool {
        guard let imageAspectRatio else { return false }
        return imageAspectRatio > 1
    }

    private func updateDoubleTapZoomSetting() {
        zoomView?.doubleTapEnabled = !AppSettings.dictionary.isReaderDoubleTapDisabled(language: page?.language)
    }
}
