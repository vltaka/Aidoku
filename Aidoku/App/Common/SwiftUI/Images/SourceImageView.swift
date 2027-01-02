//
//  SourceImageView.swift
//  Aidoku
//
//  Created by Skitty on 4/26/25.
//

import AidokuRunner
import Nuke
import NukeUI
import SwiftUI

struct SourceImageView: View {
    var source: AidokuRunner.Source?

    let imageUrl: String
    var width: CGFloat?
    var height: CGFloat?
    var downsampleWidth: CGFloat?
    var contentMode: ContentMode = .fill
    var placeholder = "MangaPlaceholder"
    // told (with the url) when the cover definitively failed to load,
    // after the built-in retry below has also failed; the detail
    // header uses it to fall back to the cover the list showed
    var onLoadFailure: ((String) -> Void)?

    @State private var imageRequest: ImageRequest?
    // the url the current imageRequest was built for; the image on
    // screen may only be recorded under the current url while the two
    // agree — see the write in the lazy image's content below
    @State private var imageRequestUrl: String?
    // the last image this view actually displayed, kept in the view's own
    // state so a re-render (e.g. the multitasking snapshot pass) can draw
    // it synchronously instead of falling back to the placeholder. The pin
    // is labelled with the url it belongs to: when a view instance is
    // reused for a different manga (positional identity in lists and
    // hosting cells), an unlabelled pin kept painting the previous
    // manga's cover into the new cell, and since the lazy image below
    // wasn't in the tree while the pin was shown, nothing ever replaced
    // it — the cover stayed wrong until the view was thrown away.
    @State private var pinnedImage: UIImage?
    @State private var pinnedImageUrl: String?
    // source the pin belongs to: the same cover url from
    // another source can be a different image, and a view
    // reused across sources with the url unchanged never
    // sees onChange(of: imageUrl)
    @State private var pinnedImageSourceKey: String?
    // the downsample width the pin was decoded for; a pin decoded
    // for a smaller slot must not satisfy a larger one, or growing
    // the grid keeps showing the small decode stretched
    @State private var pinnedImageWidth: CGFloat?
    // bumped whenever the url changes, so a completion belonging to
    // the previous cover can tell it is stale. The closures below
    // capture the view value from their render pass, whose imageUrl
    // is the old one, while @State storage is shared with the
    // current cover — without this, a late failure for the old
    // cover evicted the new cover's shared request, burned its one
    // retry, and could wipe its request out of state
    @State private var loadGeneration = 0
    // the url a request build is already in flight for, so the
    // onAppear and onChange hops don't both queue a build behind
    // the source's serial work for the same cover
    @State private var buildingRequestKeys: Set<String> = []
    // a failed load gets exactly one retry with a freshly built
    // request (see the failure branch in the lazy image below);
    // reset whenever the url changes
    @State private var retriedAfterFailure = false

    private var processors: [ImageProcessing] {
        var processors: [ImageProcessing] = []
        if let downsampleWidth {
            processors.append(DownsampleProcessor(width: downsampleWidth))
        }
        if let source, source.features.processesCovers {
            processors.append(CoverInterceptorProcessor(source: source))
        }
        return processors
    }

    var body: some View {
        content
            .onChange(of: source?.key) { _ in
                // same url, different source: same reset as
                // a url change, or the previous source's pin
                // and request keep painting here
                loadGeneration += 1
                imageRequest = nil
                imageRequestUrl = nil
                pinnedImage = nil
                pinnedImageUrl = nil
                pinnedImageSourceKey = nil
                pinnedImageWidth = nil
                retriedAfterFailure = false
                Task {
                    await loadImageRequest(url: imageUrl)
                }
            }
            .onChange(of: imageUrl) { newValue in
                // This reset lives on the whole view, not on the lazy
                // image: when a view instance is reused for another
                // manga while it is showing its pinned cover (or a
                // cached one), the lazy image is not in the tree at
                // all, so a reset attached there never runs. The stale
                // request then stays in charge and keeps painting the
                // previous manga's cover under the new title for good —
                // which is exactly how covers ended up wrong in the
                // paged home lists, whose hosting cells reuse views
                // while they sit on the pinned branch.
                loadGeneration += 1
                imageRequest = nil
                imageRequestUrl = nil
                pinnedImage = nil
                pinnedImageUrl = nil
                pinnedImageSourceKey = nil
                pinnedImageWidth = nil
                retriedAfterFailure = false
                Task {
                    await loadImageRequest(url: newValue)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        // if this view already showed the cover, draw the pinned image
        // synchronously; otherwise fall back to the shared memory cache so
        // a recreated view doesn't flash the placeholder either. The pin
        // only counts while it still belongs to the current url — a pin
        // from a previous manga falls through to the lazy image, which
        // then loads the cover this view is actually for.
        if let pinnedImage, pinnedImageUrl == imageUrl,
           pinnedImageSourceKey == source?.key,
           pinnedImageWidth == nil || downsampleWidth == nil
               || (pinnedImageWidth ?? 0) >= (downsampleWidth ?? 0) {
            Image(uiImage: pinnedImage)
                .resizable()
                .aspectRatio(contentMode: contentMode)
                .frame(width: width, height: height)
        } else if let cachedImage = CoverImageMemoryCache.shared.image(for: imageUrl, sourceKey: source?.key, downsampleWidth: downsampleWidth) {
            Image(uiImage: cachedImage)
                .resizable()
                .aspectRatio(contentMode: contentMode)
                .frame(width: width, height: height)
        } else {
            lazyImage
        }
    }

    /// The request for this cover: the one built for this view, or the
    /// shared one an earlier view already built for the same cover, so a
    /// recreated view can ask the image cache for its cover immediately
    /// instead of waiting for the async request-building hop first (that
    /// hop is what made already-loaded covers flash the placeholder when
    /// scrolling back).
    private var effectiveRequest: ImageRequest? {
        // a request built for a different url (left in this view's state
        // by a previous manga it was reused for) must never be served:
        // it would paint that manga's cover here. Only the shared cache,
        // which is keyed by the current url, is a safe fallback.
        if let imageRequest, imageRequestUrl == imageUrl {
            return imageRequest
        }
        return CoverRequestCache.shared.request(sourceKey: source?.key, url: imageUrl)
    }

    private var lazyImage: some View {
        let generation = loadGeneration
        return LazyImage(
            request: effectiveRequest,
            transaction: .init(animation: .default)
        ) { state in
            if state.imageContainer?.type == .gif, let data = state.imageContainer?.data {
                GIFImage(
                    image: state.imageContainer?.image,
                    data: data,
                    contentMode: contentMode
                )
                    .frame(width: width, height: height)
                    .id(state.image != nil ? imageUrl : "placeholder") // ensures only opacity is animated
            } else {
                let result = if let image = state.image {
                    image
                } else {
                    Image(placeholder)
                }
                result
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(width: width, height: height)
                    .id(state.image != nil ? imageUrl : "placeholder") // ensures only opacity is animated
            }
        }
        .processors(processors)
        .onCompletion { result in
            guard generation == loadGeneration else { return }
            if case let .failure(error) = result {
                // a cancelled load (this view was reused for another
                // cover mid-flight) is not a failure of the cover it
                // shows now — only a real failure earns the retry
                let nsError = error as NSError
                let isCancellation = error is CancellationError
                    || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
                if !isCancellation {
                    handleLoadFailure()
                }
                return
            }
            // Record the cover the moment it has actually loaded. This
            // used to happen in the displayed image's onAppear, which
            // never ran, so the pin and the shared memory cache stayed
            // empty and every recreated cover view had to fade in from
            // the placeholder again. Only record the image when the
            // response really belongs to the request this view is
            // currently serving: the response carries the request it
            // was loaded with, and that request's url must be the
            // effective request's url. Comparing request urls (rather
            // than the image url, which a source may legitimately
            // rewrite while building the request) also admits covers
            // loaded through the shared request cache. An earlier check
            // only asked whether the response's url matched the image
            // url, or whether the view had built a request for the
            // current url — the second half let a late response for a
            // previous manga through once this view had been reused
            // for another manga and had built its request, filing the
            // old cover under the new manga's url and pinning the cell
            // onto it for good.
            guard case let .success(response) = result else { return }
            guard
                let currentRequestUrl = effectiveRequest?.urlRequest?.url,
                response.request.urlRequest?.url == currentRequestUrl
            else { return }
            // a gif cover must not be pinned or memory-cached as a
            // still: the pinned/cached branch replaces the lazy
            // image entirely, so the animation would never play
            // again in this view (or any view hitting the cache)
            if response.container.type != .gif {
                pinnedImage = response.image
                pinnedImageUrl = imageUrl
                pinnedImageSourceKey = source?.key
                pinnedImageWidth = downsampleWidth
                CoverImageMemoryCache.shared.store(
                    response.image,
                    for: imageUrl,
                    sourceKey: source?.key,
                    downsampleWidth: downsampleWidth
                )
            }
            CoverAspectCache.shared.record(url: imageUrl, sourceKey: source?.key, size: response.image.size)
        }
        .onAppear {
            // a request left over from a previous url this view was
            // reused for must not block loading the cover it shows now
            if imageRequest != nil, imageRequestUrl != imageUrl {
                imageRequest = nil
                imageRequestUrl = nil
            }
            guard imageRequest == nil, effectiveRequest == nil else { return }
            Task {
                await loadImageRequest(url: imageUrl)
            }
        }
    }

    /// A failed cover used to sit on the placeholder until the view
    /// was thrown away: the failure was ignored entirely, and the
    /// shared request cache kept serving the request that had failed —
    /// for a source handing out signed cover urls, one expired
    /// signature poisoned every view of that cover for the cache's
    /// whole ten minutes, scrolling and re-entering included. Evict
    /// the shared request and retry once with a freshly built one;
    /// only when the retry fails too is the failure reported.
    private func handleLoadFailure() {
        CoverRequestCache.shared.evict(sourceKey: source?.key, url: imageUrl)
        guard !retriedAfterFailure else {
            onLoadFailure?(imageUrl)
            return
        }
        retriedAfterFailure = true
        imageRequest = nil
        imageRequestUrl = nil
        Task {
            await loadImageRequest(url: imageUrl, forceRebuild: true)
        }
    }

    func loadImageRequest(url: String, forceRebuild: Bool = false) async {
        guard !url.isEmpty else { return }
        // keyed by source too: a build for the same url
        // under another source must not block this one.
        // A forced rebuild (the failure retry) is never
        // blocked: the in-flight build may be the very
        // request that just failed, and returning here
        // burned the one retry with nothing loading
        let buildingKey = "\(source?.key ?? "")|\(url)"
        // currency is judged by the shared generation, not
        // imageUrl: this method runs on the view value
        // captured when the build started, whose imageUrl
        // never changes, so comparing it to `url` was
        // always true and a stale build could overwrite
        // the current cover's request in state
        let generation = loadGeneration
        guard forceRebuild || !buildingRequestKeys.contains(buildingKey) else { return }
        // a request another view already built for this cover is
        // just as good; rebuilding queues behind the source's
        // serial work and delays every other cover behind it
        if !forceRebuild,
           let shared = CoverRequestCache.shared.request(sourceKey: source?.key, url: url) {
            guard generation == loadGeneration else { return }
            imageRequest = shared
            imageRequestUrl = url
            return
        }
        buildingRequestKeys.insert(buildingKey)
        defer {
            buildingRequestKeys.remove(buildingKey)
        }
        let urlObject = URL(string: url)
        if let fileUrl = urlObject?.toAidokuFileUrl() {
            let request = ImageRequest(url: fileUrl)
            CoverRequestCache.shared.store(request, sourceKey: source?.key, url: url)
            guard generation == loadGeneration else { return }
            imageRequest = request
            imageRequestUrl = url
            return
        }
        guard let source, let urlObject, !urlObject.isFileURL else {
            let request = ImageRequest(url: urlObject)
            CoverRequestCache.shared.store(request, sourceKey: source?.key, url: url)
            guard generation == loadGeneration else { return }
            imageRequest = request
            imageRequestUrl = url
            return
        }
        let request = ImageRequest(
            urlRequest: await source.getModifiedImageRequest(url: urlObject, context: nil),
            userInfo: [.processesKey: source.features.processesCovers]
        )
        CoverRequestCache.shared.store(request, sourceKey: source.key, url: url)
        // this view may have been reused for a different cover while the
        // request was being built; a stale request completing late must
        // never paint the previous manga's cover into the new cell
        // (covers landing in the wrong places after views rebuild)
        guard generation == loadGeneration else { return }
        imageRequest = request
        imageRequestUrl = url
    }
}

/// Image requests already built for covers, shared across views.
/// Building a request can require an async round-trip through the
/// source, so a cover view recreated while scrolling shouldn't have to
/// wait for that before it can even ask the image cache for its cover.
/// Entries expire after ten minutes so a source handing out signed,
/// short-lived cover URLs still gets fresh requests regularly.
final class CoverRequestCache {
    static let shared = CoverRequestCache()

    private let lock = NSLock()
    private var requests: [String: (request: ImageRequest, storedAt: Date)] = [:]
    private let lifetime: TimeInterval = 600

    private func key(sourceKey: String?, url: String) -> String {
        "\(sourceKey ?? "")|\(url)"
    }

    func request(sourceKey: String?, url: String) -> ImageRequest? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = requests[key(sourceKey: sourceKey, url: url)] else { return nil }
        guard Date().timeIntervalSince(entry.storedAt) < lifetime else { return nil }
        return entry.request
    }

    func store(_ request: ImageRequest, sourceKey: String?, url: String) {
        lock.lock()
        defer { lock.unlock() }
        if requests.count > 1000 { requests.removeAll() }
        requests[key(sourceKey: sourceKey, url: url)] = (request, Date())
    }

    func evict(sourceKey: String?, url: String) {
        lock.lock()
        defer { lock.unlock() }
        requests.removeValue(forKey: key(sourceKey: sourceKey, url: url))
    }
}
