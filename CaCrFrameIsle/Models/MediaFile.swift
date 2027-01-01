// swiftlint:disable file_length
import AVFoundation
import Darwin
import ImageIO
import UniformTypeIdentifiers

/// 重型解码串行。旧任务取消但还在 ImageIO 内部时，允许一张受限首图先显示。
actor PhotoDecoder {
    static let shared = PhotoDecoder()
    static let settlingTime: Duration = .milliseconds(150)
    private var lastPhoto: (url: URL, time: ContinuousClock.Instant)?
    private var active: Set<UUID> = []
    private var cancelled: Set<UUID> = []
    private struct Request {
        let id: UUID
        let owner: ObjectIdentifier?
        let firstPass: Bool
        let permit: CheckedContinuation<Int, Error>
    }
    private var waiting: [Request] = []
    var idle: Bool { active.isEmpty && waiting.isEmpty }

    #if DEBUG
        var hasWaiter: Bool { !waiting.isEmpty }
        var waitingCount: Int { waiting.count }
    #endif

    func firstPassLimit(for url: URL, at now: ContinuousClock.Instant = .now) -> Int {
        guard !Task.isCancelled else { return MediaFile.previewLimit }
        defer { lastPhoto = (url, now) }
        guard let previous = lastPhoto, previous.url != url,
            previous.time.duration(to: now) < Self.settlingTime
        else { return MediaFile.previewLimit }
        return MediaFile.minimumPreviewLimit
    }

    func run<Value: Sendable>(
        firstPass: Bool = false, owner: ObjectIdentifier? = nil,
        _ decode: @Sendable (Int) async throws -> Value
    ) async throws -> Value {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let limit: Int = try await withCheckedThrowingContinuation { permit in
                let request = Request(id: id, owner: owner, firstPass: firstPass, permit: permit)
                // 同一窗口只保留最新请求，不占用或取消其他窗口的排队位置。
                if let index = waiting.firstIndex(where: { $0.owner == owner }) {
                    waiting[index].permit.resume(throwing: CancellationError())
                    waiting[index] = request
                } else {
                    waiting.append(request)
                }
                grantIfAvailable()
            }
            defer {
                active.remove(id)
                cancelled.remove(id)
                grantIfAvailable()
            }
            try Task.checkCancellation()
            let result = try await decode(limit)
            try Task.checkCancellation()
            return result
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func grantIfAvailable() {
        let limited = !active.isEmpty
        guard !limited || (active.count == 1 && active == cancelled),
            let index = waiting.firstIndex(where: { !limited || $0.firstPass })
        else { return }
        let request = waiting.remove(at: index)
        active.insert(request.id)
        request.permit.resume(returning: limited ? MediaFile.minimumPreviewLimit : MediaFile.previewLimit)
    }

    private func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index).permit.resume(throwing: CancellationError())
        } else if active.contains(id) {
            cancelled.insert(id)
            grantIfAvailable()
        }
    }
}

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

    static func formattedDuration(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0, let whole = Int64(exactly: seconds.rounded(.down))
        else { return nil }
        let length = Duration.seconds(whole)
        return whole < 3600
            ? length.formatted(.time(pattern: .minuteSecond))
            : length.formatted(.time(pattern: .hourMinuteSecond))
    }

    struct Details: Sendable {
        let bytes: Int64
        var modified: Date?
        var photoVersion: MediaItem.PreviewID?
        var width: Int?
        var height: Int?
        var orientation = 1
        var gif: GIFPreview?
        var duration: TimeInterval?
        var imageType: UTType?
        var bitDepth: Int?
        var colorModel: String?
        var profile: String?
        var hasAlpha: Bool?
        var camera: String?
        var lens: String?
        var captured: String?
        var iso: Int?
        var aperture: Double?
        var exposure: Double?
        var focalLength: Double?
        var equivalentFocalLength: Int?
        var exposureBias: Double?
        var keywords: [String] = []
        var caption: String?
        var location: String?

        var exposureBiasText: String? {
            guard let exposureBias, exposureBias.isFinite else { return nil }
            if exposureBias == 0 { return "0 EV" }
            let value = exposureBias.formatted(
                .number.precision(abs(exposureBias) < 0.01 ? .significantDigits(1...2) : .fractionLength(0...2)))
            return "\(exposureBias > 0 ? "+" : "")\(value) EV"
        }

        var exposureText: String? {
            guard let exposure, exposure.isFinite, exposure > 0 else { return nil }
            let inverse = 1 / exposure
            let rounded = inverse.rounded()
            if let denominator = Int(exactly: rounded), denominator >= 2, abs(inverse - rounded) < 0.001 {
                return "1/\(denominator) s"
            }
            return "\(exposure.formatted(.number.precision(.significantDigits(1...5)))) s"
        }

        private static func coordinates(_ gps: [AnyHashable: Any]?) -> (Double, Double)? {
            guard let latitude = (gps?[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
                let longitude = (gps?[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue,
                latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180
            else { return nil }
            let latRef = (gps?[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased()
            let lonRef = (gps?[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased()
            let lat = latRef == "S" ? -abs(latitude) : abs(latitude)
            let lon = lonRef == "W" ? -abs(longitude) : abs(longitude)
            return (lat, lon)
        }

        mutating func readImageProperties(_ info: [CFString: Any]) {
            let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let iptc = info[kCGImagePropertyIPTCDictionary] as? [AnyHashable: Any]
            let gps = info[kCGImagePropertyGPSDictionary] as? [AnyHashable: Any]
            func text(_ value: Any?) -> String? {
                guard let value = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !value.isEmpty
                else { return nil }
                return value
            }
            func finite(_ key: CFString) -> Double? {
                let value = exif?[key]
                let number = (value as? NSNumber) ?? (value as? [NSNumber])?.first
                guard let result = number?.doubleValue, result.isFinite else { return nil }
                return result
            }
            func positive(_ key: CFString) -> Double? {
                finite(key).flatMap { $0 > 0 ? $0 : nil }
            }
            if let raw = iptc?[kCGImagePropertyIPTCKeywords] as? [Any] {
                keywords = raw.compactMap { text($0) }
            } else if let single = text(iptc?[kCGImagePropertyIPTCKeywords]) {
                keywords = [single]
            }
            caption = text(iptc?[kCGImagePropertyIPTCCaptionAbstract])
            if let coordinates = Self.coordinates(gps) {
                location = String(format: "%.5f, %.5f", coordinates.0, coordinates.1)
            }
            bitDepth = (info[kCGImagePropertyDepth] as? Int).flatMap { $0 > 0 ? $0 : nil }
            colorModel = text(info[kCGImagePropertyColorModel])
            profile = text(info[kCGImagePropertyProfileName])
            hasAlpha = info[kCGImagePropertyHasAlpha] as? Bool
            camera = text(tiff?[kCGImagePropertyTIFFModel])
            lens = text(exif?[kCGImagePropertyExifLensModel])
            captured = text(exif?[kCGImagePropertyExifDateTimeOriginal])
            aperture = positive(kCGImagePropertyExifFNumber)
            focalLength = positive(kCGImagePropertyExifFocalLength)
            let equivalent = positive(kCGImagePropertyExifFocalLenIn35mmFilm)
            equivalentFocalLength =
                equivalent == focalLength ? nil : equivalent.flatMap { UInt16(exactly: $0).map(Int.init) }
            exposureBias = finite(kCGImagePropertyExifExposureBiasValue)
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
                || exposureText != nil || focalLength != nil || equivalentFocalLength != nil || exposureBias != nil
        }

        var hasRightsInfo: Bool {
            !keywords.isEmpty || caption != nil || location != nil
        }

        var dimensions: String? {
            guard let width, let height else { return nil }
            return "\(width) × \(height) px"
        }

        var time: String? { MediaFile.formattedDuration(duration) }

        var size: String {
            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    struct Loaded: Sendable {
        let preview: Preview
        let details: Details
        let pixelLimit: Int
    }

    enum PreviewFailure: String, Error {
        case dataless = "请先在访达中将文件下载到本机，然后重试。"
        case unreadable = "请确认文件仍在原位置，且你有权限读取。"
        case unknownFormat = "无法识别图片格式。请检查文件是否完整。"
        case incomplete = "图片尚不完整。请等文件保存完毕后重试。"
        case undecodable = "请检查图片是否完整，格式是否受系统支持。"
        case unplayable = "请检查视频是否完整、包含可播放的画面且已下载到本机。"

        init(status: CGImageSourceStatus) {
            switch status {
            case .statusUnknownType: self = .unknownFormat
            case .statusUnexpectedEOF: self = .incomplete
            default: self = .undecodable
            }
        }
    }

    enum CloudError: Error { case notDownloaded, unknown }

    static let minimumPreviewLimit = 1024
    static let previewLimit = 4096

    static func pixelLimit(for length: CGFloat, scale: CGFloat) -> Int {
        let pixels = length * scale
        guard pixels.isFinite, pixels > 0 else { return minimumPreviewLimit }
        return [minimumPreviewLimit, 1536, 2048, 3072].first { CGFloat($0) >= pixels } ?? previewLimit
    }

    static func fittedPixelLimit(for image: CGSize, in pixels: CGSize) -> Int {
        guard pixels.width.isFinite, pixels.height.isFinite, pixels.width > 0, pixels.height > 0,
            image.width > 0, image.height > 0
        else { return minimumPreviewLimit }
        let fit = min(1, pixels.width / image.width, pixels.height / image.height)
        return pixelLimit(for: max(image.width, image.height), scale: fit)
    }

    static func dimensions(_ properties: [CFString: Any]) -> (width: Int, height: Int)? {
        guard let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
            let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { return nil }
        return (width, height)
    }

    // 只有需要降采样时才传尺寸上限。小图仍由 ImageIO 处理方向，预览档位另行保留。
    static func decodeThumbnail(
        _ source: CGImageSource, at index: Int, width: Int, height: Int, limit: Int
    ) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(
            source, index, kCGImageAuxiliaryDataTypeHDRGainMap)
        if gainMap != nil { options[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToHDR }
        if limit < max(width, height) {
            // HEIF 主图不在首位时，ImageIO 仍用首图尺寸校验上限。只约束请求，不改变主图索引。
            var pixels = limit
            if index != 0 {
                let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                if let size = first.flatMap(dimensions) { pixels = min(pixels, max(size.width, size.height)) }
            }
            options[kCGImageSourceThumbnailMaxPixelSize] = pixels
        }
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }
}

extension MediaFile {
    struct Snapshot {
        let version: MediaItem.PreviewID
        let bytes: Int64
        let type: UTType?
    }

    func snapshot(cloud: CloudState, probe: Probe) throws -> Snapshot {
        let bytes = try probe(url)
        // 扫描时缓存的属性可能已经失效，首次预览用当前可读版本，随后复核同一版本。
        let fresh = try Self.freshResourceValues(
            of: url, forKeys: MediaItem.PreviewID.keys.union([.contentTypeKey]))
        let version = MediaItem.PreviewID(url: url, values: fresh.values, cloud: cloud)
        let values = fresh.values
        guard version.size == nil || version.size == Int(exactly: bytes) else { throw PreviewFailure.unreadable }
        return Snapshot(
            version: version, bytes: bytes,
            type: values.contentType ?? UTType(filenameExtension: url.pathExtension))
    }

    func loadPreview(
        decoder: PhotoDecoder = PhotoDecoder(), maxPixel: Int = MediaFile.previewLimit,
        viewportPixels: CGSize? = nil, owner: ObjectIdentifier? = nil, cloud: CloudState = .local,
        expected: MediaItem.PreviewID? = nil, probe: @escaping Probe = MediaFile.localSize,
        rawUpgrade: Bool = false,
        recheck: @Sendable (URL) -> CloudState = CloudState.readStatus
    ) async throws -> Loaded {
        try Task.checkCancellation()
        let state = await cloud.availability(url, recheck: recheck)
        guard state.readable else {
            throw state == .notDownloaded ? CloudError.notDownloaded : CloudError.unknown
        }
        try Task.checkCancellation()
        let current = try snapshot(cloud: cloud, probe: probe)
        let version = current.version
        var details = Details(bytes: current.bytes, modified: version.modified)
        try Task.checkCancellation()
        if current.type?.conforms(to: .movie) == true {
            let asset = AVURLAsset(url: url)
            let properties = try await Self.movieProperties(asset)
            try Task.checkCancellation()
            if let size = properties.size {
                details.width = Int(exactly: size.width.rounded())
                details.height = Int(exactly: size.height.rounded())
            }
            _ = try version.checking(probe)(url)
            details.duration = properties.duration
            return Loaded(preview: .movie(asset), details: details, pixelLimit: 0)
        }

        // 首张预览可能晚于目录扫描。后续升级只能继续解码这次实际打开的版本。
        details.photoVersion = version
        let metadata = details
        return try await decoder.run(firstPass: viewportPixels != nil, owner: owner) { ceiling in
            // 等待解码期间，文件提供商可能已移除本机副本。
            let verify = (expected ?? version).checking(probe)
            _ = try verify(self.url)
            let result = try self.decodePhoto(
                metadata, maxPixel: min(ceiling, maxPixel), viewportPixels: viewportPixels,
                rawUpgrade: rawUpgrade)
            _ = try verify(self.url)
            return result
        }
    }
}

extension MediaFile {
    typealias Probe = @Sendable (URL) throws -> Int64

    static func freshResourceValues(
        of url: URL, forKeys keys: Set<URLResourceKey>
    ) throws -> (url: URL, values: URLResourceValues) {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (fresh, try fresh.resourceValues(forKeys: keys))
    }

    static func isLocal(_ url: URL, values: URLResourceValues) -> Bool {
        values.volumeIsLocal == true && values.isUbiquitousItem != true
            && !FileManager.default.isUbiquitousItem(at: url)
    }

    // 仅检查当前请求，避免给扫描全目录增加额外的磁盘访问。
    static func localSize(_ url: URL) throws -> Int64 {
        var info = stat()
        guard url.isFileURL,
            url.withUnsafeFileSystemRepresentation({ path in
                guard let path else { return false }
                return lstat(path, &info) == 0
            })
        else { throw PreviewFailure.unreadable }
        return try checkedSize(info)
    }

    static func checkedSize(_ info: stat) throws -> Int64 {
        guard info.st_mode & S_IFMT == S_IFREG else { throw PreviewFailure.unreadable }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else { throw PreviewFailure.dataless }
        return info.st_size
    }
}
