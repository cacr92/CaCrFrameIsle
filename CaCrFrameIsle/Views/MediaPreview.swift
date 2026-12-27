import AVKit
import SwiftUI

struct MediaPreview: View {
    let item: MediaItem
    let decoder: PhotoDecoder
    @Binding var showInfo: Bool
    var immersive = false
    var viewingControls: ViewingControls?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var backdrop: CGImage?
    @State private var file: MediaFile?
    @State private var image: CGImage?
    @State private var movie = MoviePlayback()
    @State private var details: MediaFile.Details?
    @State private var failed = false
    @State private var unavailable: MediaFile.CloudError?
    @State private var controls = PhotoControls()
    @State private var showCheckerboard = false
    @State private var loadedLimit = 0
    @Environment(\.displayScale) private var displayScale

    private var originalSize: CGSize? {
        guard let width = details?.width, let height = details?.height else { return nil }
        return CGSize(width: width, height: height)
    }

    private var summary: String {
        guard let details else { return "" }
        return [details.dimensions, details.time, details.size].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private var showTools: Bool { !immersive || viewingControls?.visible != false }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if item.cloud == .unknown || unavailable == .unknown {
                    ContentUnavailableView(
                        "无法确认 iCloud 下载状态", systemImage: "icloud.slash",
                        description: Text(item.folderAccess == nil ? "请稍后重新打开文件。" : "请稍后刷新文件夹。"))
                } else if item.cloud == .notDownloaded || unavailable == .notDownloaded {
                    ContentUnavailableView(
                        "iCloud 文件尚未下载", systemImage: "icloud",
                        description: Text(
                            item.folderAccess == nil
                                ? "请在访达中下载后重新打开文件。" : "请在访达中下载后刷新文件夹。"))
                } else if let image {
                    let limit = controls.pixelLimit
                    PhotoView(
                        image: image, controls: controls, originalSize: originalSize,
                        showCheckerboard: showCheckerboard && details?.hasAlpha == true
                    )
                    .accessibilityLabel(item.name)
                    .task(id: limit) { await upgrade(to: limit) }
                    .task {
                        let sample = await PhotoBackdrop.sample(image)
                        if !Task.isCancelled { backdrop = sample }
                    }
                } else if let player = movie.player {
                    MoviePlayerView(player: player)
                } else if failed || movie.failed {
                    ContentUnavailableView(
                        "无法预览", systemImage: "exclamationmark.triangle",
                        description: Text("请确认文件可读，且格式受系统支持。"))
                } else if item.kind == .photo {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            GeometryReader { proxy in
                                let pixels = CGSize(
                                    width: proxy.size.width * displayScale,
                                    height: proxy.size.height * displayScale)
                                Color.clear.task { await load(viewportPixels: pixels) }
                            }
                        }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if item.cloud == .stale && unavailable == nil {
                Label("本机副本可能不是 iCloud 最新版本", systemImage: "icloud")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }
        }
        .padding(.bottom, !immersive && item.kind == .photo ? 72 : 0)
        .background {
            if let backdrop, !immersive { PhotoBackdrop(sample: backdrop) }
        }
        .overlay(alignment: .bottom) {
            if image != nil {
                PhotoTools(
                    controls: controls, hasAlpha: details?.hasAlpha == true, showCheckerboard: $showCheckerboard
                )
                .onHover { hovering in
                    if immersive { viewingControls?.hovering = hovering }
                }
                .padding(.bottom, 14)
                .opacity(showTools ? 1 : 0)
                .allowsHitTesting(showTools)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showTools)
            }
        }
        // 检查器会为内容建立独立的安全区，无边框时让媒体本身也延伸至窗口顶边。
        .ignoresSafeArea(.container, edges: immersive ? .all : [])
        .environment(\.colorScheme, immersive ? .dark : colorScheme)
        .navigationSubtitle(immersive ? "" : summary)
        .inspector(isPresented: $showInfo) {
            MediaInfoView(item: item, details: details)
                .inspectorColumnWidth(min: 215, ideal: 250, max: 340)
        }
        .task(id: item.cloudRevision) {
            unavailable = nil
            if item.kind == .movie && item.cloud.readable {
                await load()
            }
        }
        .onDisappear {
            movie.stop()
            file = nil
        }
    }

    private func upgrade(to limit: Int) async {
        guard let file, let originalSize, limit > loadedLimit,
            max(originalSize.width, originalSize.height) > CGFloat(loadedLimit)
        else { return }
        do {
            try await Task.sleep(for: PhotoDecoder.settlingTime)
            let result = try await file.loadPreview(decoder: decoder, maxPixel: limit, cloud: item.cloud)
            try Task.checkCancellation()
            guard controls.pixelLimit == limit, self.file === file,
                result.details.width == details?.width, result.details.height == details?.height,
                result.details.bytes == details?.bytes, result.details.modified == details?.modified,
                case .photo(let next) = result.preview, let image
            else { return }
            loadedLimit = limit
            if max(next.width, next.height) > max(image.width, image.height) { self.image = next }
        } catch {
            // 升级失败或已取消时保留可用的预览。
            return
        }
    }

    private func load(viewportPixels: CGSize? = nil) async {
        guard image == nil, movie.player == nil, !Task.isCancelled else { return }
        let source = MediaFile(item.url)
        do {
            let limit = item.kind == .photo ? await decoder.firstPassLimit(for: item.url) : MediaFile.previewLimit
            let result = try await source.loadPreview(
                decoder: decoder, maxPixel: limit, viewportPixels: viewportPixels, cloud: item.cloud)
            try Task.checkCancellation()
            details = result.details
            switch result.preview {
            case .photo(let photo):
                loadedLimit = result.pixelLimit
                file = source
                image = photo
            case .movie(let asset): movie.prepare(asset, source: source, folder: item.folderAccess)
            }
        } catch let error as MediaFile.CloudError {
            if !Task.isCancelled { unavailable = error }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
