import CoreGraphics
import Foundation
import Testing

@testable import CaCrFrameIsle

struct PersistentThumbnailTests {
    @Test func slowVolumeCacheRoundTripsAndRejectsLocalOrUnversioned() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersistentThumbnailStore(directory: directory, cacheable: { _ in true })
        let image = try makeThumb()
        let url = URL(fileURLWithPath: "/Volumes/slow/photo.jpg")
        let version = MediaItem(
            url: url, kind: .photo, folderAccess: nil,
            cloud: .local
        ).previewID
        let request = ThumbnailRequest(url: url, scale: 2, version: version)
        #expect(await store.cached(for: request) == nil)
        await store.store(image, for: request)
        let loaded = try #require(await store.cached(for: request))
        #expect(loaded.width == image.width && loaded.height == image.height)
        #expect(await store.bytes > 0)
        let unversioned = ThumbnailRequest(url: url, scale: 2)
        await store.store(image, for: unversioned)
        #expect(await store.cached(for: unversioned) == nil)
        await store.removeAll()
        #expect(await store.cached(for: request) == nil)
        #expect(await store.bytes == 0)
    }

    @Test func localVolumeIsNotCachedByDefault() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersistentThumbnailStore(directory: directory)
        let url = FileManager.default.temporaryDirectory.appending(path: "photo-\(UUID()).jpg")
        let request = ThumbnailRequest(
            url: url, scale: 1,
            version: MediaItem(url: url, kind: .photo, folderAccess: nil).previewID)
        await store.store(try makeThumb(), for: request)
        #expect(await store.cached(for: request) == nil)
        #expect(PersistentThumbnailStore.isSlowVolume(url) == false)
    }
}

private func makeThumb() throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(gray: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
    return try #require(context.makeImage())
}
