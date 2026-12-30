import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 小型本地 GIF 的一次播放。只保存尺寸与预算，点播时才读取压缩数据。
struct GIFPreview: Sendable {
    let width: Int
    let height: Int
    let count: Int
    let bytes: Int64

    init?(width: Int, height: Int, count: Int, bytes: Int64) {
        let edge = 1...MediaFile.minimumPreviewLimit
        guard edge.contains(width), edge.contains(height), (2...120).contains(count),
            bytes > 0, bytes <= 16 * 1024 * 1024, width * height * count <= 64_000_000
        else { return nil }
        self.width = width
        self.height = height
        self.count = count
        self.bytes = bytes
    }

    static func local(_ url: URL) -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try? fresh.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
        return values?.volumeIsLocal == true && values?.isUbiquitousItem != true
            && !FileManager.default.isUbiquitousItem(at: fresh)
    }

    static func delay(_ seconds: Double?) -> Duration {
        // GIF 的帧间隔以百分之一秒计。将 0 和 1 个计时单位按常用播放器的默认帧率处理。
        guard let seconds, seconds.isFinite, seconds >= 0.011 else { return .milliseconds(100) }
        return .seconds(min(10, max(0.02, seconds)))
    }

    static func frameDelay(_ info: [CFString: Any]) -> Duration {
        let timing = info[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return delay(
            timing?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? timing?[kCGImagePropertyGIFDelayTime] as? Double)
    }

    private func source(for item: MediaItem, expected: MediaItem.PreviewID) throws -> CGImageSource {
        let url = item.url
        let verify = expected.checking(MediaFile.localSize)
        guard item.kind == .photo, item.cloud == .local, try verify(url) == bytes, Self.local(url) else {
            throw MediaFile.PreviewFailure.unreadable
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Int(bytes) + 1), data.count == bytes,
            try verify(url) == bytes,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.gif.identifier,
            CGImageSourceGetCount(source) == count, CGImageSourceGetStatus(source) == .statusComplete
        else { throw MediaFile.PreviewFailure.undecodable }
        return source
    }

    func play(
        _ item: MediaItem, file: MediaFile, expected: MediaItem.PreviewID,
        present: @MainActor @Sendable (CGImage) -> Bool
    ) async throws {
        defer { withExtendedLifetime((file, item.folderAccess)) {} }
        try Task.checkCancellation()
        guard file.url == item.url else { throw MediaFile.PreviewFailure.unreadable }
        let source = try source(for: item, expected: expected)
        for index in 0..<count {
            try Task.checkCancellation()
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                let size = MediaFile.dimensions(info), size.width == width, size.height == height
            else { throw MediaFile.PreviewFailure.undecodable }
            let duration = Self.frameDelay(info)
            // 第一帧已经由静态预览显示，不建立整段帧数组或预读队列。
            if index > 0 {
                let frame = try autoreleasepool { try decode(source, index: index) }
                try Task.checkCancellation()
                guard await present(frame) else { return }
            }
            try await Task.sleep(for: duration)
        }
    }

    private func decode(_ source: CGImageSource, index: Int) throws -> CGImage {
        defer { CGImageSourceRemoveCacheAtIndex(source, index) }
        guard
            let frame = CGImageSourceCreateImageAtIndex(
                source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            frame.width == width, frame.height == height,
            CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
        else { throw MediaFile.PreviewFailure.undecodable }
        return frame
    }
}
