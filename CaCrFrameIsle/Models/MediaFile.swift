import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Keeps the sandbox grant alive through decoding and video playback.
final class MediaFile: Sendable {
    let url: URL
    private let scoped: Bool

    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if scoped { url.stopAccessingSecurityScopedResource() }
    }

    enum Preview: Sendable {
        case photo(CGImage)
        case movie(AVURLAsset)
    }

    struct Details: Sendable {
        let bytes: Int64
        var modified: Date?
        var width: Int?
        var height: Int?
        var duration: TimeInterval?
        var camera: String?
        var lens: String?
        var captured: String?
        var iso: Int?
        var aperture: Double?
        var exposure: Double?
        var focalLength: Double?

        var exposureText: String? {
            guard let exposure, exposure.isFinite, exposure > 0 else { return nil }
            let inverse = 1 / exposure
            let rounded = inverse.rounded()
            if let denominator = Int(exactly: rounded), denominator >= 2, abs(inverse - rounded) < 0.001 {
                return "1/\(denominator) s"
            }
            return "\(exposure.formatted(.number.precision(.significantDigits(1...5)))) s"
        }

        mutating func readCapture(_ info: [CFString: Any]) {
            let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any]
            func text(_ value: Any?) -> String? {
                guard let value = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !value.isEmpty
                else { return nil }
                return value
            }
            func positive(_ key: CFString) -> Double? {
                let value = exif?[key]
                let number = (value as? NSNumber) ?? (value as? [NSNumber])?.first
                guard let result = number?.doubleValue, result.isFinite, result > 0 else { return nil }
                return result
            }
            camera = text(tiff?[kCGImagePropertyTIFFModel])
            lens = text(exif?[kCGImagePropertyExifLensModel])
            captured = text(exif?[kCGImagePropertyExifDateTimeOriginal])
            aperture = positive(kCGImagePropertyExifFNumber)
            focalLength = positive(kCGImagePropertyExifFocalLength)
            exposure = positive(kCGImagePropertyExifExposureTime)
            let rating = positive(kCGImagePropertyExifISOSpeedRatings).flatMap { UInt16(exactly: $0) }
            iso = rating.map { Int($0) }
            // 推荐曝光指数和 ISO 感光度是不同的字段。
            if rating == nil || rating == .max {
                let speed = positive(kCGImagePropertyExifISOSpeed).flatMap { UInt32(exactly: $0) }
                if let speed { iso = Int(speed) }
            }
        }

        var hasCaptureInfo: Bool {
            camera != nil || lens != nil || captured != nil || iso != nil || aperture != nil
                || exposureText != nil || focalLength != nil
        }

        var dimensions: String? {
            guard let width, let height else { return nil }
            return "\(width) × \(height) px"
        }

        var time: String? {
            guard let duration, duration.isFinite, duration >= 0 else { return nil }
            let length = Duration.seconds(duration)
            return duration < 3600
                ? length.formatted(.time(pattern: .minuteSecond))
                : length.formatted(.time(pattern: .hourMinuteSecond))
        }

        var size: String {
            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    func loadPreview() async throws -> (preview: Preview, details: Details) {
        try Task.checkCancellation()
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .contentModificationDateKey])
        var details = Details(bytes: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .movie) == true {
            let asset = AVURLAsset(url: url)
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            guard playable, let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) {
                let display = CGRect(origin: .zero, size: size).applying(transform)
                details.width = Int(exactly: display.width.rounded())
                details.height = Int(exactly: display.height.rounded())
            }
            details.duration = duration.seconds
            return (.movie(asset), details)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(source) > 0
        else { throw CocoaError(.fileReadCorruptFile) }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard (0..<CGImageSourceGetCount(source)).contains(index),
            let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0,
            let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }

        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        details.width = rotated ? height : width
        details.height = rotated ? width : height
        details.readCapture(info)
        return (.photo(image), details)
    }
}
