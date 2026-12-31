import SwiftUI
import AppKit
import Observation
import os
import CoreGraphics
import Foundation
import Testing

@testable import CaCrFrameIsle

struct PhotoComparisonSyncTests {
    @MainActor @Test func fourUpPinsUpToThreeReferencesAndTruncatesBackToTwo() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<5 {
            try ViewerTests().writeJPEG(to: root.appending(path: "\(index).jpg"), width: 64)
        }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        try #require(browser.visible.count == 5)
        let loader = try await MediaFile(browser.visible[0].url).loadPreview()
        guard case .photo(let image) = loader.preview else {
            Issue.record("缺少图片")
            return
        }
        let comparison = browser.comparison
        comparison.slotCount = .four
        #expect(comparison.maxReferences == 3 && comparison.canAdd)
        await comparison.pin(browser.visible[0], image: image, turns: 0, in: browser)
        #expect(comparison.references.count == 1 && browser.index == 1 && comparison.canAdd)
        await comparison.pin(browser.visible[1], image: image, turns: 0, in: browser)
        #expect(comparison.references.count == 2 && browser.index == 2 && comparison.canAdd)
        await comparison.pin(browser.visible[2], image: image, turns: 0, in: browser)
        #expect(comparison.references.count == 3 && browser.index == 3 && !comparison.canAdd)
        await comparison.pin(browser.visible[3], image: image, turns: 0, in: browser)
        #expect(comparison.references.count == 3 && browser.index == 3)
        comparison.slotCount = .two
        #expect(comparison.references.count == 1 && comparison.reference != nil)
        #expect(comparison.canAdd == false)
        comparison.close()
        #expect(comparison.references.isEmpty && comparison.reference == nil && comparison.canAdd)
    }

    @Test func deviationComparesDownsampledLuminance() throws {
        let white = try solid(red: 1, green: 1, blue: 1)
        let black = try solid(red: 0, green: 0, blue: 0)
        let gray = try solid(red: 0.5, green: 0.5, blue: 0.5)
        #expect(PhotoComparison.deviation(white, from: white) == 0)
        #expect(PhotoComparison.deviation(white, from: black) == 100)
        let mid = try #require(PhotoComparison.deviation(gray, from: white))
        #expect((40...70).contains(mid))
    }

    @MainActor @Test func comparisonReferenceFiresObservationChange() async throws {
        let loaded = try await MediaFile(ViewerFixtures.file("01-photo.png")).loadPreview()
        guard case .photo(let image) = loaded.preview else { return }
        let browser = BrowserModel()
        let items = (0..<2).map {
            MediaItem(url: URL(fileURLWithPath: "/tmp/obs-\($0).jpg"), kind: .photo, folderAccess: nil)
        }
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        let flag = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = browser.comparison.reference
        } onChange: {
            flag.withLock { $0 = true }
        }
        await browser.comparison.pin(items[0], image: image, turns: 0, in: browser)
        #expect(browser.comparison.reference != nil)
        #expect(flag.withLock { $0 })
    }

    @MainActor @Test func viewportSyncPropagatesZoomRotationAndCenter() async throws {
        let loaded = try await MediaFile(ViewerFixtures.file("01-photo.png")).loadPreview()
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少图片")
            return
        }
        let first = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 120, height: 80))
        let second = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 120, height: 80))
        let sync = PhotoViewportSync()
        first.sync = sync
        second.sync = sync
        let size = CGSize(width: 600, height: 400)
        first.show(image, originalSize: size)
        second.show(image, originalSize: size)
        first.zoom(toPixelScale: 1)
        second.zoom(toPixelScale: 1)
        first.rotate()
        #expect(second.turns == 1)
        first.zoom(toPixelScale: 1)
        #expect(abs(second.magnification / second.backingScale - 1) < 0.001)
        first.zoom(by: 2)
        #expect(abs(second.magnification / second.backingScale - 2) < 0.001)
        let position = first.contentView.bounds.origin
        #expect(abs(second.contentView.bounds.origin.x - position.x) <= 1)
        #expect(abs(second.contentView.bounds.origin.y - position.y) <= 1)
        first.fit()
        #expect(abs(second.magnification / second.backingScale - first.magnification / first.backingScale) < 0.001)
    }
}

private func solid(red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    return try #require(context.makeImage())
}
