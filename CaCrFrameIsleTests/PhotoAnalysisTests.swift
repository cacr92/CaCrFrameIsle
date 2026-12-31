import AppKit
import CoreGraphics
import Testing

@testable import CaCrFrameIsle

struct PhotoAnalysisTests {
    @Test func rgbHistogramReportsChannelsAndClipping() throws {
        let image = try makeRGB([
            RGBPixel(red: 255, green: 0, blue: 0), RGBPixel(red: 0, green: 255, blue: 0),
            RGBPixel(red: 0, green: 0, blue: 255), RGBPixel(red: 255, green: 255, blue: 255),
            RGBPixel(red: 0, green: 0, blue: 0),
        ])
        let histogram = try #require(PhotoAnalysis.histogram(image))
        #expect(histogram.visiblePixels == 5)
        #expect(histogram.red[63] == 2 && histogram.red[0] == 3)
        #expect(histogram.green[63] == 2 && histogram.green[0] == 3)
        #expect(histogram.blue[63] == 2 && histogram.blue[0] == 3)
        #expect(histogram.luma[63] == 1 && histogram.luma[0] == 1)
        #expect(histogram.luma[13] == 1 && histogram.luma[45] == 1 && histogram.luma[4] == 1)
        #expect(histogram.clippedHigh > 0.15 && histogram.clippedLow > 0.15)
        #expect(histogram.bins == histogram.luma)
    }

    @Test func histogramIgnoresFullyTransparentPixels() throws {
        let transparent = try makeRGB([RGBPixel(red: 0, green: 0, blue: 0)], alpha: 0)
        let histogram = try #require(PhotoAnalysis.histogram(transparent))
        #expect(histogram.visiblePixels == 0)
        #expect(histogram.clippedHigh == 0 && histogram.clippedLow == 0)
    }

    @Test func maskMarksClippingAndEdges() throws {
        let clean = try makeRGB([
            RGBPixel(red: 128, green: 128, blue: 128), RGBPixel(red: 128, green: 128, blue: 128),
        ])
        #expect(PhotoAnalysis.mask(clean, clipping: false, peaking: false) == nil)
        let row = [
            RGBPixel(red: 255, green: 255, blue: 255), RGBPixel(red: 0, green: 0, blue: 0),
            RGBPixel(red: 128, green: 128, blue: 128),
        ]
        let clipped = try makeRGB(row + row + row, width: 3)
        let mask = try #require(PhotoAnalysis.mask(clipped, clipping: true, peaking: false))
        #expect(mask.width == 3 && mask.height == 3)
        let bitmap = NSBitmapImageRep(cgImage: mask)
        let whitePixel = try #require(bitmap.colorAt(x: 0, y: 0))
        #expect(whitePixel.redComponent > 0.8 && whitePixel.blueComponent < 0.4)
        let blackPixel = try #require(bitmap.colorAt(x: 1, y: 0))
        #expect(blackPixel.blueComponent > 0.8 && blackPixel.redComponent < 0.4)
        let edge = try #require(PhotoAnalysis.mask(clipped, clipping: false, peaking: true))
        let edgeRep = NSBitmapImageRep(cgImage: edge)
        let edgePixel = try #require(edgeRep.colorAt(x: 1, y: 1))
        #expect(edgePixel.redComponent > 0.7 && edgePixel.blueComponent > 0.5)
    }
}

private struct RGBPixel {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
}

private func makeRGB(_ pixels: [RGBPixel], width: Int? = nil, alpha: UInt8 = 255) throws -> CGImage {
    var bytes: [UInt8] = []
    for pixel in pixels {
        bytes.append(contentsOf: [pixel.red, pixel.green, pixel.blue, alpha])
    }
    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    return try #require(
        CGImage(
            width: width ?? pixels.count, height: pixels.count / (width ?? pixels.count),
            bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: (width ?? pixels.count) * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
}
