import SwiftUI

struct PhotoTools: View {
    let controls: PhotoControls
    let hasAlpha: Bool
    @Binding var showCheckerboard: Bool
    var paging: PhotoPaging?
    var hasGIF = false
    var comparisonButton: ComparisonButton?
    var browser: BrowserModel?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            Button("缩小", systemImage: "minus") { controls.scroll?.perform(.zoomOut) }
                .keyboardShortcut("-")
                .help("缩小 (− 或 ⌘−)")
                .accessibilityIdentifier("zoomOut")
            scaleMenu
            Button("放大", systemImage: "plus") { controls.scroll?.perform(.zoomIn) }
                .keyboardShortcut("=")
                .help("放大 (+ 或 ⌘=)")
                .accessibilityIdentifier("zoomIn")
            Divider().frame(height: 16)
            Button("适应窗口", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
                controls.scroll?.perform(.fit)
            }
            .keyboardShortcut("0")
            .help("适应窗口 (0 或 ⌘0)")
            .accessibilityIdentifier("fit")
            Button("向右旋转", systemImage: "rotate.right") { controls.scroll?.perform(.rotateRight) }
                .keyboardShortcut("r")
                .help("向右旋转 (R)，向左旋转 (⇧R)")
                .accessibilityIdentifier("rotate")
            if let comparisonButton { comparisonButton }
            if let browser, browser.slideshow.canStart(in: browser) {
                Button("播放幻灯片", systemImage: "play.rectangle") {
                    controls.playbackID = nil
                    browser.slideshow.start(in: browser)
                }
                .accessibilityIdentifier("startSlideshow")
                .help("从当前图片播放幻灯片")
            }
            if hasGIF {
                let playing = controls.playbackID != nil
                Button(playing ? "停止播放" : "播放一次", systemImage: playing ? "stop.fill" : "play.fill") {
                    controls.toggleGIF()
                }
                .help(playing ? "停止播放并返回首帧" : "播放一次 GIF")
                .accessibilityIdentifier("playGIF")
            }
            Toggle(
                "过曝与死黑警示", systemImage: "exclamationmark.triangle",
                isOn: Binding(
                    get: { controls.showClipping },
                    set: {
                        controls.showClipping = $0; controls.scroll?.setAnalysis()
                    }
                )
            )
            .toggleStyle(.button)
            .help("标出过曝与死黑像素")
            .accessibilityIdentifier("exposureClipping")
            Toggle(
                "焦点峰值", systemImage: "sparkles",
                isOn: Binding(
                    get: { controls.showPeaking },
                    set: {
                        controls.showPeaking = $0; controls.scroll?.setAnalysis()
                    }
                )
            )
            .toggleStyle(.button)
            .help("洋红标出高反差边缘")
            .accessibilityIdentifier("focusPeaking")
            if hasAlpha {
                Toggle("透明区域棋盘格", systemImage: "checkerboard.rectangle", isOn: $showCheckerboard)
                    .toggleStyle(.button)
                    .background(Color.accentColor.opacity(showCheckerboard ? 0.24 : 0), in: Circle())
                    .help("显示或隐藏透明区域的棋盘格")
                    .accessibilityIdentifier("transparencyGrid")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ViewingButtonStyle())
        .controlSize(.large)
        .padding(.horizontal, 8)
        .frame(height: 44)
        .viewerGlass()
    }

    private var scaleMenu: some View {
        let scale = Double(controls.scale).formatted(.percent.precision(.fractionLength(0)))
        return Menu {
            Button("适应窗口") { controls.scroll?.perform(.fit) }
            Divider()
            ForEach([25, 50, 100, 200, 400], id: \.self) { percent in
                Button(percent == 100 ? "100%（预览原始像素）" : "\(percent)%") {
                    controls.scroll?.zoom(toPixelScale: CGFloat(percent) / 100)
                }
            }
            if let paging {
                @Bindable var options = paging
                Divider()
                Toggle("翻页保持缩放", isOn: $options.enabled)
                    .help("切换到尺寸和方向相同的相邻图片时，保留缩放比例和查看位置。")
                    .accessibilityIdentifier("keepZoom")
            }
        } label: {
            HStack(spacing: 4) {
                Text(scale).font(.callout.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .frame(minWidth: 58, minHeight: 28)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.regular)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(paging == nil ? "选择预览比例" : "选择预览比例，或设置翻页时保持缩放")
        .accessibilityLabel("预览比例")
        .accessibilityValue(scale)
    }
}

/// 从解码后的预览取少量环境色。背景不持有全尺寸副本，也不参与原图的缩放和旋转。
struct PhotoBackdrop: View {
    let colors: [Color]
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if !reduceTransparency && contrast == .standard && !colors.isEmpty {
            let wash = LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(0.19)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if #available(macOS 26, *) {
                wash.backgroundExtensionEffect()
            } else {
                wash
            }
        }
    }

    nonisolated static func sample(_ image: CGImage) async -> [Color] {
        let rows = 3
        guard !Task.isCancelled,
            let bitmap = CGContext(
                data: nil, width: 1, height: rows, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        bitmap.interpolationQuality = .high
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: rows))
        // 只保留采样色，避免将极小位图拉伸到整窗时出现色块。
        guard !Task.isCancelled, let sample = bitmap.makeImage() else { return [] }
        let pixels = NSBitmapImageRep(cgImage: sample)
        return (0..<rows).compactMap { row in
            pixels.colorAt(x: 0, y: row).map { Color(nsColor: $0) }
        }
    }
}
