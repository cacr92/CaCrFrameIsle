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
        let context = try #require(CGContext(data: nil, width: 48, height: 32,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL,
            UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        try #require(CGImageDestinationFinalize(output))

        let result = try await MediaFile(url).loadPreview()
        guard case let .photo(preview, width, height) = result.preview else {
            Issue.record("Expected a photo")
            return
        }
        #expect(width == 32)
        #expect(height == 48)
        #expect(preview.width == width)
        #expect(preview.height == height)
        let data = try Data(contentsOf: url)
        #expect(result.bytes == Int64(data.count))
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
