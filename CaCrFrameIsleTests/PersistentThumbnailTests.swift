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

    @Test func reloadsExistingEntriesAndEvictsLeastRecentlyUsed() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try makeThumb()
        let first = request("first.jpg")
        let second = request("second.jpg")
        let third = request("third.jpg")
        let writer = PersistentThumbnailStore(directory: directory, cacheable: { _ in true })
        await writer.store(image, for: first)
        let singleBytes = await writer.bytes
        #expect(singleBytes > 0)
        try await Task.sleep(for: .milliseconds(20))
        await writer.store(image, for: second)
        #expect(await writer.bytes == singleBytes * 2)
        try await Task.sleep(for: .milliseconds(20))
        _ = await writer.cached(for: first)

        let reopened = PersistentThumbnailStore(
            directory: directory, byteLimit: singleBytes * 2, cacheable: { _ in true })
        #expect(await reopened.bytes == singleBytes * 2)
        await reopened.store(image, for: third)
        #expect(await reopened.bytes == singleBytes * 2)
        #expect(await reopened.cached(for: second) == nil)
        #expect(await reopened.cached(for: first) != nil)
        #expect(await reopened.cached(for: third) != nil)
    }

    @Test func rewritingSameEntryDoesNotDoubleCountAndCorruptEntryIsRemoved() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersistentThumbnailStore(directory: directory, cacheable: { _ in true })
        let request = request("same.jpg")
        let image = try makeThumb()
        await store.store(image, for: request)
        let singleBytes = await store.bytes
        await store.store(image, for: request)
        #expect(await store.bytes == singleBytes)
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let cachedFile = try #require(files.first)
        try Data("not an image".utf8).write(to: cachedFile)
        #expect(await store.cached(for: request) == nil)
        #expect(await store.bytes == 0)
        #expect(!FileManager.default.fileExists(atPath: cachedFile.path))
    }
}

private func request(_ name: String) -> ThumbnailRequest {
    let url = URL(fileURLWithPath: "/Volumes/slow/\(name)")
    return ThumbnailRequest(
        url: url, scale: 2,
        version: MediaItem(url: url, kind: .photo, folderAccess: nil, cloud: .local).previewID)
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
