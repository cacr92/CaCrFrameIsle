import AppKit
import Foundation

struct KeyboardShortcut: Codable, Equatable, Hashable, Sendable {
    var key: String
    var modifiers: UInt
    var characters: String { key.lowercased() }
    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
}

/// 可恢复的快捷键配置，冲突时拒绝保存。
@MainActor
final class ShortcutStore {
    static let actions = [
        "next", "previous", "togglePlay", "zoomIn", "zoomOut", "fit", "actualSize", "rotate",
        "fullScreen", "toggleInfo", "search", "slideshow", "ask",
    ]

    private let defaults: UserDefaults
    private let key = "CaCrFrameIsle.shortcuts.v1"
    private(set) var bindings: [String: KeyboardShortcut] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    static func defaultsFor(_ action: String) -> KeyboardShortcut? {
        switch action {
        case "next": return KeyboardShortcut(key: "→", modifiers: 0)
        case "previous": return KeyboardShortcut(key: "←", modifiers: 0)
        case "togglePlay": return KeyboardShortcut(key: " ", modifiers: 0)
        case "zoomIn": return KeyboardShortcut(key: "=", modifiers: 0)
        case "zoomOut": return KeyboardShortcut(key: "-", modifiers: 0)
        case "fit": return KeyboardShortcut(key: "0", modifiers: 0)
        case "rotate": return KeyboardShortcut(key: "r", modifiers: 0)
        case "fullScreen": return KeyboardShortcut(key: "f", modifiers: 0)
        case "search": return KeyboardShortcut(key: "f", modifiers: NSEvent.ModifierFlags.command.rawValue)
        default: return nil
        }
    }

    func binding(for action: String) -> KeyboardShortcut? {
        bindings[action] ?? Self.defaultsFor(action)
    }

    enum UpdateError: Error, Equatable {
        case unknownAction
        case conflict(String)
    }

    @discardableResult
    func set(_ shortcut: KeyboardShortcut?, for action: String) -> UpdateError? {
        guard Self.actions.contains(action) else { return .unknownAction }
        if let shortcut {
            let signature = "\(shortcut.characters)|\(shortcut.modifiers)"
            if let conflict = bindings.first(where: { $0.key != action && $0.value == shortcut })?.key {
                return .conflict(conflict)
            }
            if Self.defaultsFor(action) == shortcut, bindings[action] == nil {
                _ = signature
                persist()
                return nil
            }
        }
        bindings[action] = shortcut
        persist()
        return nil
    }

    func reset(_ action: String? = nil) {
        if let action { bindings.removeValue(forKey: action) } else { bindings.removeAll() }
        persist()
    }

    private func load() {
        guard let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode([String: KeyboardShortcut].self, from: data)
        else { return }
        bindings = decoded.filter { Self.actions.contains($0.key) }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(bindings) else { return }
        defaults.set(data, forKey: key)
    }

    /// 把菜单快捷键导出为 AppKit 修饰键，便于设置界面展示。
    static func display(_ shortcut: KeyboardShortcut) -> String {
        var result = ""
        let flags = shortcut.modifierFlags
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + shortcut.key.uppercased()
    }
}
