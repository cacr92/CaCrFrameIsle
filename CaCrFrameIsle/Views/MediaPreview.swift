import AVKit
import SwiftUI

struct PreviewMessage<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        // 分栏测量最小尺寸时会传入极窄的宽度。提示只使用现有预览区域，不能撑高窗口。
        Color.clear.overlay {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 34))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .padding(.bottom, 5)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                actions.padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
            .padding(16)
        }
    }
}

/// 仅存在于首次加载分支，不参与正式画布、缩放、拍摄信息或高清升级。
private struct PhotoLoading: View {
    let item: MediaItem
    let thumbnails: ThumbnailCache?
    @Environment(\.displayScale) private var scale
    @State private var ready = false

    var body: some View {
        VStack(spacing: 14) {
            if ready, let image = thumbnails?.cachedPhoto(for: item, scale: scale) {
                Image(decorative: image, scale: scale)
                    .resizable().scaledToFit()
                    .frame(maxWidth: 180, maxHeight: 180)
                    .accessibilityHidden(true)
                ProgressView("正在加载图片…").controlSize(.small)
            } else {
                ProgressView().accessibilityLabel("正在加载图片")
            }
        }
        .task {
            guard item.cloud == .local, thumbnails != nil else { return }
            try? await Task.sleep(for: PhotoDecoder.settlingTime)
            if !Task.isCancelled { ready = true }
        }
    }
}

struct MediaPreview: View {
    let item: MediaItem
    let decoder: PhotoDecoder
    @Binding var showInfo: Bool
    var thumbnails: ThumbnailCache?
    var probe: MediaFile.Probe = MediaFile.localSize
    var browser: BrowserModel?
    var origin: String?
    var paging: PhotoPaging?
    var immersive = false
    var fullScreen = false
    var viewingControls: ViewingControls?
    var manualRefreshID: UUID?
    var onSettled: ((FolderWatch.Stamp?) -> Bool)?
    var openCompanion: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var backdrop: [Color] = []
    @State private var file: MediaFile?
    @State private var image: CGImage?
    @State private var tiles: PhotoTileSource?
    @State private var movie = MoviePlayback()
    @State private var details: MediaFile.Details?
    @State private var failure: MediaFile.PreviewFailure?
    @State private var unavailable: MediaFile.CloudError?
    @State private var controls = PhotoControls()
    @State private var showCheckerboard = false
    @State private var loadedLimit = 0
    @Environment(\.displayScale) private var displayScale

    private var decodeOwner: ObjectIdentifier {
        browser.map(ObjectIdentifier.init) ?? ObjectIdentifier(controls)
    }

    private var originalSize: CGSize? {
        guard let width = details?.width, let height = details?.height else { return nil }
        return CGSize(width: width, height: height)
    }

    private var summary: String {
        guard let details = mediaDetails else { return "" }
        return [details.dimensions, details.time, details.size].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private var waitingForWrite: Bool {
        guard let failure, failure != .dataless, onSettled != nil else { return false }
        return failure == .incomplete || item.previewID.size == 0
    }

    private var showTools: Bool { !immersive || viewingControls?.visible != false }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if !item.cloud.readable || unavailable != nil {
                    cloudMessage
                } else if let image {
                    let limit = controls.pixelLimit
                    let playback = controls.playbackID
                    PhotoView(
                        image: image, controls: controls, originalSize: originalSize,
                        paging: paging, version: item.previewID, orientation: details?.orientation ?? 1,
                        initialTurns: browser?.comparison.reference?.turns ?? 0,
                        showCheckerboard: showCheckerboard && details?.hasAlpha == true,
                        fullScreen: fullScreen, tiles: tiles, sync: browser?.comparison.activeSync
                    )
                    .accessibilityLabel(item.name)
                    .accessibilityHint(fullScreen ? "双击或按 F 退出全屏" : "双击或按 F 全屏查看")
                    .modifier(SlideTiming(browser: browser, item: item, ready: limit > 0))
                    .modifier(PhotoDeviation(item: item, image: image, first: browser?.comparison.reference))
                    .task(id: limit) { await upgrade(to: limit) }
                    .task(id: max(limit, loadedLimit), priority: .utility) {
                        guard let browser, browser.thumbnails.prefetch.hasTarget, playback == nil else {
                            return
                        }
                        try? await Task.sleep(for: PhotoDecoder.settlingTime * 2)
                        guard !Task.isCancelled, controls.playbackID == nil,
                            loadedLimit >= controls.pixelLimit
                                || max(details?.width ?? 0, details?.height ?? 0) <= loadedLimit
                        else { return }
                        await browser.prefetchNeighbor(after: item, decoder: decoder)
                    }
                    .task(id: playback) { await playGIF(playback, poster: image) }
                    .task {
                        let sample = await PhotoBackdrop.sample(image)
                        if !Task.isCancelled { backdrop = sample }
                    }
                } else if let instance = movie.instance {
                    MovieStage(movie: movie, controls: viewingControls, immersive: immersive)
                        .id(instance)
                } else if failure != nil || movie.failed {
                    let offline = failure == .dataless
                    PreviewMessage(
                        symbol: offline ? "icloud.and.arrow.down" : "exclamationmark.triangle",
                        title: offline ? "文件尚未下载" : "无法预览\(item.kind.rawValue)",
                        message: (failure ?? .unplayable).rawValue
                    ) {
                        Button("重新尝试", systemImage: "arrow.clockwise", action: retry)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("retryPreview")
                            #if DEBUG && FRAMEISLE_TEST_HOST
                                .background { PreviewRetryMarker() }
                            #endif
                    }
                } else if item.kind == .photo {
                    PhotoLoading(item: item, thumbnails: thumbnails)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            GeometryReader { proxy in
                                let pixels = CGSize(
                                    width: proxy.size.width * displayScale,
                                    height: proxy.size.height * displayScale)
                                // 同版本文件修复后，刷新可能早于旧解码失败。只重启尚未就绪的加载任务。
                                Color.clear.task(id: manualRefreshID) { await load(viewportPixels: pixels) }
                            }
                        }
                } else {
                    ProgressView().accessibilityLabel("正在加载视频")
                        .task(id: manualRefreshID) { await load() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if item.cloud == .stale && (image != nil || movie.instance != nil) {
                Label("本机副本可能尚未同步到最新版本", systemImage: "icloud")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 6)
            }
        }
        .modifier(MovieStudioHost(movie: movie))
        .padding([.top, .horizontal], reservesTools ? 10 : 0)
        .padding(.bottom, reservesTools ? 64 : 0)
        .background {
            if !immersive { PhotoBackdrop(colors: backdrop) }
        }
        .overlay(alignment: .bottom) {
            if let image {
                photoToolbar(image)
                    .onHover { hovering in
                        if immersive { viewingControls?.hovering = hovering }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, immersive ? 16 : 10)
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
            MediaInfoView(
                item: item, details: mediaDetails, origin: origin, trackInfo: movie.trackInfo,
                preview: showInfo ? image : nil, rawSource: showInfo ? file : nil,
                review: browser?.review,
                openCompanion: openCompanion
            )
            .task(id: showInfo ? movie.instance : nil) {
                if showInfo { await movie.loadTrackInfo() }
            }
            .inspectorColumnWidth(min: 215, ideal: 268, max: 340)
        }
        .onChange(of: item.cloudRevision) {
            unavailable = nil
            retry()
        }
        .onChange(of: manualRefreshID) { retry() }
        .task(id: waitingForWrite) {
            guard waitingForWrite, let onSettled else { return }
            let stamp = await FolderWatch.settled(item)
            if !Task.isCancelled && waitingForWrite && onSettled(stamp) { retry() }
        }
        .onChange(of: failure != nil || unavailable != nil) {
            if failure != nil || unavailable != nil { browser?.slideshow.stop(ifShowing: item) }
        }
        .onDisappear {
            browser?.slideshow.stop(ifShowing: item)
            controls.playbackID = nil
            movie.stop()
            tiles = nil
            file = nil
        }
    }

    // 首轮解码仍用最终画布的尺寸。错误和云端提示无需给图片工具栏留空位。
    private var reservesTools: Bool {
        !immersive && item.kind == .photo && item.cloud.readable && unavailable == nil && failure == nil
    }

    private var cloudMessage: some View {
        let unknown = item.cloud == .unknown || unavailable == .unknown
        let next = item.folderAccess == nil ? "重新打开文件" : "刷新文件夹"
        return PreviewMessage(
            symbol: unknown ? "icloud.slash" : "icloud.and.arrow.down",
            title: unknown ? "无法确认 iCloud 下载状态" : "iCloud 文件尚未下载",
            message: unknown ? "请在访达中检查下载状态，稍后再\(next)。" : "请先在访达中下载文件，再\(next)。"
        ) {
            if !showInfo { RevealFileButton(item: item) }
        }
    }

    private var mediaDetails: MediaFile.Details? {
        guard let mpv = movie.mpv, var value = details else { return details }
        if movie.duration > 0 { value.duration = movie.duration }
        if mpv.size.width > 0 {
            value.width = Int(mpv.size.width)
            value.height = Int(mpv.size.height)
        }
        return value
    }

    // 失败时退回加载分支。已显示的图片和正在播放的视频保持原状。
    private func retry() {
        guard failure != nil || movie.failed else { return }
        if movie.failed { movie = MoviePlayback() }
        tiles = nil
        failure = nil
        details = nil
    }

}

extension MediaPreview {
    @ViewBuilder private func photoToolbar(_ image: CGImage) -> some View {
        if let browser, browser.slideshow.page == item.previewID {
            SlideshowControls(slideshow: browser.slideshow)
        } else {
            PhotoTools(
                controls: controls, hasAlpha: details?.hasAlpha == true, showCheckerboard: $showCheckerboard,
                paging: paging, hasGIF: details?.gif != nil && item.cloud == .local,
                comparisonButton: comparisonButton(for: image), browser: browser
            )
        }
    }

    private func comparisonButton(for image: CGImage) -> ComparisonButton? {
        guard let browser, browser.visible.count > 1, browser.comparison.canAdd,
            item.cloud == .local, details?.gif == nil, details?.imageType != .gif
        else { return nil }
        return ComparisonButton(browser: browser, item: item, image: image, controls: controls)
    }

    private func upgrade(to limit: Int) async {
        guard let file, let originalSize, let version = details?.photoVersion, limit > loadedLimit,
            max(originalSize.width, originalSize.height) > CGFloat(loadedLimit)
        else { return }
        do {
            try await Task.sleep(for: PhotoDecoder.settlingTime)
            let result = try await file.loadPreview(
                decoder: decoder, maxPixel: limit, owner: decodeOwner, cloud: item.cloud,
                expected: version, probe: probe, rawUpgrade: true)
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
        guard image == nil, movie.instance == nil, !Task.isCancelled else { return }
        tiles = nil
        let source = MediaFile(item.url)
        do {
            if item.kind == .movie {
                let (input, metadata) = try await MovieSource.probe(item, source: source, checking: probe)
                try Task.checkCancellation()
                details = metadata
                movie.prepare(input, version: item.previewID, browser: browser)
                return
            }
            let limit = await decoder.firstPassLimit(for: item.url)
            let result: MediaFile.Loaded
            if let cached = await thumbnails?.prefetch.take(item, probe: probe) {
                result = cached
            } else {
                result = try await source.loadPreview(
                    decoder: decoder, maxPixel: limit, viewportPixels: viewportPixels, owner: decodeOwner,
                    cloud: item.cloud, probe: probe)
            }
            try Task.checkCancellation()
            details = result.details
            switch result.preview {
            case .photo(let photo):
                loadedLimit = result.pixelLimit
                file = source
                tiles = PhotoTileSource.previewSource(
                    for: source, details: result.details, photo: photo)
                image = photo
            case .movie(let asset):
                movie.prepare(
                    asset, source: source, folder: item.folderAccess, duration: result.details.duration ?? 0,
                    version: item.previewID, browser: browser)
            }
        } catch let error as MediaFile.CloudError {
            if !Task.isCancelled { unavailable = error }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            failure =
                error as? MediaFile.PreviewFailure
                ?? (item.kind == .movie && !(error is CocoaError) ? .unplayable : .unreadable)
        }
    }
}

extension MediaPreview {
    private func playGIF(_ request: UUID?, poster: CGImage) async {
        guard let gif = details?.gif, let version = details?.photoVersion, item.cloud == .local, let file,
            !Task.isCancelled, controls.playbackID == request
        else { return }
        controls.scroll?.replaceFrame(poster)
        guard let request else { return }
        do {
            try await gif.play(item, file: file, expected: version) { frame in
                guard !Task.isCancelled, controls.playbackID == request, self.file === file,
                    let scroll = controls.scroll
                else { return false }
                scroll.replaceFrame(frame)
                return true
            }
        } catch {
            // 解码失败、被替换或取消时不破坏已显示的静态预览。
        }
        guard !Task.isCancelled, controls.playbackID == request, self.file === file else { return }
        controls.scroll?.replaceFrame(poster)
        controls.playbackID = nil
    }
}
