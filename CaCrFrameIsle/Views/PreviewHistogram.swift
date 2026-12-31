import SwiftUI

@MainActor @Observable
final class PreviewHistogram {
    var expanded = false {
        didSet { if !expanded { clear() } }
    }
    private(set) var bins: [Int]?
    private(set) var sampled: ObjectIdentifier?
    @ObservationIgnored private var request: UUID?

    func clear() {
        request = nil
        sampled = nil
        bins = nil
    }

    func update(_ image: CGImage, rawSource: MediaFile? = nil) async {
        guard expanded, !Task.isCancelled else { return }
        let id = UUID()
        request = id
        let source: CGImage
        if let rawSource, let raw = await Self.sampleRaw(rawSource) {
            source = raw
        } else {
            source = image
        }
        let result = await Self.sample(source)
        guard !Task.isCancelled, expanded, request == id else { return }
        bins = result
        sampled = ObjectIdentifier(image)
    }

    @concurrent static func sampleRaw(_ access: MediaFile) async -> CGImage? {
        guard !Task.isCancelled, RawImage.isRaw(file: access.url) else { return nil }
        return RawImage.decodeRaw(from: access.url, limit: 512, draft: true)
    }

    /// 只统计现有预览的小尺寸 sRGB 副本。跳过完全透明像素，消除预乘透明度对亮度的影响。
    @concurrent static func sample(_ image: CGImage) async -> [Int]? {
        let scale = min(1, 160.0 / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard !Task.isCancelled, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: flags),
            let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        defer { withExtendedLifetime(bitmap) {} }
        bitmap.setBlendMode(.copy)
        bitmap.interpolationQuality = scale == 1 ? .none : .medium
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var bins = [Int](repeating: 0, count: 64)
        for row in 0..<height {
            guard !Task.isCancelled else { return nil }
            for column in 0..<width {
                let point = pixels.advanced(by: row * bitmap.bytesPerRow + column * 4)
                let alpha = Int(point[3])
                guard alpha > 0 else { continue }
                let weighted = 2126 * Int(point[0]) + 7152 * Int(point[1]) + 722 * Int(point[2])
                let luma = min(255, (weighted * 255 + 5000 * alpha) / (10000 * alpha))
                bins[luma / 4] += 1
            }
        }
        return bins
    }
}

struct HistogramSection: View {
    let image: CGImage
    var rawSource: MediaFile?
    @Bindable var model: PreviewHistogram

    var body: some View {
        let active = model.expanded ? ObjectIdentifier(image) : nil
        Section {
            DisclosureGroup("预览亮度分布", isExpanded: $model.expanded) {
                if let active, model.sampled == active {
                    if let bins = model.bins, let peak = bins.max(), peak > 0 {
                        chart(bins, peak: peak)
                    } else {
                        Text(model.bins == nil ? "暂时无法取样" : "没有可见像素")
                            .foregroundStyle(.secondary)
                    }
                } else if model.expanded {
                    ProgressView().controlSize(.small)
                }
            }
            .accessibilityIdentifier("previewHistogram")
        }
        .task(id: active) {
            if active != nil { await model.update(image, rawSource: rawSource) }
        }
        .onDisappear { model.clear() }
    }

    private func chart(_ bins: [Int], peak: Int) -> some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let step = size.width / CGFloat(bins.count)
                for (index, count) in bins.enumerated() where count > 0 {
                    let height = max(1, CGFloat(count) / CGFloat(peak) * size.height)
                    let rect = CGRect(
                        x: CGFloat(index) * step, y: size.height - height, width: step, height: height)
                    context.fill(Path(rect), with: .color(.accentColor))
                }
            }
            .frame(height: 64)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            HStack {
                Text("暗")
                Spacer()
                Text("亮")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("仅供查看 SDR 预览，原片曝光请参考拍摄信息。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SDR 预览亮度分布")
        .accessibilityValue(summary(bins))
    }

    private func summary(_ bins: [Int]) -> String {
        let total = Double(bins.reduce(0, +))
        func percent(_ range: Range<Int>) -> String {
            (Double(bins[range].reduce(0, +)) / total).formatted(.percent.precision(.fractionLength(0)))
        }
        return "暗部 \(percent(0..<21))，中间调 \(percent(21..<43))，亮部 \(percent(43..<64))"
    }
}
