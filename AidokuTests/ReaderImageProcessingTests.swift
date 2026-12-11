//
//  ReaderImageProcessingTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing
import UIKit

struct ReaderImageProcessingTests {
    @Test func singleContentPixelProducesANonemptyCrop() throws {
        let processor = CropBordersProcessor()
        let context = try #require(processor.createARGBBitmapContext(width: 5, height: 5))
        context.clear(CGRect(x: 0, y: 0, width: 5, height: 5))
        context.setFillColor(UIColor.red.cgColor)
        context.fill(CGRect(x: 2, y: 2, width: 1, height: 1))
        let image = try #require(context.makeImage())
        #expect(processor.createCropRect(image) == CGRect(x: 2, y: 2, width: 1, height: 1))
        #expect(processor.createCropRect(image, scale: 2) == CGRect(x: 1, y: 1, width: 0.5, height: 0.5))
    }

    @Test func fullContentKeepsEveryEdgeAndImageMetadata() throws {
        let processor = CropBordersProcessor()
        let context = try #require(processor.createARGBBitmapContext(width: 10, height: 15))
        context.setFillColor(UIColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 15))
        let pixels = try #require(context.makeImage())
        #expect(processor.createCropRect(pixels) == CGRect(x: 0, y: 0, width: 10, height: 15))
        let input = UIImage(cgImage: pixels, scale: 3, orientation: .left)
        let output = try #require(processor.process(input))
        #expect(output.cgImage?.width == 10)
        #expect(output.cgImage?.height == 15)
        #expect(output.scale == 3)
        #expect(output.imageOrientation == .left)
    }

    @Test func downsamplingKeepsTransparentPixels() throws {
        let processor = CropBordersProcessor()
        let context = try #require(processor.createARGBBitmapContext(width: 10, height: 10))
        context.clear(CGRect(x: 0, y: 0, width: 10, height: 10))
        let image = UIImage(cgImage: try #require(context.makeImage()))
        let output = processor.downsampleImage(image)
        let pixels = try #require(output.cgImage)
        #expect(pixels.width == 4)
        #expect(pixels.height == 4)
        #expect(processor.createCropRect(pixels).isEmpty)
        #expect(processor.createCropRect(pixels, scale: 0).isEmpty)
    }

    @Test func temporaryPageStoreDoesNotOverwriteAnEarlierLoadAndCanBeReused() async throws {
        let processor = CropBordersProcessor()
        let context = try #require(processor.createARGBBitmapContext(width: 5, height: 5))
        context.setFillColor(UIColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 5, height: 5))
        let image = UIImage(cgImage: try #require(context.makeImage()))
        let store = ReaderTemporaryPageStore()
        let first = try #require(await store.store(image, chapterKey: "chapter", pageIndex: 0))
        let second = try #require(await store.store(image, chapterKey: "chapter", pageIndex: 0))
        #expect(first != second)
        #expect(first.exists && second.exists)
        await store.removeAll()
        #expect(!first.exists && !second.exists)
        let reused = await store.store(image, chapterKey: "chapter", pageIndex: 0)
        #expect(reused?.exists == true)
        await store.removeAll()
    }
}
