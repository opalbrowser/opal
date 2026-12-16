import AppKit
import Testing
@testable import Opal

// Ported from Cra, Packages/CraCore/Tests/CraCoreTests/CollapsedPinnedDropTests.swift
// and SidebarOptionDropTests.swift, (c) 2026 Victor Kildahl, MIT. The modifier
// keys' operations are Opal's (SidebarOptionDrop.operations).

/// With a space's pinned tabs collapsed into its name, a Today tab dragged onto the name pins (Cra #1014).
struct ColumnDragCollapsedPinnedDropTests {
    @Test func aTodayTabDraggedOntoTheCollapsedNamePins() {
        #expect(CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .today, sameSpace: true))
        // Expanded, the pinned section is in the list and takes the drop itself: the name doesn't.
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: false, blankWindow: false, dragged: .today, sameSpace: true))
        // A Blank Window has no pinned tabs.
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: true, dragged: .today, sameSpace: true))
        // Already pinned, or a favorite, or another space's tab: nothing for the name to do.
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .pinned, sameSpace: true))
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .favorites, sameSpace: true))
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .today, sameSpace: false))
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: nil, sameSpace: true))
    }

    /// Picked tabs go in together, in sidebar order; two panes of one split pin that split once.
    @Test func picksPinOnceEachInOrder() {
        #expect(CollapsedPinnedDrop.rows(["a", "split", "split", "b"]) == ["a", "split", "b"])
        #expect(CollapsedPinnedDrop.rows([String]()) == [])
    }
}

/// A tab dragged with ⌥ held is copied where it's let go, as in Arc 1.175 (Cra #1067).
struct ColumnDragOptionDropTests {
    @Test func anOptionDraggedTabIsCopiedIntoASlotOrAFolder() {
        // ⌥ held: macOS leaves the drag copy and takes move away.
        #expect(SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: .slot))
        #expect(SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 0, place: .folder))
        // No ⌥: the drag allows both, and the tab moves.
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: true, draggedIsTab: true, picked: 1, place: .slot))
        // ⌘ held narrows it to generic: no copy.
        #expect(!SidebarOptionDrop.copies(allowsCopy: false, allowsMove: false, draggedIsTab: true, picked: 1, place: .slot))
    }

    @Test func foldersSplitsPicksAndCombiningMoveAsBefore() {
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: false, picked: 1, place: .slot))
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 3, place: .slot))
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: .split))
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: .splitRow))
        // Let go where it changes nothing (next to itself): nothing to copy.
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: nil))
    }

    /// The keys held, read as macOS narrows a drag's operations.
    @Test func theKeysHeldNarrowTheDrag() {
        func reads(_ flags: NSEvent.ModifierFlags) -> String {
            let ops = SidebarOptionDrop.operations(flags)
            return (ops.allowsCopy ? "copy" : "") + (ops.allowsMove ? "move" : "")
        }
        #expect(reads([]) == "copymove")
        #expect(reads(.option) == "copy")
        #expect(reads([.option, .shift]) == "copy")
        #expect(reads(.command) == "")
        #expect(reads([.option, .command]) == "")
    }
}
