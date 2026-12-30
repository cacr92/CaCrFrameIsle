import AVKit
import SwiftUI

/// 画面与进度条分别参与布局，任何窗口尺寸下都不让播放控件盖住画面。
struct MovieControls: View {
    let player: AVPlayer
    let duration: TimeInterval
    static let height: CGFloat = 36

    @State private var playing = false
    @State private var position: TimeInterval = 0
    @State private var dragging = false
    @State private var muted = false
    @State private var volume: Float = 1
    @State private var speed: Float = 1

    private var length: TimeInterval { duration.isFinite && duration > 0 ? duration : 0 }

    var body: some View {
        GeometryReader { area in
            HStack(spacing: 7) {
                let width = area.size.width
                if width >= 460 { skip(-10) }
                button(playing ? "暂停" : "播放", playing ? "pause.fill" : "play.fill") {
                    togglePlayback()
                }
                if width >= 460 { skip(10) }
                if width >= 310 { time(position) }
                progress
                if width >= 370 { time(length) }
                if width >= 250 { sound(extended: width >= 580) }
                if width >= 160 { options(width: width) }
                MovieFullScreenButton().frame(width: 24, height: 26)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: 820, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
        }
        .frame(height: Self.height)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .tint(.white)
        .controlSize(.small)
        .background(Color(white: 0.105))
        .environment(\.colorScheme, .dark)
        .task(id: ObjectIdentifier(player)) { await followPlayback() }
        .onReceive(player.publisher(for: \.rate).receive(on: DispatchQueue.main)) { playing = $0 != 0 }
        .onReceive(player.publisher(for: \.isMuted).receive(on: DispatchQueue.main)) { muted = $0 }
        .onReceive(player.publisher(for: \.volume).receive(on: DispatchQueue.main)) { volume = $0 }
        .onReceive(player.publisher(for: \.defaultRate).receive(on: DispatchQueue.main)) { speed = $0 }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private func skip(_ seconds: Int) -> some View {
        button(seconds < 0 ? "后退 10 秒" : "前进 10 秒", seconds < 0 ? "gobackward.10" : "goforward.10") {
            seek(to: player.currentTime().seconds + Double(seconds))
        }
        .disabled(length == 0)
    }

    private func time(_ value: TimeInterval) -> some View {
        Text(Self.timestamp(value))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
            .fixedSize()
    }

    static func timestamp(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–:––" }
        let value = Duration.seconds(seconds.rounded(.down))
        return seconds < 3600
            ? value.formatted(.time(pattern: .minuteSecond))
            : value.formatted(.time(pattern: .hourMinuteSecond))
    }

    private var progress: some View {
        PlaybackSlider(
            title: "播放进度", value: position, maximum: length,
            description: "\(Self.timestamp(position))，共 \(Self.timestamp(length))",
            editing: { editing in
                dragging = editing
                if !editing { seek(to: position) }
            },
            changed: { seconds in
                position = seconds
                if !dragging { seek(to: seconds) }
            }
        )
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func sound(extended: Bool) -> some View {
        let silent = muted || volume == 0
        button(silent ? "取消静音" : "静音", silent ? "speaker.slash.fill" : "speaker.wave.2.fill") {
            toggleSound()
        }
        if extended {
            PlaybackSlider(title: "音量", value: muted ? 0 : Double(volume), maximum: 1) {
                setVolume(Float($0))
            }
            .frame(width: 68)
        }
    }

    // 窄窗口把次要操作收进菜单，保留一条足够长的进度条。
    private func options(width: CGFloat) -> some View {
        let compact = width < 580
        let title = compact ? "播放选项" : "播放速度"
        return Menu {
            if width < 460 {
                Button("后退 10 秒") { seek(to: player.currentTime().seconds - 10) }
                Button("前进 10 秒") { seek(to: player.currentTime().seconds + 10) }
                Divider()
            }
            if compact {
                Button(muted || volume == 0 ? "取消静音" : "静音", action: toggleSound)
                Button("提高音量") { setVolume(volume + 0.1) }
                Button("降低音量") { setVolume(volume - 0.1) }
                Divider()
            }
            Picker("播放速度", selection: Binding(get: { speed }, set: setSpeed)) {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { value in
                    Text("\(value.formatted())×").tag(value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            if compact {
                Image(systemName: "ellipsis").frame(width: 24, height: 26)
            } else {
                Text("\(speed.formatted())×").font(.callout.monospacedDigit()).frame(width: 40)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue("\(speed.formatted()) 倍")
        .help(title)
    }

    // 时间观察与该控件同寿命。移除时使用注册观察的同一个播放器，不会误删下一个视频的观察。
    private func followPlayback() async {
        let ticks = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let token = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) {
            ticks.continuation.yield($0.seconds)
        }
        defer { player.removeTimeObserver(token) }
        for await seconds in ticks.stream {
            if !dragging && seconds.isFinite { position = max(0, seconds) }
        }
    }

    func togglePlayback() {
        if player.rate != 0 {
            player.pause()
        } else {
            if length > 0 && player.currentTime().seconds >= length { seek(to: 0) }
            player.play()
        }
    }

    func seek(to seconds: TimeInterval) {
        guard length > 0, seconds.isFinite else { return }
        let time = CMTime(seconds: min(length, max(0, seconds)), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setVolume(_ value: Float) {
        player.volume = min(1, max(0, value))
        player.isMuted = false
    }

    func toggleSound() {
        if player.volume == 0 { setVolume(1) } else { player.isMuted.toggle() }
    }

    func setSpeed(_ value: Float) {
        player.defaultRate = value
        if player.rate != 0 { player.rate = value }
    }
}

/// 直接使用 AppKit 滑块，避免收窄分栏时 SwiftUI 反复测量滑块。拖动进度时只在松开后定位。
private struct PlaybackSlider: NSViewRepresentable {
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
        view.trackFillColor = .white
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
