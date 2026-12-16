import CoreGraphics
import Foundation

// The Library as the page before the first space: two fingers that would go
// to the space before the first bring the Library in, and the other way
// takes it out, under the fingers all the way. This file is the reckoning
// alone, nothing of AppKit: how far in the Library is for the fingers'
// travel, how it gives past either end, where it goes when they lift and on
// what spring, and which gesture is the Library's at all. What moves the
// window by it is LibrarySwipeDrive.swift.
//
// The reveal, the rubber band, the release rule, the spring and the panel's
// width on the way are lifted from Cra, measured there against Arc 1.17x
// (Packages/CraCore/Sources/CraCore/LibrarySwipe.swift), under its license:
//
//   MIT License. Copyright (c) 2026 Victor Kildahl.
//   Permission is hereby granted, free of charge, to any person obtaining a
//   copy of this software and associated documentation files (the
//   "Software"), to deal in the Software without restriction, including
//   without limitation the rights to use, copy, modify, merge, publish,
//   distribute, sublicense, and/or sell copies of the Software, and to
//   permit persons to whom the Software is furnished to do so, subject to
//   the following conditions: The above copyright notice and this
//   permission notice shall be included in all copies or substantial
//   portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT
//   WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO
//   THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
//   NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
//   LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
//   OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
//   WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
//
// Cra's widths (LibraryWidth.swift) are not taken: the panel's width here
// is the design's own (LibraryMetrics.width).

/// The reveal is 0 on the space, 1 with the Library in, past 1 while it
/// gives.
enum LibrarySwipe {
    // MARK: - from Cra

    /// The settle's spring, critically damped: Arc's, within 1 % of its
    /// travel in about 0.2 s.
    static let omega: CGFloat = 2 * .pi / CGFloat(response)
    static let response: TimeInterval = 0.205
    /// A release faster than this (reveals a second) goes its way whatever
    /// the position.
    static let flickSpeed: CGFloat = 0.8

    /// The reveal for `travel` points of the fingers (more than none toward
    /// the Library) from `start`, the Library's way being `width` long;
    /// nil once it is past the space on a swipe that counts from the
    /// space. A swipe counts from where it began, or for one that caught
    /// the Library sliding, from where the slide was `toward`. Out of the
    /// Library at rest it gives way.
    static func reveal(from start: CGFloat, travel: CGFloat, width: CGFloat, toward: CGFloat? = nil) -> CGFloat? {
        let r = start + travel / max(1, width)
        if r < 0 { return (toward ?? start) == 0 ? nil : -band(-r) }
        return r > 1 ? 1 + band(r - 1) : r
    }

    /// The rubber band past either end: AppKit's resistance curve, halved.
    static func band(_ x: CGFloat) -> CGFloat { (1 - 1 / (x * 0.55 + 1)) * 0.5 }

    /// How much of the panel shows at reveal `r`: the column's `base`
    /// width on the space, the `library`'s with it in, in proportion
    /// between, and on with the rubber band. (Cra's `sidebarWidth`.)
    static func extent(reveal r: CGFloat, base: CGFloat, library: CGFloat) -> CGFloat {
        base + (library - base) * max(0, r)
    }

    /// What was under the Library fades as it comes: whole until it is 5 %
    /// in, gone at 57.5 % (Cra's `contentAlpha`, read from Arc frame by
    /// frame).
    static let contentFade: ClosedRange<CGFloat> = 0.05...0.575
    static func contentAlpha(reveal r: CGFloat) -> CGFloat {
        min(1, max(0, 1 - (r - contentFade.lowerBound) / (contentFade.upperBound - contentFade.lowerBound)))
    }

    /// Where a released swipe settles: a flick goes its way, else past
    /// halfway opens. `velocity` in reveals a second, more than none
    /// toward the Library.
    static func target(reveal r: CGFloat, velocity: CGFloat) -> CGFloat {
        abs(velocity) > flickSpeed ? (velocity > 0 ? 1 : 0) : (r > 0.5 ? 1 : 0)
    }

    /// The fingers' speed in reveals a second from the last moments'
    /// moves.
    static func velocity(samples: [(time: TimeInterval, dx: CGFloat)], width: CGFloat) -> CGFloat {
        guard let first = samples.first, let last = samples.last, last.time - first.time > 0.004 else { return 0 }
        return samples.reduce(0) { $0 + $1.dx } / CGFloat(last.time - first.time) / max(1, width)
    }

    /// The settle `t` seconds after release from reveal `r` moving at
    /// `velocity` reveals a second.
    static func settle(from r: CGFloat, velocity: CGFloat, to target: CGFloat, at t: CGFloat) -> CGFloat {
        let x0 = r - target
        return target + (x0 + (velocity + omega * x0) * t) * exp(-omega * t)
    }

    /// The settle's speed `t` seconds after release, so fingers that catch
    /// it take it over without a jolt.
    static func settleVelocity(from r: CGFloat, velocity: CGFloat, to target: CGFloat, at t: CGFloat) -> CGFloat {
        (velocity - omega * (velocity + omega * (r - target)) * t) * exp(-omega * t)
    }

    /// The settle has come to rest: within a quarter point of `target` and
    /// nearly still.
    static func isSettled(from r: CGFloat, velocity: CGFloat, to target: CGFloat, at t: CGFloat, width: CGFloat) -> Bool {
        let x = settle(from: r, velocity: velocity, to: target, at: t)
        let speed = abs(x - settle(from: r, velocity: velocity, to: target, at: t - 0.01)) * 100 * width
        return abs(x - target) * width < 0.25 && speed < 5
    }

    // MARK: - this browser's own

    /// What is known of a gesture when it is judged: whether the Library
    /// is open, whether the space on screen is the first of the order,
    /// where the gesture began, how far the fingers have gone so far, and
    /// whether something under them still scrolls sideways the way they go.
    struct Start: Equatable {
        var open: Bool
        var firstSpace: Bool
        /// Begun where the space swipe is heard: over the column, or the
        /// strip's capsule.
        var overTabs: Bool
        /// Begun over the Library's panel or the page it dims.
        var overLibrary: Bool
        var dx: CGFloat
        var dy: CGFloat
        var scrollsOn: Bool
        /// The other end of the order (SpaceAddSwipe): the space on screen
        /// is the last, a space can be made in this window's column, and
        /// the New Space panel is open there already.
        var lastSpace = false
        var adds = false
        var adding = false
    }

    enum Verdict: Equatable {
        /// Not enough of a move yet to say.
        case undecided
        /// The Library's: it comes in, or goes out, under these fingers.
        case opens, closes
        /// Someone else's for the whole gesture: the spaces', a list's, a
        /// row of cards'.
        case theirs
        /// Past the last space: the New Space hint comes in under these
        /// fingers; and, the panel open, the swipe back that puts it away.
        case adds, dismisses
    }

    /// Whose gesture it is.
    ///
    /// The Library put away: the first move that is a move decides, more
    /// across than down and toward the space before, exactly as the space
    /// swipe beside it decides (SpaceSwipe.Catch), so the two never both
    /// take one. `dx` is the trackpad's own: more than none is the way to
    /// the space before, whichever side the column is on and whichever way
    /// the Mac scrolls.
    ///
    /// The Library open: a few points first (Swipe.axis: 6, and 1.3 across
    /// for 1 down), since a list is scrolled here far more often than the
    /// Library is swiped away, and a slanted start must stay the list's.
    static func verdict(_ start: Start) -> Verdict {
        if start.open {
            guard start.overLibrary else { return .theirs }
            let x = abs(start.dx), y = abs(start.dy)
            guard x + y > 6 else { return .undecided }
            guard x > y * 1.3 else { return .theirs }
            return start.scrollsOn ? .theirs : .closes
        }
        guard start.dx != 0 || start.dy != 0 else { return .undecided }
        guard start.overTabs, abs(start.dx) > abs(start.dy) else { return .theirs }
        // The New Space panel in the column's place: the swipe back puts
        // it away, and nothing else is heard there.
        if start.adding { return start.dx > 0 ? .dismisses : .theirs }
        if start.dx > 0 { return start.firstSpace ? .opens : .theirs }
        // The other end: past the last space, where one can be made.
        return start.lastSpace && start.adds ? .adds : .theirs
    }

    /// Whether something that scrolls sideways can still go the way the
    /// fingers ask: `offset` of its `content` is out of sight before what
    /// is `visible`. Fingers with more than no `dx` bring what lies before.
    static func scrolls(dx: CGFloat, offset: CGFloat, visible: CGFloat, content: CGFloat) -> Bool {
        guard content > visible + 1 else { return false }
        return dx > 0 ? offset > 0.5 : offset + visible < content - 0.5
    }

    /// The page's dim at reveal `r`, of its own.
    static func veil(reveal r: CGFloat) -> CGFloat { min(1, max(0, r)) }

    /// The panel's opacity at reveal `r`. In a docked column's place it
    /// comes up through the column as the column's rows fade under Arc's
    /// Library; with no column under it, it is only uncovered.
    static func panelAlpha(reveal r: CGFloat, docked: Bool) -> CGFloat {
        docked ? 1 - contentAlpha(reveal: r) : 1
    }

    /// The fingers' speed when they lift at `liftedAt`: none if they
    /// rested first (SpacePaging.speed's rule).
    static func speed(samples: [(time: TimeInterval, dx: CGFloat)], liftedAt: TimeInterval, width: CGFloat) -> CGFloat {
        guard let last = samples.last, liftedAt - last.time <= rest else { return 0 }
        return velocity(samples: samples.filter { liftedAt - $0.time <= recent }, width: width)
    }
    static let recent: TimeInterval = 0.06
    static let rest: TimeInterval = 0.045

    /// With Reduce Motion nothing follows the fingers: when they lift, far
    /// enough the right way opens or closes it, or a flick a little way,
    /// by the measures the space swipe uses where its row cannot slide
    /// (SpacePull.reach, enough, flickEnough).
    static func stillCommits(travel: CGFloat, opening: Bool, flick: Bool) -> Bool {
        let toward = opening ? travel : -travel
        let far = toward / stillReach
        return far >= stillEnough || (flick && far >= stillFlick)
    }
    static let stillReach: CGFloat = 110
    static let stillEnough: CGFloat = 0.4
    static let stillFlick: CGFloat = 0.15
    /// Points a second that count as a flick there.
    static let stillFlickSpeed: CGFloat = 600
}
