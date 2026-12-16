import CoreGraphics
import Foundation
import Testing
@testable import Opal

// The swipe past the last space (G5): which gesture is it, how far along
// it is, and what shows there. The mirror of the Library before the first
// space, so it is judged by the same claim (LibrarySwipe.verdict).

/// Which gesture brings the New Space hint, and which puts the panel away.
struct SpaceAddClaimTests {
    private func swipe(last: Bool = true, adds: Bool = true, adding: Bool = false, first: Bool = false,
                       tabs: Bool = true, dx: CGFloat, dy: CGFloat = 0) -> LibrarySwipe.Verdict {
        LibrarySwipe.verdict(.init(open: false, firstSpace: first, overTabs: tabs, overLibrary: false,
                                   dx: dx, dy: dy, scrollsOn: false, lastSpace: last, adds: adds, adding: adding))
    }

    /// On the last space the swipe toward a next space, of which there is
    /// none, is the hint's.
    @Test func theLastSpacesSwipeOnBringsTheHint() {
        #expect(swipe(dx: -3) == .adds)
    }

    /// Anywhere else in the order it switches spaces, as before.
    @Test func otherSpacesStillSwitch() {
        #expect(swipe(last: false, dx: -3) == .theirs)
    }

    /// The other way on the last space goes to the space before, or, with
    /// one space only, brings the Library (G2).
    @Test func theOtherWayIsNotTheHints() {
        #expect(swipe(dx: 3) == .theirs)
        #expect(swipe(first: true, dx: 3) == .opens)
    }

    /// Where no space can be made (Spaces off, a private window, no column
    /// to put the panel in) the swipe is left as it was.
    @Test func nothingWhereNoSpaceCanBeMade() {
        #expect(swipe(adds: false, dx: -3) == .theirs)
    }

    /// Only over the tabs, and only sideways.
    @Test func onlyOverTheTabsAndSideways() {
        #expect(swipe(tabs: false, dx: -30) == .theirs)
        #expect(swipe(dx: -3, dy: 9) == .theirs)
    }

    /// With the panel open the swipe back puts it away, on the first space
    /// too, where it would have brought the Library; the swipe on does
    /// nothing, and never a second hint.
    @Test func withThePanelOpenTheSwipeBackPutsItAway() {
        #expect(swipe(adding: true, dx: 3) == .dismisses)
        #expect(swipe(adding: true, first: true, dx: 3) == .dismisses)
        #expect(swipe(adding: true, dx: -3) == .theirs)
        #expect(swipe(adding: true, dx: 2, dy: -8) == .theirs)
    }
}

/// How far along the swipe is and what the column shows there, as drawn
/// (design-newspace: the swipe part way, and far enough).
struct SpaceAddLookTests {
    /// The fingers' way toward a next space, as a share of the reach; the
    /// other way is nothing.
    @Test func alongIsTheFingersShareOfTheReach() {
        #expect(SpaceAddSwipe.along(travel: 0) == 0)
        #expect(SpaceAddSwipe.along(travel: 40) == 0)
        #expect(abs(SpaceAddSwipe.along(travel: -SpaceAddSwipe.reach / 2) - 0.5) < 0.0001)
        #expect(abs(SpaceAddSwipe.along(travel: -SpaceAddSwipe.reach) - 1) < 0.0001)
    }

    /// Zen's mark: ready at 0.8 of the way, where the ring is full.
    @Test func readyAtFourFifthsWhereTheRingIsFull() {
        #expect(SpaceAddSwipe.enough == 0.8)
        #expect(!SpaceAddSwipe.ready(0.79))
        #expect(SpaceAddSwipe.ready(0.8))
        #expect(SpaceAddSwipe.ready(1.4))
        #expect(SpaceAddSwipe.fill(0) == 0)
        #expect(abs(SpaceAddSwipe.fill(0.4) - 0.5) < 0.0001)
        #expect(SpaceAddSwipe.fill(0.8) == 1)
        #expect(SpaceAddSwipe.fill(2) == 1)
    }

    /// The rows go aside 70 points by the time it is ready, and fade to a
    /// quarter: 31 points and 0.59 at 45 percent, as the first board has it.
    @Test func theRowsSlideAwayAndFade() {
        #expect(SpaceAddSwipe.rowsShift(0) == 0)
        #expect(abs(SpaceAddSwipe.rowsShift(0.45) - 31.5) < 0.0001)
        #expect(SpaceAddSwipe.rowsShift(1) == 70)
        #expect(SpaceAddSwipe.rowsFade(0) == 1)
        #expect(abs(SpaceAddSwipe.rowsFade(0.45) - 0.5909) < 0.001)
        #expect(SpaceAddSwipe.rowsFade(1) == 0.25)
    }

    /// The hint comes in from the column's edge: its ring's middle 53
    /// points in at 45 percent and 89 when ready, as drawn; unseen at rest.
    @Test func theHintComesInFromTheEdge() {
        #expect(abs(SpaceAddSwipe.hintCenter(0.45) - 53) < 0.6)
        #expect(abs(SpaceAddSwipe.hintCenter(1) - 89) < 0.6)
        #expect(SpaceAddSwipe.hintCenter(0) < SpaceAddSwipe.hintCenter(0.45))
        #expect(SpaceAddSwipe.hintFade(0) == 0)
        #expect(SpaceAddSwipe.hintFade(0.45) == 1)
    }

    /// Letting go makes the panel only when ready; a flick short of it
    /// springs back, since a space is not made by accident.
    @Test func onlyReadyOpensThePanel() {
        #expect(!SpaceAddSwipe.opens(along: 0.5))
        #expect(SpaceAddSwipe.opens(along: 0.8))
    }

    /// The name a new space is offered, and its key: one past the spaces
    /// there are, and none past the ninth.
    @Test func theNameAndKeyOffered() {
        #expect(SpaceAddSwipe.offeredName(spaces: 3) == "Space 4")
        #expect(SpaceAddSwipe.shortcut(spaces: 3) == "Shortcut: Control-4")
        #expect(SpaceAddSwipe.shortcut(spaces: 8) == "Shortcut: Control-9")
        #expect(SpaceAddSwipe.shortcut(spaces: 9) == nil)
    }
}
