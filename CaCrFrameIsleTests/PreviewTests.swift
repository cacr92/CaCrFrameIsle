import AVKit
import Testing
@testable import CaCrFrameIsle

private final class TestBundle {}

struct PreviewTests {
    private func fixture(_ name: String) throws -> URL {
        try #require(
            Bundle(for: TestBundle.self).url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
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
