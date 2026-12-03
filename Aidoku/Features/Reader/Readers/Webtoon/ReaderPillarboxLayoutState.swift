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

    private var autoPixelWidths: [CGFloat] = []
    private var autoMedianPixelWidth: CGFloat?

    /// Records the pixel width of a loaded page image for auto pillarboxing.
    /// The whole chapter shares one width derived from the median of the first
    /// several pages, so a single odd-sized page (cover art, a spread) can't
    /// skew the width for the rest of the chapter.
    func recordAutoPixelWidth(_ pixelWidth: CGFloat) {
        guard pixelWidth > 0 else { return }
        lock.lock()
        if autoPixelWidths.count < 9, !autoPixelWidths.contains(where: { abs($0 - pixelWidth) < 1 }) {
            autoPixelWidths.append(pixelWidth)
        }
        let sorted = autoPixelWidths.sorted()
        let median = sorted[sorted.count / 2]
        let changed = autoMedianPixelWidth.map { abs($0 - median) > 0.5 } ?? true
        if changed {
            autoMedianPixelWidth = median
        }
        lock.unlock()
        if changed {
            // image loads can finish off the main thread; layout work belongs on it
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.autoPercentDidChange, object: nil)
            }
        }
    }

    /// The width fraction pages are displayed at in auto mode: the chapter's
    /// typical image width against the container's pixel width. Pages are
    /// never upscaled past their native size, and the fraction is floored so
    /// a chapter of very small images stays readable. Returns nil until at
    /// least one page image has been recorded.
    func autoPercent(containerPixelWidth: CGFloat) -> CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        guard let autoMedianPixelWidth, containerPixelWidth > 0 else { return nil }
        return min(1, max(0.5, autoMedianPixelWidth / containerPixelWidth))
    }
}
