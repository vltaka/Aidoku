//
//  CoverAspectCache.swift
//  Aidoku
//
//  Stores the aspect ratio (width / height) of cover images once they have
//  been loaded, so waterfall layouts can size items correctly before the
//  image is shown again. Ratios are persisted across launches.
//

import AidokuRunner
import Nuke
import UIKit

final class CoverAspectCache {
    static let shared = CoverAspectCache()
    static let didUpdateNotification = Notification.Name("CoverAspectCacheDidUpdate")

    private static let defaultsKey = "CoverAspectCache.ratios.v1"

    private var ratios: [String: CGFloat]
    private let lock = NSLock()
    private var saveWorkItem: DispatchWorkItem?

    private init() {
        let stored = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: Double] ?? [:]
        ratios = stored.mapValues { CGFloat($0) }
    }

    func aspectRatio(for url: String?) -> CGFloat? {
        guard let url else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return ratios[url]
    }

    func record(url: String, size: CGSize) {
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return }
        let ratio = min(max(size.width / size.height, 0.2), 5)
        lock.lock()
        if let existing = ratios[url], abs(existing - ratio) < 0.01 {
            lock.unlock()
            return
        }
        if ratios.count > 10000 {
            ratios.removeAll()
        }
        ratios[url] = ratio
        scheduleSaveLocked()
        lock.unlock()
        NotificationCenter.default.post(name: Self.didUpdateNotification, object: url)
    }

    private func scheduleSaveLocked() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stored = self.ratios.mapValues { Double($0) }
            self.lock.unlock()
            UserDefaults.standard.set(stored, forKey: Self.defaultsKey)
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
    }
}

/// Immutable dimensions for a displayed page. Failed covers are local to this
/// page, so another page's successful image load cannot change their geometry.
struct PreparedWaterfallCovers {
    var ratios: [String: CGFloat] = [:]
    var revision = UUID()

    static func key(sourceKey: String?, url: String) -> String {
        "\(sourceKey?.utf8.count ?? 0):\(sourceKey ?? "")\(url)"
    }

    func aspectRatio(sourceKey: String?, url: String?) -> CGFloat? {
        guard let url else { return nil }
        return ratios[Self.key(sourceKey: sourceKey, url: url)]
    }

    mutating func merge(_ other: Self) {
        ratios.merge(other.ratios) { existing, _ in existing }
        revision = UUID()
    }
}

struct BuiltCoverImageRequest {
    let request: ImageRequest
    let isCached: Bool
}

enum CoverImageRequestFactory {
    @MainActor
    static func make(
        url: URL,
        source: AidokuRunner.Source?,
        downsampleWidth: CGFloat,
        reuseCachedRequest: Bool = true
    ) async -> BuiltCoverImageRequest {
        var urlRequest = URLRequest(url: url)
        var hasCachedRequest = false
        if reuseCachedRequest,
           let cachedRequest = CoverRequestCache.shared.request(sourceKey: source?.key, url: url.absoluteString),
           let cachedURLRequest = cachedRequest.urlRequest {
            urlRequest = cachedURLRequest
            hasCachedRequest = true
        }
        var isCached = ImagePipeline.shared.cache.containsCachedImage(for: .init(urlRequest: urlRequest))

        if !hasCachedRequest {
            if let fileUrl = url.toAidokuFileUrl() {
                urlRequest = URLRequest(url: fileUrl)
            } else if let source, !url.isFileURL {
                urlRequest = await source.getModifiedImageRequest(url: url, context: nil)
            }
        }

        var processors: [ImageProcessing] = [DownsampleProcessor(width: downsampleWidth)]
        if let source, source.features.processesCovers {
            processors.append(CoverInterceptorProcessor(source: source))
        }
        let request = ImageRequest(
            urlRequest: urlRequest,
            processors: processors,
            userInfo: [.processesKey: source?.features.processesCovers ?? false]
        )
        CoverRequestCache.shared.store(request, sourceKey: source?.key, url: url.absoluteString)
        isCached = isCached || ImagePipeline.shared.cache.containsCachedImage(for: request)
        return BuiltCoverImageRequest(request: request, isCached: isCached)
    }
}

/// Resolves cover dimensions before a waterfall page is exposed. A batch is
/// bounded to four concurrent requests and deliberately has no timeout: the
/// caller keeps its loading placeholder until every image succeeds or fails.
enum CoverAspectPreloader {
    @MainActor
    static var isLandscape: Bool {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        let orientation = if #available(iOS 16.0, *) {
            scene?.effectiveGeometry.interfaceOrientation
        } else {
            scene?.interfaceOrientation
        }
        return orientation?.isLandscape ?? false
    }

    @MainActor
    static func itemWidth(containerWidth: CGFloat, isLandscape: Bool) -> CGFloat {
        let columns = OldMangaCollectionViewController.getGridItemsPerRow(
            containerWidth: containerWidth,
            isLandscape: isLandscape,
            layout: .waterfall
        )
        return max(
            1,
            (containerWidth - 32 - CGFloat(columns - 1) * OldMangaCollectionViewController.itemSpacing)
                / CGFloat(columns)
        )
    }

    @MainActor
    static func prepare(
        urls: [String?],
        source: AidokuRunner.Source?,
        downsampleWidth: CGFloat
    ) async -> PreparedWaterfallCovers {
        var prepared = PreparedWaterfallCovers()
        var seenURLs = Set<String>()
        let uniqueURLs = urls.compactMap { value -> String? in
            guard let value, seenURLs.insert(value).inserted else { return nil }
            return value
        }
        let sourceKey = source?.key
        for start in stride(from: 0, to: uniqueURLs.count, by: 4) {
            guard !Task.isCancelled else { return PreparedWaterfallCovers() }
            let batch = Array(uniqueURLs[start..<min(start + 4, uniqueURLs.count)])
            let results = await withTaskGroup(of: (String, CGFloat).self) { group in
                for coverURL in batch {
                    group.addTask {
                        guard !Task.isCancelled, let url = URL(string: coverURL) else {
                            return (coverURL, 2.0 / 3.0)
                        }
                        do {
                            let built = await CoverImageRequestFactory.make(
                                url: url,
                                source: source,
                                downsampleWidth: downsampleWidth,
                                reuseCachedRequest: false
                            )
                            guard !Task.isCancelled else { return (coverURL, 2.0 / 3.0) }
                            let imageTask = ImagePipeline.shared.loadImage(with: built.request, completion: { _ in })
                            let response = try await withTaskCancellationHandler {
                                try await imageTask.response
                            } onCancel: {
                                imageTask.cancel()
                            }
                            guard !Task.isCancelled else { return (coverURL, 2.0 / 3.0) }
                            let size = response.image.size
                            guard size.width > 0, size.height > 0,
                                  size.width.isFinite, size.height.isFinite
                            else { return (coverURL, 2.0 / 3.0) }
                            CoverAspectCache.shared.record(url: coverURL, size: size)
                            CoverImageMemoryCache.shared.store(
                                response.image,
                                for: coverURL,
                                downsampleWidth: downsampleWidth,
                                sourceKey: sourceKey
                            )
                            return (coverURL, min(max(size.width / size.height, 0.2), 5))
                        } catch {
                            return (coverURL, 2.0 / 3.0)
                        }
                    }
                }
                var results: [(String, CGFloat)] = []
                for await result in group { results.append(result) }
                return results
            }
            guard !Task.isCancelled else { return PreparedWaterfallCovers() }
            for (url, ratio) in results {
                prepared.ratios[PreparedWaterfallCovers.key(sourceKey: sourceKey, url: url)] = ratio
            }
        }
        return prepared
    }
}

/// In-memory cache of cover images that have already been displayed.
/// SwiftUI cover views check this first, so when a view is recreated
/// (e.g. after the app returns from the background) the cover can be
/// shown immediately instead of flashing the placeholder.
///
/// This deliberately does not use NSCache: the system purges NSCache
/// contents while the app is in the background, which is exactly when
/// these images are needed (the multitasking snapshot is rendered from
/// a fresh view pass). A plain dictionary with a manual LRU cap is
/// only evicted by the limits below or by the app terminating.
final class CoverImageMemoryCache {
    static let shared = CoverImageMemoryCache()

    private let lock = NSLock()
    private var images: [NSString: UIImage] = [:]
    private var costs: [NSString: Int] = [:]
    private var order: [NSString] = [] // least recently used first
    private var totalCost = 0

    private let countLimit = 500
    private let costLimit = 96 * 1024 * 1024

    private init() {}

    private func key(for url: String, downsampleWidth: CGFloat?, sourceKey: String?) -> NSString {
        "\(sourceKey?.utf8.count ?? 0):\(sourceKey ?? "")\(url)|\(downsampleWidth ?? 0)" as NSString
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    func image(for url: String, downsampleWidth: CGFloat?, sourceKey: String? = nil) -> UIImage? {
        let key = key(for: url, downsampleWidth: downsampleWidth, sourceKey: sourceKey)
        lock.lock()
        defer { lock.unlock() }
        guard let image = images[key] else {
            return nil
        }
        order.removeAll { $0 == key }
        order.append(key)
        return image
    }

    func store(_ image: UIImage, for url: String, downsampleWidth: CGFloat?, sourceKey: String? = nil) {
        let key = key(for: url, downsampleWidth: downsampleWidth, sourceKey: sourceKey)
        let cost = Self.cost(of: image)
        lock.lock()
        defer { lock.unlock() }
        if let oldCost = costs[key] {
            totalCost -= oldCost
            order.removeAll { $0 == key }
        }
        images[key] = image
        costs[key] = cost
        totalCost += cost
        order.append(key)

        while images.count > countLimit || totalCost > costLimit, let victim = order.first {
            order.removeFirst()
            if let victimCost = costs.removeValue(forKey: victim) {
                totalCost -= victimCost
            }
            images.removeValue(forKey: victim)
        }
    }
}
