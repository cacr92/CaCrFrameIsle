import CoreGraphics
import Foundation
import Testing

@testable import CaCrFrameIsle

struct PersistentThumbnailTests {
    @MainActor @Test func diskHitDoesNotGenerateReencodeOrReplaceThePNG() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PersistentThumbnailStore(directory: root.appending(path: "cache"), cacheable: { _ in true })
        let request = try request("first.jpg", in: root)
        let item = try #require(MediaLibrary.inspect(request.url, folder: nil))
        let image = try makeThumb()
        var generated = 0
        for _ in 0..<3 {
            let cache = ThumbnailCache(disk: store)
            let result = await cache.image(for: item, request: request) {
                generated += 1
                return image
            }
            #expect(result?.width == image.width && result?.height == image.height)
        }
        #expect(generated == 1)
        #expect(await store.hits == 2)
        #expect(await store.encodes == 1)
        #expect(await store.writes == 1)
    }

    @Test func invalidatedAndReplacedOriginalsCannotReturnOrPopulateOldEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PersistentThumbnailStore(directory: root.appending(path: "cache"), cacheable: { _ in true })
        let first = try request("same.jpg", in: root)
        let image = try makeThumb()
        await store.store(image, for: first)
        try #require(await store.cached(for: first) != nil)
        var movie = first
        movie.kind = .movie
        #expect(await store.cached(for: movie) == nil)
        var refreshed = first
        refreshed.version = MediaLibrary.inspect(first.url, folder: nil, revision: UUID())?.previewID
        try #require(refreshed.version?.revision != nil)
        #expect(await store.cached(for: refreshed) == nil)
        let replacement = try request("same.jpg", in: root)
        try #require(first.version?.identifier != replacement.version?.identifier)
        #expect(first.version?.modified == replacement.version?.modified)
        #expect(first.version?.size == replacement.version?.size)
        #expect(await store.cached(for: first) == nil)
        #expect(await store.cached(for: replacement) == nil)
        await store.store(image, for: first)
        #expect(await store.writes == 1)
        await store.store(image, for: replacement)
        #expect(await store.cached(for: replacement) != nil)
        try FileManager.default.removeItem(at: replacement.url)
        #expect(await store.cached(for: replacement) == nil)
        await store.store(image, for: replacement)
        #expect(await store.writes == 2)
    }

    @Test func slowVolumeCacheRoundTripsAndRejectsLocalOrUnversioned() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersistentThumbnailStore(
            directory: directory.appending(path: "cache"), cacheable: { _ in true })
        let image = try makeThumb()
        let request = try request("photo.jpg", in: directory)
        let url = request.url
        #expect(await store.cached(for: request) == nil)
        await store.store(image, for: request)
        let loaded = try #require(await store.cached(for: request))
        #expect(loaded.width == image.width && loaded.height == image.height)
        #expect(await store.bytes > 0)
        let unknown = ThumbnailRequest(
            url: url, scale: 2, version: MediaItem(url: url, kind: .photo, folderAccess: nil).previewID)
        await store.store(image, for: unknown)
        #expect(await store.cached(for: unknown) == nil)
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
        let store = PersistentThumbnailStore(directory: directory.appending(path: "cache"))
        let request = try request("local.jpg", in: directory)
        let url = request.url
        await store.store(try makeThumb(), for: request)
        #expect(await store.cached(for: request) == nil)
        #expect(PersistentThumbnailStore.isSlowVolume(url) == false)
    }

    @Test func reloadsExistingEntriesAndEvictsLeastRecentlyUsed() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try makeThumb()
        let first = try request("first.jpg", in: directory)
        let second = try request("second.jpg", in: directory)
        let third = try request("third.jpg", in: directory)
        let writer = PersistentThumbnailStore(
            directory: directory.appending(path: "cache"), cacheable: { _ in true })
        await writer.store(image, for: first)
        let singleBytes = await writer.bytes
        #expect(singleBytes > 0)
        try await Task.sleep(for: .milliseconds(20))
        await writer.store(image, for: second)
        #expect(await writer.bytes == singleBytes * 2)
        try await Task.sleep(for: .milliseconds(20))
        _ = await writer.cached(for: first)

        let reopened = PersistentThumbnailStore(
            directory: directory.appending(path: "cache"), byteLimit: singleBytes * 2, cacheable: { _ in true })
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
        let store = PersistentThumbnailStore(
            directory: directory.appending(path: "cache"), cacheable: { _ in true })
        let request = try request("same.jpg", in: directory)
        let image = try makeThumb()
        await store.store(image, for: request)
        let singleBytes = await store.bytes
        await store.store(image, for: request)
        #expect(await store.bytes == singleBytes)
        let files = try FileManager.default.contentsOfDirectory(
            at: directory.appending(path: "cache"), includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let cachedFile = try #require(files.first)
        try Data("not an image".utf8).write(to: cachedFile)
        #expect(await store.cached(for: request) == nil)
        #expect(await store.bytes == 0)
        #expect(!FileManager.default.fileExists(atPath: cachedFile.path))
    }
}

private func request(_ name: String, in directory: URL) throws -> ThumbnailRequest {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(path: name)
    try Data([1, 2, 3]).write(to: url, options: .atomic)
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url.path)
    let item = try #require(MediaLibrary.inspect(url, folder: nil))
    return ThumbnailRequest(url: url, scale: 2, version: item.previewID)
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
