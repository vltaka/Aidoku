//
//  ReaderPillarboxLayoutState.swift
//  Aidoku
//
//  Created by skitty on 9/5/26.
//

import Foundation

final class ReaderPillarboxLayoutState: @unchecked Sendable {
    static let autoPercentDidChange = Notification.Name("Reader.pillarboxAutoPercentDidChange")

    private let lock = NSLock()
    private var portrait = true

    var isPortrait: Bool {
        lock.lock()
        defer { lock.unlock() }
        return portrait
    }

    func setIsPortrait(_ isPortrait: Bool) {
        lock.lock()
        portrait = isPortrait
        lock.unlock()
    }

    // MARK: - Auto Pillarbox

    /// Page-width samples for one chapter: the first several distinct
    /// widths and their median.
    private struct ChapterSamples {
        var widths: [CGFloat] = []
        var median: CGFloat?
    }

    private var chapterSamples: [String: ChapterSamples] = [:]
    /// Chapter keys in the order they most recently became current.
    private var chapterRecency: [String] = []
    private var currentChapterKey: String?

    /// Which chapter is on screen. The transition nodes (which sit
    /// between chapters) follow the current chapter, and recency
    /// drives eviction below; page nodes always ask for their own
    /// chapter's samples.
    func setCurrentChapter(key: String) {
        lock.lock()
        defer { lock.unlock() }
        currentChapterKey = key
        chapterRecency.removeAll { $0 == key }
        chapterRecency.append(key)
        // the reader itself retains only a few chapters of pages;
        // samples for chapters read long ago are dropped (a chapter
        // scrolled back to re-samples as its pages load again)
        while chapterSamples.count > 6, let victim = chapterRecency.first(where: { $0 != key }) {
            chapterRecency.removeAll { $0 == victim }
            chapterSamples.removeValue(forKey: victim)
        }
    }

    /// Records the pixel width of a loaded page image for auto
    /// pillarboxing, against the page's own chapter. The whole
    /// chapter shares one width derived from the median of its first
    /// several pages, so a single odd-sized page (cover art, a
    /// spread) can't skew the width for the rest of the chapter.
    /// Samples used to live in one session-wide pool that stopped
    /// recording once it held nine widths: the first chapter read
    /// filled it, and every chapter after it — its pages preloading
    /// into the same pool — was displayed at the first chapter's
    /// width, contradicting the per-chapter design.
    func recordAutoPixelWidth(_ pixelWidth: CGFloat, chapterKey: String) {
        guard pixelWidth > 0 else { return }
        lock.lock()
        var samples = chapterSamples[chapterKey] ?? ChapterSamples()
        if samples.widths.count < 9, !samples.widths.contains(where: { abs($0 - pixelWidth) < 1 }) {
            samples.widths.append(pixelWidth)
        }
        guard !samples.widths.isEmpty else {
            lock.unlock()
            return
        }
        let sorted = samples.widths.sorted()
        let median = sorted[sorted.count / 2]
        let changed = samples.median.map { abs($0 - median) > 0.5 } ?? true
        if changed {
            samples.median = median
        }
        chapterSamples[chapterKey] = samples
        lock.unlock()
        if changed {
            // image loads can finish off the main thread; layout work belongs on it
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.autoPercentDidChange, object: nil)
            }
        }
    }

    /// The width fraction the given chapter's pages are displayed at
    /// in auto mode: the chapter's typical image width against the
    /// container's pixel width. Pages are never upscaled past their
    /// native size, and the fraction is floored so a chapter of very
    /// small images stays readable. Returns nil until at least one
    /// page image of the chapter has been recorded.
    func autoPercent(containerPixelWidth: CGFloat, chapterKey: String) -> CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        guard let median = chapterSamples[chapterKey]?.median, containerPixelWidth > 0 else { return nil }
        return min(1, max(0.5, median / containerPixelWidth))
    }

    /// The current chapter's fraction, for the transition nodes.
    func autoPercent(containerPixelWidth: CGFloat) -> CGFloat? {
        lock.lock()
        let key = currentChapterKey
        lock.unlock()
        guard let key else { return nil }
        return autoPercent(containerPixelWidth: containerPixelWidth, chapterKey: key)
    }
}
