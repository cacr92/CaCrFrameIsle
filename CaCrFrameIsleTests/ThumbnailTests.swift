import AVFoundation
import ImageIO
import os
import QuickLookThumbnailing
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func photoFallbackOnlyHandlesExplicitLocalGenerationFailure() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let cache = ThumbnailCache()
        let request = ThumbnailRequest(url: url, scale: 1)
        let original = try Data(contentsOf: url)
        let image = await request.load(access: nil, quickLook: cache.quickLook, photos: cache.photos) { _ in
            throw QLThumbnailError(.generationFailed)
        }
        let thumbnail = try #require(image)
        #expect(max(thumbnail.width, thumbnail.height) == 80)
        let denied = CocoaError(.fileReadNoPermission)
        let errors: [Error] = [
            denied, QLThumbnailError(.requestCancelled), QLThumbnailError(.noCachedThumbnail),
            QLThumbnailError(.generationFailed, userInfo: [NSUnderlyingErrorKey: denied]),
            QLThumbnailError(.generationFailed, userInfo: [NSMultipleUnderlyingErrorsKey: [denied]]),
        ]
        for error in errors {
            let result = await request.load(access: nil, photos: cache.photos) { _ in throw error }
            #expect(result == nil)
        }
        for status: CloudState in [.unknown, .notDownloaded, .current, .stale] {
            let result = await request.load(access: nil, cloud: status, photos: cache.photos) { _ in
                throw QLThumbnailError(.generationFailed)
            }
            #expect(result == nil)
        }
        let empty = await request.load(access: nil, photos: cache.photos) { _ in nil }
        #expect(empty == nil)
        let existing = await request.load(access: nil, photos: cache.photos) { _ in thumbnail }
        #expect(existing === thumbnail)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func localFallbackRespectsOrientationLimitsAndFileType() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let url = root.appending(path: "rotated.jpg")
        let image = try #require(
            CGContext(
                data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        try #require(CGImageDestinationFinalize(output))
        let request = ThumbnailRequest(url: url, scale: 4)
        let decoded = await request.localPhotoThumbnail()
        #expect(decoded?.width == 128 && decoded?.height == 256)
        let link = root.appending(path: "link.jpg")
        let disguised = root.appending(path: "fake.png")
        let broken = root.appending(path: "broken.png")
        try manager.createSymbolicLink(at: link, withDestinationURL: url)
        try manager.copyItem(at: url, to: disguised)
        try Data("bad".utf8).write(to: broken)
        for skipped in [link, disguised, broken, root] {
            let result = await ThumbnailRequest(url: skipped, scale: 1).localPhotoThumbnail()
            #expect(result == nil)
        }
        let invalid = await ThumbnailRequest(url: url, scale: .nan).localPhotoThumbnail()
        #expect(invalid == nil)
    }

    @Test func queuedPhotoFallbackIsCancellableAndReleasesQuickLook() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let photos = ThumbnailCache().photos
        let quickLook = ThumbnailQueue(limit: 1)
        try #require(await photos.acquire())
        let request = ThumbnailRequest(url: url, scale: 2)
        let pending = Task {
            await request.load(access: nil, quickLook: quickLook, photos: photos) { _ in
                throw QLThumbnailError(.generationFailed)
            }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while await photos.waitingCount == 0 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(await photos.waitingCount == 1)
        #expect(await quickLook.acquire())
        await quickLook.release()
        pending.cancel()
        #expect(await pending.value == nil)
        #expect(await photos.waitingCount == 0)
        await photos.release()
    }

    @Test func placeholderRequiresCurrentLocalPhotoAndExactSidebarKey() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let cache = ThumbnailCache()
        let loaded = try await MediaFile(url).loadPreview(maxPixel: 80)
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少图片样本")
            return
        }
        let request = ThumbnailRequest(url: url, scale: 2)
        var small = request
        small.size = CGSize(width: 32, height: 32)
        _ = await cache.image(for: item, request: small) { image }
        #expect(cache.cachedPhoto(for: item, scale: 2) == nil)
        _ = await cache.image(for: item, request: request) { image }
        #expect(cache.cachedPhoto(for: item, scale: 2) === image)
        #expect(cache.cachedPhoto(for: item, scale: 1) == nil)
        #expect(ThumbnailCache().cachedPhoto(for: item, scale: 2) == nil)
        for other in [
            MediaItem(url: url, kind: .photo, folderAccess: nil),
            MediaItem(url: url, kind: .movie, folderAccess: nil),
            MediaItem(url: url, kind: .photo, folderAccess: nil, cloud: .current),
        ] {
            #expect(cache.cachedPhoto(for: other, scale: 2) == nil)
        }
        #expect(cache.subscriberCount == 0)
    }

    @Test func quickLookLimitsDistinctRequestsAndCancelsQueuedWork() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let queue = ThumbnailCache().quickLook
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        var starts = 0
        var active = 0
        var peak = 0
        @MainActor func submit(_ index: Int) -> Task<CGImage?, Never> {
            Task { @MainActor in
                await ThumbnailRequest(url: url, scale: CGFloat(index + 1)).load(
                    access: nil, quickLook: queue
                ) { _ in
                    starts += 1
                    active += 1
                    peak = max(peak, active)
                    defer { active -= 1 }
                    for await _ in gate.stream { break }
                    throw CocoaError(.fileReadNoPermission)
                }
            }
        }
        let running = (0..<4).map(submit)
        let deadline = ContinuousClock.now + .seconds(5)
        while starts < 4 && ContinuousClock.now < deadline { await Task.yield() }
        try #require(starts == 4)
        let cancelled = submit(4)
        let next = submit(5)
        while await queue.waitingCount < 2 && ContinuousClock.now < deadline { await Task.yield() }
        try #require(await queue.waitingCount == 2)
        cancelled.cancel()
        _ = await cancelled.value
        #expect(await queue.waitingCount == 1)
        let independent = ThumbnailCache().quickLook
        #expect(await independent.acquire())
        await independent.release()
        gate.continuation.finish()
        for task in running + [next] { _ = await task.value }
        #expect(starts == 5 && peak == 4 && active == 0)
        #expect(await queue.waitingCount == 0)
    }
}

extension ViewerTests {
    @Test func thumbnailRechecksLocalContentAfterQueueing() async throws {
        let url = try ViewerFixtures.file("02-video.mp4")
        let request = ThumbnailRequest(url: url, scale: 1, kind: .movie)
        let videos = ThumbnailQueue(limit: 1)
        let offline = OSAllocatedUnfairLock(initialState: false)
        let probe: MediaFile.Probe = { url in
            if offline.withLock({ $0 }) { throw MediaFile.PreviewFailure.dataless }
            return try MediaFile.localSize(url)
        }
        try #require(await videos.acquire())
        let task = Task {
            await request.load(probe: probe, access: nil, videos: videos) { _ in nil }
        }
        let deadline = ContinuousClock.now + .seconds(4)
        while await videos.waitingCount == 0 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(await videos.waitingCount == 1)
        offline.withLock { $0 = true }
        await videos.release()
        #expect(await task.value == nil)
        let skipped = await request.load(probe: probe, access: nil) { _ in
            Issue.record("占位文件不应交给 Quick Look")
            return nil
        }
        #expect(skipped == nil)
        offline.withLock { $0 = false }
        let restored = await request.load(probe: probe, access: nil, videos: videos) { _ in nil }
        #expect(restored != nil)
    }
}

extension PreviewTests {
    @Test func thumbnailQueuePreservesOrderThroughMassCancellation() async throws {
        let queue = ThumbnailQueue(limit: 1)
        let trace = OSAllocatedUnfairLock(initialState: [Int]())
        let count = 1024
        try #require(await queue.acquire())
        var tasks: [Task<Void, Never>] = []
        defer { for task in tasks { task.cancel() } }
        let deadline = ContinuousClock.now + .seconds(20)
        for index in 0..<count {
            tasks.append(
                Task {
                    guard await queue.acquire() else { return }
                    trace.withLock { $0.append(index) }
                    await queue.release()
                })
            while await queue.waitingCount <= index && ContinuousClock.now < deadline { await Task.yield() }
            try #require(await queue.waitingCount == index + 1)
        }
        let expected = (0..<count).filter { $0.isMultiple(of: 4) }
        for index in tasks.indices where !index.isMultiple(of: 4) { tasks[index].cancel() }
        for index in tasks.indices where !index.isMultiple(of: 4) { await tasks[index].value }
        #expect(await queue.waitingCount == expected.count)
        #expect(trace.withLock { $0.isEmpty })
        await queue.release()
        for task in tasks { await task.value }
        #expect(trace.withLock { $0 } == expected)
        #expect(await queue.waitingCount == 0)
        try #require(await queue.acquire())
        await queue.release()
    }

    @Test func cancellingDuringPermitTransferKeepsQueueUsable() async throws {
        let queue = ThumbnailQueue(limit: 1)
        for _ in 0..<32 {
            try #require(await queue.acquire())
            let next = Task {
                if await queue.acquire() { await queue.release() }
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while await queue.waitingCount == 0 && ContinuousClock.now < deadline { await Task.yield() }
            next.cancel()
            await queue.release()
            await next.value
            #expect(await queue.waitingCount == 0)
        }
    }
}

@MainActor
final class ThumbnailGate {
    private var permit: CheckedContinuation<CGImage?, Never>?
    weak var access: MediaFile?
    private(set) var cancelled: Bool?
    private(set) var starts = 0

    func generate(_ url: URL) async -> CGImage? {
        starts += 1
        guard starts == 1 else {
            Issue.record("同键请求不应重复生成")
            return nil
        }
        let grant = MediaFile(url)
        access = grant
        defer { withExtendedLifetime(grant) {} }
        // 故意等到测试释放后才响应，模拟已经提交给系统的请求。
        let value = await withCheckedContinuation { permit = $0 }
        cancelled = Task.isCancelled
        return value
    }

    func release(_ image: CGImage?) {
        permit?.resume(returning: image)
        permit = nil
    }

    func wait(ready: Bool) async throws {
        let end = ContinuousClock.now + .seconds(5)
        while (ready ? permit == nil : cancelled == nil || access != nil) && ContinuousClock.now < end {
            await Task.yield()
        }
        try #require(ready ? permit != nil && access != nil : cancelled != nil && access == nil)
    }
}

extension PreviewTests {
    @MainActor @Test(arguments: [true, false])
    func lateThumbnailCannotEndOrReplaceNewGeneration(oldFirst: Bool) async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let request = ThumbnailRequest(url: url, scale: 1)
        let cache = ThumbnailCache()
        let old = ThumbnailGate()
        let fresh = ThumbnailGate()
        defer {
            old.release(nil)
            fresh.release(nil)
        }
        let stale = try #require(await request.localPhotoThumbnail())
        let image = try #require(await request.localPhotoThumbnail())
        try #require(stale !== image)
        func subscribe(_ gate: ThumbnailGate) -> Task<CGImage?, Never> {
            Task { await cache.image(for: item, request: request) { await gate.generate(url) } }
        }
        let first = subscribe(old)
        try await old.wait(ready: true)
        first.cancel()
        #expect(await first.value == nil)
        #expect(cache.subscriberCount == 0 && old.access != nil)
        let second = subscribe(fresh)
        try await fresh.wait(ready: true)
        if oldFirst {
            old.release(stale)
            try await old.wait(ready: false)
            #expect(cache.subscriberCount == 1 && cache.cachedPhoto(for: item, scale: 1) == nil)
        }
        fresh.release(image)
        #expect(await second.value === image)
        if !oldFirst {
            old.release(stale)
            try await old.wait(ready: false)
        }
        try await fresh.wait(ready: false)
        #expect(old.cancelled == true && fresh.cancelled == false)
        #expect(await subscribe(fresh).value === image)
        #expect(old.starts == 1 && fresh.starts == 1 && cache.subscriberCount == 0)
    }
}

extension PreviewTests {
    @MainActor @Test(arguments: [true, false])
    func pressureDropsStoredAndInFlightThumbnails(startBeforePressure: Bool) async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let request = ThumbnailRequest(url: url, scale: 1)
        let second = ThumbnailRequest(url: url, scale: 2)
        let image = try #require(await request.localPhotoThumbnail())
        let gate = ThumbnailGate()
        defer { gate.release(nil) }
        weak var released: ThumbnailCache?
        do {
            let cache = ThumbnailCache(byteLimit: image.bytesPerRow * image.height)
            released = cache
            _ = await cache.image(for: item, request: request) { image }
            cache.handlePressure(.warning)
            #expect(cache.cachedPhoto(for: item, scale: 1) === image)
            if !startBeforePressure { cache.handlePressure(.critical) }
            let active = Task {
                await cache.image(for: item, request: second) { await gate.generate(url) }
            }
            try await gate.wait(ready: true)
            if startBeforePressure { cache.handlePressure(.critical) }
            #expect(cache.cachedPhoto(for: item, scale: 1) == nil)
            #expect(cache.subscriberCount == 1 && gate.access != nil)
            let during = await cache.image(for: item, request: request) { image }
            #expect(during === image && cache.cachedPhoto(for: item, scale: 1) == nil)
            cache.handlePressure(.normal)
            gate.release(image)
            #expect(await active.value === image)
            #expect(cache.cachedPhoto(for: item, scale: 2) == nil)
            #expect(cache.subscriberCount == 0 && gate.access == nil)
            _ = await cache.image(for: item, request: request) { image }
            #expect(cache.cachedPhoto(for: item, scale: 1) === image)
            _ = await cache.image(for: item, request: second) { image }
            #expect(cache.cachedPhoto(for: item, scale: 1) == nil)
            #expect(cache.cachedPhoto(for: item, scale: 2) === image)
        }
        let end = ContinuousClock.now + .seconds(3)
        while released != nil && ContinuousClock.now < end { await Task.yield() }
        #expect(released == nil)
    }
}

extension PreviewTests {
    @Test func darkFrameRetriesRespectActualTimesAndShortClips() async throws {
        let context = try #require(
            CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: 16, height: 16))
        let black = try #require(context.makeImage())
        for duration in [0.4, 60] {
            var requests: [CMTime] = []
            let result = await VideoThumbnails.representativeFrame(duration: duration) { time, tolerance in
                if requests.isEmpty {
                    #expect(tolerance == nil)
                } else {
                    #expect(tolerance == CMTime(seconds: min(0.1, duration / 16), preferredTimescale: 600))
                }
                requests.append(time)
                return (black, .zero)
            }
            #expect(requests.count == 2 && !requests.contains(.zero))
            #expect(result === black)
        }
    }
}
