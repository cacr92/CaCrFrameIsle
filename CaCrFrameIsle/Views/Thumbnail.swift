import AVFoundation
import QuickLookThumbnailing
import SwiftUI

/// 每个窗口的 Quick Look、图片回退和视频取帧各用一个队列，互不占用名额。
actor ThumbnailQueue {
    private let limit: Int

    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    private var active = 0
    private var order: [UUID] = []
    private var cursor = 0
    private struct Waiter {
        let version: MediaItem.PreviewID?
        let permit: CheckedContinuation<Bool, Never>
    }

    private var waiting: [UUID: Waiter] = [:]
    private var latest: [MediaItem.PreviewID: UUID] = [:]
    private var preferred: MediaItem.PreviewID?
    private var servedPreferred = false

    func prefer(_ version: MediaItem.PreviewID?) {
        guard !Task.isCancelled else { return }
        preferred = version
    }

    #if DEBUG
        var waitingCount: Int { waiting.count }
    #endif

    func acquire(for version: MediaItem.PreviewID? = nil) async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < limit {
            active += 1
            return true
        }
        let id = UUID()
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { permit in
                order.append(id)
                waiting[id] = Waiter(version: version, permit: permit)
                if let version { latest[version] = id }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
        if granted && Task.isCancelled {
            release()
            return false
        }
        return granted
    }

    func release() {
        // 连续翻页时，每优先交付一次，下一个空位按原顺序分配，避免其他可见项一直等候。
        if !servedPreferred, let preferred, let id = latest[preferred], let permit = take(id) {
            servedPreferred = !waiting.isEmpty
            permit.resume(returning: true)
            return
        }
        servedPreferred = false
        while cursor < order.count {
            let id = order[cursor]
            cursor += 1
            if let permit = take(id) {
                permit.resume(returning: true)
                return
            }
        }
        active -= 1
    }

    func run(
        for version: MediaItem.PreviewID? = nil, _ generate: @Sendable () async -> CGImage?
    ) async -> CGImage? {
        guard await acquire(for: version) else { return nil }
        defer { release() }
        guard !Task.isCancelled else { return nil }
        let image = await generate()
        return Task.isCancelled ? nil : image
    }

    private func cancel(_ id: UUID) {
        take(id)?.resume(returning: false)
    }

    private func take(_ id: UUID) -> CheckedContinuation<Bool, Never>? {
        guard let waiter = waiting.removeValue(forKey: id) else { return nil }
        if let version = waiter.version, latest[version] == id { latest[version] = nil }
        compactIfNeeded()
        return waiter.permit
    }

    // 单次取消只取走等待者。已消费或取消的标识占到一半时再批量压缩。
    private func compactIfNeeded() {
        if waiting.isEmpty {
            servedPreferred = false
            order.removeAll()
            waiting.removeAll()
            cursor = 0
        } else if order.count >= 64 && waiting.count <= order.count / 2 {
            order = order[cursor...].filter { waiting[$0] != nil }
            cursor = 0
        }
    }
}

enum VideoThumbnails {
    static func times(duration: Double) -> [CMTime] {
        guard duration.isFinite, duration > 0 else { return [.zero] }
        let time = CMTime(seconds: min(1, duration / 4), preferredTimescale: 600)
        return time > .zero ? [time, .zero] : [.zero]
    }

    typealias Sample = (image: CGImage, actual: CMTime)

    // 只检查回退生成的小图。接近全黑时多尝试一个较晚时刻，取不到更亮的帧仍保留原图。
    static func representativeFrame(
        duration: Double, read: (CMTime, CMTime?) async -> Sample?
    ) async -> CGImage? {
        var pending = times(duration: duration)
        var best: CGImage?
        var brightest = -1
        var sampled: [CMTime] = []
        while !pending.isEmpty {
            guard !Task.isCancelled else { return nil }
            let time = pending.removeFirst()
            guard !sampled.contains(time) else { continue }
            // 首次沿用快速取帧，已有暗帧时才缩窄容差。短视频按片长收窄，避免相邻采样重叠。
            let tolerance = best == nil ? nil : CMTime(seconds: min(0.1, duration / 16), preferredTimescale: 600)
            guard let (image, actual) = await read(time, tolerance) else { continue }
            guard !Task.isCancelled else { return nil }
            guard !actual.isNumeric || !sampled.contains(actual) else { continue }
            sampled.append(actual)
            guard let level = brightness(image), level < 8 else { return image }
            if best == nil, duration.isFinite, duration > 0 {
                let later = CMTime(seconds: min(8, duration / 2), preferredTimescale: 600)
                if later > time && later < CMTime(seconds: duration, preferredTimescale: 600) {
                    pending.insert(later, at: 0)
                }
            }
            if level > brightest {
                best = image
                brightest = level
            }
        }
        return Task.isCancelled ? nil : best
    }

    private static func brightness(_ image: CGImage) -> Int? {
        let side = 16
        guard
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let data = context.data
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let samples = UnsafeRawBufferPointer(start: data, count: side * side)
        return withExtendedLifetime(context) { samples.reduce(0) { $0 + Int($1) } / samples.count }
    }

    static func frame(url: URL, size: CGSize, scale: CGFloat) async -> CGImage? {
        let width = size.width * scale
        let height = size.height * scale
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: url)
        let limit = CGSize(width: min(256, width), height: min(256, height))
        let reader = FrameReader(asset: asset, limit: limit)
        return await withTaskCancellationHandler {
            guard !Task.isCancelled, let duration = try? await asset.load(.duration) else { return nil }
            return await representativeFrame(duration: duration.seconds) {
                await reader.image(at: $0, tolerance: $1)
            }
        } onCancel: {
            asset.cancelLoading()
            Task { await reader.cancel() }
        }
    }

    // 同一生成器的异步提交和取消必须串行，不能将它跨执行器传递。
    actor FrameReader {
        let generator: AVAssetImageGenerator

        init(asset: AVURLAsset, limit: CGSize) {
            generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = limit
        }

        func image(at time: CMTime, tolerance: CMTime?) async -> Sample? {
            guard !Task.isCancelled else { return nil }
            if let tolerance {
                generator.requestedTimeToleranceBefore = tolerance
                generator.requestedTimeToleranceAfter = tolerance
            }
            return await withCheckedContinuation { continuation in
                generator.generateCGImageAsynchronously(for: time) { image, actual, _ in
                    continuation.resume(returning: image.map { ($0, actual) })
                }
            }
        }

        func cancel() {
            generator.cancelAllCGImageGeneration()
        }
    }
}

struct ThumbnailRequest: Equatable, Sendable {
    let url: URL
    let scale: CGFloat
    var kind: MediaKind = .photo
    var size = CGSize(width: 80, height: 80)
    var version: MediaItem.PreviewID?

    @MainActor
    func load(
        probe: @escaping MediaFile.Probe = MediaFile.localSize,
        access: MediaFile?,
        cloud: CloudState = .local,
        quickLook: ThumbnailQueue = ThumbnailQueue(limit: 4),
        videos: ThumbnailQueue? = nil,
        photos: ThumbnailQueue? = nil,
        generate: @MainActor (QLThumbnailGenerator.Request) async throws -> CGImage? = { request in
            try await withCheckedThrowingContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: result?.cgImage)
                    }
                }
            }
        },
        cancel: @escaping @MainActor (QLThumbnailGenerator.Request) -> Void = {
            QLThumbnailGenerator.shared.cancel($0)
        }
    ) async -> CGImage? {
        guard await quickLook.acquire(for: version) else { return nil }
        let grant = access ?? MediaFile(url)
        defer { withExtendedLifetime(grant) {} }
        let verify = version?.checking(probe) ?? probe
        let result = await representation(cloud: cloud, probe: verify, generate: generate, cancel: cancel)
        await quickLook.release()
        guard !Task.isCancelled else { return nil }
        switch result {
        case .success(let image?):
            return image
        case .failure(let error):
            guard let failure = error as? QLThumbnailError,
                failure.code == .generationFailed || failure.code == .noCachedThumbnail,
                (error as NSError).underlyingErrors.isEmpty
            else { return nil }
            if kind == .photo, cloud == .local, failure.code == .generationFailed, let photos {
                return await photos.run(for: version) {
                    let image = await localPhotoThumbnail(probe: verify)
                    return await validated(image, probe: verify)
                }
            }
        case .success(nil):
            break
        }
        guard kind == .movie, let videos else { return nil }
        return await videos.run(for: version) {
            guard await cloud.canRead(url, probe: verify) else { return nil }
            if MovieEngine.prefersMPV(url) {
                let result = await MovieStills.shared.sample(url, version: version)
                return await validated(result?.image, probe: verify)
            }
            let image = await VideoThumbnails.frame(url: url, size: size, scale: scale)
            return await validated(image, probe: verify)
        }
    }

    private func validated(_ image: CGImage?, probe: MediaFile.Probe) async -> CGImage? {
        guard let image, !Task.isCancelled else { return nil }
        guard version == nil || (try? probe(url)) != nil else { return nil }
        return image
    }

    @MainActor private func representation(
        cloud: CloudState,
        probe: MediaFile.Probe,
        generate: @MainActor (QLThumbnailGenerator.Request) async throws -> CGImage?,
        cancel: @escaping @MainActor (QLThumbnailGenerator.Request) -> Void
    ) async -> Result<CGImage?, Error> {
        guard !Task.isCancelled, await cloud.canRead(url, probe: probe) else {
            return .failure(CancellationError())
        }
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
        // 生成和取消均在主执行器上提交，Quick Look 异步生成图像。
        let stop: @MainActor @Sendable () -> Void = { cancel(request) }
        do {
            let image = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await generate(request)
            } onCancel: {
                Task { @MainActor in stop() }
            }
            if let image, await validated(image, probe: probe) == nil { return .failure(CancellationError()) }
            return .success(image)
        } catch {
            return .failure(error)
        }
    }
}

struct ThumbnailImage: View {
    let image: CGImage
    let scale: CGFloat

    var body: some View {
        Image(decorative: image, scale: scale)
            .resizable()
            .scaledToFit()
            .padding(2)
    }
}

struct Thumbnail: View {
    let item: MediaItem
    let videos: ThumbnailQueue
    let cache: ThumbnailCache
    let manualRefreshID: UUID?

    private struct Attempt: Equatable {
        let request: ThumbnailRequest
        let retry: UUID?
    }

    @State private var failedRequest: ThumbnailRequest?
    @State private var retry: UUID?
    @Environment(\.displayScale) private var scale
    @State private var preview: CGImage?

    var body: some View {
        let request = ThumbnailRequest(url: item.url, scale: scale, kind: item.kind, version: item.previewID)
        ZStack {
            if let preview {
                ThumbnailImage(image: preview, scale: scale)
            } else if !item.cloud.readable {
                Image(systemName: "icloud").foregroundStyle(.secondary)
            } else {
                Image(systemName: item.kind == .movie ? "film" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 84, height: 54)
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .onChange(of: manualRefreshID) {
            // 只重新提交上次已经失败的本地请求，保留成功图片和进行中的共享任务。
            guard item.cloud == .local, let manualRefreshID, failedRequest == request else { return }
            failedRequest = nil
            retry = manualRefreshID
        }
        .task(id: Attempt(request: request, retry: retry)) {
            failedRequest = nil
            guard item.cloud.readable else { return }
            let quickLook = cache.quickLook
            let photos = cache.photos
            let result = await cache.image(for: item, request: request) { [item, videos] in
                await request.load(
                    access: item.folderAccess, cloud: item.cloud, quickLook: quickLook, videos: videos,
                    photos: photos)
            }
            guard !Task.isCancelled else { return }
            preview = result
            failedRequest = result == nil ? request : nil
        }
    }
}
