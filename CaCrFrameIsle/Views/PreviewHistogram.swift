import SwiftUI

@MainActor @Observable
final class PreviewHistogram {
    var expanded = false {
        didSet { if !expanded { clear() } }
    }
    // 一次提交图片身份和完整取样，避免亮度与通道来自不同的图片。
    private var result: (image: ObjectIdentifier, histogram: PhotoHistogram?)?
    var histogram: PhotoHistogram? { result?.histogram }
    var bins: [Int]? { histogram?.bins }
    var sampled: ObjectIdentifier? { result?.image }
    @ObservationIgnored private var request: UUID?

    func clear() {
        request = nil
        result = nil
    }

    func update(
        _ image: CGImage, rawSource: MediaFile? = nil,
        analyze: @Sendable (CGImage) async -> PhotoHistogram? = PreviewHistogram.fullHistogram
    ) async {
        guard expanded, !Task.isCancelled else { return }
        let id = UUID()
        request = id
        let source: CGImage
        if let rawSource, let raw = await Self.sampleRaw(rawSource) {
            source = raw
        } else {
            source = image
        }
        guard !Task.isCancelled, expanded, request == id else { return }
        let histogram = await analyze(source)
        guard !Task.isCancelled, expanded, request == id else { return }
        result = (ObjectIdentifier(image), histogram)
    }

    @concurrent static func sampleRaw(_ access: MediaFile) async -> CGImage? {
        guard !Task.isCancelled, RawImage.isRaw(file: access.url) else { return nil }
        return RawImage.decodeRaw(from: access.url, limit: 512, draft: true)
    }

    @concurrent static func fullHistogram(_ image: CGImage) async -> PhotoHistogram? {
        PhotoAnalysis.histogram(image)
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
                        chart(bins, peak: peak, histogram: model.histogram)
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

    private func chart(_ bins: [Int], peak: Int, histogram: PhotoHistogram?) -> some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                drawChannels(context: context, size: size, bins: bins, peak: peak, histogram: histogram)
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
            if let histogram {
                let low = histogram.clippedLow.formatted(.percent.precision(.fractionLength(1)))
                let high = histogram.clippedHigh.formatted(.percent.precision(.fractionLength(1)))
                Text("死黑 \(low) · 过曝 \(high)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(
                        histogram.clippedHigh > 0.01 || histogram.clippedLow > 0.05 ? .orange : .secondary
                    )
                    .accessibilityIdentifier("histogramClipping")
            }
            Text("仅供查看 SDR 预览，原片曝光请参考拍摄信息。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SDR 预览亮度分布")
        .accessibilityValue(summary(bins))
    }

    private func drawChannels(
        context: GraphicsContext, size: CGSize, bins: [Int], peak: Int, histogram: PhotoHistogram?
    ) {
        let step = size.width / CGFloat(bins.count)
        if let histogram {
            let maxChannel = max(
                1, max(histogram.red.max() ?? 1, max(histogram.green.max() ?? 1, histogram.blue.max() ?? 1)))
            for (channel, color) in [
                (histogram.red, Color.red), (histogram.green, Color.green), (histogram.blue, Color.blue),
            ] {
                for (index, count) in channel.enumerated() where count > 0 {
                    let height = max(1, CGFloat(count) / CGFloat(maxChannel) * size.height)
                    let rect = CGRect(
                        x: CGFloat(index) * step, y: size.height - height, width: step, height: height)
                    context.fill(Path(rect), with: .color(color.opacity(0.35)))
                }
            }
        }
        for (index, count) in bins.enumerated() where count > 0 {
            let height = max(1, CGFloat(count) / CGFloat(peak) * size.height)
            let rect = CGRect(x: CGFloat(index) * step, y: size.height - height, width: step, height: height)
            context.fill(Path(rect), with: .color(.primary.opacity(histogram == nil ? 0.8 : 0.25)))
        }
    }

    private func summary(_ bins: [Int]) -> String {
        let total = Double(bins.reduce(0, +))
        func percent(_ range: Range<Int>) -> String {
            (Double(bins[range].reduce(0, +)) / total).formatted(.percent.precision(.fractionLength(0)))
        }
        return "暗部 \(percent(0..<21))，中间调 \(percent(21..<43))，亮部 \(percent(43..<64))"
    }
}
