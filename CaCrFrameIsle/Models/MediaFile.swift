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

        var hasCaptureInfo: Bool {
            camera != nil || lens != nil || captured != nil || iso != nil || aperture != nil
                || exposure != nil || focalLength != nil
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
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }

        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        details.width = rotated ? height : width
        details.height = rotated ? width : height
        let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any]
        details.camera = tiff?[kCGImagePropertyTIFFModel] as? String
        details.lens = exif?[kCGImagePropertyExifLensModel] as? String
        details.captured = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
        details.iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
        details.aperture = exif?[kCGImagePropertyExifFNumber] as? Double
        details.focalLength = exif?[kCGImagePropertyExifFocalLength] as? Double
        details.exposure = exif?[kCGImagePropertyExifExposureTime] as? Double
        return (.photo(image), details)
    }
}
