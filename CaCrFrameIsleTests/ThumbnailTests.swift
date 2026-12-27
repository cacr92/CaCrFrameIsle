import QuickLookThumbnailing
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func placeholderRequiresCurrentLocalPhotoAndExactSidebarKey() async throws {
        let url = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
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
