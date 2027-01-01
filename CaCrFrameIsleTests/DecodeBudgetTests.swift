import CoreGraphics
import Foundation
import Testing

@testable import CaCrFrameIsle

struct DecodeBudgetTests {
    @MainActor @Test func releasingOneThumbnailCacheRestoresCapacityForTheNextWindow() async throws {
        let image = try makeImage()
        let cost = image.bytesPerRow * image.height
        let memory = DecodeMemory(limit: cost)
        let item = MediaItem(url: try ViewerFixtures.file("01-photo.png"), kind: .photo, folderAccess: nil)
        let request = ThumbnailRequest(url: item.url, scale: 1)
        weak var previous: ThumbnailCache?
        do {
            let cache = ThumbnailCache(memory: memory)
            previous = cache
            _ = await cache.image(for: item, request: request) { image }
            try #require(memory.used == cost)
        }
        #expect(previous == nil && memory.observerCount == 0)
        #expect(memory.used == 0)
        let next = ThumbnailCache(memory: memory)
        _ = await next.image(for: item, request: request) { image }
        #expect(next.cachedPhoto(for: item, scale: 1) === image)
    }

    @MainActor @Test func closingWindowsReturnsOnlyTheirThumbnailAndPrefetchCharges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...2 {
            try ViewerTests().writeJPEG(to: root.appending(path: "\(index).jpg"), width: 128)
        }
        let items = try await MediaLibrary.read([root]).items
        try #require(items.count == 2)
        let memory = DecodeMemory(limit: 16 * 1024 * 1024)
        let image = try makeImage()
        let cost = image.bytesPerRow * image.height
        try #require(memory.reserve(17))
        weak var thumbnailRef: ThumbnailCache?
        weak var prefetchRef: PhotoPrefetch?
        for _ in 0..<8 {
            let cache = ThumbnailCache(memory: memory)
            thumbnailRef = cache
            prefetchRef = cache.prefetch
            _ = await cache.image(for: items[0], request: ThumbnailRequest(url: items[0].url, scale: 1)) { image }
            cache.prefetch.setNeighbors(around: 0, in: items)
            await cache.prefetch.prepare(items[1], decoder: PhotoDecoder())
            try #require(memory.used > 17 + cost)
        }
        #expect(thumbnailRef == nil && prefetchRef == nil)
        #expect(memory.observerCount == 0)
        #expect(memory.used == 17)
        memory.release(17)
        #expect(memory.used == 0)
    }

    @MainActor @Test func sharedPressureEvictsPreparedPhotos() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...2 {
            try ViewerTests().writeJPEG(to: root.appending(path: "\(index).jpg"), width: 128)
        }
        let items = try await MediaLibrary.read([root]).items
        try #require(items.count == 2)
        let memory = DecodeMemory(limit: 8 * 1024 * 1024)
        let prefetch = PhotoPrefetch(memory: memory)
        prefetch.setNeighbors(around: 0, in: items)
        await prefetch.prepare(items[1], decoder: PhotoDecoder())
        try #require(memory.used > 0)
        memory.handlePressure(.warning)
        #expect(memory.used == 0)
        #expect(await prefetch.take(items[1], probe: MediaFile.localSize) == nil)
    }

    @MainActor @Test func visiblePixelsOutliveCacheAndConcurrentTilesShareOneCharge() async throws {
        let memory = DecodeMemory(limit: 8 * 1024 * 1024)
        weak var sourceRef: PhotoTileSource?
        weak var pixelRef: CachedPixels?
        let file = try MediaFile(ViewerFixtures.file("01-photo.png"))
        do {
            let source = PhotoTileSource(
                file: file, expected: nil, pixelSize: CGSize(width: 256, height: 128), memory: memory)
            sourceRef = source
            let count = await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<16 {
                    group.addTask { await source.displayTile(column: 0, row: 0) != nil }
                }
                var successes = 0
                for await loaded in group where loaded { successes += 1 }
                return successes
            }
            #expect(count == 16)
            #expect(await source.renderedTileCount == 1)
            #expect(await source.cachedTileCount == 1)
            #expect(await source.pendingCount == 0)
            let visible = try #require(await source.displayTile(column: 0, row: 0))
            pixelRef = visible
            #expect(await source.cachedBytes == visible.cost)
            #expect(memory.used == visible.cost && memory.observerCount == 1)
            await source.clearCache()
            #expect(await source.cachedBytes == 0)
            #expect(memory.used == visible.cost)
        }
        try await waitForRelease(memory)
        #expect(sourceRef == nil && pixelRef == nil)
        #expect(memory.used == 0 && memory.observerCount == 0)
    }

    @MainActor @Test func droppingTileSourceReturnsBudgetWithoutExplicitClearing() async throws {
        let memory = DecodeMemory(limit: 8 * 1024 * 1024)
        for _ in 0..<6 {
            do {
                let source = PhotoTileSource(
                    file: try MediaFile(ViewerFixtures.file("01-photo.png")), expected: nil,
                    pixelSize: CGSize(width: 128, height: 128), memory: memory)
                let task = Task { await source.displayTile(column: 0, row: 0) }
                task.cancel()
                #expect(await task.value == nil)
                #expect(await source.pendingCount == 0)
                #expect(await source.displayTile(column: 0, row: 0) != nil)
                #expect(memory.used > 0 && memory.observerCount == 1)
            }
            try await waitForRelease(memory)
            try #require(memory.used == 0 && memory.observerCount == 0)
        }
    }

    @MainActor private func waitForRelease(_ memory: DecodeMemory) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while (memory.used > 0 || memory.observerCount > 0) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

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
