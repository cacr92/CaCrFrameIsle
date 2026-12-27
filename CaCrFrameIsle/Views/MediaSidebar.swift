import AVFoundation
import QuickLookThumbnailing
import SwiftUI

struct MediaSidebar: View {
    @Bindable var browser: BrowserModel
    @State private var videos = ThumbnailQueue(limit: 2)
    let thumbnails: ThumbnailCache

    var body: some View {
        VStack(spacing: 0) {
            FolderSidebar(browser: browser)
            Divider()
            HStack {
                Text(browser.library?.combined == true ? "全部媒体" : "媒体")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(browser.visible.count)").monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            TextField("搜索文件名", text: $browser.query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("filenameSearch")
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            Picker("类型", selection: $browser.kind) {
                Text("全部").tag(nil as MediaKind?)
                ForEach(MediaKind.allCases, id: \.self) { kind in
                    Text(kind.rawValue).tag(Optional(kind))
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            ScrollViewReader { proxy in
                List(
                    browser.visible,
                    selection: Binding(
                        get: { browser.selected?.id }, set: { browser.select($0) }
                    )
                ) { item in
                    let selected = browser.selected?.id == item.id
                    HStack(spacing: 10) {
                        Thumbnail(item: item, videos: videos, cache: thumbnails)
                            .id(item.previewID).id(item.cloudRevision)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(
                                    selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
                            Text(subtitle(for: item))
                                .lineLimit(1).truncationMode(.middle)
                                .font(.caption)
                                .foregroundStyle(
                                    selected
                                        ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.86)
                                        : .secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 9)
                            .fill(selected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
                    )
                    .tag(item.id)
                    .help(item.url.path)
                    .contextMenu {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: browser.selected?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack {
                Text("\((browser.index ?? -1) + 1) / \(browser.visible.count)")
                    .monospacedDigit()
                    .accessibilityIdentifier("position")
                Spacer()
                Button("清除筛选") {
                    browser.clearFilters()
                }
                .buttonStyle(.link)
                .disabled(browser.query.isEmpty && browser.kind == nil)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private func subtitle(for item: MediaItem) -> String {
        let kind = item.kind.rawValue
        let origin = browser.library?.combined == true ? item.folderAccess?.url.lastPathComponent : nil
        let status: String =
            switch item.cloud {
            case .notDownloaded: "iCloud 未下载"
            case .stale: "本地旧版"
            case .unknown: "iCloud 状态未知"
            case .local, .current: kind
            }
        return [status, origin].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 每个窗口的 Quick Look、图片回退和视频取帧各用一个队列，互不占用名额。
actor ThumbnailQueue {
    private let limit: Int

    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    private var active = 0
    private var waiting: [(id: UUID, permit: CheckedContinuation<Bool, Never>)] = []
    var waitingCount: Int { waiting.count }

    func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < limit {
            active += 1
            return true
        }
        let id = UUID()
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { waiting.append((id, $0)) }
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
        if waiting.isEmpty {
            active -= 1
        } else {
            waiting.removeFirst().permit.resume(returning: true)
        }
    }

    func run(_ generate: @Sendable () async -> CGImage?) async -> CGImage? {
        guard await acquire() else { return nil }
        defer { release() }
        guard !Task.isCancelled else { return nil }
        let image = await generate()
        return Task.isCancelled ? nil : image
    }

    private func cancel(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).permit.resume(returning: false)
    }
}

enum VideoThumbnails {
    static func times(duration: Double) -> [CMTime] {
        guard duration.isFinite, duration > 0 else { return [.zero] }
        let time = CMTime(seconds: min(1, duration / 4), preferredTimescale: 600)
        return time > .zero ? [time, .zero] : [.zero]
    }

    // 只检查回退生成的小图。接近全黑时多尝试一个较晚时刻，取不到更亮的帧仍保留原图。
    static func representativeFrame(
        duration: Double, read: (CMTime) async -> CGImage?
    ) async -> CGImage? {
        var pending = times(duration: duration)
        var best: CGImage?
        var brightest = -1
        while !pending.isEmpty {
            guard !Task.isCancelled else { return nil }
            let time = pending.removeFirst()
            guard let image = await read(time) else { continue }
            guard !Task.isCancelled else { return nil }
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
            return await representativeFrame(duration: duration.seconds) { await reader.image(at: $0) }
        } onCancel: {
            asset.cancelLoading()
            Task { await reader.cancel() }
        }
    }

    // 同一生成器的异步提交和取消必须串行，不能将它跨执行器传递。
    private actor FrameReader {
        let generator: AVAssetImageGenerator

        init(asset: AVURLAsset, limit: CGSize) {
            generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = limit
        }

        func image(at time: CMTime) async -> CGImage? {
            guard !Task.isCancelled else { return nil }
            return await withCheckedContinuation { continuation in
                generator.generateCGImageAsynchronously(for: time) { image, _, _ in
                    continuation.resume(returning: image)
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

    @MainActor
    func load(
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
        guard await quickLook.acquire() else { return nil }
        let grant = access ?? MediaFile(url)
        defer { withExtendedLifetime(grant) {} }
        let result = await representation(cloud: cloud, generate: generate, cancel: cancel)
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
                return await photos.run { await localPhotoThumbnail() }
            }
        case .success(nil):
            break
        }
        guard kind == .movie, let videos else { return nil }
        return await videos.run {
            guard await cloud.canRead(url) else { return nil }
            return await VideoThumbnails.frame(url: url, size: size, scale: scale)
        }
    }

    @MainActor private func representation(
        cloud: CloudState,
        generate: @MainActor (QLThumbnailGenerator.Request) async throws -> CGImage?,
        cancel: @escaping @MainActor (QLThumbnailGenerator.Request) -> Void
    ) async -> Result<CGImage?, Error> {
        guard !Task.isCancelled, await cloud.canRead(url) else { return .failure(CancellationError()) }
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

private struct Thumbnail: View {
    let item: MediaItem
    let videos: ThumbnailQueue
    let cache: ThumbnailCache
    @Environment(\.displayScale) private var scale
    @State private var preview: CGImage?

    var body: some View {
        let request = ThumbnailRequest(url: item.url, scale: scale, kind: item.kind)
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
        .frame(width: 54, height: 42)
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: request) {
            guard item.cloud.readable else { return }
            let quickLook = cache.quickLook
            let photos = cache.photos
            let result = await cache.image(for: item, request: request) { [item, videos] in
                await request.load(
                    access: item.folderAccess, cloud: item.cloud, quickLook: quickLook, videos: videos,
                    photos: photos)
            }
            if !Task.isCancelled { preview = result }
        }
    }
}
