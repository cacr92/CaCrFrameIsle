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
    private var entries: [String: Int] = [:]
    private var order: [String] = []
    private var storedBytes = 0
    private var loaded = false

    var bytes: Int {
        loadIfNeeded()
        return storedBytes
    }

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
        loadIfNeeded()
        guard entries[key] != nil else { return nil }
        let file = directory.appending(path: key + ".png")
        guard let data = try? Data(contentsOf: file), data.count == entries[key],
            data.count <= byteLimit,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            remove(key)
            return nil
        }
        touch(key, at: file)
        return image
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
        loadIfNeeded()
        let file = directory.appending(path: key + ".png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try (output as Data).write(to: file, options: .atomic)
        } catch {
            return
        }
        if let previous = entries.removeValue(forKey: key) {
            storedBytes = max(0, storedBytes - previous)
        }
        order.removeAll { $0 == key }
        entries[key] = output.length
        order.append(key)
        storedBytes += output.length
        trim()
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        entries.removeAll()
        order.removeAll()
        storedBytes = 0
        loaded = true
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys))
        else { return }
        var existing = [(key: String, bytes: Int, modified: Date)]()
        for file in files where file.pathExtension.lowercased() == "png" {
            guard let values = try? file.resourceValues(forKeys: keys),
                values.isRegularFile == true,
                let size = values.fileSize, size > 0
            else { continue }
            let key = file.deletingPathExtension().lastPathComponent
            guard !key.isEmpty else { continue }
            existing.append((key, size, values.contentModificationDate ?? .distantPast))
        }
        existing.sort {
            $0.modified == $1.modified ? $0.key < $1.key : $0.modified < $1.modified
        }
        for item in existing {
            entries[item.key] = item.bytes
            order.append(item.key)
            storedBytes += item.bytes
        }
        trim()
    }

    private func touch(_ key: String, at file: URL) {
        order.removeAll { $0 == key }
        order.append(key)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    private func trim() {
        while storedBytes > byteLimit, let oldest = order.first {
            remove(oldest)
        }
    }

    private func remove(_ key: String) {
        if let size = entries.removeValue(forKey: key) {
            storedBytes = max(0, storedBytes - size)
        }
        order.removeAll { $0 == key }
        try? FileManager.default.removeItem(at: directory.appending(path: key + ".png"))
    }
}
