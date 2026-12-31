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
        guard count > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let format = Self.format(for: identifier)
        let loopCount =
            format.flatMap { format in
                Self.number(container?[format.dictionary] as? [CFString: Any], key: format.loopCount)
                    ?? Self.number(properties[format.dictionary] as? [CFString: Any], key: format.loopCount)
            }.map { max(0, Int($0)) } ?? 0
        var delays: [Double] = []
        delays.reserveCapacity(min(count, 1024))
        for index in 0..<min(count, 1024) {
            let frame = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let dictionary = format.flatMap { frame?[$0.dictionary] as? [CFString: Any] }
            let delay = format.flatMap {
                Self.number(dictionary, key: $0.unclampedDelay) ?? Self.number(dictionary, key: $0.delay)
            }
            delays.append(max(0.011, delay ?? 0.1))
        }
        return AnimatedImageInfo(
            typeIdentifier: identifier, width: width, height: height, frameCount: count,
            loopCount: loopCount, delays: delays)
    }

    static func isAnimatedContainer(_ type: UTType, frameCount: Int) -> Bool {
        frameCount > 1 && (type == .gif || type == .png || type.identifier.contains("webp"))
    }

    private struct Format {
        let dictionary: CFString
        let delay: CFString
        let unclampedDelay: CFString
        let loopCount: CFString
    }

    private static func format(for identifier: String) -> Format? {
        if identifier == UTType.gif.identifier {
            return Format(
                dictionary: kCGImagePropertyGIFDictionary,
                delay: kCGImagePropertyGIFDelayTime,
                unclampedDelay: kCGImagePropertyGIFUnclampedDelayTime,
                loopCount: kCGImagePropertyGIFLoopCount)
        }
        if identifier == UTType.png.identifier {
            return Format(
                dictionary: kCGImagePropertyPNGDictionary,
                delay: kCGImagePropertyAPNGDelayTime,
                unclampedDelay: kCGImagePropertyAPNGUnclampedDelayTime,
                loopCount: kCGImagePropertyAPNGLoopCount)
        }
        if identifier.contains("webp") {
            return Format(
                dictionary: kCGImagePropertyWebPDictionary,
                delay: kCGImagePropertyWebPDelayTime,
                unclampedDelay: kCGImagePropertyWebPUnclampedDelayTime,
                loopCount: kCGImagePropertyWebPLoopCount)
        }
        return nil
    }

    private static func number(_ dictionary: [CFString: Any]?, key: CFString) -> Double? {
        guard let value = (dictionary?[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
        return value
    }
}
