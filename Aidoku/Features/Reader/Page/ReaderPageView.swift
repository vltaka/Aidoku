//
//  ReaderPageView.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 8/15/22.
//

import AidokuRunner
import Gifu
import MarkdownUI
import Nuke
import SwiftUI
import Vision
import VisionKit
import ZIPFoundation

class ReaderPageView: UIView {
    weak var parent: UIViewController?

    private let temporaryPageStore: ReaderTemporaryPageStore

    let imageView = GIFImageView()
    let progressView = CircularProgressView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))

    @available(iOS 16.0, *)
    var imageAnalaysisInteraction: ImageAnalysisInteraction? {
        imageView.interactions.first as? ImageAnalysisInteraction
    }

    private var textView: UIHostingController<MarkdownView>?

    private var _textRecognizer: Any?
    @available(iOS 18.0, *)
    var textRecognizer: TextRecognizer? {
        get { _textRecognizer as? TextRecognizer }
        set { _textRecognizer = newValue }
    }

    private var imageWidthConstraint: NSLayoutConstraint?
    private var imageHeightConstraint: NSLayoutConstraint?
    private var imageTask: ImageTask?
    private var sourceId: String?
    private var shouldShowLiveTextButton = false
    @available(iOS 16.0, *)
    private static let sharedImageAnalyzer = ImageAnalyzer()
    private var liveTextTask: Task<Void, Never>?
    private var liveTextGeneration = 0

    private var needsDictionaryOverlayRender = false
    private var dictionaryAnalysisTask: Task<Void, Never>?
    private let dictionaryOverlayContainerView = DictionaryOverlayPassthroughView()
    private let dictionaryOverlayController = DictionaryOverlayController()
    var onDictionaryOverlayTap: ((String, String, CGRect, [CGRect]) -> Void)? {
        get { dictionaryOverlayController.onLookup }
        set { dictionaryOverlayController.onLookup = newValue }
    }

    // waiters that asked for the page already loading; drained
    // exactly once when that load finishes or is superseded.
    // Tagged with the generation of the load they joined: a
    // superseded load finishing late must only release its
    // own waiters, never the waiters of the load that
    // replaced it (they would report failure for a page
    // still loading, and their own completion would then
    // drain nobody)
    private var pendingCompletions: [(generation: Int, completion: (Bool) -> Void)] = []
    // bumped on every setPage, so a load that finishes after this
    // view was pointed at another page can't paint over it, and a
    // second setPage for a different page cancels the first load
    // instead of waiting for it and showing its page
    private var pageGeneration = 0
    private var imageTaskGeneration = 0
    // generation of the load actually fetching (the first
    // setPage that started it), stable across same-page
    // joiners adopting imageTaskGeneration: pending
    // waiters tag this, and that load's completion drains
    // exactly its own tag
    private var currentLoadGeneration = 0
    private var buildingImageUrl: URL?
    private var forceReloadNextSetPage = false

    /// Release only the waiters of one load generation
    private func drainCompletions(generation: Int, _ success: Bool) {
        let completions = pendingCompletions.filter { $0.generation == generation }
        pendingCompletions.removeAll { $0.generation == generation }
        for entry in completions {
            entry.completion(success)
        }
    }

    /// Release every waiter (supersede / clear): no load
    /// they joined will ever land for them
    private func drainAllCompletions(_ success: Bool) {
        let completions = pendingCompletions
        pendingCompletions = []
        for entry in completions {
            entry.completion(success)
        }
    }

    /// Clear the page completely: cancel the in-flight
    /// load and its waiters, stop the GIF, and drop the
    /// image/text/progress. Clearing only the image (the
    /// old clearPage) left the load running, and it
    /// repainted the cleared page when it landed — after a
    /// memory-warning clear or a split-page replacement
    func clearPage() {
        pageGeneration += 1
        // not pageGeneration: a load still building its
        // request judges currency by the pair being equal
        // (see setPageImage), so equating them here let
        // that load start after the clear and repaint the
        // cleared page
        imageTaskGeneration = -1
        currentLoadGeneration = -1
        imageTask?.cancel()
        imageTask = nil
        buildingImageUrl = nil
        drainAllCompletions(false)
        cancelLiveTextAnalysis()
        cancelDictionaryTextAnalysis()
        clearDictionaryOverlays()
        imageView.stopAnimatingGIF()
        imageView.image = nil
        progressView.isHidden = true
        currentPage = nil
        currentImageRequest = nil
        forceReloadNextSetPage = false
        if let textView {
            textView.view.removeFromSuperview()
            textView.didMove(toParent: nil)
            self.textView = nil
        }
    }

    // MARK: - Reload functionality properties
    private var currentPage: Page?
    private var currentImageRequest: ImageRequest?

    init(temporaryPageStore: ReaderTemporaryPageStore) {
        self.temporaryPageStore = temporaryPageStore
        super.init(frame: .zero)
        configure()
        constrain()
    }

    convenience init(parent: UIViewController?, temporaryPageStore: ReaderTemporaryPageStore) {
        self.init(temporaryPageStore: temporaryPageStore)
        self.parent = parent
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        cancelDictionaryTextAnalysis()
    }

    func configure() {
        progressView.trackColor = .quaternaryLabel
        progressView.progressColor = tintColor
        progressView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressView)

        if #available(iOS 16.0, *), UserDefaults.standard.bool(forKey: "Reader.liveText"), ImageAnalyzer.isSupported {
            let interaction = ImageAnalysisInteraction()
            interaction.preferredInteractionTypes = .automatic
            imageView.addInteraction(interaction)
        }

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        dictionaryOverlayContainerView.translatesAutoresizingMaskIntoConstraints = false
        dictionaryOverlayContainerView.backgroundColor = .clear
        dictionaryOverlayContainerView.isUserInteractionEnabled = true
        imageView.addSubview(dictionaryOverlayContainerView)
        dictionaryOverlayController.containerView = dictionaryOverlayContainerView

        imageWidthConstraint = imageView.widthAnchor.constraint(equalTo: widthAnchor)
        imageWidthConstraint?.isActive = true
    }

    func constrain() {
        NSLayoutConstraint.activate([
            progressView.widthAnchor.constraint(equalToConstant: progressView.frame.width),
            progressView.heightAnchor.constraint(equalToConstant: progressView.frame.height),
            progressView.centerXAnchor.constraint(equalTo: centerXAnchor),
            progressView.centerYAnchor.constraint(equalTo: centerYAnchor),

            imageView.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),

            dictionaryOverlayContainerView.topAnchor.constraint(equalTo: imageView.topAnchor),
            dictionaryOverlayContainerView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
            dictionaryOverlayContainerView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
            dictionaryOverlayContainerView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        if needsDictionaryOverlayRender {
            renderDictionaryOverlaysIfNeeded()
        }
    }
}

extension ReaderPageView {
    func setPage(_ page: Page, sourceId: String? = nil, skipProcessing: Bool = false) async -> Bool {
        // Store current page data for reload functionality
        self.currentPage = page

        if sourceId != nil {
            self.sourceId = sourceId
        }
        cancelLiveTextAnalysis()

        pageGeneration += 1
        let generation = pageGeneration
        let forceReload = forceReloadNextSetPage
        forceReloadNextSetPage = false

        // Joining is only for the same page image already loading
        // (or still building its request). Anything else supersedes
        // the previous load: cancel it and release its waiters,
        // rather than returning its result for the new page.
        let joinUrl: URL? = if page.image == nil, page.zipURL == nil, let imageURL = page.imageURL {
            URL(string: imageURL)
        } else {
            nil
        }
        let canJoin = !forceReload && joinUrl != nil && (
            (imageTask?.state == .running && currentImageRequest?.urlRequest?.url == joinUrl)
                || buildingImageUrl == joinUrl
        )
        if canJoin {
            imageTaskGeneration = generation
        } else {
            imageTask?.cancel()
            imageTask = nil
            buildingImageUrl = nil
            // waiters of the superseded load only; the new
            // generation has none yet
            drainAllCompletions(false)
        }

        if var image = page.image {
            if !skipProcessing {
                if UserDefaults.standard.bool(forKey: "Reader.cropBorders") {
                    image = CropBordersProcessor().process(image) ?? image
                }
                if UserDefaults.standard.bool(forKey: "Reader.downsampleImages") {
                    image = DownsampleProcessor(width: UIScreen.main.bounds.width).process(image) ?? image
                } else if UserDefaults.standard.bool(forKey: "Reader.upscaleImages") {
                    image = UpscaleProcessor().process(image) ?? image
                }
            }
            setPageImage(image)
            return true
        } else if let zipURL = page.zipURL, let url = URL(string: zipURL), let filePath = page.imageURL {
            return await setPageImage(zipURL: url, filePath: filePath, generation: generation)
        } else if let urlString = page.imageURL, let url = URL(string: urlString) {
            return await setPageImage(url: url, context: page.context, sourceId: self.sourceId, generation: generation)
        } else if let base64 = page.base64 {
            // keyed by the page's identity, not its hashValue: the
            // hash only covers chapterId+index, so the same chapter
            // of another manga collided in the image cache, and
            // hashValue itself is reseeded every launch
            let key = "\(page.sourceId)|\(page.chapterId)|\(page.index)"
            return await setPageImage(base64: base64, key: key, generation: generation)
        } else if let text = page.text {
            setPageText(text: text)
            return true
        } else {
            return false
        }
    }

    /// Creates the image request used to fetch a page image.
    static func imageRequest(url: URL, context: PageContext? = nil, sourceKey: String? = nil) async -> ImageRequest {
        let source: AidokuRunner.Source? = if let sourceKey {
            await SourceManager.shared.source(for: sourceKey)
        } else {
            nil
        }
        return await imageRequest(url: url, context: context, source: source)
    }

    static func imageRequest(url: URL, context: PageContext? = nil, source: AidokuRunner.Source?) async -> ImageRequest {
        let urlRequest = if !url.isFileURL, let source {
            await source.getModifiedImageRequest(url: url, context: context)
        } else {
            URLRequest(url: url)
        }

        var processors: [ImageProcessing] = []
        var usePageProcessor = false
        if let source {
            // only process pages if the source supports it and the image isn't downloaded
            // note: also skips processing raw data pages (assuming final data is already provided and doesn't need to be modified)
            //       this should probably be changed in the future to be more correct though
            if source.features.processesPages, !url.isFileURL {
                processors.append(PageInterceptorProcessor(source: source, pageContext: context))
                usePageProcessor = true
            }
        }
        if UserDefaults.standard.bool(forKey: "Reader.cropBorders") {
            processors.append(CropBordersProcessor())
        }
        if UserDefaults.standard.bool(forKey: "Reader.downsampleImages") {
            processors.append(DownsampleProcessor(width: UIScreen.main.bounds.width))
        } else if UserDefaults.standard.bool(forKey: "Reader.upscaleImages") {
            processors.append(UpscaleProcessor())
        }

        return ImageRequest(
            urlRequest: urlRequest,
            processors: processors,
            userInfo: [.processesKey: usePageProcessor]
        )
    }

    func setPageImage(url: URL, context: PageContext? = nil, sourceId: String? = nil, generation: Int) async -> Bool {
        // remove text view if it exists
        if let textView {
            textView.view.removeFromSuperview()
            textView.didMove(toParent: nil)
            self.textView = nil
        }

        // the same image is already loading (or building its
        // request): wait for that load instead of starting another
        if (imageTask?.state == .running && currentImageRequest?.urlRequest?.url == url)
            || buildingImageUrl == url {
            return await withCheckedContinuation { continuation in
                pendingCompletions.append((
                    generation: currentLoadGeneration,
                    completion: { success in
                        continuation.resume(returning: success)
                    }
                ))
            }
        }

        // a load that only reaches here after being
        // superseded (a zip page whose extraction outlived
        // the switch to another page) must not touch the
        // shared load state at all: writing its stale
        // generation over the incoming load's made the
        // incoming load judge itself superseded and never
        // start, leaving the new page blank
        guard generation == pageGeneration else { return false }

        buildingImageUrl = url
        imageTaskGeneration = generation
        currentLoadGeneration = generation
        let request = await Self.imageRequest(url: url, context: context, sourceKey: sourceId)
        if buildingImageUrl == url {
            buildingImageUrl = nil
        }
        // superseded while the request was being built (a same-page
        // joiner adopts the load by moving imageTaskGeneration to
        // its own generation, so that pair is the currency check)
        guard imageTaskGeneration == pageGeneration else { return false }

        // Store current image request for reload functionality
        self.currentImageRequest = request

        if imageView.image == nil {
            progressView.setProgress(value: 0, withAnimation: false)
            progressView.isHidden = false
        }

        return await startImageTask(request, generation: generation)
    }

    private func startImageTask(_ request: ImageRequest, generation: Int) async -> Bool {
        let task = ImagePipeline.shared.loadImage(
            with: request,
            progress: { [weak self] _, completed, total in
                // only the load this view is currently serving may
                // move the progress ring (a same-page joiner keeps
                // the same request, so it still matches)
                guard
                    let self, total > 0,
                    self.currentImageRequest?.urlRequest?.url == request.urlRequest?.url
                else { return }
                self.progressView.setProgress(value: Float(completed) / Float(total), withAnimation: false)
            },
            completion: { _ in }
        )
        imageTask = task
        // hide progress view when task completes
        defer {
            if imageTask === task {
                imageTask = nil
                if imageTaskGeneration == pageGeneration {
                    progressView.isHidden = true
                }
            }
        }
        do {
            let response = try await task.response
            let isCurrent = imageTask === task && imageTaskGeneration == pageGeneration
            if isCurrent {
                setPageImage(response.image, gifData: response.container.type == .gif ? response.container.data : nil)
            }
            drainCompletions(generation: generation, true)
            return isCurrent
        } catch {
            // we can still send to image processor even if the request failed
            if request.userInfo[.processesKey] as? Bool == true {
                let processor = request.processors.first(where: { $0 is PageInterceptorProcessor }) as? PageInterceptorProcessor
                if let processor {
                    let result: Nuke.ImageContainer?
                    switch error {
                        case .dataLoadingFailed, .dataIsEmpty, .decodingFailed:
                            result = await Task.detached {
                                try? processor.processWithoutImage(request: request)
                            }.value
                        default:
                            result = nil
                    }
                    if let result {
                        let isCurrent = imageTask === task && imageTaskGeneration == pageGeneration
                        if isCurrent {
                            setPageImage(result.image, gifData: result.type == .gif ? result.data : nil)
                        }
                        drainCompletions(generation: generation, true)
                        return isCurrent
                    }
                }
            }
            drainCompletions(generation: generation, false)
            return false
        }
    }

    func setPageImage(base64: String, key: String, generation: Int) async -> Bool {
        // superseded before starting: don't overwrite the
        // incoming page's stored request or progress state
        guard generation == pageGeneration else { return false }
        // remove text view if it exists
        if let textView {
            textView.view.removeFromSuperview()
            textView.didMove(toParent: nil)
            self.textView = nil
        }

        let fullKey = "\(key)-\(ImageProcessingSettingsKey.getProcessorSettingsKey())"
        let request = ImageRequest(id: fullKey, data: { Data() })

        // Store current image request for reload functionality
        self.currentImageRequest = request

        progressView.setProgress(value: 0, withAnimation: false)
        progressView.isHidden = false
        defer {
            // a superseded decode must not hide the
            // incoming page's progress ring
            if generation == pageGeneration {
                progressView.isHidden = true
            }
        }

        if ImagePipeline.shared.cache.containsCachedImage(for: request) {
            let imageContainer = ImagePipeline.shared.cache.cachedImage(for: request)
            guard generation == pageGeneration else { return false }
            setPageImage(imageContainer?.image)
            return true
        }

        let image: UIImage? = await Task.detached {
            guard
                let imageData = Data(base64Encoded: base64),
                var image = UIImage(data: imageData)
            else {
                return nil
            }

            if UserDefaults.standard.bool(forKey: "Reader.cropBorders") {
                let processor = CropBordersProcessor()
                if let processedImage = processor.process(image) {
                    image = processedImage
                }
            }
            if UserDefaults.standard.bool(forKey: "Reader.downsampleImages") {
                let processor = await DownsampleProcessor(width: UIScreen.main.bounds.width)
                if let processedImage = processor.process(image) {
                    image = processedImage
                }
            } else if UserDefaults.standard.bool(forKey: "Reader.upscaleImages") {
                let processor = UpscaleProcessor()
                if let processedImage = processor.process(image) {
                    image = processedImage
                }
            }

            return image
        }.value
        guard let image else { return false }

        ImagePipeline.shared.cache.storeCachedImage(ImageContainer(image: image), for: request)
        guard generation == pageGeneration else { return false }
        setPageImage(image)

        return true
    }

    func setPageImage(zipURL: URL, filePath: String, generation: Int) async -> Bool {
        guard let extractedURL = await temporaryPageStore.storeArchiveEntry(
            from: zipURL,
            path: filePath
        ) else {
            return false
        }

        if filePath.lowercased().hasSuffix(".txt") {
            guard
                let data = try? Data(contentsOf: extractedURL),
                let text = String(data: data, encoding: .utf8),
                generation == pageGeneration
            else {
                return false
            }
            setPageText(text: text)
            return true
        }

        // remove text view if it exists
        if let textView {
            textView.view.removeFromSuperview()
            textView.didMove(toParent: nil)
            self.textView = nil
        }

        return await setPageImage(url: extractedURL, generation: generation)
    }

    // match image constraints with image size
    func fixImageSize() {
        guard imageView.image != nil, imageView.image!.size.width > 0 else { return }

        imageHeightConstraint?.isActive = false
        imageWidthConstraint?.isActive = false

        if
            case let height = imageView.image!.size.height * (bounds.width / imageView.image!.size.width),
            height > bounds.height || UIScreen.main.bounds.width > UIScreen.main.bounds.height // fix for double pages
        {
            // max height, variable width
            let multiplier = imageView.image!.size.width / imageView.image!.size.height
            imageWidthConstraint = imageView.widthAnchor.constraint(
                equalTo: imageView.heightAnchor,
                multiplier: multiplier
            )
            imageHeightConstraint = imageView.heightAnchor.constraint(equalTo: heightAnchor)
        } else {
            // max width, variable height
            let multiplier = imageView.image!.size.height / imageView.image!.size.width
            imageWidthConstraint = imageView.widthAnchor.constraint(equalTo: widthAnchor)
            imageHeightConstraint = imageView.heightAnchor.constraint(
                equalTo: imageView.widthAnchor,
                multiplier: multiplier
            )
        }
        imageWidthConstraint?.isActive = true
        imageHeightConstraint?.isActive = true
    }

    func setPageText(text: String) {
        cancelDictionaryTextAnalysis()
        clearDictionaryOverlays()
        imageView.stopAnimatingGIF()
        imageView.image = nil
        progressView.isHidden = true

        let view = MarkdownView(text)

        if let textView {
            textView.rootView = view
        } else {
            textView = UIHostingController(rootView: view)
            guard let textView else { return }
            if #available(iOS 16.0, *) {
                textView.sizingOptions = .intrinsicContentSize
            }
            if #available(iOS 16.4, *) {
                // fixes text being shifted when navbar is hidden/shown
                textView.safeAreaRegions = []
            }
            textView.view.translatesAutoresizingMaskIntoConstraints = false
            if let parent {
                parent.addChild(textView)
                textView.didMove(toParent: parent)
            }
            addSubview(textView.view)

            NSLayoutConstraint.activate([
                textView.view.topAnchor.constraint(equalTo: topAnchor),
                textView.view.leadingAnchor.constraint(equalTo: leadingAnchor),
                textView.view.trailingAnchor.constraint(equalTo: trailingAnchor),
                // if the text string is too long, it'll just extend downwards out of bounds
                // we should probably make it scrollable as long as it doesn't mess with the existing swipe gesture
                textView.view.heightAnchor.constraint(greaterThanOrEqualTo: heightAnchor)
            ])
        }
    }

    func setPageImage(_ image: UIImage?, gifData: Data? = nil) {
        // a previous page's GIF must not keep animating
        // over (or instead of) the still image replacing it
        imageView.stopAnimatingGIF()
        imageView.image = image
        if let gifData {
            imageView.animate(withGIFData: gifData)
        }
        fixImageSize()
        startLiveTextAnalysis()
        scheduleDictionaryTextAnalysis()
    }
}

extension ReaderPageView {
    func clearLiveTextSelection() {
        if #available(iOS 16.0, *) {
            guard let interaction = imageAnalaysisInteraction else { return }
            interaction.resetTextSelection()
            guard let analysis = interaction.analysis else { return }
            interaction.analysis = nil
            interaction.analysis = analysis
            interaction.isSupplementaryInterfaceHidden = !shouldShowLiveTextButton
        }
    }

    private func scheduleDictionaryTextAnalysis() {
        needsDictionaryOverlayRender = false
        clearDictionaryOverlays()

        if #available(iOS 18.0, *) {
            DictionaryTextAnalysisScheduler.schedule(
                task: &dictionaryAnalysisTask,
                recognizer: &textRecognizer,
                image: imageView.image,
                language: currentPage?.language
            ) { [weak self] in
                self?.renderDictionaryOverlaysIfNeeded()
            }
        }
    }

    private func cancelDictionaryTextAnalysis() {
        if #available(iOS 18.0, *) {
            DictionaryTextAnalysisScheduler.cancel(
                task: &dictionaryAnalysisTask,
                recognizer: textRecognizer
            )
        }
    }

    func setLiveTextHidden(_ hidden: Bool) {
        if #available(iOS 16.0, *) {
            shouldShowLiveTextButton = !hidden
            // don't hide if the text highlighting is active
            guard imageAnalaysisInteraction?.selectableItemsHighlighted == false else { return }
            imageAnalaysisInteraction?.isSupplementaryInterfaceHidden = hidden
        }
    }

    // use Task to run LiveText analysis to prevent wide image jumps
    private func startLiveTextAnalysis() {
        guard
            #available(iOS 16.0, *),
            imageAnalaysisInteraction != nil,
            let image = imageView.image,
            (image.cgImage?.height ?? Int(image.size.height * image.scale)) <= 8192
        else {
            return
        }
        liveTextGeneration += 1
        let generation = liveTextGeneration
        liveTextTask?.cancel()
        liveTextTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let analysis = try? await Self.sharedImageAnalyzer.analyze(image, configuration: .init([.text, .machineReadableCode]))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, generation == self.liveTextGeneration else { return }
                self.imageAnalaysisInteraction?.analysis = analysis
                if analysis != nil {
                    self.imageAnalaysisInteraction?.isSupplementaryInterfaceHidden = !self.shouldShowLiveTextButton
                }
            }
        }
    }

    private func cancelLiveTextAnalysis() {
        liveTextGeneration += 1
        liveTextTask?.cancel()
        liveTextTask = nil
        guard #available(iOS 16.0, *) else { return }
        imageAnalaysisInteraction?.analysis = nil
    }
}

// MARK: - Dictionary Overlay
extension ReaderPageView {
    private func clearDictionaryOverlays() {
        dictionaryOverlayController.clear()
    }

    private func renderDictionaryOverlaysIfNeeded() {
        guard imageView.bounds.width > 0 else {
            needsDictionaryOverlayRender = true
            return
        }

        needsDictionaryOverlayRender = false
        clearDictionaryOverlays()

        guard
            #available(iOS 18.0, *),
            AppSettings.dictionary.enable.get(),
            AppSettings.dictionary.textOverlayMode.get(),
            let textRecognizer,
            let image = imageView.image
        else {
            return
        }

        let overlays = textRecognizer.paragraphOverlays(in: imageView, imageSize: image.size)
        dictionaryOverlayController.render(overlays: overlays)
    }

    func dismissActiveDictionaryOverlay() -> Bool {
        dictionaryOverlayController.dismissActive()
    }

    func setDictionaryOverlayInteractionMode(_ mode: DictionaryOverlayInteractionMode) {
        dictionaryOverlayController.interactionMode = mode
    }
}

// MARK: - Image Reload Functionality
extension ReaderPageView {
    /// Reloads the current image by clearing its cache and re-fetching from the source
    func reloadCurrentImage() async -> Bool {
        guard let currentPage else {
            return false
        }

        // Clear the cache for the current image
        clearCurrentImageCache()

        // Clear the current image to show loading state
        imageView.image = nil

        // Reload the image using the original page data; force it
        // past the join-the-in-flight-load path, whose result is
        // exactly what the reload is trying to replace
        forceReloadNextSetPage = true
        return await setPage(currentPage, sourceId: sourceId)
    }

    /// Clears the cache entry for the current image
    private func clearCurrentImageCache() {
        guard let currentPage else { return }

        let settingsKey = ImageProcessingSettingsKey.getProcessorSettingsKey()
        // Handle different image types
        if currentPage.imageURL != nil {
            // For URL-based images, use the stored request if available
            if let currentImageRequest {
                ImagePipeline.shared.cache.removeCachedImage(for: currentImageRequest)
            }
        }
        if currentPage.base64 != nil {
            // For base64 images, under the same identity key the
            // load stored it with
            let key = "\(currentPage.sourceId)|\(currentPage.chapterId)|\(currentPage.index)"
            let fullKey = "\(key)-\(settingsKey)"
            let request = ImageRequest(id: fullKey, data: { Data() })
            ImagePipeline.shared.cache.removeCachedImage(for: request)
        }
        // zip pages load through the extracted file's url request,
        // which the currentImageRequest branch above already clears
    }

    /// Splits the current image into left and right halves
    func splitImage() -> (left: UIImage, right: UIImage)? {
        guard let image = imageView.image, let cgImage = image.cgImage else { return nil }
        let splitX = CGFloat(cgImage.width) / 2
        let height = CGFloat(cgImage.height)
        guard
            let leftCGImage = cgImage.cropping(
                to: CGRect(x: 0, y: 0, width: splitX, height: height)
            ),
            let rightCGImage = cgImage.cropping(
                to: CGRect(x: splitX, y: 0, width: splitX, height: height)
            )
        else { return nil }

        return (
            UIImage(cgImage: leftCGImage, scale: image.scale, orientation: image.imageOrientation),
            UIImage(cgImage: rightCGImage, scale: image.scale, orientation: image.imageOrientation)
        )
    }
}
