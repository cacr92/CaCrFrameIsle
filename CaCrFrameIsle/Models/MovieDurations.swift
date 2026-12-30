import AVFoundation

/// 只为出现过的本机视频读取时长。快速滚动时放弃旧任务，不为列表创建播放器。
@MainActor
final class MovieDurations {
    private let queue = ThumbnailQueue(limit: 2)
    private var cache: [MediaItem.PreviewID: Double] = [:]
    private var order: [MediaItem.PreviewID] = []
    private var oldest = 0
    private struct Pending {
        let task: Task<Double?, Never>
        var clients: Set<UUID>
    }
    private var pending: [MediaItem.PreviewID: Pending] = [:]
    private let probe: @Sendable (MediaItem) async -> Double?

    init(probe: @escaping @Sendable (MediaItem) async -> Double? = MovieDurations.read) {
        self.probe = probe
    }

    func duration(of item: MediaItem) async -> Double? {
        guard item.kind == .movie, item.cloud == .local, !Task.isCancelled else { return nil }
        let version = item.previewID
        if let value = cache[version] { return value }
        let client = UUID()
        let task: Task<Double?, Never>
        if let active = pending[version] {
            pending[version]?.clients.insert(client)
            task = active.task
        } else {
            task = Task { await load(item) }
            pending[version] = Pending(task: task, clients: [client])
        }
        return await withTaskCancellationHandler {
            let result = await task.value
            release(client, for: version)
            return Task.isCancelled ? nil : result
        } onCancel: {
            Task { @MainActor in self.release(client, for: version) }
        }
    }

    private func release(_ client: UUID, for version: MediaItem.PreviewID) {
        guard pending[version]?.clients.remove(client) != nil else { return }
        if pending[version]?.clients.isEmpty == true {
            pending.removeValue(forKey: version)?.task.cancel()
        }
    }

    private func load(_ item: MediaItem) async -> Double? {
        try? await Task.sleep(for: .milliseconds(120))
        guard await queue.acquire() else { return nil }
        let seconds: Double?
        if let known = cache[item.previewID] {
            seconds = known
        } else {
            seconds = await probe(item)
        }
        await queue.release()
        if let known = cache[item.previewID] { return known }
        guard !Task.isCancelled, let seconds, seconds.isFinite, seconds > 0 else { return nil }
        store(seconds, for: item.previewID)
        return seconds
    }

    func store(_ seconds: Double, for version: MediaItem.PreviewID) {
        guard seconds > 0, seconds.isFinite else { return }
        // 逐项淘汰，越过容量边界时仍可复用最近一屏的结果。
        if cache[version] == nil {
            if order.count == 1024 {
                cache.removeValue(forKey: order[oldest])
                order[oldest] = version
                oldest = (oldest + 1) % order.count
            } else {
                order.append(version)
            }
        }
        cache[version] = seconds
    }

    private nonisolated static func read(_ item: MediaItem) async -> Double? {
        let access = item.folderAccess ?? MediaFile(item.url)
        defer { withExtendedLifetime(access) {} }
        let probe = item.previewID.checking(MediaFile.localSize)
        guard await item.cloud.canRead(item.url, probe: probe) else { return nil }
        if MovieEngine.prefersMPV(item.url) {
            let result = await MovieStills.shared.sample(item.url, version: item.previewID)
            return (try? probe(item.url)) != nil ? result?.duration : nil
        }
        let asset = AVURLAsset(url: item.url)
        return await withTaskCancellationHandler {
            guard !Task.isCancelled, let duration = try? await asset.load(.duration),
                (try? probe(item.url)) != nil
            else { return nil }
            return duration.seconds
        } onCancel: {
            asset.cancelLoading()
        }
    }
}
