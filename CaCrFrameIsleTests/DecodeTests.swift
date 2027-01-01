import Foundation
import ImageIO
import os
import SwiftUI
import UniformTypeIdentifiers
import Testing
@testable import CaCrFrameIsle

/// 独立的等待任务故意忽略调用者取消，模拟无法中断的同步解码。
private actor DecodeGate {
    private var limits: [Int] = []
    private let signal = AsyncStream<Void>.makeStream()
    func hold(_ limit: Int) async -> Int {
        limits.append(limit)
        let stream = signal.stream
        await Task { for await _ in stream { break } }.value
        return limit
    }

    func waitForEntry() async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while limits.isEmpty && ContinuousClock.now < deadline { await Task.yield() }
        try #require(!limits.isEmpty)
    }

    nonisolated func release() { signal.continuation.finish() }
}

extension ViewerTests {
    @Test func busyDecoderDisplaysTheFirstPhotoInBothWindows() async throws {
        let decoder = PhotoDecoder()
        let gate = DecodeGate()
        defer { gate.release() }
        let blocker = Task { try await decoder.run { await gate.hold($0) } }
        try await gate.waitForEntry()
        let first = try ViewerFixtures.file("01-photo.png")
        let second = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: second) }
        try writeJPEG(to: second, width: 256)
        func preview(_ url: URL) -> MediaPreview {
            MediaPreview(
                item: MediaItem(url: url, kind: .photo, folderAccess: nil), decoder: decoder,
                showInfo: .constant(false), browser: BrowserModel())
        }
        func waitForWindows(_ count: Int) async throws {
            let deadline = ContinuousClock.now + .seconds(4)
            while await decoder.waitingCount < count && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(await decoder.waitingCount == count)
        }
        let size = NSSize(width: 640, height: 410)
        try await withHostedWindow(preview(first), size: size) { leftWindow, leftHost in
            leftHost.layoutSubtreeIfNeeded()
            try await waitForWindows(1)
            try await withHostedWindow(preview(second), size: size) { rightWindow, rightHost in
                rightHost.layoutSubtreeIfNeeded()
                try await waitForWindows(2)
                gate.release()
                _ = try await blocker.value
                let right = try await renderedPhoto(in: rightHost, window: rightWindow)
                #expect(right.source?.width == 256)
                let left = try await renderedPhoto(in: leftHost, window: leftWindow)
                #expect(left.source?.width == 128)
            }
        }
        #expect(await decoder.idle)
    }
}

extension PreviewTests {
    @Test func cancelledDecoderAllowsOnlyOneBoundedFirstPass() async throws {
        let decoder = PhotoDecoder()
        let old = DecodeGate()
        let next = DecodeGate()
        defer {
            old.release()
            next.release()
        }
        let first = Task { try await decoder.run { await old.hold($0) } }
        try await old.waitForEntry()
        // 另一个窗口先排队的高清升级必须等重型解码结束，也不能堵住受限首图。
        let other = Task { try await decoder.run(owner: ObjectIdentifier(old)) { $0 } }
        try await waitForRequest(decoder)
        let second = Task { try await decoder.run(firstPass: true) { await next.hold($0) } }
        try await waitForRequest(decoder, count: 2)
        first.cancel()
        try await next.waitForEntry()
        #expect(await decoder.waitingCount == 1)
        second.cancel()
        let newest = DecodeGate()
        defer { newest.release() }
        let third = Task { try await decoder.run(firstPass: true) { await newest.hold($0) } }
        try await waitForRequest(decoder, count: 2)
        next.release()
        try await newest.waitForEntry()
        newest.release()
        let ceiling = try await third.value
        #expect(ceiling == MediaFile.minimumPreviewLimit)
        let upgrade = Task { try await decoder.run { $0 } }
        try await waitForRequest(decoder, count: 2)
        old.release()
        #expect(try await other.value == MediaFile.previewLimit)
        #expect(try await upgrade.value == MediaFile.previewLimit)
        await #expect(throws: CancellationError.self) { try await first.value }
        await #expect(throws: CancellationError.self) { try await second.value }
        #expect(await !decoder.hasWaiter)
    }

    @Test func cancelledWaiterDoesNotConsumeTheNextPermit() async throws {
        let decoder = PhotoDecoder()
        let gate = DecodeGate()
        defer { gate.release() }
        let first = Task { try await decoder.run { await gate.hold($0) } }
        try await gate.waitForEntry()
        let queued = Task { try await decoder.run(firstPass: true) { $0 } }
        try await waitForRequest(decoder)
        queued.cancel()
        await #expect(throws: CancellationError.self) { try await queued.value }
        #expect(await !decoder.hasWaiter)

        // 同窗换图再取消，另一窗口仍应保有先前排队的许可。
        let left = ObjectIdentifier(gate)
        let right = ObjectIdentifier(decoder)
        let obsolete = Task { try await decoder.run(firstPass: true, owner: left) { $0 } }
        try await waitForRequest(decoder)
        let other = Task { try await decoder.run(firstPass: true, owner: right) { $0 } }
        try await waitForRequest(decoder, count: 2)
        let replacement = Task { try await decoder.run(owner: left) { $0 } }
        await #expect(throws: CancellationError.self) { try await obsolete.value }
        #expect(await decoder.waitingCount == 2)
        replacement.cancel()
        await #expect(throws: CancellationError.self) { try await replacement.value }
        #expect(await decoder.waitingCount == 1)
        gate.release()
        #expect(try await first.value == MediaFile.previewLimit)
        #expect(try await other.value == MediaFile.previewLimit)
        #expect(await decoder.idle)
        #expect(try await decoder.run(firstPass: true) { $0 } == MediaFile.previewLimit)
    }

    private func waitForRequest(_ decoder: PhotoDecoder, count: Int = 1) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while await decoder.waitingCount < count && ContinuousClock.now < deadline { await Task.yield() }
        try #require(await decoder.waitingCount == count)
    }
}

extension PreviewTests {
    @Test func embeddedThumbnailRequiresAnExistingPreview() throws {
        let context = try #require(
            CGContext(
                data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let photo = try #require(context.makeImage())
        // 用 ImageIO 支持写入内嵌小图的容器验证提取边界，RAW 类型检查另测。
        for embed in [false, true] {
            let data = NSMutableData()
            let output = try #require(
                CGImageDestinationCreateWithData(
                    data, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(output, photo, [kCGImageDestinationEmbedThumbnail: embed] as CFDictionary)
            try #require(CGImageDestinationFinalize(output))
            let source = try #require(CGImageSourceCreateWithData(data, nil))
            #expect(ThumbnailRequest.embeddedThumbnail(source, limit: 257) == nil)
            let result = ThumbnailRequest.embeddedThumbnail(source, limit: 80)
            if embed {
                let thumbnail = try #require(result)
                #expect(thumbnail.width <= 80 && thumbnail.height <= 40)
            } else {
                #expect(result == nil)
            }
        }
    }

    @Test func rawFallbackRejectsDisguisedFilesAndOverBudgetInputs() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".dng")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: ViewerFixtures.file("01-photo.png"))
        try original.write(to: url)
        let type = try #require(try url.resourceValues(forKeys: [.contentTypeKey]).contentType)
        #expect(type.conforms(to: .rawImage))
        let request = ThumbnailRequest(url: url, scale: 2)
        #expect(await request.localPhotoThumbnail() == nil)
        let oversized = await request.localPhotoThumbnail { _ in 64 * 1024 * 1024 + 1 }
        #expect(oversized == nil)
        #expect(try Data(contentsOf: url) == original)
    }
}

extension PreviewTests {
    @Test func selectedThumbnailMovesAheadWithoutStarvingEarlierWork() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let versions = (0..<6).map { _ in MediaItem(url: url, kind: .photo, folderAccess: nil).previewID }
        let queue = ThumbnailQueue(limit: 1)
        let trace = OSAllocatedUnfairLock(initialState: [Int]())
        try #require(await queue.acquire())
        var tasks: [Task<Void, Never>] = []
        defer { for task in tasks { task.cancel() } }
        let deadline = ContinuousClock.now + .seconds(5)
        for index in versions.indices {
            tasks.append(
                Task {
                    guard await queue.acquire(for: versions[index]) else { return }
                    trace.withLock { $0.append(index) }
                    if index == 4 { await queue.prefer(versions[3]) }
                    await queue.release()
                })
            while await queue.waitingCount <= index && ContinuousClock.now < deadline { await Task.yield() }
            try #require(await queue.waitingCount == index + 1)
        }
        await queue.prefer(versions[5])
        tasks[5].cancel()
        await tasks[5].value
        await queue.prefer(versions[2])
        await queue.prefer(versions[4])
        #expect(trace.withLock { $0.isEmpty })
        await queue.release()
        for task in tasks { await task.value }
        #expect(trace.withLock { $0 } == [4, 0, 3, 1, 2])
        #expect(await queue.waitingCount == 0)
        #expect(await queue.acquire(for: versions[5]))
        await queue.release()
    }
}

extension ViewerTests {
    @Test func adjacentJPEGIsSingleUseAndKeepsOriginalDimensions() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...3 { try writeJPEG(to: root.appending(path: "\(index).jpg"), width: 2048) }
        let browser = BrowserModel()
        let decoder = PhotoDecoder()
        browser.display(try await MediaLibrary.read([root]))
        let cache = browser.thumbnails.prefetch
        try #require(browser.visible.count == 3)
        let last = browser.visible[2]
        #expect(cache.target == nil)
        browser.move(by: 1)
        #expect(cache.target == last.previewID)
        await browser.prefetchNeighbor(after: browser.visible[1], decoder: decoder)
        browser.move(by: 1)
        let result = try #require(await cache.take(last, probe: MediaFile.localSize))
        guard case .photo(let image) = result.preview else {
            Issue.record("预读结果应为图片")
            return
        }
        #expect(result.pixelLimit == 1024 && image.width == 1024 && image.height == 512)
        #expect(result.details.width == 2048 && result.details.height == 1024)
        #expect(result.details.photoVersion == last.previewID)
        #expect(await cache.take(last, probe: MediaFile.localSize) == nil)
        browser.move(by: -1)
        let first = browser.visible[0]
        #expect(cache.target == first.previewID)
        await browser.prefetchNeighbor(after: browser.visible[1], decoder: decoder)
        try Data(contentsOf: first.url).write(to: first.url, options: .atomic)
        browser.move(by: -1)
        #expect(await cache.take(first, probe: MediaFile.localSize) == nil)
    }

    @Test func prefetchYieldsToForegroundAndDropsInvalidatedItems() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...3 { try writeJPEG(to: root.appending(path: "\(index).jpg"), width: 128) }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        try #require(browser.visible.count == 3)
        let last = browser.visible[2]
        browser.move(by: 1)
        let decoder = PhotoDecoder()
        let gate = DecodeGate()
        defer { gate.release() }
        let foreground = Task { try await decoder.run { await gate.hold($0) } }
        try await gate.waitForEntry()
        let cache = browser.thumbnails.prefetch
        await cache.prepare(last, decoder: decoder)
        #expect(await cache.take(last, probe: MediaFile.localSize) == nil)
        #expect(await !decoder.hasWaiter)
        gate.release()
        #expect(try await foreground.value == MediaFile.previewLimit)
        await cache.prepare(last, decoder: decoder)
        browser.thumbnails.handlePressure(.critical)
        #expect(cache.target == nil && !browser.thumbnails.permitsPrefetch())
        #expect(await cache.take(last, probe: MediaFile.localSize) == nil)
        browser.thumbnails.handlePressure(.normal)
        browser.move(by: -1)
        browser.move(by: 1)
        #expect(cache.target == last.previewID)
        browser.query = "2.jpg"
        #expect(cache.target == nil)
        let cloud = MediaItem(url: last.url, kind: .photo, folderAccess: nil, cloud: .notDownloaded)
        cache.turn(from: 0, to: 1, in: [last, last, cloud])
        #expect(cache.target == nil)
    }
}

extension MediaFileTests {
    @Test func freshResourceStatusStaysConsistentAcrossConsumers() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        let missing = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fresh = try MediaFile.freshResourceValues(
            of: url, forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
        #expect(MediaFile.isLocal(fresh.url, values: fresh.values))
        #expect(GIFPreview.local(url))
        #expect(CloudState.readStatus(url) == .local)
        #expect(FolderWatch.Stamp.read(url)?.bytes == 1)
        #expect((try? MediaFile.freshResourceValues(of: missing, forKeys: [.volumeIsLocalKey])) == nil)
        #expect(!GIFPreview.local(missing))
        #expect(CloudState.readStatus(missing) == .unknown)
        #expect(FolderWatch.Stamp.read(missing) == nil)
    }

    @Test func heifFallbackAcceptsHEICBrandedData() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).heif")
        defer { try? FileManager.default.removeItem(at: url) }
        try await encodeHEICFixture {
            let image = try #require(
                CGContext(
                    data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                    .makeImage())
            let output = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(output, image, nil)
            try #require(CGImageDestinationFinalize(output))
        }
        // HEIC 解码同步等待 ImageIO 工作线程，在工具优先级执行以避免优先级反转警告。
        let thumbnail = try #require(
            await Task.detached(priority: .utility) {
                await ThumbnailRequest(url: url, scale: 2).localPhotoThumbnail()
            }.value)
        #expect(thumbnail.width == 64 && thumbnail.height == 32)
    }
}

private func encodeHEICFixture(_ encode: @escaping @Sendable () throws -> Void) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        DispatchQueue.global(qos: .utility).async(qos: .utility, flags: .enforceQoS) {
            continuation.resume(with: Result { try encode() })
        }
    }
}
