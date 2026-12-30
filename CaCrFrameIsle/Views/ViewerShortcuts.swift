import AppKit

/// 只匹配浏览操作。方向键可以同时带有 function、numericPad 标记。
enum ViewerShortcut: Equatable {
    case previous, next, first, last
    case fullScreen, exit, info
    case photo(PhotoAction)

    static func match(
        _ key: NSEvent.SpecialKey?, characters: String?, modifiers: NSEvent.ModifierFlags
    ) -> Self? {
        let flags = modifiers.intersection([.command, .shift, .control, .option])
        if flags.isEmpty {
            switch key {
            case .upArrow, .leftArrow, .pageUp: return .previous
            case .downArrow, .rightArrow, .pageDown: return .next
            case .home: return .first
            case .end: return .last
            default: break
            }
        }
        return characterShortcut(characters?.lowercased(), flags: flags)
    }

    private static func characterShortcut(_ text: String?, flags: NSEvent.ModifierFlags) -> Self? {
        // 不吞掉系统和菜单的组合键，包括 ⇧⌘F、⌘O 和文本编辑快捷键。
        if flags == [.control, .command], text == "f" { return .fullScreen }
        guard flags.subtracting([.command, .shift]).isEmpty else { return nil }
        if text == "+" { return .photo(.zoomIn) }
        if text == "r" { return .photo(flags.contains(.shift) ? .rotateLeft : .rotateRight) }
        if flags == .shift && text == " " { return .previous }
        guard !flags.contains(.shift) else { return nil }
        return plainShortcut(text, command: flags.contains(.command))
    }

    private static func plainShortcut(_ text: String?, command: Bool) -> Self? {
        switch text {
        case "=": return .photo(.zoomIn)
        case "-": return .photo(.zoomOut)
        case "0": return .photo(.fit)
        case "1": return .photo(.actualSize)
        case " " where !command: return .next
        case "f" where !command: return .fullScreen
        case "i" where !command: return .info
        case "\u{1b}" where !command: return .exit
        default: return nil
        }
    }

    var repeats: Bool {
        switch self {
        case .previous, .next, .photo(.zoomIn), .photo(.zoomOut): true
        default: false
        }
    }
}

extension ViewingWindow.Anchor {
    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let window, window.isKeyWindow, event.window == nil || event.window === window else { return false }
        return handleShortcut(
            event.specialKey, characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags, repeating: event.isARepeat)
    }

    /// 在滚动视图或缩略图处理方向键之前统一分发。返回 true 时事件不再下传。
    func handleShortcut(
        _ key: NSEvent.SpecialKey?, characters: String? = nil, modifiers: NSEvent.ModifierFlags = [],
        repeating: Bool = false
    ) -> Bool {
        guard let window, let browser, !browser.isPicking, browser.openError == nil,
            window.attachedSheet == nil
        else { return false }
        let responder = window.firstResponder
        let mayPlay = Self.canBrowse(with: responder) && !(responder is NSButton && characters == " ")
        if mayPlay && browser.selected?.kind == .movie {
            if movieShortcut(characters, flags: modifiers, repeating: repeating, browser: browser) { return true }
        }
        guard let shortcut = ViewerShortcut.match(key, characters: characters, modifiers: modifiers) else {
            return false
        }
        if shortcut == .exit {
            guard !(responder is NSText || responder is NSTextField),
                browser.isFullScreen || browser.immersive
            else { return false }
        } else {
            guard let item = browser.selected, Self.canBrowse(with: responder) else { return false }
            if characters == " " && (responder is NSButton || item.kind == .movie) { return false }
        }
        if repeating && !shortcut.repeats { return true }
        return shortcut.perform(in: window, browser: browser)
    }

    static func canBrowse(with responder: NSResponder?) -> Bool {
        !(responder is NSText || responder is NSTextField || responder is NSSlider
            || responder is NSSegmentedControl || responder is NSPopUpButton)
    }
}

extension ViewerShortcut {
    @MainActor fileprivate func perform(in window: NSWindow, browser: BrowserModel) -> Bool {
        switch self {
        case .previous: browser.move(by: -1)
        case .next: browser.move(by: 1)
        case .first: browser.moveToEdge(last: false)
        case .last: browser.moveToEdge(last: true)
        case .info: browser.inspectorVisible.toggle()
        case .fullScreen: window.toggleFullScreen(nil)
        case .exit: browser.exitViewing(in: window)
        case .photo(let action):
            guard let item = browser.selected, item.kind == .photo,
                let photo = browser.paging.scroll(for: item.previewID),
                photo.window === window
            else { return false }
            photo.perform(action)
        }
        return true
    }
}

enum PhotoAction: Equatable {
    case zoomIn, zoomOut, fit, actualSize, rotateLeft, rotateRight
}

extension PhotoScrollView {
    func perform(_ action: PhotoAction) {
        switch action {
        case .zoomIn: zoom(by: 1.25)
        case .zoomOut: zoom(by: 0.8)
        case .fit: fit()
        case .actualSize: zoom(toPixelScale: 1)
        case .rotateLeft: rotate(clockwise: false)
        case .rotateRight: rotate()
        }
    }
}
