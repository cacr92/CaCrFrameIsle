import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 每个浏览窗口独有，只在内存中保存小图，不持有已完成请求的文件访问对象。
@MainActor
final class ThumbnailCache {
    let quickLook = ThumbnailQueue(limit: 4)
    let photos = ThumbnailQueue(limit: 1)

    private struct Key: Hashable {
        let source: MediaItem.PreviewID
        let kind: MediaKind
        let scale: CGFloat
        let width: CGFloat
        let height: CGFloat

        init(_ item: MediaItem, _ request: ThumbnailRequest) {
            source = item.previewID
            kind = request.kind
            scale = request.scale
            width = request.size.width
            height = request.size.height
        }
    }

    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var clients: [UUID: CheckedContinuation<CGImage?, Never>]
    }

    private var pending: [Key: Flight] = [:]
    var subscriberCount: Int { pending.values.reduce(0) { $0 + $1.clients.count } }
    private var images: [Key: CGImage] = [:]
    private var order: [Key] = []
    private var bytes = 0
    private let byteLimit: Int

    init(byteLimit: Int = 8 * 1024 * 1024) {
        self.byteLimit = byteLimit
    }

    /// 预览只借用已有小图，不改变淘汰顺序，不触发生成或访问云端文件。
    func cachedPhoto(for item: MediaItem, scale: CGFloat) -> CGImage? {
        guard item.kind == .photo, item.cloud == .local else { return nil }
        return images[Key(item, ThumbnailRequest(url: item.url, scale: scale))]
    }

    func image(
        for item: MediaItem, request: ThumbnailRequest,
        generate: @escaping @MainActor () async -> CGImage?
    ) async -> CGImage? {
        guard !Task.isCancelled, item.cloud.readable, request.url == item.url else { return nil }
        // 云端项目每次都要重新确认下载状态。
        guard item.cloud == .local else { return await generate() }
        let key = Key(item, request)
        if let image = images[key] {
            order.removeAll { $0 == key }
            order.append(key)
            return image
        }
        let client = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if pending[key] != nil {
                    pending[key]?.clients[client] = continuation
                    return
                }
                let task = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    let result = await generate()
                    // 最后一位请求者取消后，迟到的回调不能结束同键的新请求。
                    guard let self, self.pending[key]?.id == client,
                        let flight = pending.removeValue(forKey: key)
                    else { return }
                    let image = Task.isCancelled ? nil : result
                    if let image { store(image, for: key) }
                    for waiter in flight.clients.values { waiter.resume(returning: image) }
                }
                pending[key] = Flight(id: client, task: task, clients: [client: continuation])
            }
        } onCancel: {
            Task { @MainActor in
                guard let waiter = self.pending[key]?.clients.removeValue(forKey: client) else { return }
                if self.pending[key]?.clients.isEmpty == true {
                    self.pending.removeValue(forKey: key)?.task.cancel()
                }
                waiter.resume(returning: nil)
            }
        }
    }

    private func store(_ image: CGImage, for key: Key) {
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, cost > 0, cost <= byteLimit else { return }
        while bytes > byteLimit - cost || order.count >= 96 {
            if let old = images.removeValue(forKey: order.removeFirst()) {
                bytes -= old.bytesPerRow * old.height
            }
        }
        images[key] = image
        order.append(key)
        bytes += cost
    }
}

extension ThumbnailRequest {
    // 排队结束后重新读取文件状态。只允许本地普通文件，不能因回退读取离线占位内容。
    private func eligiblePhotoType() -> UTType? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [
            .volumeIsLocalKey, .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey,
            .isReadableKey, .contentTypeKey, .ubiquitousItemDownloadingStatusKey,
        ]
        guard fresh.isFileURL, let values = try? fresh.resourceValues(forKeys: keys),
            values.volumeIsLocal == true, values.isRegularFile == true, values.isSymbolicLink == false,
            // 本地文件在沙盒中可能没有云端资源键，同时检查文件管理器和下方的占位标记。
            values.isUbiquitousItem != true, values.ubiquitousItemDownloadingStatus == nil,
            !FileManager.default.isUbiquitousItem(at: fresh), values.isReadable == true,
            let type = values.contentType, [UTType.jpeg, .png, .heic].contains(type)
        else { return nil }
        var metadata = stat()
        let available = fresh.withUnsafeFileSystemRepresentation { path in
            guard let path, lstat(path, &metadata) == 0 else { return false }
            return metadata.st_mode & S_IFMT == S_IFREG && metadata.st_flags & UInt32(SF_DATALESS) == 0
        }
        guard available, metadata.st_size > 0, metadata.st_size <= 64 * 1024 * 1024 else { return nil }
        return type
    }

    func localPhotoThumbnail() async -> CGImage? {
        let width = size.width * scale
        let height = size.height * scale
        guard !Task.isCancelled, width.isFinite, height.isFinite, width >= 1, height >= 1,
            let type = eligiblePhotoType(), !Task.isCancelled,
            let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == type.identifier,
            CGImageSourceGetCount(source) == 1, CGImageSourceGetPrimaryImageIndex(source) == 0,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let columns = info[kCGImagePropertyPixelWidth] as? Int, columns > 0,
            let rows = info[kCGImagePropertyPixelHeight] as? Int, rows > 0,
            columns <= 64_000_000 / rows, !Task.isCancelled
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(min(256, max(width, height)).rounded(.up)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
