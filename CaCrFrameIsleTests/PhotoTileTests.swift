import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct PhotoTileTests {
    @MainActor @Test func largeImageCanvasKeepsOriginalCoordinates() async throws {
        let loaded = try await MediaFile(ViewerFixtures.file("01-photo.png")).loadPreview()
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少测试图片")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 256, height: 192))
        let original = CGSize(width: 5000, height: 2500)
        view.show(image, originalSize: original)
        view.layoutSubtreeIfNeeded()
        #expect(view.documentView?.frame.size == original)
    }

    @Test func tileSourceRendersOriginalPixelsAndCaches() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeQuadrants(to: url, width: 2200, height: 1200, type: .png)

        let file = MediaFile(url)
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let source = PhotoTileSource(
            file: file, expected: item.previewID, pixelSize: CGSize(width: 2200, height: 1200))
        let topLeft = try #require(await source.tile(column: 0, row: 0))
        #expect(topLeft.width == 1024 && topLeft.height == 1024)
        #expect(isNear(topLeft, .red))
        let topRight = try #require(await source.tile(column: 1, row: 0))
        #expect(topRight.width == 1024 && topRight.height == 1024)
        #expect(isNear(topRight, .green))
        let bottomLeft = try #require(await source.tile(column: 0, row: 1))
        #expect(bottomLeft.width == 1024 && bottomLeft.height == 176)
        #expect(isNear(bottomLeft, .blue))
        let topLastColumn = try #require(await source.tile(column: 2, row: 0))
        #expect(topLastColumn.width == 152 && topLastColumn.height == 1024)
        #expect(isNear(topLastColumn, .green))
        #expect(await source.tile(column: 3, row: 0) == nil)
        #expect(await source.tile(column: 0, row: -1) == nil)
        #expect(await source.tile(column: 0, row: 2) == nil)
        #expect(await source.renderedTileCount == 4)
        _ = await source.tile(column: 0, row: 0)
        #expect(await source.renderedTileCount == 4)
        #expect(await source.cacheHitCount == 1)
        #expect(await source.cachedTileCount == 4)
        #expect(await source.cachedBytes <= PhotoTileSource.byteLimit)

        let empty = PhotoTileSource(file: file, expected: nil, pixelSize: .zero)
        #expect(await empty.tile(column: 0, row: 0) == nil)
    }

    @Test func orientedTilesFollowDisplayCoordinates() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeBands(to: url, width: 2048, height: 1200, orientation: 6)

        let source = PhotoTileSource(
            file: MediaFile(url), expected: nil, pixelSize: CGSize(width: 1200, height: 2048))
        let top = try #require(await source.tile(column: 0, row: 0))
        #expect(top.width == 1024 && top.height == 1024)
        #expect(isNear(top, .red))
        let bottom = try #require(await source.tile(column: 0, row: 1))
        #expect(bottom.width == 1024 && bottom.height == 1024)
        #expect(isNear(bottom, .green))
        let topRight = try #require(await source.tile(column: 1, row: 0))
        #expect(topRight.width == 176 && topRight.height == 1024)
        #expect(isNear(topRight, .red))
    }

    @MainActor @Test func tileSourceReleasesFileAccessWhenDropped() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeQuadrants(to: url, width: 2200, height: 1200, type: .png)
        weak var fileRef: MediaFile?
        weak var sourceRef: PhotoTileSource?
        do {
            let file = MediaFile(url)
            fileRef = file
            let source = PhotoTileSource(
                file: file, expected: nil, pixelSize: CGSize(width: 2200, height: 1200))
            sourceRef = source
            _ = await source.tile(column: 0, row: 0)
        }
        #expect(fileRef == nil && sourceRef == nil)
    }

    @MainActor @Test func rotationMapsViewportBackToImage() {
        let image = CGSize(width: 5000, height: 2500)
        for turns in 0..<4 {
            let display = turns.isMultiple(of: 2) ? image : CGSize(width: image.height, height: image.width)
            let full = PhotoTileOverlay.sourceRect(
                visible: CGRect(origin: .zero, size: display), displaySize: display,
                imageSize: image, turns: turns)
            #expect(abs(full.minX) < 0.001 && abs(full.minY) < 0.001)
            #expect(abs(full.width - image.width) < 0.001 && abs(full.height - image.height) < 0.001)
        }
        #expect(
            PhotoTileOverlay.sourceRect(
                visible: .zero, displaySize: image, imageSize: image, turns: 0
            ).isNull)
    }

    @MainActor @Test func oversizedPreviewAttachesTilesAtHundredPercent() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeQuadrants(to: url, width: 4400, height: 1600, type: .jpeg)
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let preview = MediaPreview(item: item, decoder: PhotoDecoder(), showInfo: .constant(false))
        try await ViewerTests().withHostedWindow(
            preview, size: NSSize(width: 540, height: 380), styleMask: [.titled, .resizable]
        ) { window, host in
            let view = try await ViewerTests().renderedPhoto(in: host, window: window)
            #expect(view.documentView?.frame.size == CGSize(width: 4400, height: 1600))
            #expect(view.hasTileOverlay)
            view.zoom(toPixelScale: 1)
            let deadline = ContinuousClock.now + .seconds(6)
            while await view.renderedTileCount() == 0 && ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(await view.renderedTileCount() > 0)
        }
    }

    @MainActor @Test func smallPhotoKeepsPreviewFastPathWithoutTiles() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeQuadrants(to: url, width: 128, height: 64, type: .png)
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let preview = MediaPreview(item: item, decoder: PhotoDecoder(), showInfo: .constant(false))
        try await ViewerTests().withHostedWindow(
            preview, size: NSSize(width: 320, height: 240), styleMask: [.titled, .resizable]
        ) { window, host in
            let view = try await ViewerTests().renderedPhoto(in: host, window: window)
            #expect(view.documentView?.frame.size == CGSize(width: 128, height: 64))
            #expect(!view.hasTileOverlay)
            #expect(await view.renderedTileCount() == 0)
        }
    }

    @MainActor @Test func overlayDrawsOriginalPixelsOverPreviewAtHundredPercent() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeQuadrants(to: url, width: 2200, height: 1200, type: .png)
        let source = PhotoTileSource(
            file: MediaFile(url), expected: nil, pixelSize: CGSize(width: 2200, height: 1200))
        let magenta = try solidImage(red: 1, green: 0, blue: 1)
        let controls = PhotoControls()
        let original = CGSize(width: 2200, height: 1200)
        let root = PhotoView(
            image: magenta, controls: controls, originalSize: original, tiles: source)
        try await ViewerTests().withHostedWindow(
            root, size: NSSize(width: 540, height: 380), styleMask: [.titled, .resizable]
        ) { _, host in
            let view = try await ViewerTests().rendered(PhotoScrollView.self, in: host) {
                $0.controls?.scroll === $0 && !$0.bounds.isEmpty && !$0.contentView.bounds.isEmpty
            }
            view.zoom(toPixelScale: 1)
            view.layoutSubtreeIfNeeded()
            let clip = view.contentView
            clip.scroll(to: CGPoint(x: 0, y: original.height - clip.bounds.height))
            view.reflectScrolledClipView(clip)
            let deadline = ContinuousClock.now + .seconds(6)
            var sampled: NSColor?
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let color = try #require(
                    bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?
                        .usingColorSpace(.sRGB))
                sampled = color
                if color.redComponent > 0.8 && color.greenComponent < 0.3 && color.blueComponent < 0.2 {
                    break
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            let color = try #require(sampled)
            #expect(
                color.redComponent > 0.8 && color.greenComponent < 0.3 && color.blueComponent < 0.2,
                "100% 时叠加层应显示原始红色像素，而不是降采样预览")
        }
    }
}

private enum TestColor {
    case red, green, blue
}

private func solidImage(red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    return try #require(context.makeImage())
}

private func writeQuadrants(to url: URL, width: Int, height: Int, type: UTType) throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let halfWidth = width / 2
    let halfHeight = height / 2
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: halfHeight, width: halfWidth, height: height - halfHeight))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(
        CGRect(x: halfWidth, y: halfHeight, width: width - halfWidth, height: height - halfHeight))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: halfWidth, height: halfHeight))
    context.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: halfWidth, y: 0, width: width - halfWidth, height: halfHeight))
    let image = try #require(context.makeImage())
    try write(image, to: url, type: type)
}

private func writeBands(to url: URL, width: Int, height: Int, orientation: Int) throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
    let image = try #require(context.makeImage())
    try write(image, to: url, type: .png, properties: [kCGImagePropertyOrientation: orientation])
}

private func write(
    _ image: CGImage, to url: URL, type: UTType, properties: [CFString: Any]? = nil
) throws {
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    var options = properties ?? [:]
    if type == .jpeg { options[kCGImageDestinationLossyCompressionQuality] = 0.98 }
    CGImageDestinationAddImage(destination, image, options.isEmpty ? nil : options as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
}

private func isNear(_ image: CGImage, _ color: TestColor) -> Bool {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    guard
        let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return false }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let index = ((image.height / 2) * image.width + image.width / 2) * 4
    let red = pixels[index]
    let green = pixels[index + 1]
    let blue = pixels[index + 2]
    switch color {
    case .red:
        return red > 230 && green < 25 && blue < 25
    case .green:
        return green > 230 && red < 25 && blue < 25
    case .blue:
        return blue > 230 && red < 25 && green < 25
    }
}
