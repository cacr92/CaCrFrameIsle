import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 每个浏览窗口独有，只在内存中保存小图，不持有已完成请求的文件访问对象。
@MainActor
final class ThumbnailCache {
    let quickLook = ThumbnailQueue(limit: 4)
    let photos = ThumbnailQueue(limit: 1)
    let videos = ThumbnailQueue(limit: 2)
    let prefetch: PhotoPrefetch
    let comparison = PhotoComparison()
    let memory: DecodeMemory

    func prefer(_ version: MediaItem.PreviewID?) async {
        for queue in [quickLook, photos, videos] { await queue.prefer(version) }
    }

    func permitsPrefetch() -> Bool {
        if observer == nil { observer = PressureObserver(cache: self) }
        return canStore
    }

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
    private var images: [Key: CGImage] = [:]
    private var order: [Key] = []
    private var bytes = 0
    private let byteLimit: Int
    private var generation: UInt = 0
    private var canStore = true
    private var observer: PressureObserver?
    private var budgetToken: UUID?

    #if DEBUG
        var subscriberCount: Int { pending.values.reduce(0) { $0 + $1.clients.count } }
    #endif

    // 只在第一次请求本地缩略图后监听，避免 SwiftUI 临时创建的空缓存持有事件源。
    private final class PressureObserver {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)

        @MainActor init(cache: ThumbnailCache) {
            source.setEventHandler(
                handler: DispatchWorkItem { [weak cache] in
                    guard let cache, let event = cache.observer?.source.data else { return }
                    cache.handlePressure(event)
                })
            source.activate()
        }

        deinit { source.cancel() }
    }

    func handlePressure(_ event: DispatchSource.MemoryPressureEvent) {
        if event.contains(.warning) || event.contains(.critical) {
            prefetch.reset()
            comparison.close()
        }
        if event.contains(.critical) {
            generation &+= 1
            canStore = false
            clearForBudget()
        } else if event.contains(.normal) {
            canStore = true
        }
    }

    init(byteLimit: Int = 8 * 1024 * 1024, memory: DecodeMemory? = nil) {
        self.byteLimit = byteLimit
        let memory = memory ?? .shared
        self.memory = memory
        prefetch = PhotoPrefetch(memory: memory)
        budgetToken = memory.observe { [weak self] in self?.clearForBudget() }
    }

    deinit {
        guard let token = budgetToken else { return }
        let memory = self.memory
        Task { @MainActor in memory.unregister(token) }
    }

    private func clearForBudget() {
        let released = bytes
        images.removeAll()
        order.removeAll()
        bytes = 0
        memory.release(released)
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
        if observer == nil { observer = PressureObserver(cache: self) }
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
                let ticket = canStore ? generation : nil
                let task = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    let result = await produceThumbnail(request, generate: generate)
                    // 最后一位请求者取消后，迟到的回调不能结束同键的新请求。
                    guard let self, self.pending[key]?.id == client,
                        let flight = pending.removeValue(forKey: key)
                    else { return }
                    let image = Task.isCancelled ? nil : result
                    if let image { store(image, for: key, ticket: ticket) }
                    for waiter in flight.clients.values { waiter.resume(returning: image) }
                }
                pending[key] = Flight(id: client, task: task, clients: [client: continuation])
            }
        } onCancel: {
            Task { @MainActor in self.cancel(client, for: key) }
        }
    }

    private func cancel(_ client: UUID, for key: Key) {
        guard let waiter = pending[key]?.clients.removeValue(forKey: client) else { return }
        if pending[key]?.clients.isEmpty == true {
            pending.removeValue(forKey: key)?.task.cancel()
        }
        waiter.resume(returning: nil)
    }

    private func store(_ image: CGImage, for key: Key, ticket: UInt?) {
        // 压力发生前和压力期间的请求仍交付给订阅者，恢复正常后也不能回填。
        guard ticket == generation else { return }
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, cost > 0, cost <= byteLimit, memory.reserve(cost) else { return }
        while bytes > byteLimit - cost || order.count >= 96 {
            if let old = images.removeValue(forKey: order.removeFirst()) {
                let oldCost = old.bytesPerRow * old.height
                bytes -= oldCost
                memory.release(oldCost)
            }
        }
        images[key] = image
        order.append(key)
        bytes += cost
    }
}

extension ThumbnailRequest {
    // 排队结束后重新读取文件状态。只允许本地普通文件，不能因回退读取离线占位内容。
    private func eligiblePhotoType(probe: MediaFile.Probe) -> UTType? {
        let keys: Set<URLResourceKey> = [
            .volumeIsLocalKey, .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey,
            .isReadableKey, .contentTypeKey, .ubiquitousItemDownloadingStatusKey,
        ]
        guard url.isFileURL,
            let fresh = try? MediaFile.freshResourceValues(of: url, forKeys: keys),
            // 本地文件在沙盒中可能没有云端资源键，同时检查文件管理器和下方的占位标记。
            MediaFile.isLocal(fresh.url, values: fresh.values),
            fresh.values.isRegularFile == true, fresh.values.isSymbolicLink == false,
            fresh.values.ubiquitousItemDownloadingStatus == nil, fresh.values.isReadable == true,
            let type = fresh.values.contentType,
            [UTType.jpeg, .png, .heic, .heif].contains(type) || type.conforms(to: .rawImage)
        else { return nil }
        guard let bytes = try? probe(fresh.url), bytes > 0, bytes <= 64 * 1024 * 1024 else { return nil }
        return type
    }

    func localPhotoThumbnail(probe: MediaFile.Probe = MediaFile.localSize) async -> CGImage? {
        let width = size.width * scale
        let height = size.height * scale
        guard !Task.isCancelled, width.isFinite, height.isFinite, width >= 1, height >= 1,
            let type = eligiblePhotoType(probe: probe), !Task.isCancelled,
            let source = CGImageSourceCreateWithURL(
                url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let identifier = CGImageSourceGetType(source) as String?, let actual = UTType(identifier)
        else { return nil }
        let limit = Int(min(256, max(width, height)).rounded(.up))
        if type.conforms(to: .rawImage) {
            guard actual.conforms(to: .rawImage) else { return nil }
            return Self.embeddedThumbnail(source, limit: limit)
        }
        guard Self.sameImageFamily(type, actual), CGImageSourceGetCount(source) == 1,
            CGImageSourceGetPrimaryImageIndex(source) == 0,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let (columns, rows) = MediaFile.dimensions(info),
            columns <= 64_000_000 / rows, !Task.isCancelled
        else { return nil }
        return MediaFile.decodeThumbnail(source, at: 0, width: columns, height: rows, limit: limit)
    }

    private static func sameImageFamily(_ declared: UTType, _ actual: UTType) -> Bool {
        declared == actual || ([UTType.heic, .heif].contains(declared) && [UTType.heic, .heif].contains(actual))
    }

    // RAW 只取容器已有的小图。没有内嵌图就保留占位，不请求从原始图像生成。
    static func embeddedThumbnail(_ source: CGImageSource, limit: Int) -> CGImage? {
        guard (1...256).contains(limit), !Task.isCancelled, CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: false,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            !Task.isCancelled, max(image.width, image.height) <= limit
        else { return nil }
        return image
    }
}

@MainActor private func produceThumbnail(
    _ request: ThumbnailRequest, generate: @MainActor () async -> CGImage?
) async -> CGImage? {
    var result = await PersistentThumbnailStore.shared.cached(for: request)
    if result == nil { result = await generate() }
    if let result { await PersistentThumbnailStore.shared.store(result, for: request) }
    return result
}
