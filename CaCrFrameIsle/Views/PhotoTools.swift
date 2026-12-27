import SwiftUI

struct PhotoTools: View {
    let controls: PhotoControls
    let hasAlpha: Bool
    @Binding var showCheckerboard: Bool

    var body: some View {
        HStack(spacing: 5) {
            Button("缩小", systemImage: "minus") { controls.scroll?.zoom(by: 0.8) }
                .keyboardShortcut("-")
                .help("缩小 (⌘−)")
                .accessibilityIdentifier("zoomOut")
            Text(controls.scale, format: .percent.precision(.fractionLength(0)))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(minWidth: 48)
                .accessibilityLabel("预览比例")
            Button("放大", systemImage: "plus") { controls.scroll?.zoom(by: 1.25) }
                .keyboardShortcut("=")
                .help("放大 (⌘=)")
                .accessibilityIdentifier("zoomIn")
            Divider().frame(height: 16)
            Button("适应窗口", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
                controls.scroll?.fit()
            }
            .keyboardShortcut("0")
            .help("适应窗口 (⌘0)")
            .accessibilityIdentifier("fit")
            Button("向右旋转", systemImage: "rotate.right") { controls.scroll?.rotate() }
                .keyboardShortcut("r")
                .help("向右旋转 (⌘R)")
                .accessibilityIdentifier("rotate")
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
        .fixedSize()
        .padding(.horizontal, 14)
        .frame(height: 44)
        .viewerGlass()
    }
}

/// 从解码后的预览取少量环境色。背景不持有全尺寸副本，也不参与原图的缩放和旋转。
struct PhotoBackdrop: View {
    let sample: CGImage
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if !reduceTransparency && contrast == .standard {
            let wash = Image(decorative: sample, scale: 1)
                .resizable()
                .interpolation(.high)
                .blur(radius: 32)
                .opacity(0.18)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if #available(macOS 26, *) {
                wash.backgroundExtensionEffect()
            } else {
                wash
            }
        }
    }

    nonisolated static func sample(_ image: CGImage) async -> CGImage? {
        let side = 4
        guard !Task.isCancelled,
            let bitmap = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return bitmap.makeImage()
    }
}
