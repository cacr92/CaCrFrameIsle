import CoreGraphics
import Foundation

/// 每个侧栏独有，只在内存中保存小图，不持有已完成请求的文件访问对象。
@MainActor
final class ThumbnailCache {
    let quickLook = ThumbnailQueue(limit: 4)

    private struct Key: Hashable {
        let source: MediaItem.PreviewID
        let kind: MediaKind
        let scale: CGFloat
        let width: CGFloat
        let height: CGFloat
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

    func image(
        for item: MediaItem, request: ThumbnailRequest,
        generate: @escaping @MainActor () async -> CGImage?
    ) async -> CGImage? {
        guard !Task.isCancelled, item.cloud.readable, request.url == item.url else { return nil }
        // 云端项目每次都要重新确认下载状态。
        guard item.cloud == .local else { return await generate() }
        let key = Key(
            source: item.previewID, kind: request.kind, scale: request.scale,
            width: request.size.width, height: request.size.height)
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
