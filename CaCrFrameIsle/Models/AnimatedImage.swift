import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 统一识别 GIF、APNG 与动画 WebP 的帧数、循环与逐帧延迟。
struct AnimatedImageInfo: Equatable, Sendable {
    let typeIdentifier: String
    let width: Int
    let height: Int
    let frameCount: Int
    let loopCount: Int
    let delays: [Double]

    var isAnimated: Bool { frameCount > 1 }

    static var supportedTypes: [UTType] {
        [.gif, .png] + ["org.webmproject.webp", "org.webmproject.animated-webp"].compactMap(UTType.init)
    }

    static func read(_ url: URL) -> AnimatedImageInfo? {
        guard
            let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let identifier = CGImageSourceGetType(source) as String?
        else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let loop = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let loopCount = loop?[kCGImagePropertyGIFLoopCount] as? Int ?? 0
        var delays: [Double] = []
        for index in 0..<min(count, 1024) {
            let frame = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = frame?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay =
                (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
            delays.append(max(0.011, delay ?? 0.1))
        }
        return AnimatedImageInfo(
            typeIdentifier: identifier, width: width, height: height, frameCount: count,
            loopCount: loopCount, delays: delays)
    }

    static func isAnimatedContainer(_ type: UTType, frameCount: Int) -> Bool {
        frameCount > 1 && (type == .gif || type == .png || type.identifier.contains("webp"))
    }
}
