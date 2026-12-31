import CryptoKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 仅缓存慢速或网络卷上的派生缩略图；缓存条目不是访问授权，读取前仍会核对文件版本。
actor PersistentThumbnailStore {
    static let shared = PersistentThumbnailStore()

    private let directory: URL
    private let byteLimit: Int
    private let cacheable: @Sendable (URL) -> Bool
    private(set) var bytes = 0
    private var order: [String] = []

    init(
        directory: URL? = nil, byteLimit: Int = 64 * 1024 * 1024,
        cacheable: @escaping @Sendable (URL) -> Bool = PersistentThumbnailStore.isSlowVolume
    ) {
        self.directory = directory ?? Self.defaultDirectory()
        self.byteLimit = max(1, byteLimit)
        self.cacheable = cacheable
    }

    static func isSlowVolume(_ url: URL) -> Bool {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey]),
            let local = values.volumeIsLocal
        else { return false }
        return !local
    }

    static func defaultDirectory() -> URL {
        let base =
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "CaCrFrameIsle/Thumbnails", directoryHint: .isDirectory)
    }

    private func key(_ request: ThumbnailRequest) -> String? {
        guard let version = request.version else { return nil }
        var parts: [String] = []
        parts.append(request.url.absoluteString)
        parts.append(String(format: "%.3f", request.scale))
        parts.append(String(format: "%.1f", request.size.width))
        parts.append(String(format: "%.1f", request.size.height))
        parts.append(String(version.size ?? -1))
        parts.append(String(format: "%.3f", version.modified?.timeIntervalSince1970 ?? -1))
        let input = parts.joined(separator: "|")
        return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func cached(for request: ThumbnailRequest) -> CGImage? {
        guard request.version != nil, cacheable(request.url), let key = key(request) else { return nil }
        let file = directory.appending(path: key + ".png")
        guard let data = try? Data(contentsOf: file), data.count <= byteLimit,
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func store(_ image: CGImage, for request: ThumbnailRequest) {
        guard let key = key(request), cacheable(request.url) else { return }
        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), output.length <= byteLimit else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try (output as Data).write(to: directory.appending(path: key + ".png"), options: .atomic)
            bytes += output.length
            order.append(key)
            trim()
        } catch {
            return
        }
    }

    private func trim() {
        while bytes > byteLimit, let old = order.first {
            order.removeFirst()
            let file = directory.appending(path: old + ".png")
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: file)
            bytes = max(0, bytes - size)
        }
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        bytes = 0
        order.removeAll()
    }
}
