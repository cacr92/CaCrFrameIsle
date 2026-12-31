import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 按魔数识别 RAW，优先读取容器前缀里的内嵌 JPEG 预览，必要时再交给系统 RAW 管线解码。
enum RawImage {
    static let scanLimit = 4 * 1024 * 1024
    static let maxCandidates = 400

    struct Embedded {
        let image: CGImage
        let maxPixel: Int
    }

    static func isRaw(file url: URL) -> Bool {
        guard let head = read(url, count: 64 * 1024) else { return false }
        return isRawHeader(head)
    }

    static func isRawHeader(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(64 * 1024))
        guard bytes.count >= 4 else { return false }
        func text(_ range: Range<Int>) -> String? {
            guard range.lowerBound >= 0, range.upperBound <= bytes.count else { return nil }
            return String(bytes: bytes[range], encoding: .ascii)
        }
        if text(0..<4) == "IIRO" || text(0..<4) == "MMOR" || text(0..<4) == "FOVb" { return true }
        if bytes[0] == 0x49, bytes[1] == 0x49, bytes[2] == 0x55, bytes[3] == 0x00 { return true }
        if text(0..<min(bytes.count, 16))?.hasPrefix("FUJIFILMCCD-RAW ") == true { return true }
        if bytes.count >= 12, text(4..<8) == "ftyp" {
            let brands = (8..<min(bytes.count, 64)).compactMap { offset -> String? in
                guard offset % 4 == 0 else { return nil }
                return text(offset..<(offset + 4))
            }
            if brands.contains("crx ") { return true }
        }
        let little = bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A && bytes[3] == 0x00
        let big = bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[2] == 0x00 && bytes[3] == 0x2A
        guard little || big else { return false }
        if bytes.count >= 12, bytes[8] == 0x43, bytes[9] == 0x52, bytes[10] == 0x02, bytes[11] == 0x00 {
            return true
        }
        return tiffIsRaw(bytes, little: little)
    }

    private static func tiffIsRaw(_ bytes: [UInt8], little: Bool) -> Bool {
        func u16(_ offset: Int) -> UInt16? {
            guard offset >= 0, offset + 2 <= bytes.count else { return nil }
            return little
                ? UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
                : UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
        }
        func u32(_ offset: Int) -> UInt32? {
            guard let high = u16(offset), let low = u16(offset + 2) else { return nil }
            return little ? UInt32(high) | UInt32(low) << 16 : UInt32(high) << 16 | UInt32(low)
        }
        guard let offset = u32(4), offset >= 8, let count = u16(Int(offset)), count > 0, count <= 512 else {
            return false
        }
        let makers = [
            "NIKON", "SONY", "CANON", "FUJIFILM", "PENTAX", "RICOH", "SAMSUNG", "LEICA",
            "HASSELBLAD", "PHASE ONE", "MAMIYA", "EPSON", "KODAK", "SIGMA",
        ]
        var make: String?
        for index in 0..<Int(count) {
            let entry = Int(offset) + 2 + index * 12
            guard let tag = u16(entry), let type = u16(entry + 2), let valueCount = u32(entry + 4) else {
                break
            }
            if tag == 50706 { return true }
            guard tag == 271, type == 2, valueCount > 0, valueCount <= 64 else { continue }
            let length = Int(valueCount)
            let start = length <= 4 ? entry + 8 : u32(entry + 8).map(Int.init) ?? -1
            guard start >= 0, start + length <= bytes.count,
                let value = String(bytes: bytes[start..<(start + length)], encoding: .ascii)
            else { continue }
            make = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        guard let make else { return false }
        return makers.contains { make.hasPrefix($0) }
    }

    static func embeddedPreview(from url: URL, limit: Int) -> Embedded? {
        guard !Task.isCancelled, limit > 0, let prefix = read(url, count: scanLimit) else { return nil }
        let candidates = jpegCandidates(in: prefix)
        let ordered = candidates.sorted { $0.pixels > $1.pixels }.map(\.data)
        for data in ordered {
            guard !Task.isCancelled,
                let source = CGImageSourceCreateWithData(
                    data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                CGImageSourceGetCount(source) > 0,
                let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let (width, height) = MediaFile.dimensions(info),
                let image = MediaFile.decodeThumbnail(source, at: 0, width: width, height: height, limit: limit)
            else { continue }
            return Embedded(image: image, maxPixel: max(image.width, image.height))
        }
        return nil
    }

    private static func jpegCandidates(in data: Data) -> [(data: Data, pixels: Int)] {
        let bytes = [UInt8](data)
        var result: [(data: Data, pixels: Int)] = []
        var index = 0
        var tried = 0
        while index + 3 < bytes.count, tried < maxCandidates {
            guard let start = firstJPEGStart(bytes, from: index) else { break }
            tried += 1
            guard let end = jpegEnd(bytes, start: start) else {
                index = start + 3
                continue
            }
            let candidate = data.subdata(in: start..<end)
            if let pixels = jpegPixels(candidate) { result.append((candidate, pixels)) }
            index = end
        }
        return result
    }

    private static func jpegPixels(_ data: Data) -> Int? {
        guard
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
            CGImageSourceGetCount(source) > 0,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let (width, height) = MediaFile.dimensions(info)
        else { return nil }
        return width * height
    }

    private static func firstJPEGStart(_ bytes: [UInt8], from start: Int) -> Int? {
        guard bytes.count >= start + 3 else { return nil }
        var index = start
        while index + 2 < bytes.count {
            if bytes[index] == 0xFF, bytes[index + 1] == 0xD8, bytes[index + 2] == 0xFF {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func jpegEnd(_ bytes: [UInt8], start: Int) -> Int? {
        var index = start + 2
        while index + 1 < bytes.count {
            guard bytes[index] == 0xFF else {
                index += 1
                continue
            }
            var markerIndex = index + 1
            while markerIndex < bytes.count, bytes[markerIndex] == 0xFF { markerIndex += 1 }
            guard markerIndex < bytes.count else { return nil }
            let marker = bytes[markerIndex]
            if marker == 0xD9 { return markerIndex + 1 }
            if isStandalone(marker) {
                index = markerIndex + 1
                continue
            }
            guard markerIndex + 2 < bytes.count else { return nil }
            let length = Int(bytes[markerIndex + 1]) << 8 | Int(bytes[markerIndex + 2])
            guard length >= 2, markerIndex + 1 + length <= bytes.count else { return nil }
            index = markerIndex + 1 + length
            if marker == 0xDA { index = entropyEnd(bytes, from: index) ?? bytes.count }
        }
        return nil
    }

    private static func isStandalone(_ marker: UInt8) -> Bool {
        marker == 0x00 || marker == 0xD8 || (0xD0...0xD7).contains(marker)
    }

    private static func entropyEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        while index + 1 < bytes.count {
            if bytes[index] == 0xFF {
                let next = bytes[index + 1]
                if !isStandalone(next) { return index }
                index += 2
            } else {
                index += 1
            }
        }
        return nil
    }

    static func decodeRaw(
        from url: URL, limit: Int, orientation: Int = 1, draft: Bool = false
    ) -> CGImage? {
        guard !Task.isCancelled, limit > 0, let filter = CIRAWFilter(imageURL: url) else { return nil }
        let native = filter.nativeSize
        guard native.width.isFinite, native.height.isFinite, native.width >= 1, native.height >= 1 else {
            return nil
        }
        filter.isDraftModeEnabled = draft
        filter.orientation =
            CGImagePropertyOrientation(
                rawValue: UInt32(min(8, max(1, orientation)))) ?? .up
        filter.scaleFactor = Float(min(1, CGFloat(limit) / max(native.width, native.height)))
        guard let output = filter.outputImage else { return nil }
        var image = output
        let extent = image.extent.integral
        guard extent.width.isFinite, extent.height.isFinite, extent.width >= 1, extent.height >= 1 else {
            return nil
        }
        let longest = max(extent.width, extent.height)
        if longest > CGFloat(limit) {
            let scale = CGFloat(limit) / longest
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let rect = image.extent.integral
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CIContext(options: [.cacheIntermediates: false])
        return context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: space)
            ?? CIContext(options: [.useSoftwareRenderer: true]).createCGImage(
                image, from: rect, format: .RGBA8, colorSpace: space)
    }

    static func nativeImage(from url: URL, orientation: Int = 1) -> CIImage? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        filter.isDraftModeEnabled = false
        filter.orientation =
            CGImagePropertyOrientation(
                rawValue: UInt32(min(8, max(1, orientation)))) ?? .up
        filter.scaleFactor = 1
        guard let image = filter.outputImage else { return nil }
        let extent = image.extent
        guard extent.width.isFinite, extent.height.isFinite, extent.width >= 1, extent.height >= 1 else {
            return nil
        }
        return image
    }

    private static func read(_ url: URL, count: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: count), !data.isEmpty else { return nil }
        return data
    }
}
