import AppKit

// The Library's keys while it is open, asked by the window's key monitor
// ahead of the page's and the tabs' (ContentView.take). Opening it is an
// ordinary shortcut, in Settings › Shortcuts with the rest (Shortcut.library).
//
// The same keys, in the same order, as the earlier Opal's Library takes them
// (search-browser/Sources/Opal/App.swift), read through this browser's keymap so a key
// given another shortcut in Settings is the one heard here.

@MainActor
enum LibraryKeys {
    /// True when the key was the Library's and nothing else should hear it.
    static func take(_ event: NSEvent, browser: Browser) -> Bool {
        guard event.type == .keyDown, browser.libraryOpen else { return false }
        let map = Keymap.shared
        let bare = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        // Escape: what is typed in the section's search goes first, then
        // the Library.
        if bare, event.keyCode == 53 {
            if !event.isARepeat { browser.escapeLibrary() }
            return true
        }
        // Settings, while it is the section open, has ⌘F for its search and
        // the keys Shortcuts' search takes as words (LibrarySettings.take).
        if browser.library.section == .settings, LibrarySettings.take(event, map: map) { return true }
        // Its own key puts it away, and so does Close Tab's: with the
        // Library up, ⌘W closes what is in front, and that is not a tab.
        if map.matches(event, .library) || map.matches(event, .closeTab) {
            if !event.isARepeat { browser.closeLibrary() }
            return true
        }
        // The field is what was asked for: the Library goes, and the key
        // goes on to open it as it always does.
        if map.matches(event, .openAddress) || map.matches(event, .newTab) {
            // With no tab in front the field waited under the Library and
            // is what ⌘T asks for: gone on, the key would put it away as a
            // second ⌘T does.
            let waited = map.matches(event, .newTab) && browser.active == nil
                && browser.fieldGuest == nil && browser.fieldShowing
            browser.closeLibrary()
            if waited { return true }
        }
        return false
    }
}
