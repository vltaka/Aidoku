//
//  PageBackgroundTests.swift
//  AidokuTests
//

@testable import Aidoku
import CoreFoundation
import CoreGraphics
import Foundation
import Testing
import UIKit

struct PageBackgroundTests {
    @Test func samplesGrayscaleCgImagesAsRgb() throws {
        let cgImage = try makeImage(width: 120, height: 160, format: .grayscale([24]))
        let color = try #require(selectedColor(in: UIImage(cgImage: cgImage)))

        expectGray(color, value: CGFloat(24) / 255)
    }

    @Test func samplesThreeChannelRgbCgImages() throws {
        let cgImage = try makeImage(width: 120, height: 160, format: .rgb([18, 28, 36]))
        let color = try #require(selectedColor(in: UIImage(cgImage: cgImage)))

        expect(color, red: CGFloat(18) / 255, green: CGFloat(28) / 255, blue: CGFloat(36) / 255, alpha: 1)
    }

    @Test func preservesAlphaWhenNormalizingRgbaCgImages() throws {
        let cgImage = try makeImage(width: 120, height: 160, format: .rgba([20, 10, 5, 128]))
        let color = try #require(selectedColor(in: UIImage(cgImage: cgImage)))

        expect(color, red: CGFloat(40) / 255, green: CGFloat(20) / 255, blue: CGFloat(10) / 255, alpha: CGFloat(128) / 255)
    }

    @Test func usesCgPixelDimensionsInsteadOfUIImagePointSizeAndBoundsLargeSampling() throws {
        let cgImage = try makeImage(
            width: 1024,
            height: 2048,
            format: .rgba([24, 30, 36, 255])
        )
        let scaleOne = UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        let scaleFour = UIImage(cgImage: cgImage, scale: 4, orientation: .up)

        let sampler = try #require(RGBAImageSampler(cgImage: cgImage))
        #expect(sampler.width == 256)
        #expect(sampler.height == 512)

        let colorAtScaleOne = try #require(selectedColor(in: scaleOne))
        let colorAtScaleFour = try #require(selectedColor(in: scaleFour))
        expect(colorAtScaleOne, red: CGFloat(24) / 255, green: CGFloat(30) / 255, blue: CGFloat(36) / 255, alpha: 1)
        expect(colorAtScaleFour, red: CGFloat(24) / 255, green: CGFloat(30) / 255, blue: CGFloat(36) / 255, alpha: 1)
    }

    private func selectedColor(in image: UIImage) -> UIColor? {
        guard case let .color(color) = PageBackground.choose(for: image, isLandscape: true) else { return nil }
        return color
    }

    private func expectGray(_ color: UIColor, value expectedValue: CGFloat) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        let converted = color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        #expect(converted)
        #expect(abs(red - expectedValue) < 0.035)
        #expect(abs(green - expectedValue) < 0.035)
        #expect(abs(blue - expectedValue) < 0.035)
        #expect(abs(alpha - 1) < 0.02)
    }

    private func expect(
        _ color: UIColor,
        red expectedRed: CGFloat,
        green expectedGreen: CGFloat,
        blue expectedBlue: CGFloat,
        alpha expectedAlpha: CGFloat
    ) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        let converted = color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        #expect(converted)
        #expect(abs(red - expectedRed) < 0.035)
        #expect(abs(green - expectedGreen) < 0.035)
        #expect(abs(blue - expectedBlue) < 0.035)
        #expect(abs(alpha - expectedAlpha) < 0.02)
    }
}

private enum PixelFormat {
    case grayscale([UInt8])
    case rgb([UInt8])
    case rgba([UInt8])
    case rgbaPattern((Int, Int) -> [UInt8])
}

private func makeImage(width: Int, height: Int, format: PixelFormat) throws -> CGImage {
    let colorSpace: CGColorSpace
    let bitsPerPixel: Int
    let bitmapInfo: CGBitmapInfo
    let pixelAt: (Int, Int) -> [UInt8]

    switch format {
        case .grayscale(let values):
            colorSpace = CGColorSpaceCreateDeviceGray()
            bitsPerPixel = 8
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
            pixelAt = { _, _ in values }
        case .rgb(let values):
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            bitsPerPixel = 24
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
            pixelAt = { _, _ in values }
        case .rgba(let values):
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            bitsPerPixel = 32
            bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
                CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            )
            pixelAt = { _, _ in values }
        case .rgbaPattern(let pattern):
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            bitsPerPixel = 32
            bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
                CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            )
            pixelAt = pattern
    }

    let bytesPerPixel = bitsPerPixel / 8
    let bytesPerRow = width * bytesPerPixel
    var bytes = Data()
    bytes.reserveCapacity(bytesPerRow * height)
    for y in 0..<height {
        for x in 0..<width {
            bytes.append(contentsOf: pixelAt(x, y))
        }
    }

    let provider = try #require(CGDataProvider(data: bytes as CFData))
    return try #require(CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: bitsPerPixel,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo,
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    ))
}
