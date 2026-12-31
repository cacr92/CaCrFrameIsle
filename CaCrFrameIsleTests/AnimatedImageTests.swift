import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct AnimatedImageTests {
    @Test func readsMultiFrameGifAndRejectsStillImage() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let gif = root.appending(path: "anim.gif")
        let output = try #require(
            CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil))
        CGImageDestinationSetProperties(
            output,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 2] as [CFString: Any]]
                as CFDictionary)
        let frame = try solidImage()
        CGImageDestinationAddImage(
            output, frame,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2] as [CFString: Any]]
                as CFDictionary)
        CGImageDestinationAddImage(
            output, frame,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05] as [CFString: Any]]
                as CFDictionary)
        try #require(CGImageDestinationFinalize(output))
        let info = try #require(AnimatedImageInfo.read(gif))
        #expect(info.isAnimated && info.frameCount == 2 && info.width == 8 && info.height == 6)
        #expect(info.delays.count == 2)
        #expect(abs(info.delays[0] - 0.2) < 0.005 && abs(info.delays[1] - 0.05) < 0.005)
        #expect(info.loopCount == 2)
        #expect(AnimatedImageInfo.isAnimatedContainer(.gif, frameCount: 2))
        #expect(AnimatedImageInfo.isAnimatedContainer(.png, frameCount: 2))
        #expect(!AnimatedImageInfo.isAnimatedContainer(.gif, frameCount: 1))
        #expect(AnimatedImageInfo.isAnimatedContainer(.image, frameCount: 2) == false)
        let still = root.appending(path: "still.png")
        let png = try #require(
            CGImageDestinationCreateWithURL(still as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(png, frame, nil)
        try #require(CGImageDestinationFinalize(png))
        let pngInfo = try #require(AnimatedImageInfo.read(still))
        #expect(!pngInfo.isAnimated && pngInfo.frameCount == 1)
        #expect(AnimatedImageInfo.read(root.appending(path: "missing.gif")) == nil)
    }

    @Test func readsAPNGAndWebPDelaysAndLoopCounts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apng = root.appending(path: "anim.png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(apng as CFURL, UTType.png.identifier as CFString, 2, nil))
        CGImageDestinationSetProperties(
            destination,
            [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 3] as [CFString: Any]]
                as CFDictionary)
        let frame = try solidImage()
        CGImageDestinationAddImage(
            destination, frame,
            [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.16] as [CFString: Any]]
                as CFDictionary)
        CGImageDestinationAddImage(
            destination, frame,
            [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.32] as [CFString: Any]]
                as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        let apngInfo = try #require(AnimatedImageInfo.read(apng))
        #expect(apngInfo.frameCount == 2 && apngInfo.loopCount == 3)
        #expect(abs(apngInfo.delays[0] - 0.16) < 0.005 && abs(apngInfo.delays[1] - 0.32) < 0.005)

        let webp = root.appending(path: "anim.webp")
        let webpBase64 = """
            UklGRo4AAABXRUJQVlA4WAoAAAACAAAABwAABQAAQU5JTQYAAAD/////AwBBTk1GLAAAAAAAAAAAAAcAAAUAAHgAAAJWU
            DhMFAAAAC8HQAEABxD9j/4HAILwv20iov8hQU5NRi4AAAAAAAAAAAAHAAAFAADwAAAAVlA4TBUAAAAvB0ABAAdQwOh/
            /wMAQfjfNhHR/xAA
            """
        let data = try #require(Data(base64Encoded: webpBase64, options: .ignoreUnknownCharacters))
        try data.write(to: webp)
        let webpInfo = try #require(AnimatedImageInfo.read(webp))
        #expect(webpInfo.frameCount == 2 && webpInfo.loopCount == 3)
        #expect(abs(webpInfo.delays[0] - 0.12) < 0.005 && abs(webpInfo.delays[1] - 0.24) < 0.005)
        #expect(AnimatedImageInfo.isAnimatedContainer(.png, frameCount: 2))
    }
}

private func solidImage() throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
    return try #require(context.makeImage())
}
