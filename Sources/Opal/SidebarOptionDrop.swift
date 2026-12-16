import AppKit

// Ported from Cra, Packages/CraCore/Sources/CraCore/SidebarOptionDrop.swift,
// (c) 2026 Victor Kildahl, MIT. `operations(_:)` is Opal's: the column's
// rows are carried by ColumnHand, not an NSDraggingSession, so the keys held
// are read off the event as macOS would narrow a drag's operations.

/// Arc copies a tab dragged with ⌥ held: the copy cursor shows while it moves, the tab stays where it was, a new tab of
/// the same page goes where it's let go, and that copy is the one open (Arc 1.175.0, measured 1 Dec 2026 on an offline
/// copy: ⌥-dragging "Page 2" below "Page 4" in a folder left Page 2 in place and saved a new Page 2 item there, #1067).
/// macOS narrows a drag's operations to copy while ⌥ is down.
enum SidebarOptionDrop {
    /// Where the drop would put the dragged row.
    enum Place: Sendable { case slot, folder, split, splitRow }

    /// Whether letting go copies the dragged row instead of moving it: a single tab (picked tabs, folders and splits
    /// move as before, unmeasured in Arc), with the drag allowing a copy and not a move (⌥ held), into a slot of a list
    /// or onto a folder. Combining into a split, or into a split row, moves as before.
    static func copies(allowsCopy: Bool, allowsMove: Bool, draggedIsTab: Bool, picked: Int, place: Place?) -> Bool {
        guard allowsCopy, !allowsMove, draggedIsTab, picked <= 1, let place else { return false }
        return place == .slot || place == .folder
    }

    /// What a drag allows with these keys held, as macOS narrows it: ⌥
    /// copy only, ⌘ neither (generic), none both.
    static func operations(_ flags: NSEvent.ModifierFlags) -> (allowsCopy: Bool, allowsMove: Bool) {
        if flags.contains(.command) { return (false, false) }
        if flags.contains(.option) { return (true, false) }
        return (true, true)
    }
}
