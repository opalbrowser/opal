import Foundation

// The kept tabs folded under the space's name from ⌘T, as Arc's "Collapse
// Pinned" and "Expand Pinned" fold its pinned section from the command bar
// (ARC_SPEC rule 16). The name's own click is `Folders.toggleSpace`.

extension Folders {
    /// Whether the space on screen can fold under its name: its name is in
    /// the column to unfold it again, and it has kept tabs or folders.
    func canFold(in browser: Browser) -> Bool {
        browser.prefs.sidebar && browser.namesSpaces && !browser.blank
            && browser.spaceID != Space.mailID && keeps
    }

    /// Folded, or unfolded, on the name's own clock; nothing when it already is.
    func fold(_ shut: Bool) {
        guard let browser, isShut(browser.spaceID, in: browser) != shut else { return }
        if shut, !canFold(in: browser) { return }
        toggleSpace()
    }
}
