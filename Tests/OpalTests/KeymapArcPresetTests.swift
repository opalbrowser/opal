import AppKit
import Testing
@testable import Opal

/// Settings › Shortcuts › Arc Keys: Arc's keys for what Opal already does
/// (Meridian's ARC_SPEC rules 19, 57, 80, 90 and 95), given in one press,
/// and Reset putting every key back.
@MainActor
@Suite(.serialized)
struct KeymapArcPresetTests {
    private func withDefaults(_ test: (Keymap) throws -> Void) rethrows {
        _ = NSApplication.shared
        let keymap = Keymap.shared
        let saved = Store.settings.object(forKey: "shortcuts")
        defer {
            if let saved { Store.settings.set(saved, forKey: "shortcuts") }
            else { Store.settings.removeObject(forKey: "shortcuts") }
            keymap.adoptStored()
        }
        Store.settings.set([String: String](), forKey: "shortcuts")
        keymap.adoptStored()
        try test(keymap)
    }

    private let arc: [(Shortcut.Action, Hotkey)] = [
        // Rule 57: ⌥⌘← and ⌥⌘→ go to the previous and next space.
        (.previousSpace, Hotkey("←", [.option, .command])),
        (.nextSpace, Hotkey("→", [.option, .command])),
        // Rule 90: ⌥⌘↑ and ⌥⌘↓ go to the previous and next tab.
        (.previousTab, Hotkey("↑", [.option, .command])),
        (.nextTab, Hotkey("↓", [.option, .command])),
        // Rule 80: ⌥⌘V opens what is copied.
        (.pasteAndGo, Hotkey("v", [.option, .command])),
        // Rule 95: ⌃⌘N is a blank window; ⌘N and ⇧⌘N already are Arc's.
        (.blankWindow, Hotkey("n", [.control, .command])),
    ]
    /// Rule 19: ⇧⌘K clears Today.
    private let clearToday = Hotkey("k", [.shift, .command])

    @Test func arcKeysGiveArcsKeysAndResetPutsEveryKeyBack() throws {
        try withDefaults { keymap in
            #expect(!keymap.holds(.arc))
            #expect(keymap.apply(preset: .arc))
            for (action, key) in arc {
                #expect(keymap.keys(action) == key, "\(action)")
                #expect(keymap.action(for: key) == action, "\(action)")
            }
            #expect(keymap.keys(for: .clearToday) == clearToday)
            #expect(keymap.command(for: [clearToday]) == .clearToday)
            // Opal's own keys for these are gone, not left as second keys.
            #expect(keymap.action(for: Hotkey("→", [.control, .command])) == nil)
            #expect(keymap.action(for: Hotkey("]", [.shift, .command])) == nil)
            #expect(keymap.action(for: Hotkey("v", [.shift, .command])) == nil)
            // Unchanged where Arc's key is already Opal's.
            #expect(keymap.keys(.newWindow) == Hotkey("n", .command))
            #expect(keymap.keys(.privateTab) == Hotkey("n", [.shift, .command]))
            #expect(keymap.keys(.newSmallWindow) == Hotkey("n", [.option, .command]))
            #expect(keymap.holds(.arc))

            keymap.resetAll()
            #expect(keymap.chosen.isEmpty)
            #expect(!keymap.holds(.arc))
            for (action, _) in arc {
                #expect(keymap.keys(action) == Shortcut.byAction[action]?.key, "\(action)")
                #expect(keymap.isDefault(action), "\(action)")
            }
            #expect(keymap.keys(for: .clearToday) == nil)
            #expect(keymap.keys(.folderWithTabs) == Hotkey("n", [.control, .command]))
            #expect(keymap.keys(.fieldFavoriteUp) == Hotkey("↑", [.option, .command]))
        }
    }

    /// What loses its key to Arc's is said, as the recorder's Overwrite
    /// says it, and nothing else changes.
    @Test func onlyTheKeysArcTakesChange() throws {
        let before = Keymap.resolveAll(chosen: [:])
        let made = try #require(Keymap.applying(.arc, to: [:]))
        #expect(Set(made.displaced) == [
            Shortcut.Action.folderWithTabs.rawValue,
            Shortcut.Action.fieldAbout.rawValue,
            Shortcut.Action.fieldFavoriteUp.rawValue,
            Shortcut.Action.fieldFavoriteDown.rawValue,
        ])
        let after = Keymap.resolveAll(chosen: made.chosen)
        let touched = Set(arc.map(\.0.rawValue)).union(made.displaced)
        for (action, key) in before.actions where !touched.contains(action.rawValue) {
            #expect(after.actions[action] == key, "\(action) changed")
        }
        for (command, key) in before.commands where command != .clearToday {
            #expect(after.commands[command] == key, "\(command) changed")
        }
        for (action, key) in arc { #expect(after.actions[action] == key, "\(action)") }
        #expect(after.commands[.clearToday] == clearToday)
    }

    /// A key someone gave another action goes to Arc's, as Overwrite takes it.
    @Test func aKeyChosenBeforeIsTaken() throws {
        try withDefaults { keymap in
            let key = Hotkey("v", [.option, .command])
            keymap.set(key, for: .reader)
            #expect(keymap.keys(.reader) == key)
            #expect(keymap.apply(preset: .arc))
            #expect(keymap.keys(.pasteAndGo) == key)
            #expect(keymap.keys(.reader) == nil)
            #expect(keymap.chosen[Shortcut.Action.reader.rawValue] == "")
            // Changed since, it no longer is Arc's.
            keymap.set(Hotkey("→", [.control, .command]), for: .nextSpace)
            #expect(!keymap.holds(.arc))
        }
    }
}
