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

    private struct Entry {
        let image: CGImage
        let cost: Int
    }

    nonisolated let pixelSize: CGSize
    private let file: MediaFile
    private let expected: MediaItem.PreviewID?
    private let orientation: Int
    private let colorSpace: CGColorSpace
    private let context: CIContext
    private let softwareContext: CIContext
    private let pixelWidth: Int
    private let pixelHeight: Int
    private var image: CIImage?
    private var failed = false
    private var cache: [Key: Entry] = [:]
    private var order: [Key] = []
    private var bytes = 0
    private let budgetToken = UUID()
    private var registered = false

    #if DEBUG
        private(set) var renderedTileCount = 0
        private(set) var cacheHitCount = 0
        var cachedTileCount: Int { cache.count }
        var cachedBytes: Int { bytes }
    #endif

    init(file: MediaFile, expected: MediaItem.PreviewID?, pixelSize: CGSize, orientation: Int = 1) {
        self.file = file
        self.expected = expected
        self.orientation = orientation
        let width = pixelSize.width.isFinite && pixelSize.width > 0 ? Int(pixelSize.width.rounded()) : 0
        let height = pixelSize.height.isFinite && pixelSize.height > 0 ? Int(pixelSize.height.rounded()) : 0
        self.pixelWidth = width
        self.pixelHeight = height
        self.pixelSize = CGSize(width: width, height: height)
        colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context = CIContext(options: [.cacheIntermediates: false])
        softwareContext = CIContext(options: [.useSoftwareRenderer: true])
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

    /// 返回按显示方向转正后的原始像素瓦片。出界、文件变化或解码失败时返回 nil，由调用方保留预览。
    func tile(column: Int, row: Int) async -> CGImage? {
        guard !Task.isCancelled, pixelWidth > 0, pixelHeight > 0, column >= 0, row >= 0 else { return nil }
        await registerBudget()
        let key = Key(column: column, row: row)
        if let hit = cache[key] {
            order.removeAll { $0 == key }
            order.append(key)
            #if DEBUG
                cacheHitCount += 1
            #endif
            return hit.image
        }
        guard let tile = render(key) else { return nil }
        await store(tile, for: key)
        #if DEBUG
            renderedTileCount += 1
        #endif
        return tile
    }

    private func registerBudget() async {
        guard !registered else { return }
        registered = true
        let token = budgetToken
        await DecodeMemory.shared.observe(token: token) { [weak self] in
            guard let self else { return }
            Task { await self.clearCache() }
        }
    }

    func clearCache() async {
        let released = bytes
        guard released > 0 || !cache.isEmpty else { return }
        cache.removeAll()
        order.removeAll()
        bytes = 0
        await DecodeMemory.shared.release(released)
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
        return context.createCGImage(image, from: clipped, format: .RGBA8, colorSpace: colorSpace)
            ?? softwareContext.createCGImage(image, from: clipped, format: .RGBA8, colorSpace: colorSpace)
    }

    private func store(_ image: CGImage, for key: Key) async {
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, cost > 0, cost <= Self.byteLimit,
            await DecodeMemory.shared.reserve(cost)
        else { return }
        while bytes > Self.byteLimit - cost || order.count >= 128 {
            guard !order.isEmpty else { break }
            let old = order.removeFirst()
            if let entry = cache.removeValue(forKey: old) {
                bytes -= entry.cost
                await DecodeMemory.shared.release(entry.cost)
            }
        }
        cache[key] = Entry(image: image, cost: cost)
        order.append(key)
        bytes += cost
    }
}
