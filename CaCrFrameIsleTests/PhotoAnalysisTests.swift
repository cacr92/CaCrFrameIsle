import AppKit
import CoreGraphics
import CoreImage
import SwiftUI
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
        let mask = try #require(PhotoAnalysis.mask(transparent, clipping: true, peaking: true))
        let color = try #require(NSBitmapImageRep(cgImage: mask).colorAt(x: 0, y: 0))
        #expect(color.alphaComponent == 0)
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

extension ViewerTests {
    @Test func clippingFollowsPhotoWhenRotatedAndZoomed() async throws {
        let controls = PhotoControls()
        let image = try analysisSample()
        let view = PhotoView(image: image, controls: controls, originalSize: CGSize(width: 800, height: 480))
        try await withHostedWindow(
            view, size: NSSize(width: 360, height: 360), appearance: .aqua
        ) { window, host in
            let scroll = try await renderedPhoto(in: host, window: window)
            controls.showClipping = true
            scroll.setAnalysis()
            for turns in [1, 2, 3, 0] {
                scroll.rotate()
                scroll.fit()
                if turns == 2 { scroll.zoom(toPixelScale: 1.2) }
                try #require(scroll.turns == turns)
                let overlay = try #require(scroll.analysisOverlay)
                try await Task.sleep(for: .milliseconds(70))
                host.layoutSubtreeIfNeeded()
                overlay.isHidden = true
                let plain = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: plain)
                overlay.isHidden = false
                let name = turns == 1 ? "AnalysisClockwise.png" : "AnalysisTurn\(turns).png"
                try recordLayout(host, name: name) { rendered in
                    try checkWarningColors(plain, rendered, turns: turns)
                }
            }
            scroll.rotate(clockwise: false)
            #expect(scroll.turns == 3)
            controls.showClipping = false
            scroll.setAnalysis()
            #expect(scroll.analysisOverlay == nil)
        }
    }

    @Test func analysisTracksOrientedSourcesAndCounterclockwiseTurns() async throws {
        let sample = try analysisSample()
        let context = CIContext(options: [.useSoftwareRenderer: true])
        for orientation in 1...8 {
            let oriented = CIImage(cgImage: sample).oriented(forExifOrientation: Int32(orientation))
            let image = try #require(context.createCGImage(oriented, from: oriented.extent))
            let controls = PhotoControls()
            controls.showClipping = true
            let view = PhotoView(image: image, controls: controls, originalSize: nil, initialTurns: 2)
            try await withHostedWindow(
                view, size: NSSize(width: 240, height: 240), appearance: .aqua
            ) { window, host in
                let scroll = try await renderedPhoto(in: host, window: window)
                let initialMask = try #require(scroll.analysisMask)
                scroll.rotate(clockwise: false)
                scroll.fit()
                try #require(scroll.turns == 1 && scroll.analysisMask === initialMask)
                let overlay = try #require(scroll.analysisOverlay)
                try #require(overlay.frame == scroll.photo.bounds)
                try await Task.sleep(for: .milliseconds(45))
                host.layoutSubtreeIfNeeded()
                overlay.isHidden = true
                let plain = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: plain)
                overlay.isHidden = false
                let marked = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: marked)
                try checkWarningColors(plain, marked, turns: scroll.turns)
                controls.showClipping = false
                controls.showPeaking = true
                scroll.setAnalysis()
                try #require(scroll.analysisOverlay?.image != nil)
                let edges = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: edges)
                if orientation == 1 { try recordLayout(host, name: "AnalysisPeaking.png") }
                try checkFocusEdges(plain, edges)
            }
        }
    }

    private func checkFocusEdges(_ plain: NSBitmapImageRep, _ edges: NSBitmapImageRep) throws {
        let row = edges.pixelsHigh * 35 / 100
        let inset = max(5, edges.pixelsWide / 50)
        var count = 0
        for column in (edges.pixelsWide / 5)..<(edges.pixelsWide * 4 / 5) {
            let color = try #require(edges.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
            guard color.redComponent > 0.8, color.greenComponent < 0.4, color.blueComponent > 0.55 else {
                continue
            }
            let left = try #require(plain.colorAt(x: column - inset, y: row)?.usingColorSpace(.sRGB))
            let right = try #require(plain.colorAt(x: column + inset, y: row)?.usingColorSpace(.sRGB))
            #expect(abs(left.greenComponent - right.greenComponent) > 0.25)
            count += 1
        }
        #expect(count > 0)
    }

    private func checkWarningColors(
        _ plain: NSBitmapImageRep, _ marked: NSBitmapImageRep, turns: Int
    ) throws {
        var white = 0
        var black = 0
        for horizontal in [35, 65] {
            for vertical in [35, 65] {
                let column = horizontal * plain.pixelsWide / 100
                let row = vertical * plain.pixelsHigh / 100
                let base = try #require(plain.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
                let color = try #require(marked.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
                if base.greenComponent > 0.95 {
                    white += 1
                    #expect(color.redComponent > 0.75 && color.blueComponent < 0.5, "旋转 \(turns) 次后的高光")
                } else if base.greenComponent < 0.05 {
                    black += 1
                    #expect(color.blueComponent > 0.75 && color.redComponent < 0.5, "旋转 \(turns) 次后的暗部")
                } else {
                    #expect(abs(color.redComponent - base.redComponent) < 0.05, "中间调不应出现警示")
                }
            }
        }
        #expect(white == 1 && black == 1)
    }
}

private func analysisSample() throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 160, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(gray: 0.48, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 160, height: 96))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 8, y: 52, width: 68, height: 40))
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 84, y: 4, width: 68, height: 40))
    return try #require(context.makeImage())
}
