import AVKit
import SwiftUI

/// 直接使用 AppKit 滑块，避免收窄分栏时 SwiftUI 反复测量滑块。拖动进度时只在松开后定位。
struct PlaybackSlider: NSViewRepresentable {
    let title: String
    let value: Double
    let maximum: Double
    var description: String?
    var editing: ((Bool) -> Void)?
    let changed: (Double) -> Void

    func makeNSView(context: Context) -> Control {
        let view = Control()
        view.isVertical = false
        view.controlSize = .small
        view.trackFillColor = editing == nil ? .white : .systemMint
        view.isContinuous = true
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setAccessibilityLabel(title)
        view.target = view
        view.action = #selector(Control.sendValue)
        return view
    }

    func updateNSView(_ view: Control, context: Context) {
        view.editing = editing
        view.changed = changed
        view.isEnabled = maximum > 0
        view.maxValue = maximum > 0 ? maximum : 1
        view.doubleValue = min(value, maximum)
        view.setAccessibilityValueDescription(description)
    }

    static func dismantleNSView(_ view: Control, coordinator: ()) {
        view.editing = nil
        view.changed = nil
    }

    final class Control: NSSlider {
        var editing: ((Bool) -> Void)?
        var changed: ((Double) -> Void)?

        override func mouseDown(with event: NSEvent) {
            editing?(true)
            super.mouseDown(with: event)
            editing?(false)
        }

        @objc func sendValue() { changed?(doubleValue) }
    }
}

/// 全屏动作跟随控件所在窗口，多窗口时不会切换其他窗口的显示状态。
struct MovieFullScreenButton: NSViewRepresentable {
    func makeNSView(context: Context) -> Button {
        let view = Button()
        view.isBordered = false
        view.contentTintColor = .white
        view.target = view
        view.action = #selector(Button.toggle)
        return view
    }

    func updateNSView(_ view: Button, context: Context) {}

    final class Button: NSButton {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didEnterFullScreenNotification, object: nil)
            center.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: nil)
            guard let window else { return }
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                center.addObserver(self, selector: #selector(updateIcon), name: name, object: window)
            }
            updateIcon()
        }

        @objc func toggle() { window?.toggleFullScreen(nil) }

        @objc private func updateIcon() {
            let full = window?.styleMask.contains(.fullScreen) == true
            let label = full ? "退出全屏" : "进入全屏"
            let symbol = full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            toolTip = label
            setAccessibilityLabel(label)
        }
    }
}

/// 高频进度更新和鼠标位置只影响这一行，不重建播放器、列表或菜单。
struct MovieTimeline: View {
    let movie: MoviePlayback
    @State private var drag: Double?
    @State private var hover: CGFloat?
    @State private var continueAfterDrag = false

    var body: some View {
        let position = drag ?? movie.position
        let length = movie.duration
        GeometryReader { bounds in
            HStack(spacing: 9) {
                if bounds.size.width >= 165 { time(position) }
                GeometryReader { track in
                    slider(position: position, length: length, width: track.size.width)
                }
                if bounds.size.width >= (length >= 3600 ? 235 : 165) { time(length) }
            }
            .frame(height: bounds.size.height)
        }
    }

    private func time(_ value: Double) -> some View {
        Text(MovieControls.timestamp(value))
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(0.85))
            .fixedSize()
    }

    private func edit(_ editing: Bool) {
        if editing {
            drag = movie.position
            continueAfterDrag = movie.playing
            if continueAfterDrag { movie.pause() }
        } else if let drag {
            movie.seek(to: drag)
            if continueAfterDrag && drag < movie.duration { movie.play() }
            continueAfterDrag = false
            self.drag = nil
        }
    }

    private func slider(position: Double, length: Double, width: CGFloat) -> some View {
        PlaybackSlider(
            title: "播放进度", value: position, maximum: length,
            description: "\(MovieControls.timestamp(position))，共 \(MovieControls.timestamp(length))",
            editing: edit,
            changed: { seconds in
                if drag == nil { movie.seek(to: seconds) } else { drag = seconds }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            if length > 0 {
                if let start = movie.loopStart { marker("A", at: start / length, width: width) }
                if let end = movie.loopEnd { marker("B", at: end / length, width: width) }
                if let seconds = drag ?? hover.map({ $0 * length }) {
                    let offset = min(max(0, width - 132), max(0, width * seconds / length - 66))
                    VStack(spacing: 3) {
                        if width >= 132 {
                            let stamp = min((seconds * 5).rounded() / 5, max(0, length - 0.05))
                            Group {
                                if let player = movie.player {
                                    MovieFrame(player: player, time: stamp)
                                } else if let input = movie.input {
                                    MovieSeekFrame(input: input, time: stamp)
                                }
                            }
                            .frame(width: 126, height: 71)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        time(seconds)
                    }
                    .padding(4)
                    .background(.black.opacity(0.94), in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.25)) }
                    .fixedSize()
                    .offset(x: offset, y: width >= 132 ? -103 : -29)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover = min(1, max(0, point.x / max(width, 1)))
            case .ended: hover = nil
            }
        }
    }

    private func marker(_ label: String, at fraction: Double, width: CGFloat) -> some View {
        Text(label)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 12, height: 12)
            .background(.mint, in: RoundedRectangle(cornerRadius: 3))
            .offset(x: max(0, width - 12) * fraction, y: -6)
            .allowsHitTesting(false)
    }
}
