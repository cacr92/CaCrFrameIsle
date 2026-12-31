import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 窗口只保留一张相邻 JPEG 的首屏预览。准备期间不排入前台解码队列，也不持有完成后的目录授权。
@MainActor
final class PhotoPrefetch {
    private(set) var target: MediaItem.PreviewID?
    private var targets: Set<MediaItem.PreviewID> = []
    private var ready: [MediaItem.PreviewID: MediaFile.Loaded] = [:]
    private var charged: [MediaItem.PreviewID: Int] = [:]
    private var generation: UInt = 0
    private var busy = false
    private let memory: DecodeMemory

    var hasTarget: Bool { !targets.isEmpty }

    init(memory: DecodeMemory? = nil) {
        self.memory = memory ?? .shared
    }

    func reset() {
        generation &+= 1
        target = nil
        targets.removeAll()
        for key in Array(ready.keys) { release(key) }
    }

    private func release(_ key: MediaItem.PreviewID) {
        ready.removeValue(forKey: key)
        if let cost = charged.removeValue(forKey: key) { memory.release(cost) }
    }

    private func eligible(_ item: MediaItem) -> Bool {
        item.kind == .photo && item.cloud == .local && item.previewID.revision == nil
            && item.previewID.size.map { (1...16 * 1024 * 1024).contains($0) } == true
            && UTType(filenameExtension: item.url.pathExtension) == .jpeg
    }

    func setNeighbors(around index: Int?, in items: [MediaItem]) {
        guard let index, items.indices.contains(index) else {
            targets.removeAll()
            return
        }
        let neighbors = [index - 1, index + 1].filter { items.indices.contains($0) && eligible(items[$0]) }
        targets = Set(neighbors.map { items[$0].previewID })
    }

    func accepts(_ id: MediaItem.PreviewID) -> Bool { targets.contains(id) }

    func turn(from previous: Int?, to next: Int, in items: [MediaItem]) {
        generation &+= 1
        target = nil
        guard items.indices.contains(next) else {
            setNeighbors(around: nil, in: items)
            return
        }
        setNeighbors(around: next, in: items)
        let keep = targets.union([items[next].previewID])
        for key in Array(ready.keys) where !keep.contains(key) { release(key) }
        guard let previous, items.indices.contains(previous), abs(previous - next) == 1,
            items[previous].kind == .photo, items[next].kind == .photo, items[next].cloud == .local
        else { return }
        let position = next + (next - previous)
        guard items.indices.contains(position), eligible(items[position]) else { return }
        target = items[position].previewID
    }

    func prepare(
        _ item: MediaItem, decoder: PhotoDecoder,
        probe: @escaping MediaFile.Probe = MediaFile.localSize
    ) async {
        guard targets.contains(item.previewID), ready[item.previewID] == nil, !busy, !Task.isCancelled else {
            return
        }
        busy = true
        defer { busy = false }
        let ticket = generation
        guard await decoder.idle, ticket == generation, !Task.isCancelled else { return }
        let loaded = try? await MediaFile.preload(item, decoder: decoder, probe: probe)
        guard !Task.isCancelled, ticket == generation, let loaded, case .photo(let image) = loaded.preview,
            max(image.width, image.height) <= MediaFile.minimumPreviewLimit,
            image.height > 0, image.bytesPerRow <= 4 * 1024 * 1024 / image.height
        else { return }
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, cost > 0, memory.reserve(cost) else { return }
        ready[item.previewID] = loaded
        charged[item.previewID] = cost
    }

    func take(_ item: MediaItem, probe: @escaping MediaFile.Probe) async -> MediaFile.Loaded? {
        guard let result = ready[item.previewID], result.details.photoVersion == item.previewID else { return nil }
        release(item.previewID)
        let ticket = generation
        guard await MediaFile.stillLocal(item, probe: probe), !Task.isCancelled, ticket == generation else {
            return nil
        }
        return result
    }
}

extension MediaFile {
    fileprivate static func stillLocal(_ item: MediaItem, probe: @escaping Probe) async -> Bool {
        guard !Task.isCancelled, item.cloud == .local,
            let fresh = try? freshResourceValues(
                of: item.url,
                forKeys: [
                    .volumeIsLocalKey, .isUbiquitousItemKey, .isReadableKey, .contentTypeKey,
                    .ubiquitousItemDownloadingStatusKey,
                ]),
            isLocal(fresh.url, values: fresh.values),
            fresh.values.isReadable == true, fresh.values.contentType == .jpeg,
            fresh.values.ubiquitousItemDownloadingStatus == nil,
            (try? item.previewID.checking(probe)(fresh.url)) != nil
        else { return false }
        return true
    }

    fileprivate static func preload(
        _ item: MediaItem, decoder: PhotoDecoder, probe: @escaping Probe
    ) async throws -> Loaded? {
        let file = MediaFile(item.url)
        defer { withExtendedLifetime((file, item.folderAccess)) {} }
        guard await stillLocal(item, probe: probe), let size = item.previewID.size else { return nil }
        var metadata = Details(bytes: Int64(size), modified: item.previewID.modified)
        metadata.photoVersion = item.previewID
        let prepared = metadata
        try Task.checkCancellation()
        let result = try await decoder.run(firstPass: false) { _ in
            try file.decodePhoto(
                prepared, maxPixel: minimumPreviewLimit, viewportPixels: nil, jpegOnly: true)
        }
        _ = try item.previewID.checking(probe)(file.url)
        return result
    }

    func decodePhoto(
        _ metadata: Details, maxPixel: Int, viewportPixels: CGSize?, jpegOnly: Bool = false,
        rawUpgrade: Bool = false
    ) throws -> Loaded {
        var details = metadata
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw PreviewFailure.unreadable
        }
        let sourceType = (CGImageSourceGetType(source) as String?).flatMap(UTType.init)
        let rawHint = sourceType?.conforms(to: .rawImage) == true
        let needsMagic = sourceType == nil || sourceType == .tiff || rawHint
        if !jpegOnly, rawHint || (needsMagic && RawImage.isRaw(file: url)) {
            let raw = try decodeRawPhoto(
                metadata, maxPixel: maxPixel, viewportPixels: viewportPixels,
                rawUpgrade: rawUpgrade, source: source)
            if let raw { return raw }
        }
        guard CGImageSourceGetCount(source) > 0 else {
            throw PreviewFailure(status: CGImageSourceGetStatus(source))
        }
        try Task.checkCancellation()
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard (0..<CGImageSourceGetCount(source)).contains(index),
            let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let (width, height) = Self.dimensions(info)
        else { throw PreviewFailure(status: CGImageSourceGetStatus(source)) }
        if jpegOnly {
            guard CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                CGImageSourceGetCount(source) == 1, width <= 64_000_000 / height
            else { throw PreviewFailure.undecodable }
        }
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        details.orientation = orientation
        let rotated = (5...8).contains(orientation)
        let (displayWidth, displayHeight) = rotated ? (height, width) : (width, height)
        details.width = displayWidth
        details.height = displayHeight
        let oriented = CGSize(width: displayWidth, height: displayHeight)
        let fitted = viewportPixels.map { Self.fittedPixelLimit(for: oriented, in: $0) } ?? Self.previewLimit
        let limit = max(1, min(maxPixel, fitted))
        try Task.checkCancellation()
        guard let image = Self.decodeThumbnail(source, at: index, width: width, height: height, limit: limit)
        else { throw PreviewFailure(status: CGImageSourceGetStatusAtIndex(source, index)) }
        try Task.checkCancellation()
        if let identifier = CGImageSourceGetType(source) {
            details.imageType = UTType(identifier as String)
        }
        if details.imageType == .gif, orientation == 1, index == 0, GIFPreview.local(url) {
            details.gif = GIFPreview(
                width: width, height: height, count: CGImageSourceGetCount(source), bytes: details.bytes)
        }
        details.readImageProperties(info)
        return Loaded(preview: .photo(image), details: details, pixelLimit: limit)
    }

    private func decodeRawPhoto(
        _ metadata: Details, maxPixel: Int, viewportPixels: CGSize?, rawUpgrade: Bool,
        source: CGImageSource?
    ) throws -> Loaded? {
        try Task.checkCancellation()
        let info = Self.rawInfo(source)
        let orientation = info?[kCGImagePropertyOrientation] as? Int ?? 1
        var (displayWidth, displayHeight) = Self.rawSize(info, orientation: orientation)
        let oriented = CGSize(width: displayWidth, height: displayHeight)
        let fitted =
            displayWidth > 0 && displayHeight > 0
            ? (viewportPixels.map { Self.fittedPixelLimit(for: oriented, in: $0) } ?? Self.previewLimit)
            : Self.previewLimit
        let limit = max(1, min(maxPixel, fitted))
        let embedded = RawImage.embeddedPreview(from: url, limit: limit)
        let rawImage =
            embedded == nil || (rawUpgrade && (embedded?.maxPixel ?? 0) < limit)
            ? RawImage.decodeRaw(from: url, limit: limit, orientation: orientation) : nil
        let picked: (image: CGImage, pixelLimit: Int)
        if let rawImage {
            picked = (rawImage, min(limit, max(rawImage.width, rawImage.height)))
        } else if let embedded {
            picked = (embedded.image, min(limit, embedded.maxPixel))
        } else {
            return nil
        }
        if displayWidth == 0 || displayHeight == 0 {
            displayWidth = picked.image.width
            displayHeight = picked.image.height
        }
        try Task.checkCancellation()
        var details = metadata
        details.orientation = orientation
        details.width = displayWidth
        details.height = displayHeight
        if let sourceType = source.flatMap({ (CGImageSourceGetType($0) as String?).flatMap(UTType.init) }) {
            details.imageType = sourceType
        }
        if let info { details.readImageProperties(info) }
        return Loaded(preview: .photo(picked.image), details: details, pixelLimit: picked.pixelLimit)
    }

    private static func rawInfo(_ source: CGImageSource?) -> [CFString: Any]? {
        guard let source, CGImageSourceGetCount(source) > 0 else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard (0..<CGImageSourceGetCount(source)).contains(index),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            Self.dimensions(properties) != nil
        else { return nil }
        return properties
    }

    private static func rawSize(_ info: [CFString: Any]?, orientation: Int) -> (Int, Int) {
        guard let info, let (width, height) = Self.dimensions(info) else { return (0, 0) }
        let rotated = (5...8).contains(orientation)
        return rotated ? (height, width) : (width, height)
    }
}
