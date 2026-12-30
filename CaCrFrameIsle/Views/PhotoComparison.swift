import SwiftUI

extension BrowserModel {
    var comparison: PhotoComparison { thumbnails.comparison }
}

/// 只保留固定侧的像素、版本和显示方向，不持有原文件或目录的安全作用域访问。
@MainActor @Observable
final class PhotoComparison {
    struct Reference {
        let version: MediaItem.PreviewID
        let image: CGImage
        let turns: Int
    }

    private(set) var reference: Reference?
    private var generation: UInt = 0

    func close() {
        generation &+= 1
        reference = nil
    }

    func validate(_ visible: [MediaItem]) {
        generation &+= 1
        if let reference, !visible.contains(where: { $0.previewID == reference.version }) { close() }
    }

    func pin(_ item: MediaItem, image: CGImage, turns: Int, in browser: BrowserModel) async {
        guard reference == nil, browser.comparison === self, browser.selected?.previewID == item.previewID,
            item.kind == .photo, item.cloud == .local, let index = browser.index, browser.slideshow.page == nil,
            browser.filterTask == nil, browser.request == nil, !Task.isCancelled
        else { return }
        let ticket = generation
        func eligible(_ item: MediaItem) -> Bool { item.kind == .photo && item.cloud == .local }
        guard
            let next = browser.visible.dropFirst(index + 1).first(where: eligible)
                ?? browser.visible.prefix(index).last(where: eligible)
        else {
            browser.reportError("无法对比图片", message: "请在当前列表中保留至少两张本地图片。")
            return
        }
        guard browser.thumbnails.permitsPrefetch(), let snapshot = await Self.snapshot(image) else {
            if !Task.isCancelled, generation == ticket, browser.selected?.previewID == item.previewID {
                browser.reportError("无法固定图片", message: "可用内存不足，请稍后再试。")
            }
            return
        }
        guard !Task.isCancelled, ticket == generation, reference == nil,
            browser.selected?.previewID == item.previewID, browser.filterTask == nil, browser.request == nil,
            browser.slideshow.page == nil
        else { return }
        reference = Reference(version: item.previewID, image: snapshot, turns: turns)
        browser.select(next.id)
    }

    nonisolated static func snapshot(_ image: CGImage) async -> CGImage? {
        let side = max(image.width, image.height)
        let budget = 16 * 1024 * 1024
        guard !Task.isCancelled, image.width > 0, image.height > 0 else { return nil }
        if side <= 2048, image.bytesPerRow <= budget / image.height { return image }
        let ratio = min(1, 2048 / CGFloat(side))
        let width = max(1, Int(CGFloat(image.width) * ratio))
        let height = max(1, Int(CGFloat(image.height) * ratio))
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Task.isCancelled ? nil : context.makeImage()
    }
}

struct ComparisonButton: View {
    let browser: BrowserModel
    let item: MediaItem
    let image: CGImage
    let controls: PhotoControls
    @State private var pinning = false

    var body: some View {
        Button("固定图片对比", systemImage: "rectangle.split.2x1") { pinning = true }
            .accessibilityIdentifier("comparePhotos")
            .help("固定当前图片，与另一张本地图片对比")
            .disabled(pinning)
            .task(id: pinning) {
                guard pinning else { return }
                await browser.comparison.pin(item, image: image, turns: controls.scroll?.turns ?? 0, in: browser)
                pinning = false
            }
    }
}

struct ComparisonLayout<Content: View>: View {
    let browser: BrowserModel
    let item: MediaItem
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { area in
            let stacked = area.size.width < 720
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let reference = browser.comparison.reference
            layout {
                if let reference {
                    ReferencePane(reference: reference, comparison: browser.comparison)
                        .frame(
                            width: stacked ? nil : area.size.width / 2,
                            height: stacked ? area.size.height / 2 : nil)
                    Divider()
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // 普通预览自身已有 10 点顶边距，补齐参考侧的标题高度，保持两张画布对齐。
                    .padding(.top, reference != nil && !browser.immersive ? 34 : 0)
                    .overlay(alignment: .topLeading) {
                        if reference != nil && !browser.immersive {
                            HStack(spacing: 8) {
                                Image(systemName: "photo").foregroundStyle(.secondary)
                                Text(item.name).font(.callout.weight(.semibold))
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.horizontal, 16).frame(height: 44).allowsHitTesting(false)
                        }
                    }
            }
        }
        .padding(.top, browser.immersive && browser.comparison.reference != nil ? 64 : 0)
        .onDisappear { browser.comparison.close() }
    }
}

private struct ReferencePane: View {
    let reference: PhotoComparison.Reference
    let comparison: PhotoComparison
    @State private var controls = PhotoControls()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill").foregroundStyle(Color.accentColor)
                Text(reference.version.url.lastPathComponent).font(.callout.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button("退出对比", systemImage: "xmark.circle.fill") { comparison.close() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.large)
                    .accessibilityIdentifier("endComparison").help("退出对比")
            }
            .padding(.horizontal, 16).frame(height: 44)
            PhotoView(image: reference.image, controls: controls, originalSize: nil, initialTurns: reference.turns)
                .accessibilityLabel("参考图，" + reference.version.url.lastPathComponent)
                .padding(.horizontal, 10)
            HStack(spacing: 4) {
                Button("缩小参考图", systemImage: "minus") { controls.scroll?.perform(.zoomOut) }
                Button("适应窗口", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
                    controls.scroll?.perform(.fit)
                }
                Button("放大参考图", systemImage: "plus") { controls.scroll?.perform(.zoomIn) }
                Divider().frame(height: 16)
                Button("旋转参考图", systemImage: "rotate.right") { controls.scroll?.perform(.rotateRight) }
            }
            .buttonStyle(ViewingButtonStyle()).labelStyle(.iconOnly)
            .padding(.horizontal, 8).frame(height: 44).viewerGlass().padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quaternary.opacity(0.3))
    }
}
