import AppKit

// Arc's keys for what Opal already does, given in one press from Settings ›
// Shortcuts (Arc Keys), and every key back with Reset beside it.
//
// The table is Arc's as Cra keeps it, `Sources/Cra/App/KeyBindings.swift`
// (Cra, (c) 2026 Victor Kildahl, MIT), checked against Meridian's ARC_SPEC
// rules 19, 57, 80, 90 and 95. Only the keys that differ from Opal's own are
// in it. Left out, for actions Opal doesn't have: ⌘. (focus the sidebar),
// ⌃⇧1 to ⌃⇧4 (a split's panes), ⌃⇧− (close a split pane) and ⌃Space
// (reveal the tab, a key macOS keeps for input sources).

struct KeyPreset {
    let name: String
    /// Each action's key under the preset; nil takes its key away.
    let actions: [Shortcut.Action: Hotkey?]
    let commands: [Command: Hotkey?]

    static let arc = KeyPreset(name: "Arc", actions: [
        // Rule 57.
        .previousSpace: Hotkey("←", [.option, .command]),
        .nextSpace: Hotkey("→", [.option, .command]),
        // Rule 90: in the sidebar's order. Arc also keeps ⇧⌘[ and ⇧⌘],
        // which an action here can't have beside a key of its own.
        .previousTab: Hotkey("↑", [.option, .command]),
        .nextTab: Hotkey("↓", [.option, .command]),
        // Rule 80.
        .pasteAndGo: Hotkey("v", [.option, .command]),
        // Rule 95: ⌘N and ⇧⌘N are Opal's already.
        .blankWindow: Hotkey("n", [.control, .command]),
    ], commands: [
        // Rule 19.
        .clearToday: Hotkey("k", [.shift, .command]),
    ])
}

extension Keymap {
    /// What `chosen` becomes with `preset` in it, and the actions and
    /// commands whose keys it took, as the recorder's Overwrite takes a
    /// key from every owner. Nil when the keys as they would resolve are
    /// not the preset's: a key App Shortcuts gives one of its actions.
    static func applying(_ preset: KeyPreset, to chosen: [String: String],
                         system: [Shortcut.Action: Hotkey] = [:]) -> (chosen: [String: String], displaced: [String])? {
        let before = resolveAll(chosen: chosen, system: system)
        var next = chosen
        for (action, key) in preset.actions {
            next[action.rawValue] = key == Shortcut.byAction[action]?.key ? nil : key?.stored ?? ""
        }
        for (command, key) in preset.commands {
            next[command.shortcutID] = key == command.defaultHotkey ? nil : key?.stored ?? ""
        }
        // Each preset key, as its owner hears it: a command in the browser's.
        let given: [(Shortcut.Action, Hotkey)] = preset.actions.compactMap { action, key in key.map { (action, $0) } }
            + preset.commands.compactMap { _, key in key.map { (.duplicate, $0) } }
        func taken(_ owner: Shortcut.Action, _ key: Hotkey) -> Bool {
            given.contains { conflicts($0.0, $0.1, owner, key) }
        }
        var displaced: [String] = []
        for (action, key) in before.actions where preset.actions.index(forKey: action) == nil && taken(action, key) {
            next[action.rawValue] = ""
            displaced.append(action.rawValue)
        }
        for (command, key) in before.commands where preset.commands.index(forKey: command) == nil && taken(.duplicate, key) {
            next[command.shortcutID] = ""
            displaced.append(command.shortcutID)
        }
        let after = resolveAll(chosen: next, system: system)
        guard preset.actions.allSatisfy({ after.actions[$0.key] == $0.value }),
              preset.commands.allSatisfy({ after.commands[$0.key] == $0.value }) else { return nil }
        return (next, displaced.sorted())
    }

    /// The preset's keys, written into the choices and saved once. False,
    /// with nothing changed, where App Shortcuts holds one of its actions.
    @discardableResult func apply(preset: KeyPreset) -> Bool {
        guard let made = Self.applying(preset, to: chosen, system: appShortcuts) else { return false }
        replaceChosen(with: made.chosen)
        return true
    }

    /// Whether every key of the preset is what its action answers to now.
    func holds(_ preset: KeyPreset) -> Bool {
        preset.actions.allSatisfy { keys($0.key) == $0.value }
            && preset.commands.allSatisfy { keys(for: $0.key) == $0.value }
    }

    /// Every action and command back to the key it comes with.
    func resetAll() { replaceChosen(with: [:]) }
}
