import SwiftUI

extension BrowserModel {
    var comparison: PhotoComparison { thumbnails.comparison }
}

/// 同步对比组内各画布的缩放、旋转与视口中心，避免联动更新时互相递归。
@MainActor
final class PhotoViewportSync {
    private struct Entry {
        weak var view: PhotoScrollView?
    }

    private var entries: [Entry] = []
    private var propagating = false

    func register(_ view: PhotoScrollView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        entries.append(Entry(view: view))
    }

    func propagate(from source: PhotoScrollView) {
        guard !propagating else { return }
        source.layoutSubtreeIfNeeded()
        guard let state = source.viewportState else { return }
        propagating = true
        defer { propagating = false }
        for entry in entries where entry.view !== source {
            entry.view?.applyViewportState(state)
        }
    }
}

struct PhotoViewportState {
    let turns: Int
    let pixelScale: CGFloat
    let center: CGPoint
}

/// 只保留固定侧的像素、版本和显示方向，不持有原文件或目录的安全作用域访问。
@MainActor @Observable
final class PhotoComparison {
    struct Reference {
        let version: MediaItem.PreviewID
        let image: CGImage
        let turns: Int
    }

    enum SlotCount: Int, CaseIterable, Identifiable {
        case two = 2
        case four = 4

        var id: Int { rawValue }
        var title: String { "\(rawValue) 图" }
    }

    private(set) var reference: Reference?
    private(set) var additional: [Reference] = []
    var references: [Reference] { (reference.map { [$0] } ?? []) + additional }
    var slotCount = SlotCount.two {
        didSet {
            let overflow = references
            if overflow.count > maxReferences {
                additional = Array(overflow.prefix(maxReferences).dropFirst())
            }
        }
    }
    @ObservationIgnored let sync = PhotoViewportSync()
    private var generation: UInt = 0

    var maxReferences: Int { slotCount == .four ? 3 : 1 }
    var canAdd: Bool { references.count < maxReferences }

    func close() {
        generation &+= 1
        reference = nil
        additional.removeAll()
    }

    func validate(_ visible: [MediaItem]) {
        generation &+= 1
        if references.contains(where: { ref in !visible.contains(where: { $0.previewID == ref.version }) }) {
            close()
        }
    }

    func pin(_ item: MediaItem, image: CGImage, turns: Int, in browser: BrowserModel) async {
        guard canAdd, browser.comparison === self, browser.selected?.previewID == item.previewID,
            item.kind == .photo, item.cloud == .local, let index = browser.index, browser.slideshow.page == nil,
            browser.filterTask == nil, browser.request == nil, !Task.isCancelled,
            !references.contains(where: { $0.version == item.previewID })
        else { return }
        let ticket = generation
        func eligible(_ item: MediaItem) -> Bool {
            item.kind == .photo && item.cloud == .local
                && !references.contains(where: { $0.version == item.previewID })
        }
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
        guard !Task.isCancelled, ticket == generation, canAdd,
            browser.selected?.previewID == item.previewID, browser.filterTask == nil, browser.request == nil,
            browser.slideshow.page == nil
        else { return }
        let pinned = Reference(version: item.previewID, image: snapshot, turns: turns)
        if reference == nil {
            reference = pinned
        } else {
            additional.append(pinned)
        }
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

    /// 两张图缩到同一低分辨率后比较平均亮度差，返回 0–100 的偏差百分比。
    nonisolated static func deviation(_ image: CGImage, from reference: CGImage) -> Int? {
        guard let left = lumaGrid(image), let right = lumaGrid(reference) else { return nil }
        var sum = 0.0
        for index in left.indices { sum += abs(Double(left[index]) - Double(right[index])) }
        return Int((sum / Double(left.count) / 255 * 100).rounded())
    }

    private nonisolated static func lumaGrid(_ image: CGImage) -> [UInt8]? {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var luma = [UInt8](repeating: 0, count: side * side)
        for index in 0..<(side * side) {
            let offset = index * 4
            luma[index] = UInt8(
                min(
                    255,
                    (2126 * Int(pixels[offset]) + 7152 * Int(pixels[offset + 1])
                        + 722 * Int(pixels[offset + 2]) + 5000) / 10000))
        }
        return luma
    }
}

struct ComparisonButton: View {
    let browser: BrowserModel
    let item: MediaItem
    let image: CGImage
    let controls: PhotoControls
    @State private var pinning = false

    var body: some View {
        Button(
            browser.comparison.references.isEmpty ? "固定图片对比" : "添加对比图",
            systemImage: "rectangle.split.2x1"
        ) { pinning = true }
        .accessibilityIdentifier("comparePhotos")
        .help("固定当前图片，与另一张本地图片对比")
        .disabled(pinning || !browser.comparison.canAdd)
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
            if browser.comparison.slotCount == .four, reference != nil {
                ComparisonGrid(area: area, comparison: browser.comparison, item: item) { content }
            } else {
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
            comparisonHeader
            PhotoView(
                image: reference.image, controls: controls, originalSize: nil,
                initialTurns: reference.turns, sync: comparison.sync
            )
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

    private var comparisonHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "pin.fill").foregroundStyle(Color.accentColor)
            Text(reference.version.url.lastPathComponent).font(.callout.weight(.semibold))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            ComparisonModePicker(comparison: comparison)
            Button("退出对比", systemImage: "xmark.circle.fill") { comparison.close() }
                .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.large)
                .accessibilityIdentifier("endComparison").help("退出对比")
        }
        .padding(.horizontal, 16).frame(height: 44)
    }
}

struct ComparisonModePicker: View {
    @Bindable var comparison: PhotoComparison

    var body: some View {
        Picker("对比图数", selection: $comparison.slotCount) {
            ForEach(PhotoComparison.SlotCount.allCases) { count in
                Text(count.title).tag(count)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .accessibilityIdentifier("comparisonSlots")
    }
}

private struct ComparisonGrid<Content: View>: View {
    let area: GeometryProxy
    let comparison: PhotoComparison
    let item: MediaItem
    @ViewBuilder let content: Content

    var body: some View {
        let columns = [GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)]
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill").foregroundStyle(Color.accentColor)
                Text("同步对比").font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                ComparisonModePicker(comparison: comparison)
                Button("退出对比", systemImage: "xmark.circle.fill") { comparison.close() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.large)
                    .accessibilityIdentifier("endComparison").help("退出对比")
            }
            .padding(.horizontal, 16).frame(height: 44)
            let cellHeight = max(80, (area.size.height - 44) / 2)
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(comparison.references.indices, id: \.self) { index in
                    referenceCell(comparison.references[index], index: index)
                        .frame(height: cellHeight)
                }
                currentCell.frame(height: cellHeight)
                ForEach(0..<max(0, 2 - comparison.references.count), id: \.self) { _ in
                    placeholderCell.frame(height: cellHeight)
                }
            }
        }
    }

    private func referenceCell(_ reference: PhotoComparison.Reference, index: Int) -> some View {
        VStack(spacing: 0) {
            cellHeader(
                name: reference.version.url.lastPathComponent,
                deviation: index == 0
                    ? 0
                    : comparison.reference.flatMap {
                        PhotoComparison.deviation(reference.image, from: $0.image)
                    })
            ComparisonPane(image: reference.image, turns: reference.turns, sync: comparison.sync)
        }
        .background(.quaternary.opacity(0.25))
    }

    private var currentCell: some View {
        VStack(spacing: 0) {
            cellHeader(name: item.name, deviation: nil)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var placeholderCell: some View {
        VStack(spacing: 6) {
            Image(systemName: "plus.viewfinder").font(.title3).foregroundStyle(.secondary)
            Text("固定当前图片以添加对比")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quaternary.opacity(0.12))
    }

    private func cellHeader(name: String, deviation: Int?) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 2)
            if let deviation {
                Text(deviation == 0 ? "参考" : "偏差 \(deviation)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(deviation > 15 ? .orange : .secondary)
                    .accessibilityIdentifier("comparisonDeviation")
            }
        }
        .padding(.horizontal, 10).frame(height: 26)
    }
}

private struct ComparisonPane: View {
    let image: CGImage
    let turns: Int
    let sync: PhotoViewportSync
    @State private var controls = PhotoControls()

    var body: some View {
        PhotoView(image: image, controls: controls, originalSize: nil, initialTurns: turns, sync: sync)
            .padding(.horizontal, 6)
    }
}
