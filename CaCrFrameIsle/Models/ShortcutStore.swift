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
        guard let shortcut else {
            restoreDefault(action)
            persist()
            return nil
        }
        if let conflict = conflict(with: shortcut, excluding: action) {
            return .conflict(conflict)
        }
        if Self.defaultsFor(action)?.conflictSignature == shortcut.conflictSignature {
            bindings.removeValue(forKey: action)
        } else {
            bindings[action] = shortcut
        }
        persist()
        return nil
    }

    func reset(_ action: String? = nil) {
        if let action {
            restoreDefault(action)
        } else {
            bindings.removeAll()
        }
        persist()
    }

    private func conflict(with shortcut: KeyboardShortcut, excluding action: String) -> String? {
        Self.actions.first { other in
            other != action && binding(for: other)?.conflictSignature == shortcut.conflictSignature
        }
    }

    /// 恢复某项默认键位时，把占用该默认键位的其他自定义项也恢复默认，避免重置后产生新冲突。
    private func restoreDefault(_ action: String) {
        bindings.removeValue(forKey: action)
        guard let restored = Self.defaultsFor(action) else { return }
        let displaced = Self.actions.filter { other in
            other != action && bindings[other] != nil
                && binding(for: other)?.conflictSignature == restored.conflictSignature
        }
        for other in displaced {
            bindings.removeValue(forKey: other)
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode([String: KeyboardShortcut].self, from: data)
        else { return }
        var accepted = [String: KeyboardShortcut]()
        for action in Self.actions {
            guard let shortcut = decoded[action] else { continue }
            let signature = shortcut.conflictSignature
            let conflictsWithOverride = accepted.values.contains { $0.conflictSignature == signature }
            let conflictsWithDefault = Self.actions.contains { other in
                other != action && decoded[other] == nil
                    && Self.defaultsFor(other)?.conflictSignature == signature
            }
            if !conflictsWithOverride && !conflictsWithDefault {
                accepted[action] = shortcut
            }
        }
        bindings = accepted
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

extension KeyboardShortcut {
    /// 比较快捷键时忽略大小写与非快捷键修饰位（如 Caps Lock、数字键盘标志）。
    fileprivate var conflictSignature: String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers).intersection([
            .command, .option, .control, .shift,
        ])
        return "\(characters)|\(flags.rawValue)"
    }
}
