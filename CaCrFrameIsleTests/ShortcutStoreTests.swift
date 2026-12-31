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

    @MainActor @Test func conflictsIncludeDefaultsAndResetReleasesOccupiedDefaults() throws {
        let suite = "shortcuts-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)

        #expect(store.set(KeyboardShortcut(key: " ", modifiers: 0), for: "previous") == .conflict("togglePlay"))
        #expect(store.set(KeyboardShortcut(key: "0", modifiers: 0), for: "next") == .conflict("fit"))
        #expect(store.set(KeyboardShortcut(key: "R", modifiers: 0), for: "next") == .conflict("rotate"))
        #expect(store.binding(for: "previous")?.key == "←" && store.binding(for: "next")?.key == "→")

        let movedFit = KeyboardShortcut(key: "g", modifiers: 0)
        #expect(store.set(movedFit, for: "fit") == nil)
        #expect(store.set(KeyboardShortcut(key: "0", modifiers: 0), for: "next") == nil)
        #expect(store.binding(for: "next")?.key == "0")

        store.reset("fit")
        #expect(store.binding(for: "fit")?.key == "0")
        #expect(store.binding(for: "next")?.key == "→")
        #expect(store.set(KeyboardShortcut(key: "0", modifiers: 0), for: "next") == .conflict("fit"))
        #expect(ShortcutStore(defaults: defaults).binding(for: "next")?.key == "→")
    }
}
