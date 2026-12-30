import SwiftUI

/// 只缓存当前播放实例的时间轴小图。切换内核时一并丢弃，不缓存大幅暂停画面。
@MainActor
final class MoviePreviewCache {
    private var frames: [Double: CGImage] = [:]
    private var order: [Double] = []
    private var bytes = 0
    private let capacity = 4 * 1024 * 1024

    func frame(at time: Double) -> CGImage? {
        guard let image = frames[time] else { return nil }
        order.removeAll { $0 == time }
        order.append(time)
        return image
    }

    func insert(_ image: CGImage, at time: Double) {
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, cost > 0, cost <= capacity, time.isFinite, frames[time] == nil else { return }
        while bytes > capacity - cost || order.count >= 24 {
            if let old = frames.removeValue(forKey: order.removeFirst()) {
                bytes -= old.bytesPerRow * old.height
            }
        }
        frames[time] = image
        order.append(time)
        bytes += cost
    }
}

/// 使用 libmpv 空输出取帧，单独的串行队列限制所有窗口合计最多一次兼容格式探测。
/// 封面与时长共用一次读取，最多保留 24 张长边不超过 256 像素的封面，不持有文件授权。
actor MovieStills {
    struct Sample: Sendable {
        let image: CGImage?
        let duration: Double
    }

    static let shared = MovieStills()
    private let queue = DispatchQueue(label: "frameisle.mpv.thumbnails", qos: .utility)
    private let limit = ThumbnailQueue(limit: 1)
    private var cache: [MediaItem.PreviewID: Sample] = [:]
    private var order: [MediaItem.PreviewID] = []

    // 仅有时长的结果仍交给时长缓存，手动刷新必须能重试失败的封面。
    func store(_ result: Sample, for version: MediaItem.PreviewID) {
        guard result.image != nil, cache[version] == nil else { return }
        if order.count >= 24 { cache.removeValue(forKey: order.removeFirst()) }
        order.append(version)
        cache[version] = result
    }

    func sample(_ url: URL, version: MediaItem.PreviewID?, at time: Double? = nil) async -> Sample? {
        guard url.isFileURL, !Task.isCancelled else { return nil }
        let key = time == nil ? version : nil
        if let key, let result = cache[key] { return result }
        guard await limit.acquire() else { return nil }
        if let key, let result = cache[key] {
            await limit.release()
            return result
        }
        let result = await read(url, time: time ?? -1)
        if let result, let key, !Task.isCancelled { store(result, for: key) }
        await limit.release()
        return Task.isCancelled ? nil : result
    }

    private func read(_ url: URL, time: Double) async -> Sample? {
        let cancellation = Progress(totalUnitCount: 1)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    var duration: Double = 0
                    let image = FICopyMovieFrame(url, time, cancellation, &duration)
                    let valid = !cancellation.isCancelled && duration.isFinite && duration > 0
                    continuation.resume(returning: valid ? Sample(image: image, duration: duration) : nil)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }
}

struct MovieSeekFrame: View {
    let input: MovieSource
    let time: Double
    let cache: MoviePreviewCache
    @State private var frame: (time: Double, image: CGImage)?

    var body: some View {
        Color.black
            .overlay {
                if let frame, frame.time == time {
                    Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                }
            }
            .task(id: time) {
                guard !Task.isCancelled else { return }
                if let image = cache.frame(at: time) {
                    frame = (time, image)
                    return
                }
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, input.stillCurrent,
                    (try? MediaFile.localSize(input.file.url)) != nil
                else { return }
                defer { withExtendedLifetime(input) {} }
                let result = await MovieStills.shared.sample(input.file.url, version: nil, at: time)
                guard !Task.isCancelled, let image = result?.image, input.stillCurrent else { return }
                cache.insert(image, at: time)
                frame = (time, image)
            }
    }
}
