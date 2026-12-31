import CoreGraphics
import Foundation
import Testing

@testable import CaCrFrameIsle

struct DecodeBudgetTests {
    @MainActor @Test func prefetchesBothAdjacentPhotos() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...3 {
            let url = root.appending(path: "\(index).jpg")
            try ViewerTests().writeJPEG(to: url, width: 128)
        }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        try #require(browser.visible.count == 3)
        browser.move(by: 1)
        let decoder = PhotoDecoder()
        await browser.prefetchNeighbor(after: browser.visible[1], decoder: decoder)
        let previous = try #require(
            await browser.thumbnails.prefetch.take(browser.visible[0], probe: MediaFile.localSize))
        let next = try #require(
            await browser.thumbnails.prefetch.take(browser.visible[2], probe: MediaFile.localSize))
        guard case .photo(let before) = previous.preview, case .photo(let after) = next.preview else {
            Issue.record("相邻预取应返回图片")
            return
        }
        #expect(before.width == 128 && after.width == 128)
        #expect(previous.pixelLimit == MediaFile.minimumPreviewLimit)
        #expect(next.pixelLimit == MediaFile.minimumPreviewLimit)
    }

    @MainActor @Test func sharedPixelBudgetEvictsOtherCachesAndHandlesPressure() async throws {
        let image = try makeImage()
        let cost = image.bytesPerRow * image.height
        let memory = DecodeMemory(limit: cost)
        let first = ThumbnailCache(byteLimit: cost, memory: memory)
        let second = ThumbnailCache(byteLimit: cost, memory: memory)
        let firstURL = URL(fileURLWithPath: "/tmp/budget-\(UUID()).jpg")
        let secondURL = URL(fileURLWithPath: "/tmp/budget-\(UUID()).jpg")
        let firstItem = MediaItem(url: firstURL, kind: .photo, folderAccess: nil)
        let secondItem = MediaItem(url: secondURL, kind: .photo, folderAccess: nil)
        _ = await first.image(
            for: firstItem, request: ThumbnailRequest(url: firstURL, scale: 1)
        ) { image }
        #expect(memory.used == cost)
        #expect(first.cachedPhoto(for: firstItem, scale: 1) != nil)
        _ = await second.image(
            for: secondItem, request: ThumbnailRequest(url: secondURL, scale: 1)
        ) { image }
        #expect(memory.used == cost)
        #expect(first.cachedPhoto(for: firstItem, scale: 1) == nil)
        #expect(second.cachedPhoto(for: secondItem, scale: 1) != nil)
        memory.handlePressure(.warning)
        #expect(memory.used == 0)
        #expect(second.cachedPhoto(for: secondItem, scale: 1) == nil)
    }

    @MainActor @Test func budgetRejectsOversizedReservationsAndNotifiesObservers() {
        let memory = DecodeMemory(limit: 10)
        var cleared = 0
        _ = memory.observe { cleared += 1 }
        #expect(memory.reserve(8))
        #expect(!memory.reserve(4))
        #expect(cleared == 1)
        memory.release(8)
        #expect(memory.used == 0)
        #expect(memory.reserve(4))
        memory.handlePressure(.warning)
        #expect(cleared == 2)
    }
}

private func makeImage() throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(gray: 0.5, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    return try #require(context.makeImage())
}
