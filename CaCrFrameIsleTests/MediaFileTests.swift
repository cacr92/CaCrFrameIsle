import AVKit
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import CaCrFrameIsle

struct MediaFileTests {
    @Test func rotatedPhotoReportsDisplayedDimensions() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(
            CGContext(
                data: nil, width: 48, height: 32,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let output = try #require(
            CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test camera"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2025:01:02 03:04:05",
                kCGImagePropertyExifISOSpeedRatings: [200],
                kCGImagePropertyExifFNumber: 2.8,
                kCGImagePropertyExifExposureTime: 0.01,
                kCGImagePropertyExifFocalLength: 50.0,
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(output, image, properties as CFDictionary)
        try #require(CGImageDestinationFinalize(output))

        let result = try await MediaFile(url).loadPreview()
        guard case let .photo(preview) = result.preview else {
            Issue.record("Expected a photo")
            return
        }
        let width = result.details.width
        let height = result.details.height
        #expect(width == 32)
        #expect(height == 48)
        #expect(preview.width == width)
        #expect(preview.height == height)
        #expect(result.details.hasCaptureInfo)
        #expect(result.details.camera == "Test camera")
        #expect(result.details.captured == "2025:01:02 03:04:05")
        #expect(result.details.iso == 200)
        #expect(result.details.aperture == 2.8)
        #expect(result.details.exposure == 0.01)
        #expect(result.details.focalLength == 50)
        let data = try Data(contentsOf: url)
        #expect(result.details.bytes == Int64(data.count))
    }

    @Test(arguments: ["png", "mp4"])
    func rejectsCorruptFiles(_ ext: String) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(ext)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("Invalid media".utf8).write(to: url)
        await #expect(throws: Error.self) {
            _ = try await MediaFile(url).loadPreview()
        }
    }

    @MainActor @Test func videoViewAttachesPlayer() throws {
        let player = AVPlayer()
        let host = NSHostingView(rootView: MoviePlayerView(player: player))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 360)
        host.layoutSubtreeIfNeeded()
        func findPlayer(in view: NSView) -> AVPlayerView? {
            if let playerView = view as? AVPlayerView { return playerView }
            for child in view.subviews {
                if let result = findPlayer(in: child) { return result }
            }
            return nil
        }
        let view = try #require(findPlayer(in: host))
        #expect(view.player === player)
    }
}
