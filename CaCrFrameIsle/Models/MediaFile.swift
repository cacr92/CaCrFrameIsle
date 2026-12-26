import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Keep the security scope active for the whole preview, including AVPlayer playback.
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
        case photo(CGImage, width: Int, height: Int)
        case movie(AVURLAsset, duration: TimeInterval)
    }

    func loadPreview() async throws -> (preview: Preview, bytes: Int64) {
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        let bytes = Int64(values.fileSize ?? 0)
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .movie) == true {
            let asset = AVURLAsset(url: url)
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            guard playable else { throw CocoaError(.fileReadCorruptFile) }
            return (.movie(asset, duration: duration.seconds), bytes)
        }

        // Decode only a screen-sized preview and respect the camera's orientation.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }

        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        return (.photo(image, width: rotated ? height : width, height: rotated ? width : height), bytes)
    }
}
