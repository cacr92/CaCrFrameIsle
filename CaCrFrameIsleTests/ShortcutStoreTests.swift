import AppKit
import Foundation
import Testing

@testable import CaCrFrameIsle

struct ShortcutStoreTests {
    @MainActor @Test func bindingsPersistDetectConflictsAndReset() throws {
        let suite = "shortcuts-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        #expect(store.binding(for: "next")?.key == "→")
        #expect(store.binding(for: "togglePlay")?.key == " ")
        let custom = KeyboardShortcut(key: "n", modifiers: NSEvent.ModifierFlags.command.rawValue)
        #expect(store.set(custom, for: "next") == nil)
        #expect(
            store.set(
                KeyboardShortcut(key: "n", modifiers: NSEvent.ModifierFlags.command.rawValue), for: "previous")
                == .conflict("next"))
        #expect(store.set(custom, for: "unknown") == .unknownAction)
        #expect(ShortcutStore(defaults: defaults).binding(for: "next") == custom)
        #expect(ShortcutStore.display(custom) == "⌘N")
        store.reset("next")
        #expect(store.binding(for: "next")?.key == "→")
        store.reset()
        #expect(ShortcutStore(defaults: defaults).bindings.isEmpty)
    }
}
