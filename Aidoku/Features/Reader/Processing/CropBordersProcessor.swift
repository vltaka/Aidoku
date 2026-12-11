//
//  CropBordersProcessor.swift
//  Aidoku (iOS)
//
//  Created by Axel Lopez on 20/06/2023.
//

import Foundation
import Nuke
import UIKit

struct CropBordersProcessor: ImageProcessing {

    var identifier: String {
        "com.github.Aidoku/Aidoku/cropBorders"
    }

    private let whiteThreshold = 0xAA
    private let blackThreshold = 0x05
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let downscale = 0.4

    func process(_ image: PlatformImage) -> PlatformImage? {
        guard let cgImage = image.cgImage else { return image }

        return autoreleasepool {
            let downsampledImage = downsampleImage(image)
            guard let downsampledCGImage = downsampledImage.cgImage else { return image }
            let sampledRect = createCropRect(downsampledCGImage)
            guard !sampledRect.isEmpty else { return image }
            let scaleX = CGFloat(cgImage.width) / CGFloat(downsampledCGImage.width)
            let scaleY = CGFloat(cgImage.height) / CGFloat(downsampledCGImage.height)
            let newRect = CGRect(
                x: sampledRect.minX * scaleX,
                y: sampledRect.minY * scaleY,
                width: sampledRect.width * scaleX,
                height: sampledRect.height * scaleY
            ).integral.intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            guard !newRect.isEmpty else { return image }

            if let croppedImage = cgImage.cropping(to: newRect) {
                return PlatformImage(cgImage: croppedImage, scale: image.scale, orientation: image.imageOrientation)
            } else {
                return image
            }
        }
    }

    func createCropRect(_ cgImage: CGImage, scale: CGFloat = 1) -> CGRect {
        let height = cgImage.height
        let width = cgImage.width
        let heightFloat = CGFloat(height)
        let widthFloat = CGFloat(width)

        guard
            let context = createARGBBitmapContext(width: width, height: height),
            let data = context.data?.assumingMemoryBound(to: UInt8.self)
        else {
            return CGRect.zero
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var lowX = widthFloat
        var lowY = heightFloat
        var highX: CGFloat = 0
        var highY: CGFloat = 0

        // Filter through data and look for non-transparent pixels.
        for y in 0 ..< height {
            let y = CGFloat(y)

            for x in 0 ..< width {
                let x = CGFloat(x)
                let pixelIndex = (widthFloat * y + x) * 4 /* 4 for A, R, G, B */

                // crop transparent
                if data[Int(pixelIndex)] == 0 { continue }

                // crop white
                if
                    data[Int(pixelIndex+1)] > whiteThreshold
                    && data[Int(pixelIndex+2)] > whiteThreshold
                    && data[Int(pixelIndex+3)] > whiteThreshold
                {
                    continue
                }

                // crop black
                if
                    data[Int(pixelIndex+1)] < blackThreshold
                    && data[Int(pixelIndex+2)] < blackThreshold
                    && data[Int(pixelIndex+3)] < blackThreshold
                {
                    continue
                }

                lowX = min(x, lowX)
                highX = max(x, highX)

                lowY = min(y, lowY)
                highY = max(y, highY)
            }
        }

        guard scale.isFinite, scale > 0, highX >= lowX, highY >= lowY else { return .zero }
        return CGRect(
            x: lowX / scale,
            y: lowY / scale,
            width: (highX - lowX + 1) / scale,
            height: (highY - lowY + 1) / scale
        )
    }

    func createARGBBitmapContext(width: Int, height: Int) -> CGContext? {

        let bitmapBytesPerRow = width * 4

        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bitmapBytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        )

        return context
    }

    func downsampleImage(_ image: PlatformImage) -> PlatformImage {
        guard let cgImage = image.cgImage else { return image }
        let width = max(1, Int((Double(cgImage.width) * downscale).rounded()))
        let height = max(1, Int((Double(cgImage.height) * downscale).rounded()))
        guard let context = createARGBBitmapContext(width: width, height: height) else { return image }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let output = context.makeImage() else { return image }
        return PlatformImage(cgImage: output)
    }
}
