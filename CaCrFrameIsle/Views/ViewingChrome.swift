import SwiftUI

/// 媒体明暗差异很大。在玻璃内侧保留一层明暗衬色，让控件在非活动窗口也清晰可见。
private struct ViewerGlass: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let ink = dark ? Color.white : Color.black
        let base = dark ? Color.black : Color.white
        let surface = content.foregroundStyle(ink.opacity(0.92))
        if reduceTransparency || contrast == .increased {
            surface.background(base, in: Capsule())
                .overlay { Capsule().strokeBorder(ink.opacity(0.55)) }
        } else if #available(macOS 26, *) {
            surface.background(base.opacity(0.44), in: Capsule())
                .glassEffect(.regular, in: Capsule())
                .overlay { Capsule().strokeBorder(ink.opacity(0.12), lineWidth: 0.75) }
        } else {
            surface.background(.regularMaterial, in: Capsule())
        }
    }
}

extension View {
    func viewerGlass() -> some View {
        modifier(ViewerGlass())
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

struct ViewingButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .frame(minWidth: 20, idealWidth: 32, maxWidth: 32, minHeight: 32)
            .contentShape(Circle())
            .background(
                .primary.opacity(configuration.isPressed ? 0.2 : hovering && enabled ? 0.1 : 0), in: Circle()
            )
            .onHover { hovering = $0 }
            .opacity(enabled ? 1 : 0.4)
    }
}

@MainActor @Observable
final class ViewingControls {
    private(set) var visible = true
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var deadline = ContinuousClock.now
    @ObservationIgnored var hovering = false

    func reveal() {
        visible = true
        deadline = .now + .milliseconds(2500)
    }

    // 高频的指针移动只延后截止时间，不为每个事件重建视图或计时任务。
    func hideWhenIdle() async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(until: deadline, clock: .continuous)
            } catch { return }
            if hovering { reveal() }
            if ContinuousClock.now >= deadline {
                visible = false
                return
            }
        }
    }
}

extension BrowserModel {
    func exitViewing(in window: NSWindow?) {
        if isFullScreen {
            window?.toggleFullScreen(nil)
        } else {
            immersive = false
        }
    }
}

struct ViewingHeader: View {
    let browser: BrowserModel
    let controls: ViewingControls

    var body: some View {
        HStack(spacing: 8) {
            let exitTitle = browser.isFullScreen ? "退出全屏" : "退出无边框查看"
            Button(exitTitle, systemImage: "arrow.down.right.and.arrow.up.left") {
                browser.exitViewing(in: controls.window)
            }
            .help("\(exitTitle) (Esc)")
            .accessibilityIdentifier("exitImmersive")
            if let item = browser.selected {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.headline)
                    if browser.library?.showsOrigins == true, let source = browser.library?.sourceName(for: item) {
                        Text(source).font(.caption).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 310, alignment: .leading)
                .help(item.url.path)
            }
            Divider().frame(height: 18)
            Button("上一个", systemImage: "chevron.left") { browser.move(by: -1) }
                .disabled(!browser.canMove(by: -1))
                .help("上一个 (← 或 ↑)")
            Text("\((browser.index ?? -1) + 1) / \(browser.visible.count)")
                .monospacedDigit()
                .font(.callout.weight(.medium))
                .accessibilityLabel("第 \((browser.index ?? -1) + 1) 项，共 \(browser.visible.count) 项")
                .contentTransition(.numericText())
            Button("下一个", systemImage: "chevron.right") { browser.move(by: 1) }
                .disabled(!browser.canMove(by: 1))
                .help("下一个 (→ 或 ↓)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ViewingButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .frame(height: 44)
        .viewerGlass()
        .onHover { controls.hovering = $0 }
        .padding(.top, 16)
    }
}

/// 保留原生窗口的焦点、缩放和全屏能力，只在当前窗口隐藏标题栏装饰。
struct ViewingWindow: NSViewRepresentable {
    let browser: BrowserModel
    let controls: ViewingControls

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.browser = browser
        view.controls = controls
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.browser = browser
        view.controls = controls
        controls.window = view.window
        view.immersive = browser.immersive
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        view.detach()
    }

    final class Anchor: NSView {
        weak var browser: BrowserModel?
        weak var controls: ViewingControls?
        private var keyMonitor: Any?
        var immersive = false {
            didSet { updateAppearance() }
        }
        private var reset: (() -> Void)?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow { detach() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, keyMonitor == nil else { return }
            controls?.window = window
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(fullScreenChanged(_:)), name: name, object: window)
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleKeyDown(event) == true ? nil : event
            }
            // 仅补齐挂载前的全屏变化，避免首帧的异步同步覆盖后续窗口通知。
            let fullScreen = window.styleMask.contains(.fullScreen)
            if browser?.isFullScreen != fullScreen {
                Task { @MainActor [weak self, weak window] in
                    guard let self, let window, self.window === window,
                        window.styleMask.contains(.fullScreen) == fullScreen
                    else { return }
                    browser?.setFullScreen(fullScreen)
                }
            }
            updateAppearance()
        }

        @objc private func fullScreenChanged(_ note: Notification) {
            browser?.setFullScreen(note.name == NSWindow.didEnterFullScreenNotification)
        }

        func detach() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.didEnterFullScreenNotification, object: window)
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.didExitFullScreenNotification, object: window)
            if controls?.window === window { controls?.window = nil }
            restore()
        }

        private func restore() {
            reset?()
            reset = nil
        }

        private func updateAppearance() {
            // 系统全屏由 AppKit 管理窗口样式，保留进入前的无边框恢复信息。
            if window?.styleMask.contains(.fullScreen) == true { return }
            guard immersive, let window else {
                restore()
                return
            }
            hideChrome(in: window)
        }

        private func hideChrome(in window: NSWindow) {
            // SwiftUI 在同一轮更新末尾同步导航标题。旧系统没有 toolbar(removing: .title)。
            if #unavailable(macOS 15) {
                Task { @MainActor [weak self, weak window] in
                    guard let self, immersive, let window, self.window === window else { return }
                    window.titleVisibility = .hidden
                }
            }
            guard reset == nil else { return }
            let title = window.titleVisibility
            let transparent = window.titlebarAppearsTransparent
            let separator = window.titlebarSeparatorStyle
            let extended = window.styleMask.contains(.fullSizeContentView)
            let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let hidden = buttons.map { window.standardWindowButton($0)?.isHidden }
            reset = { [weak window] in
                guard let window else { return }
                if !extended { window.styleMask.remove(.fullSizeContentView) }
                window.titleVisibility = title
                window.titlebarAppearsTransparent = transparent
                window.titlebarSeparatorStyle = separator
                for (button, state) in zip(buttons, hidden) {
                    if let state { window.standardWindowButton(button)?.isHidden = state }
                }
            }
            if !extended { window.styleMask.insert(.fullSizeContentView) }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            for button in buttons { window.standardWindowButton(button)?.isHidden = true }
        }
    }
}

/// 顶部留出可拖动的空白区，避开图片缩放和系统播放控件。
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
