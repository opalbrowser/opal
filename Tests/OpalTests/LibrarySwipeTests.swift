import CoreGraphics
import Foundation
import Testing
@testable import Opal

// The first part is Cra's LibrarySwipeTests (MIT, Copyright (c) 2026 Victor
// Kildahl), for the logic lifted with it (LibrarySwipe.swift): the numbers
// are Cra's own. The second part is this browser's: which gesture is the
// Library's, and what shows at each point of the way.

/// The swipe into the Library moves like a space swipe: the Library is the
/// page before the first space.
struct LibrarySwipeTests {
    /// The panel's edge moves with the fingers, point for point.
    @Test func followsTheFingersOneToOne() {
        #expect(LibrarySwipe.reveal(from: 0, travel: 208.5, width: 417) == 0.5)
        #expect(LibrarySwipe.reveal(from: 1, travel: -208.5, width: 417) == 0.5)
    }

    @Test func goingTheOtherWayFromTheSpaceIsASpaceSwipe() {
        #expect(LibrarySwipe.reveal(from: 0, travel: -10, width: 347) == nil)
    }

    /// Out of the Library at rest it gives way past the space.
    @Test func outOfTheLibraryItGivesPastTheSpace() {
        #expect(LibrarySwipe.reveal(from: 1, travel: -500, width: 400)! < 0)
        #expect(LibrarySwipe.reveal(from: 0.8, travel: -400, width: 400, toward: 1)! < 0)
        #expect(LibrarySwipe.reveal(from: 0.2, travel: -100, width: 400, toward: 0) == nil)
    }

    /// Past either end it gives way like the space swipe: never more than
    /// half a page.
    @Test func rubberBandsPastEitherEnd() {
        let past = LibrarySwipe.reveal(from: 0, travel: 347 * 3, width: 347)!
        #expect(past > 1 && past < 1.5)
        let out = LibrarySwipe.reveal(from: 1, travel: -417 * 3, width: 417)!
        #expect(out < 0 && out > -0.5)
        #expect(LibrarySwipe.reveal(from: 0, travel: 347 * 1.2, width: 347)! < 1.2)
    }

    @Test(arguments: [
        (0.4, 0.0, 0.0), (0.6, 0.0, 1.0),
        (0.2, 1.0, 1.0), (0.8, -1.0, 0.0), (0.4, 0.5, 0.0),
    ])
    func whereItSettles(reveal: Double, velocity: Double, target: Double) {
        #expect(LibrarySwipe.target(reveal: CGFloat(reveal), velocity: CGFloat(velocity)) == CGFloat(target))
    }

    @Test func velocityFromRecentSamples() {
        let samples: [(time: Double, dx: CGFloat)] = [(1.00, 10), (1.02, 10), (1.04, 10)]
        #expect(abs(LibrarySwipe.velocity(samples: samples, width: 375) - 2) < 0.001)
        #expect(LibrarySwipe.velocity(samples: [(1, 5)], width: 375) == 0)
    }

    /// Critically damped, so it never overshoots, and it picks up the
    /// release speed.
    @Test func settlesLikeASpaceSwipe() {
        var previous: CGFloat = 0.6
        for i in 1...60 {
            let x = LibrarySwipe.settle(from: 0.6, velocity: 0, to: 1, at: CGFloat(i) / 120)
            #expect(x <= 1 && x >= previous)
            previous = x
        }
        #expect(LibrarySwipe.settle(from: 0.6, velocity: 3, to: 1, at: 0.02) > LibrarySwipe.settle(from: 0.6, velocity: 0, to: 1, at: 0.02))
        #expect(!LibrarySwipe.isSettled(from: 0.6, velocity: 0, to: 1, at: 0.05, width: 347))
        #expect(LibrarySwipe.isSettled(from: 0.6, velocity: 0, to: 1, at: 1, width: 347))
    }

    /// Within 1 % of the way in 0.22 s and not before 0.15 s (Arc's spring,
    /// as Cra measured it).
    @Test func settlesAsFastAsArcs() {
        let left = { (t: CGFloat) in 1 - LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: t) }
        #expect(left(0.22) < 0.01)
        #expect(left(0.15) > 0.02)
        #expect(abs(LibrarySwipe.omega - 30.6) < 0.2)
        #expect(LibrarySwipe.isSettled(from: 0, velocity: 0, to: 1, at: 0.34, width: 347))
    }

    /// A settle caught by the fingers, or turned around, goes on at the
    /// speed it had.
    @Test func settleVelocityIsTheSlope() {
        #expect(LibrarySwipe.settleVelocity(from: 0, velocity: 2, to: 1, at: 0) == 2)
        for t: CGFloat in [0.02, 0.1, 0.3] {
            let slope = (LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: t + 0.0005)
                - LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: t - 0.0005)) / 0.001
            #expect(abs(LibrarySwipe.settleVelocity(from: 0, velocity: 0, to: 1, at: t) - slope) < 0.001)
        }
    }

    /// The panel widens with the reveal from the column's width to its own,
    /// and on with the rubber band.
    @Test func thePanelWidensWithTheReveal() {
        #expect(LibrarySwipe.extent(reveal: 0, base: 260, library: 860) == 260)
        #expect(LibrarySwipe.extent(reveal: 0.5, base: 260, library: 860) == 560)
        #expect(LibrarySwipe.extent(reveal: 1, base: 260, library: 860) == 860)
        #expect(LibrarySwipe.extent(reveal: -0.2, base: 260, library: 860) == 260)
        #expect(LibrarySwipe.extent(reveal: 1.1, base: 260, library: 860) > 860)
    }
}

/// Which gesture is the Library's.
struct LibrarySwipeClaimTests {
    private func closed(first: Bool = true, tabs: Bool = true, dx: CGFloat, dy: CGFloat = 0) -> LibrarySwipe.Verdict {
        LibrarySwipe.verdict(.init(open: false, firstSpace: first, overTabs: tabs, overLibrary: false,
                                   dx: dx, dy: dy, scrollsOn: false))
    }

    private func open(over: Bool = true, dx: CGFloat, dy: CGFloat = 0, scrollsOn: Bool = false) -> LibrarySwipe.Verdict {
        LibrarySwipe.verdict(.init(open: true, firstSpace: true, overTabs: true, overLibrary: over,
                                   dx: dx, dy: dy, scrollsOn: scrollsOn))
    }

    /// On the first space the swipe toward the space before it opens the
    /// Library; the other way is the spaces' own.
    @Test func theFirstSpacesSwipeBackOpensIt() {
        #expect(closed(dx: 3) == .opens)
        #expect(closed(dx: -3) == .theirs)
    }

    /// On any other space both ways switch spaces, as before.
    @Test func otherSpacesStillSwitch() {
        #expect(closed(first: false, dx: 3) == .theirs)
        #expect(closed(first: false, dx: -3) == .theirs)
    }

    /// Only where the space swipe is heard: over the tabs, not the page.
    @Test func onlyOverTheTabs() {
        #expect(closed(tabs: false, dx: 30) == .theirs)
    }

    /// The tabs' own scroll, up and down, is not taken: the first move
    /// decides, as it does for the space swipe beside it.
    @Test func aScrollOfTheTabsIsNotTaken() {
        #expect(closed(dx: 1, dy: 4) == .theirs)
        #expect(closed(dx: 0, dy: 0) == .undecided)
    }

    /// In the Library a sideways swipe is taken once it is clearly
    /// sideways, a few points in.
    @Test func inTheLibraryASidewaysSwipeClosesIt() {
        #expect(open(dx: -2) == .undecided)
        #expect(open(dx: -9, dy: 1) == .closes)
        #expect(open(dx: -9, dy: 1) == .closes)
    }

    /// A list scrolled up or down, a little slanted, is the list's.
    @Test func aVerticalScrollInAListIsNotTaken() {
        #expect(open(dx: -3, dy: 9) == .theirs)
        #expect(open(dx: -6, dy: 6) == .theirs)
    }

    /// Something under the fingers that still scrolls that way keeps the
    /// swipe (the Spaces section's cards); at its end the Library takes it.
    @Test func aSidewaysScrollerKeepsItUntilItsEnd() {
        #expect(open(dx: -12, scrollsOn: true) == .theirs)
        #expect(open(dx: -12, scrollsOn: false) == .closes)
    }

    /// Begun outside the Library (the strip of tabs above it) it is not
    /// the Library's.
    @Test func notOutsideTheLibrary() {
        #expect(open(over: false, dx: -12) == .theirs)
    }

    /// Whether a sideways scroller can still go the way the fingers ask:
    /// `dx` as the trackpad gives it, more than none showing what lies
    /// before, less what lies after.
    @Test func whetherAScrollerCanStillGo() {
        // At its start: nothing before, more after.
        #expect(!LibrarySwipe.scrolls(dx: 5, offset: 0, visible: 400, content: 1000))
        #expect(LibrarySwipe.scrolls(dx: -5, offset: 0, visible: 400, content: 1000))
        // At its end.
        #expect(LibrarySwipe.scrolls(dx: 5, offset: 600, visible: 400, content: 1000))
        #expect(!LibrarySwipe.scrolls(dx: -5, offset: 600, visible: 400, content: 1000))
        // Nothing to scroll.
        #expect(!LibrarySwipe.scrolls(dx: -5, offset: 0, visible: 400, content: 400))
    }
}

/// What shows on the way, and what Reduce Motion does instead.
struct LibrarySwipeLookTests {
    /// The page's dim follows the reveal and stops at its own.
    @Test func theVeilFollows() {
        #expect(LibrarySwipe.veil(reveal: 0) == 0)
        #expect(LibrarySwipe.veil(reveal: 0.5) == 0.5)
        #expect(LibrarySwipe.veil(reveal: 1.2) == 1)
        #expect(LibrarySwipe.veil(reveal: -0.1) == 0)
    }

    /// Over a docked column the panel comes up through it as it opens;
    /// with no column under it there is nothing to come up through.
    @Test func thePanelComesUpThroughTheColumn() {
        #expect(LibrarySwipe.panelAlpha(reveal: 0, docked: true) == 0)
        #expect(LibrarySwipe.panelAlpha(reveal: 0.03, docked: true) == 0)
        let half = LibrarySwipe.panelAlpha(reveal: 0.3, docked: true)
        #expect(half > 0.4 && half < 0.6)
        #expect(LibrarySwipe.panelAlpha(reveal: 0.6, docked: true) == 1)
        #expect(LibrarySwipe.panelAlpha(reveal: 0, docked: false) == 1)
    }

    /// With Reduce Motion nothing follows: far enough, or a flick a little
    /// way, and it opens or closes when the fingers lift.
    @Test func withReduceMotionAThresholdDecides() {
        #expect(LibrarySwipe.stillCommits(travel: 50, opening: true, flick: false))
        #expect(!LibrarySwipe.stillCommits(travel: 30, opening: true, flick: false))
        #expect(LibrarySwipe.stillCommits(travel: 20, opening: true, flick: true))
        #expect(!LibrarySwipe.stillCommits(travel: 10, opening: true, flick: true))
        // The wrong way never does.
        #expect(!LibrarySwipe.stillCommits(travel: -200, opening: true, flick: true))
        #expect(LibrarySwipe.stillCommits(travel: -50, opening: false, flick: false))
        #expect(!LibrarySwipe.stillCommits(travel: 50, opening: false, flick: false))
    }

    /// Fingers that rested before lifting have no speed.
    @Test func aRestBeforeLiftingIsNoFlick() {
        let moving: [(time: Double, dx: CGFloat)] = [(1.00, 10), (1.02, 10), (1.04, 10)]
        #expect(LibrarySwipe.speed(samples: moving, liftedAt: 1.05, width: 375) > 1.5)
        #expect(LibrarySwipe.speed(samples: moving, liftedAt: 1.30, width: 375) == 0)
    }
}
