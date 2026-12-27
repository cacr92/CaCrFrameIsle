import QuickLookThumbnailing
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func quickLookLimitsDistinctRequestsAndCancelsQueuedWork() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let queue = ThumbnailCache().quickLook
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        var starts = 0
        var active = 0
        var peak = 0
        @MainActor func submit(_ index: Int) -> Task<CGImage?, Never> {
            Task { @MainActor in
                let url = folder.appending(path: "\(index).png")
                return await ThumbnailRequest(url: url, scale: 1).load(access: nil, quickLook: queue) { _ in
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
