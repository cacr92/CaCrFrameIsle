import AVKit
import SwiftUI

struct MediaPreview: View {
    let item: MediaItem
    let decoder: PhotoDecoder
    @Binding var showInfo: Bool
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
            Divider()
            HStack {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("previewName")
                Spacer()
                if let details {
                    Text(
                        [details.dimensions, details.time, details.size].compactMap { $0 }.joined(
                            separator: "  ·  ")
                    )
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityIdentifier("mediaSummary")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .toolbar {
            if image != nil {
                ToolbarItemGroup {
                    Button("缩小", systemImage: "minus.magnifyingglass") { controls.scroll?.zoom(by: 0.8) }
                        .keyboardShortcut("-")
                        .accessibilityIdentifier("zoomOut")
                    Button("放大", systemImage: "plus.magnifyingglass") { controls.scroll?.zoom(by: 1.25) }
                        .keyboardShortcut("=")
                        .accessibilityIdentifier("zoomIn")
                    Button("适应窗口", systemImage: "arrow.down.right.and.arrow.up.left") { controls.scroll?.fit() }
                        .keyboardShortcut("0")
                        .accessibilityIdentifier("fit")
                    Button("向右旋转", systemImage: "rotate.right") { controls.scroll?.rotate() }
                        .keyboardShortcut("r")
                        .accessibilityIdentifier("rotate")
                    if details?.hasAlpha == true {
                        Toggle("透明区域棋盘格", systemImage: "checkerboard.rectangle", isOn: $showCheckerboard)
                            .toggleStyle(.button)
                            .help("显示或隐藏透明区域的棋盘格")
                            .accessibilityIdentifier("transparencyGrid")
                    }
                }
            }
        }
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
