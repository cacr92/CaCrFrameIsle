import Foundation
import ImageIO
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
        let second = Task { try await decoder.run(firstPass: true) { await next.hold($0) } }
        try await waitForRequest(decoder)
        first.cancel()
        try await next.waitForEntry()
        second.cancel()
        let newest = DecodeGate()
        defer { newest.release() }
        let third = Task { try await decoder.run(firstPass: true) { await newest.hold($0) } }
        try await waitForRequest(decoder)
        next.release()
        try await newest.waitForEntry()
        newest.release()
        let ceiling = try await third.value
        #expect(ceiling == MediaFile.minimumPreviewLimit)
        let upgrade = Task { try await decoder.run { $0 } }
        try await waitForRequest(decoder)
        old.release()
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
        gate.release()
        #expect(try await first.value == MediaFile.previewLimit)
        #expect(try await decoder.run(firstPass: true) { $0 } == MediaFile.previewLimit)
    }

    private func waitForRequest(_ decoder: PhotoDecoder) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while await !decoder.hasWaiter && ContinuousClock.now < deadline { await Task.yield() }
        try #require(await decoder.hasWaiter)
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
