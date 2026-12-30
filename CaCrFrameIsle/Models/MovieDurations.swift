import AVFoundation

/// 只为出现过的本机视频读取时长。快速滚动时放弃旧任务，不为列表创建播放器。
@MainActor
final class MovieDurations {
    private let queue = ThumbnailQueue(limit: 2)
    private var cache: [MediaItem.PreviewID: Double] = [:]

    func duration(of item: MediaItem) async -> Double? {
        guard item.kind == .movie, item.cloud == .local, !Task.isCancelled else { return nil }
        if let value = cache[item.previewID] { return value }
        try? await Task.sleep(for: .milliseconds(120))
        guard await queue.acquire() else { return nil }
        let seconds = await Self.read(item)
        await queue.release()
        guard !Task.isCancelled, let seconds, seconds.isFinite, seconds > 0 else { return nil }
        store(seconds, for: item.previewID)
        return seconds
    }

    func store(_ seconds: Double, for version: MediaItem.PreviewID) {
        guard seconds > 0, seconds.isFinite else { return }
        if cache.count >= 1024 { cache.removeAll(keepingCapacity: true) }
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
