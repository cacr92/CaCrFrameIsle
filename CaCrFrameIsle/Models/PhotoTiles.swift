import CoreGraphics
import CoreImage
import Foundation

/// 按需从原文件渲染 1024 像素瓦片。只在源图比预览档位更大时使用；不持有目录以外的授权。
actor PhotoTileSource {
    static let tileSize = 1024
    static let byteLimit = 128 * 1024 * 1024

    private struct Key: Hashable {
        let column: Int
        let row: Int
    }

    nonisolated let pixelSize: CGSize
    private let file: MediaFile
    private let expected: MediaItem.PreviewID?
    private let orientation: Int
    private var displaySpace: CGColorSpace = PhotoDisplayColor.linearSRGB
    private var extendedOutput = false
    private let pixelWidth: Int
    private let pixelHeight: Int
    private var image: CIImage?
    private var failed = false
    private var cache: [Key: CachedPixels] = [:]
    private var pending: [Key: Task<CachedPixels?, Never>] = [:]
    private var generation: UInt = 0
    private var order: [Key] = []
    private var bytes = 0
    private let memory: DecodeMemory?
    private var subscription: DecodeMemory.Subscription?

    #if DEBUG
        private(set) var renderedTileCount = 0
        private(set) var cacheHitCount = 0
        var cachedTileCount: Int { cache.count }
        var cachedBytes: Int { bytes }
        var pendingCount: Int { pending.count }

        func tile(column: Int, row: Int) async -> CGImage? {
            await displayTile(column: column, row: row)?.image
        }
    #endif

    init(
        file: MediaFile, expected: MediaItem.PreviewID?, pixelSize: CGSize, orientation: Int = 1,
        memory: DecodeMemory? = nil
    ) {
        self.memory = memory
        self.file = file
        self.expected = expected
        self.orientation = orientation
        let width = pixelSize.width.isFinite && pixelSize.width > 0 ? Int(pixelSize.width.rounded()) : 0
        let height = pixelSize.height.isFinite && pixelSize.height > 0 ? Int(pixelSize.height.rounded()) : 0
        self.pixelWidth = width
        self.pixelHeight = height
        self.pixelSize = CGSize(width: width, height: height)
    }

    nonisolated static func previewSource(
        for source: MediaFile, details: MediaFile.Details, photo: CGImage
    ) -> PhotoTileSource? {
        guard let width = details.width, let height = details.height,
            max(width, height) > MediaFile.previewLimit,
            max(width, height) > max(photo.width, photo.height),
            let version = details.photoVersion
        else { return nil }
        return PhotoTileSource(
            file: source, expected: version, pixelSize: CGSize(width: width, height: height),
            orientation: details.orientation)
    }

    /// 视口与缓存持有同一份像素，避免驱逐缓存时提前归还正在显示的额度。
    func displayTile(column: Int, row: Int) async -> CachedPixels? {
        guard !Task.isCancelled, column >= 0, row >= 0,
            pixelWidth > 0, pixelHeight > 0,
            column <= (pixelWidth - 1) / Self.tileSize, row <= (pixelHeight - 1) / Self.tileSize
        else { return nil }
        let ticket = generation
        if subscription == nil {
            let token = await DecodeMemory.Subscription(memory) { [weak self] in
                Task { await self?.clearCache() }
            }
            if subscription == nil { subscription = token }
        }
        guard !Task.isCancelled, generation == ticket else { return nil }
        let key = Key(column: column, row: row)
        if let hit = cache[key] {
            order.removeAll { $0 == key }
            order.append(key)
            #if DEBUG
                cacheHitCount += 1
            #endif
            return hit
        }
        guard let request = tileRequest(for: key) else { return nil }
        let result = await request.value
        guard generation == ticket else { return nil }
        if pending[key] == request { pending[key] = nil }
        guard !Task.isCancelled, let result else { return nil }
        if let hit = cache[key] { return hit }
        store(result, for: key)
        return result
    }

    private func tileRequest(for key: Key) -> Task<CachedPixels?, Never>? {
        if let existing = pending[key] { return existing }
        guard let tile = render(key) else { return nil }
        #if DEBUG
            renderedTileCount += 1
        #endif
        let request = Task<CachedPixels?, Never> { @MainActor [memory] in
            guard !Task.isCancelled else { return nil }
            return CachedPixels(tile, limit: Self.byteLimit, memory: memory)
        }
        pending[key] = request
        return request
    }

    func clearCache() {
        generation &+= 1
        for request in pending.values { request.cancel() }
        pending.removeAll()
        cache.removeAll()
        order.removeAll()
        bytes = 0
    }

    private func prepare() -> CIImage? {
        if let image { return image }
        if failed { return nil }
        if let expected {
            guard file.url == expected.url, (try? expected.checking(MediaFile.localSize)(file.url)) != nil else {
                failed = true
                return nil
            }
        }
        let loaded =
            RawImage.isRaw(file: file.url)
            ? RawImage.nativeImage(from: file.url, orientation: orientation)
            : CIImage(contentsOf: file.url, options: [.applyOrientationProperty: true])
        guard let loaded else {
            failed = true
            return nil
        }
        let extent = loaded.extent.integral
        guard extent.width.isFinite, extent.height.isFinite, extent.width > 0, extent.height > 0 else {
            failed = true
            return nil
        }
        displaySpace = PhotoDisplayColor.outputSpace(for: loaded.colorSpace)
        extendedOutput = PhotoDisplayColor.isHDR(loaded.colorSpace)
        var normalized = loaded.transformed(
            by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let size = normalized.extent.size
        if abs(size.width - pixelSize.width) > 0.5 || abs(size.height - pixelSize.height) > 0.5 {
            normalized = normalized.transformed(
                by: CGAffineTransform(
                    scaleX: pixelSize.width / size.width, y: pixelSize.height / size.height))
        }
        image = normalized
        return normalized
    }

    private func render(_ key: Key) -> CGImage? {
        guard !Task.isCancelled, let image = prepare() else { return nil }
        let originX = key.column * Self.tileSize
        let top = key.row * Self.tileSize
        guard originX < pixelWidth, top < pixelHeight else { return nil }
        let width = min(Self.tileSize, pixelWidth - originX)
        let height = min(Self.tileSize, pixelHeight - top)
        let rect = CGRect(
            x: CGFloat(originX), y: CGFloat(pixelHeight - top - height),
            width: CGFloat(width), height: CGFloat(height))
        let clipped = rect.intersection(image.extent)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
        return PhotoDisplayColor.render(
            image, from: clipped, colorSpace: displaySpace, extended: extendedOutput)
    }

    private func store(_ pixels: CachedPixels, for key: Key) {
        let cost = pixels.cost
        while bytes > Self.byteLimit - cost || order.count >= 128 {
            guard !order.isEmpty else { break }
            let old = order.removeFirst()
            if let entry = cache.removeValue(forKey: old) {
                bytes -= entry.cost
            }
        }
        cache[key] = pixels
        order.append(key)
        bytes += cost
    }
}
