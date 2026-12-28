import AVKit
import Testing
@testable import CaCrFrameIsle

private final class TestBundle {}

struct PreviewTests {
    private func fixture(_ name: String) throws -> URL {
        try #require(
            Bundle(for: TestBundle.self).url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    @Test func rapidChangesOnlyDecodeTheLatestWaitingPhoto() async throws {
        let decoder = PhotoDecoder()
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let first = Task {
            try await decoder.run { _ in
                started.continuation.yield()
                for await _ in gate.stream { break }
                return 1
            }
        }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        defer { gate.continuation.finish() }
        func waitForPending() async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while await !decoder.hasWaiter && ContinuousClock.now < deadline { await Task.yield() }
            let waiting = await decoder.hasWaiter
            try #require(waiting)
        }
        let obsolete = Task {
            try await decoder.run { _ in
                Issue.record("已替换的图片不应进入解码")
                return 2
            }
        }
        try await waitForPending()
        let latest = Task { try await decoder.run { _ in 3 } }
        await #expect(throws: CancellationError.self) { try await obsolete.value }
        let other = try await PhotoDecoder().run { _ in 4 }
        #expect(other == 4)
        let movie = try await MediaFile(fixture("02-video.mp4")).loadPreview(decoder: decoder)
        #expect(movie.details.width == 160)
        first.cancel()
        gate.continuation.finish()
        await #expect(throws: CancellationError.self) { try await first.value }
        let result = try await latest.value
        #expect(result == 3)
        #expect(await !decoder.hasWaiter)
    }

    @Test func videoFrameTimesAndInvalidInput() async throws {
        #expect(VideoThumbnails.times(duration: .nan) == [.zero])
        #expect(VideoThumbnails.times(duration: .infinity) == [.zero])
        #expect(VideoThumbnails.times(duration: 0.0001) == [.zero])
        #expect(VideoThumbnails.times(duration: 1).map(\.seconds) == [0.25, 0])
        #expect(VideoThumbnails.times(duration: 60).map(\.seconds) == [1, 0])
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("Invalid".utf8).write(to: url)
        let size = CGSize(width: 80, height: 80)
        let invalid = await VideoThumbnails.frame(url: url, size: size, scale: 1)
        #expect(invalid == nil)
        let rejected = await VideoThumbnails.frame(url: url, size: .zero, scale: 2)
        #expect(rejected == nil)
    }

    @Test func darkVideoFallbackIsBoundedAndPreservesUsableFrames() async throws {
        func frame(_ gray: CGFloat) throws -> CGImage {
            let context = try #require(
                CGContext(
                    data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            return try #require(context.makeImage())
        }
        let black = try frame(0)
        let dim = try frame(0.015)
        let light = try frame(0.7)
        var times: [Double] = []
        let bright = await VideoThumbnails.representativeFrame(duration: 1) { time in
            times.append(time.seconds)
            return light
        }
        #expect(bright === light && times == [0.25])
        times = []
        let later = await VideoThumbnails.representativeFrame(duration: 60) { time in
            times.append(time.seconds)
            return time.seconds > 1 ? light : black
        }
        #expect(later === light && times == [1, 8])
        times = []
        let dark = await VideoThumbnails.representativeFrame(duration: 1) { time in
            times.append(time.seconds)
            return time.seconds == 0.5 ? dim : black
        }
        #expect(dark === dim && times == [0.25, 0.5, 0])
        times = []
        let missing = await VideoThumbnails.representativeFrame(duration: 1) { time in
            times.append(time.seconds)
            return time == .zero ? light : nil
        }
        #expect(missing === light && times == [0.25, 0])
        let cancelled = await Task {
            await VideoThumbnails.representativeFrame(duration: 1) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return black
            }
        }.value
        #expect(cancelled == nil)
    }

    @Test func videoFrameQueueCancelsWaitingWorkAndPassesPermits() async throws {
        let queue = ThumbnailQueue(limit: 2)
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let tasks = (0..<2).map { _ in
            Task {
                await queue.run {
                    started.continuation.yield()
                    for await _ in gate.stream { break }
                    return nil
                }
            }
        }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        _ = await events.next()
        let stale = Task {
            await queue.run {
                Issue.record("已取消的等待任务不应开始取帧")
                return nil
            }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while await queue.waitingCount == 0 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(await queue.waitingCount == 1)
        stale.cancel()
        let cancelled = await stale.value
        #expect(cancelled == nil)
        #expect(await queue.waitingCount == 0)
        let video = try fixture("02-video.mp4")
        let latest = Task {
            await queue.run {
                await VideoThumbnails.frame(url: video, size: CGSize(width: 40, height: 40), scale: 2)
            }
        }
        while await queue.waitingCount == 0 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(await queue.waitingCount == 1)
        gate.continuation.finish()
        for task in tasks { _ = await task.value }
        let result = await latest.value
        #expect(result?.width == 80)
        #expect(await queue.waitingCount == 0)
    }

    @Test func videoDurationAndSize() async throws {
        let video = try fixture("02-video.mp4")
        let result = try await MediaFile(video).loadPreview()
        guard case .movie = result.preview else {
            Issue.record("Expected a movie")
            return
        }
        #expect(result.details.width == 160)
        #expect(result.details.height == 90)
        #expect(result.details.time == "0:01")
        #expect(result.details.bytes > 0)
        #expect(result.details.modified != nil)
    }

    @Test func noMetadataAndNonFiniteDuration() {
        var details = MediaFile.Details(bytes: 1)
        #expect(!details.hasCaptureInfo)
        #expect(details.dimensions == nil)
        #expect(details.time == nil)
        details.duration = .infinity
        #expect(details.time == nil)
        details.duration = 3661
        #expect(details.time == "1:01:01")
    }

    @MainActor @Test func doubleClickPreservesZoomAnchorAndReturnsToFit() async throws {
        let result = try await MediaFile(fixture("01-photo.png")).loadPreview()
        guard case .photo(let image) = result.preview else {
            Issue.record("缺少图片")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        view.show(image)
        view.show(image)
        view.layoutSubtreeIfNeeded()
        let clicks = view.documentView?.gestureRecognizers.compactMap { $0 as? NSClickGestureRecognizer }
        #expect(clicks?.filter { $0.numberOfClicksRequired == 2 }.count == 1)
        let fit = view.magnification
        let anchor = CGPoint(x: 32, y: 28)
        let position = view.convert(anchor, from: view.contentView)
        view.toggleZoom(at: CGPoint(x: -2, y: -2))
        #expect(view.magnification == fit)
        view.toggleZoom(at: anchor)
        #expect(view.magnification == 1)
        let zoomed = view.convert(anchor, from: view.contentView)
        #expect(abs(position.x - zoomed.x) <= 1)
        #expect(abs(position.y - zoomed.y) <= 1)
        view.zoom(by: 2, at: anchor)
        let enlarged = view.convert(anchor, from: view.contentView)
        #expect(abs(position.x - enlarged.x) <= 1)
        #expect(abs(position.y - enlarged.y) <= 1)
        view.toggleZoom(at: anchor)
        #expect(view.magnification == fit)
        view.rotate()
        view.toggleZoom(at: CGPoint(x: 1, y: 1))
        #expect(view.magnification == 1)
        view.zoom(by: .nan)
        #expect(view.magnification == 1)
        view.zoom(by: 0.0001)
        #expect(view.magnification == view.minMagnification)
    }

    @MainActor @Test func imageZoomAndFitAreBounded() async throws {
        let url = try fixture("01-photo.png")
        let before = try Data(contentsOf: url)
        let result = try await MediaFile(url).loadPreview()
        guard case .photo(let image) = result.preview else {
            Issue.record("Expected a photo")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 256, height: 384))
        view.show(image)
        view.layoutSubtreeIfNeeded()
        #expect(view.magnification == 1)
        view.toggleZoom(at: CGPoint(x: 30, y: 30))
        #expect(view.magnification == 2)
        view.toggleZoom(at: CGPoint(x: 30, y: 30))
        #expect(view.magnification == 1)
        view.fit()
        #expect(view.magnification == 2)
        view.zoom(by: 2)
        #expect(view.magnification == 4)
        view.zoom(by: 100)
        #expect(view.magnification == view.maxMagnification)
        view.rotate()
        #expect(view.magnification == 1)
        view.zoom(by: 0.5)
        view.fit()
        #expect(view.magnification == 2)
        let after = try Data(contentsOf: url)
        #expect(before == after)
    }
}

extension PreviewTests {
    @MainActor @Test func checkerboardOnlyChangesTransparentPreviewPixels() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 16, y: 8, width: 16, height: 16))
        let original = try #require(context.makeImage())
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(output, original, nil)
        try #require(CGImageDestinationFinalize(output))
        let bytes = try Data(contentsOf: url)
        let loaded = try await MediaFile(url).loadPreview()
        try #require(loaded.details.hasAlpha == true)
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少透明预览")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 96, height: 64))
        view.show(image)
        view.rotate()
        view.zoom(by: 2)
        let scale = view.magnification
        let offset = view.contentView.bounds.origin
        let pixel = { @MainActor (column: Int, row: Int) in try self.pixel(in: view, column, row) }
        let transparent = try pixel(4, 4)
        let opaque = try pixel(16, 24)
        #expect(opaque.alphaComponent == 1 && opaque.redComponent > opaque.greenComponent + 0.5)
        #expect(!view.showCheckerboard && transparent.alphaComponent == 0)
        view.showCheckerboard = true
        let left = try pixel(4, 4)
        let right = try pixel(12, 4)
        let center = try pixel(16, 24)
        #expect(left.alphaComponent == 1 && abs(left.redComponent - right.redComponent) > 0.1)
        #expect(center == opaque)
        view.showCheckerboard = false
        let restored = try pixel(4, 4)
        #expect(try pixel(16, 24) == opaque)
        #expect(restored.alphaComponent == 0 && view.source === image)
        #expect(view.magnification == scale && view.contentView.bounds.origin == offset)
        #expect(view.documentView?.frame.size == CGSize(width: 32, height: 48))
        #expect(try Data(contentsOf: url) == bytes)
        #expect(view.window == nil)
    }

    @MainActor private func pixel(in view: PhotoScrollView, _ column: Int, _ row: Int) throws -> NSColor {
        let photo = try #require((view.documentView as? NSImageView)?.image)
        let bitmap = try #require(photo.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pixels = NSBitmapImageRep(cgImage: bitmap)
        let color = try #require(pixels.colorAt(x: column * bitmap.width / 32, y: row * bitmap.height / 48))
        return try #require(color.usingColorSpace(.sRGB))
    }

    @MainActor @Test func repeatedThumbnailsRespectVersionsAndBudget() async throws {
        let url = try fixture("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let request = ThumbnailRequest(url: url, scale: 1)
        let photo = try await MediaFile(url).loadPreview()
        guard case .photo(let image) = photo.preview else {
            Issue.record("缺少缩略图样本")
            return
        }
        let cost = image.bytesPerRow * image.height
        let cache = ThumbnailCache(byteLimit: cost)
        var starts = 0
        func load(_ item: MediaItem, _ request: ThumbnailRequest) async -> CGImage? {
            await cache.image(for: item, request: request) {
                starts += 1
                return image
            }
        }
        for _ in 0..<12 {
            let hit = await load(item, request)
            #expect(hit === image)
        }
        #expect(starts == 1)
        _ = await load(item, ThumbnailRequest(url: url, scale: 2))
        _ = await load(item, request)
        _ = await load(item, ThumbnailRequest(url: url, scale: 1, kind: .movie))
        _ = await load(item, ThumbnailRequest(url: url, scale: 1, size: CGSize(width: 40, height: 40)))
        let replacement = MediaItem(url: url, kind: .photo, folderAccess: nil)
        _ = await load(item, request)
        _ = await load(replacement, request)
        #expect(starts == 7)
        let cloud = MediaItem(url: url, kind: .photo, folderAccess: nil, cloud: .unknown)
        let blocked = await load(cloud, request)
        #expect(blocked == nil && starts == 7)
        let separate = ThumbnailCache(byteLimit: cost - 1)
        for _ in 0..<2 {
            _ = await separate.image(for: item, request: request) {
                starts += 1
                return image
            }
        }
        #expect(starts == 9)
    }

    @MainActor @Test func sharedThumbnailOnlyCancelsAfterLastClientLeaves() async throws {
        let url = try fixture("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let request = ThumbnailRequest(url: url, scale: 2)
        let cache = ThumbnailCache()
        var starts = 0
        var stopped = false
        weak var held: MediaFile?
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        func subscribe() -> Task<CGImage?, Never> {
            Task {
                await cache.image(for: item, request: request) {
                    let grant = MediaFile(url)
                    held = grant
                    starts += 1
                    defer { withExtendedLifetime(grant) {} }
                    for await _ in gate.stream { break }
                    stopped = Task.isCancelled
                    return nil
                }
            }
        }
        let first = subscribe()
        let second = subscribe()
        let deadline = ContinuousClock.now + .seconds(5)
        while (cache.subscriberCount != 2 || starts == 0) && ContinuousClock.now < deadline { await Task.yield() }
        try #require(cache.subscriberCount == 2 && starts == 1)
        first.cancel()
        _ = await first.value
        #expect(!stopped && held != nil && cache.subscriberCount == 1)
        second.cancel()
        _ = await second.value
        while (!stopped || held != nil) && ContinuousClock.now < deadline { await Task.yield() }
        #expect(stopped && held == nil && cache.subscriberCount == 0)
        _ = await cache.image(for: item, request: request) {
            starts += 1
            return nil
        }
        #expect(starts == 2)
    }
}
