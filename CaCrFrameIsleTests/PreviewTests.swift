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
            try await decoder.run {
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
            try await decoder.run {
                Issue.record("已替换的图片不应进入解码")
                return 2
            }
        }
        try await waitForPending()
        let latest = Task { try await decoder.run { 3 } }
        await #expect(throws: CancellationError.self) { try await obsolete.value }
        let other = try await PhotoDecoder().run { 4 }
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
