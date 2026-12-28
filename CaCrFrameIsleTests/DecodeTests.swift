import Foundation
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
