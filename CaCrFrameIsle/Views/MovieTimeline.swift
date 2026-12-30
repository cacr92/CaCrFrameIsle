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

/// 只有时间行读取播放时钟。悬停和拖动不重建视频层或播放列表。
struct MovieTimeline: View {
    let movie: MoviePlayback
    @State private var drag: Double?
    @State private var hover: CGFloat?
    @State private var remaining = false
    @State private var continueAfterDrag = false

    var body: some View {
        let position = drag ?? movie.position
        let length = movie.duration
        // 显示、滑块和无障碍标签共用本次时钟更新的本地化文本。
        let elapsed = MovieControls.timestamp(position)
        let total = MovieControls.timestamp(length)
        GeometryReader { bounds in
            HStack(spacing: 10) {
                if bounds.size.width >= 165 {
                    Button {
                        movie.showingNavigation = true
                    } label: {
                        time(elapsed).foregroundStyle(.mint)
                    }
                    .buttonStyle(.plain)
                    .help("定位与书签（G）")
                    .accessibilityLabel("打开定位与书签，已播放 \(elapsed)")
                    .disabled(!movie.ready)
                }
                GeometryReader { track in
                    slider(
                        position: position, length: length, width: track.size.width,
                        description: "\(elapsed)，共 \(total)")
                }
                if bounds.size.width >= (length >= 3600 ? 235 : 165) {
                    let value = remaining ? MovieControls.timestamp(max(0, length - position).rounded(.up)) : total
                    Button {
                        remaining.toggle()
                    } label: {
                        time(value, prefix: remaining ? "−" : "")
                    }
                    .buttonStyle(.plain)
                    .help(remaining ? "显示总时长" : "显示剩余时间")
                    .accessibilityLabel((remaining ? "剩余时间" : "总时长") + value)
                }
            }
            .frame(height: bounds.size.height)
        }
    }

    private func time(_ value: String, prefix: String = "") -> some View {
        Text(prefix + value)
            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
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

    private func slider(position: Double, length: Double, width: CGFloat, description: String) -> some View {
        PlaybackSlider(
            title: "播放进度", value: position, maximum: length,
            description: description,
            editing: edit,
            changed: { seconds in
                if drag == nil { movie.seek(to: seconds) } else { drag = seconds }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            if length > 0 {
                MovieTicks(movie: movie, length: length)
                    .allowsHitTesting(false).accessibilityHidden(true)
                if let start = movie.loopStart { marker("A", at: start / length, width: width) }
                if let end = movie.loopEnd { marker("B", at: end / length, width: width) }
                if let seconds = drag ?? hover.map({ $0 * length }) {
                    preview(seconds, length: length, width: width)
                }
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hover = min(1, max(0, (point.x - 6) / max(width - 12, 1)))
            case .ended: hover = nil
            }
        }
    }

    private func preview(_ seconds: Double, length: Double, width: CGFloat) -> some View {
        let large = width >= 140
        let span: CGFloat = large ? 138 : 66
        let offset = min(max(0, width - span), max(0, 6 + (width - 12) * seconds / length - span / 2))
        let chapters = movie.chapters
        let chapter = chapters.chapterIndex(at: seconds).map { chapters[$0].title }
        return VStack(spacing: 4) {
            if large {
                let stamp = min((seconds * 5).rounded() / 5, max(0, length - 0.05))
                Group {
                    if let player = movie.player {
                        MovieFrame(player: player, time: stamp, cache: movie.previews)
                    } else if let input = movie.input {
                        MovieSeekFrame(input: input, time: stamp, cache: movie.previews)
                    }
                }
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: 6) {
                if large, let chapter {
                    Text(chapter).font(.caption).lineLimit(1).truncationMode(.tail)
                }
                time(MovieControls.timestamp(seconds)).foregroundStyle(.mint)
            }
            .frame(width: span - 10)
        }
        .padding(5)
        .background(.black.opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.25)) }
        .fixedSize()
        .offset(x: offset, y: large ? -106 : -30)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

/// 章节与书签各用一次绘制，不为密集标记生成大量子视图或遮挡滑块的命中区域。
private struct MovieTicks: View {
    let movie: MoviePlayback
    let length: Double

    var body: some View {
        let chapters = movie.chapters
        let bookmarks = movie.bookmarks
        if !chapters.isEmpty || !bookmarks.isEmpty {
            Canvas { context, size in
                let span = max(0, size.width - 12)
                var last: CGFloat = -4
                var ticks = Path()
                for chapter in chapters where chapter.time > 0 && chapter.time < length {
                    let offset = (span * chapter.time / length).rounded()
                    guard offset - last >= 3 else { continue }
                    last = offset
                    ticks.addRect(CGRect(x: 5 + offset, y: size.height / 2 - 4, width: 2, height: 8))
                }
                context.fill(ticks, with: .color(.white.opacity(0.88)))
                var points = Path()
                for bookmark in bookmarks where bookmark.seconds < length {
                    let offset = span * bookmark.seconds / length
                    points.move(to: CGPoint(x: offset + 2, y: 0))
                    points.addLine(to: CGPoint(x: offset + 10, y: 0))
                    points.addLine(to: CGPoint(x: offset + 6, y: 5))
                    points.closeSubpath()
                }
                context.fill(points, with: .color(.orange))
            }
        }
    }
}
