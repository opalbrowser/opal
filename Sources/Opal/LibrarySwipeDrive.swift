import AppKit
import SwiftUI

// Two fingers bringing the Library in and taking it out (LibrarySwipe.swift
// has the reckoning). On the first space the swipe that would go to the
// space before it brings the Library in; in the Library the other way
// takes it out; and both go with the fingers.
//
// Nothing is laid out on the way (docs/state-observation.md, Reshape): the
// page is held aside by a transform on its layers (Reshape.hold), the
// panel is uncovered by its mask (LibraryPanelView.show), and the page's
// dim is its layer's opacity. All the way the window is laid out as for a
// Library that is open and has been given no room yet: the page at its
// full width, drawn as far aside as the Library is in. It is laid out
// once more when the motion lands with the Library in. Taking it out, the
// page is first given its room back, once, and held where it stood.
//
// One monitor hears every scroll of the app. The spaces' own catch
// (SpaceSwipe.Catch) asks here first, with the same event, so a gesture is
// never both a turn of the spaces and the Library's: whichever of the two
// monitors AppKit calls first, the answer for an event is worked out once.

@MainActor
final class LibrarySwipeDrive {
    static let shared = LibrarySwipeDrive()

    /// What was made of a scroll event.
    enum Heard {
        /// Nothing of the Library's.
        case no
        /// Not taken, and not the spaces' either: begun over the Library,
        /// it goes on to the list under it and nowhere else.
        case keepOut
        /// The Library's: nobody else hears it.
        case taken
    }

    // MARK: - one gesture

    private struct Gesture {
        weak var browser: Browser?
        var overTabs: Bool
        var overLibrary: Bool
        /// Not taken, it is still not the spaces': begun over the Library,
        /// or over the New Space panel.
        var kept = false
        var point: NSPoint
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var verdict = LibrarySwipe.Verdict.undecided
        /// Taken, and nothing follows it (Reduce Motion, or no room to
        /// slide into): how far it has gone, for when the fingers lift.
        var still = false
        var travel: CGFloat = 0
        var samples: [(time: TimeInterval, dx: CGFloat)] = []
    }

    private var gesture: Gesture?
    /// The momentum after a gesture that was taken is nobody's.
    private var swallowing = false
    private var last: (event: NSEvent, heard: Heard)?

    // MARK: - the Library on its way

    /// The Library somewhere between out and in: under the fingers, or
    /// let go and settling.
    private struct Drag {
        weak var browser: Browser?
        weak var window: NSWindow?
        /// The room the Library takes beside the column once it is in,
        /// the column's own width under it, and which way is in.
        var room: CGFloat
        var base: CGFloat
        var sign: CGFloat
        /// Where this stretch of the fingers began, and how far they have
        /// gone since.
        var start: CGFloat
        var travel: CGFloat = 0
        var reveal: CGFloat
        /// Let go: where to, from where, how fast, and since when.
        var goal: CGFloat?
        var from: CGFloat = 0
        var speed: CGFloat = 0
        var since: CFTimeInterval = 0
    }

    private var drag: Drag?
    private var timer: Timer?
    /// The window whose Library the fingers are moving: it opens and
    /// closes with nothing animated and no room made (Browser.openLibrary,
    /// closeLibrary), since all of that is done here.
    private weak var leading: Browser?
    func leads(_ browser: Browser) -> Bool { leading === browser }

    /// The page's dim in each window that has one.
    private let veils = NSHashTable<LibraryVeilView>.weakObjects()
    private var monitor: Any?
    private var resigned: Any?

    private init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            AppKitMainThread.sync { LibrarySwipeDrive.shared.hear(event) == .taken ? nil : event }
        }
        // Fingers that lift in another app are never heard lifting.
        resigned = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LibrarySwipeDrive.shared.lift() }
        }
    }

    // MARK: - hearing

    /// What this scroll event is to the Library, worked out once for each
    /// event however many ask.
    func hear(_ event: NSEvent) -> Heard {
        if let last, last.event === event || (last.event.timestamp == event.timestamp && last.event.phase == event.phase
            && last.event.momentumPhase == event.momentumPhase && last.event.window === event.window
            && last.event.scrollingDeltaX == event.scrollingDeltaX && last.event.scrollingDeltaY == event.scrollingDeltaY) {
            return last.heard
        }
        let heard = judge(event)
        last = (event, heard)
        return heard
    }

    /// A scroll event as far as the Library reads it, so a test can hand
    /// one over without a trackpad.
    struct Move {
        enum Phase {
            /// A wheel's notch or a smooth mouse's points: no gesture.
            case wheel
            /// Fingers resting, or down and moving; moving on; lifted.
            case rest, began, changed, ended
            /// The glide after them, and its last.
            case glide(last: Bool)
        }
        var phase: Phase
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var time: TimeInterval
        /// In the window's coordinates.
        var point: NSPoint
        /// Where the spaces' swipe is heard: read when a gesture begins.
        var overTabs = false
    }

    private func judge(_ event: NSEvent) -> Heard {
        guard event.type == .scrollWheel, let window = event.window,
              let browser = BrowserWindows.shared.browser(for: window) else { return .no }
        let phase: Move.Phase
        if !Swipe.isGesture(event) {
            phase = .wheel
        } else if event.phase == [] {
            phase = .glide(last: event.momentumPhase == .ended || event.momentumPhase == .cancelled)
        } else {
            switch event.phase {
            case .mayBegin: phase = .rest
            case .began: phase = .began
            case .changed: phase = .changed
            default: phase = .ended
            }
        }
        var move = Move(phase: phase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, time: event.timestamp, point: event.locationInWindow)
        switch phase {
        case .began: move.overTabs = SpaceSwipe.covers(event) && !BandView.claims(event)
        // A wheel's place matters only under the New Space panel, which
        // keeps it from the spaces.
        case .wheel where SpaceAdd.of(browser).isOpen: move.overTabs = SpaceSwipe.covers(event) && !BandView.claims(event)
        default: break
        }
        return take(move, in: browser, window: window)
    }

    func take(_ move: Move, in browser: Browser, window: NSWindow) -> Heard {
        let add = SpaceAdd.of(browser)
        // Over the Library, or over the New Space panel in the column's
        // place: what is not taken there is not the spaces' either.
        let over = browser.libraryOpen && covers(move.point, in: window, of: browser)
        let aside: Heard = over || (add.isOpen && move.overTabs) ? .keepOut : .no
        switch move.phase {
        case .wheel:
            // Never a swipe, and over the Library not the spaces' either.
            return aside
        case .glide(let last):
            guard swallowing else { return aside }
            if last { swallowing = false }
            return .taken
        case .rest, .began:
            // Fingers down again on a gesture whose end never came.
            lift()
            swallowing = false
            if case .began = move.phase {
                gesture = Gesture(browser: browser, overTabs: move.overTabs, overLibrary: over, point: move.point)
                gesture?.kept = aside == .keepOut
            }
            note("began tabs=\(move.overTabs) library=\(over)")
            // A trackpad's began carries the fingers' first move: judged
            // with it, before the spaces' catch takes its row by it.
            if case .began = move.phase, move.dx != 0 || move.dy != 0 {
                var first = move
                first.phase = .changed
                return take(first, in: browser, window: window)
            }
            return aside
        case .changed:
            guard var now = gesture, now.browser === browser else { return aside }
            defer { gesture = now }
            switch now.verdict {
            case .theirs: return now.kept ? .keepOut : .no
            case .opens, .closes, .adds, .dismisses: break
            case .undecided:
                now.dx += move.dx
                now.dy += move.dy
                now.verdict = LibrarySwipe.verdict(.init(
                    open: browser.libraryOpen, firstSpace: Self.onFirstSpace(browser),
                    overTabs: now.overTabs && NSEvent.pressedMouseButtons == 0, overLibrary: now.overLibrary,
                    dx: now.dx, dy: now.dy,
                    scrollsOn: now.overLibrary && scrollsOn(dx: now.dx, at: now.point, in: browser),
                    lastSpace: Self.onLastSpace(browser), adds: add.hints, adding: add.isOpen))
                note("verdict \(now.verdict) dx=\(Int(now.dx)) dy=\(Int(now.dy))")
                switch now.verdict {
                case .opens, .closes: now.still = !begin(now.verdict == .opens, in: browser, window: window)
                // Past the last space: the New Space hint under the fingers.
                case .adds: add.begin()
                // The panel's swipe back: nothing follows, far enough puts it away.
                case .dismisses: now.still = true
                case .theirs, .undecided: return now.kept ? .keepOut : .no
                }
                // What was gathered while it was being judged counts.
                follow(now.dx, at: move.time, gesture: &now)
                return .taken
            }
            follow(move.dx, at: move.time, gesture: &now)
            return .taken
        case .ended:
            guard let now = gesture, now.verdict != .undecided, now.verdict != .theirs else {
                gesture = nil
                return aside
            }
            gesture = nil
            swallowing = true
            release(now, at: move.time, in: browser)
            return .taken
        }
    }

    /// The first of the order is on screen: the Library lies before it.
    static func onFirstSpace(_ browser: Browser) -> Bool {
        browser.turnOrder.first?.id == browser.spaceID
    }

    /// The last of the order is on screen: past it a space can be made.
    static func onLastSpace(_ browser: Browser) -> Bool {
        browser.turnOrder.last?.id == browser.spaceID
    }

    /// Over the Library's panel or the page it dims.
    private func covers(_ point: NSPoint, in window: NSWindow, of browser: Browser) -> Bool {
        if let panel = browser.library.panel, panel.window === window, panel.convert(panel.bounds, to: nil).contains(point) { return true }
        return veils.allObjects.contains { $0.window === window && $0.convert($0.bounds, to: nil).contains(point) }
    }

    /// Something in the panel under the fingers scrolls sideways and can
    /// still go their way: the Spaces section's row of cards.
    private func scrollsOn(dx: CGFloat, at point: NSPoint, in browser: Browser) -> Bool {
        guard let panel = browser.library.panel else { return false }
        var queue: [NSView] = [panel]
        while let view = queue.popLast() {
            if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor,
               scroll.convert(scroll.bounds, to: nil).contains(point), let content = scroll.documentView {
                let shown = scroll.documentVisibleRect
                if LibrarySwipe.scrolls(dx: dx, offset: shown.minX - content.bounds.minX, visible: shown.width, content: content.bounds.width) {
                    return true
                }
            }
            queue.append(contentsOf: view.subviews)
        }
        return false
    }

    // MARK: - under the fingers

    /// The Library starts to follow these fingers, in or out. False where
    /// nothing can follow: Reduce Motion, or no room to slide into.
    private func begin(_ opening: Bool, in browser: Browser, window: NSWindow) -> Bool {
        // Caught on its way by new fingers: it goes on from where it shows.
        if var held = drag, held.browser === browser, Reshape.holding {
            timer?.invalidate()
            timer = nil
            held.start = held.reveal
            held.travel = 0
            held.goal = nil
            drag = held
            return true
        }
        guard !LibraryMotion.reduced else { return false }
        if opening {
            lead(browser) { browser.openLibrary() }
        } else {
            // A slide still under way lands first: the room is what shows.
            Reshape.landNow(in: window)
        }
        guard let section = browser.library.section else { return false }
        let base = browser.sideShown
        let room = max(0, browser.libraryWidth(for: section) - base)
        guard room > 0.5 else { return false }
        let start: CGFloat = opening ? 0 : 1
        drag = Drag(browser: browser, window: window, room: room, base: base, sign: browser.flank.sign, start: start, reveal: start)
        // A page's question over the window held with the page (Reshape.asides).
        let held = Reshape.hold(in: window, by: shift(start), aside: true, lay: {
            // Taking it out: the page gets its room back now, once, and
            // is held where it stood.
            if !opening { browser.layLibraryRoom(0) }
        }, land: { [weak self] in self?.landed() })
        guard held else {
            drag = nil
            return false
        }
        show(start)
        return true
    }

    private func follow(_ dx: CGFloat, at time: TimeInterval, gesture now: inout Gesture) {
        now.travel += dx
        now.samples.append((time, dx))
        now.samples.removeAll { time - $0.time > LibrarySwipe.recent }
        if now.verdict == .adds {
            if let browser = now.browser { SpaceAdd.of(browser).follow(travel: now.travel) }
            return
        }
        guard !now.still, var held = drag, held.goal == nil, Reshape.holding else { return }
        held.travel += dx
        held.reveal = max(0, LibrarySwipe.reveal(from: held.start, travel: held.travel, width: held.room) ?? 0)
        drag = held
        show(held.reveal)
    }

    /// The fingers lift.
    private func release(_ now: Gesture, at time: TimeInterval, in browser: Browser) {
        if now.verdict == .adds {
            note("add travel=\(Int(now.travel))")
            SpaceAdd.of(browser).release()
            return
        }
        // The panel's swipe back goes the way the Library comes in.
        let opening = now.verdict == .opens || now.verdict == .dismisses
        guard !now.still, var held = drag, held.goal == nil, Reshape.holding else {
            guard now.still else { return }
            // Nothing followed: far enough, and it opens or closes the
            // way the button does.
            let rested = now.samples.last.map { time - $0.time > LibrarySwipe.rest } ?? true
            let pace = rested ? 0 : LibrarySwipe.velocity(samples: now.samples, width: 1)
            let flick = abs(pace) > LibrarySwipe.stillFlickSpeed && (pace > 0) == opening
            note("still travel=\(Int(now.travel)) flick=\(flick)")
            guard LibrarySwipe.stillCommits(travel: now.travel, opening: opening, flick: flick) else { return }
            if now.verdict == .dismisses {
                SpaceAdd.of(browser).cancel()
            } else if opening {
                browser.openLibrary()
            } else {
                browser.closeLibrary()
            }
            return
        }
        held.speed = LibrarySwipe.speed(samples: now.samples, liftedAt: time, width: held.room)
        held.goal = LibrarySwipe.target(reveal: held.reveal, velocity: held.speed)
        held.from = held.reveal
        held.since = CACurrentMediaTime()
        drag = held
        note("release reveal=\(String(format: "%.2f", held.reveal)) speed=\(String(format: "%.2f", held.speed)) goal=\(Int(held.goal ?? -1))")
        settle()
    }

    /// Fingers that will not be heard lifting (gone to another app, down
    /// again with no end between): what they held goes to the nearer end.
    func lift() {
        // The New Space hint they held springs back.
        if let now = gesture, now.verdict == .adds, let browser = now.browser { SpaceAdd.of(browser).letGo() }
        gesture = nil
        guard var held = drag, held.goal == nil else { return }
        held.speed = 0
        held.goal = LibrarySwipe.target(reveal: held.reveal, velocity: 0)
        held.from = held.reveal
        held.since = CACurrentMediaTime()
        drag = held
        settle()
    }

    /// The rest of the way on the spring, from the fingers' speed: a few
    /// layers moved each frame, nothing laid out until it is there.
    private func settle() {
        timer?.invalidate()
        let tick = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            MainActor.assumeIsolated { LibrarySwipeDrive.shared.step() }
        }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }

    private func step() {
        guard var held = drag, let goal = held.goal, Reshape.holding else {
            timer?.invalidate()
            timer = nil
            return
        }
        // Slowed with the Library's other curves in a test world.
        let t = CGFloat((CACurrentMediaTime() - held.since) / Reshape.slow)
        held.reveal = LibrarySwipe.settle(from: held.from, velocity: held.speed, to: goal, at: t)
        drag = held
        if LibrarySwipe.isSettled(from: held.from, velocity: held.speed, to: goal, at: t, width: held.room) || t > 2 {
            Reshape.landHold()
        } else {
            show(max(0, held.reveal))
        }
    }

    /// How far aside the page is drawn with the Library `r` of the way in:
    /// by as much as its edge would stand further in, were it laid out for
    /// that much of the Library.
    private func shift(_ r: CGFloat) -> CGSize {
        guard let held = drag, let browser = held.browser else { return .zero }
        let edge = browser.libraryEdge(room: max(0, r) * held.room) - browser.libraryEdge(room: 0)
        return CGSize(width: edge * held.sign, height: 0)
    }

    /// The page, the panel's edge and the dim, where reveal `r` has them.
    private func show(_ r: CGFloat) {
        guard let held = drag, let browser = held.browser else { return }
        Reshape.hold(by: shift(r))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let panel = browser.library.panel { dress(panel, held, r) }
        for veil in veils.allObjects where veil.window === held.window {
            veil.layer?.opacity = Float(LibrarySwipe.veil(reveal: r))
        }
        CATransaction.commit()
    }

    private func dress(_ panel: LibraryPanelView, _ held: Drag, _ r: CGFloat) {
        panel.show(LibrarySwipe.extent(reveal: r, base: held.base, library: held.base + held.room))
        panel.alphaValue = LibrarySwipe.panelAlpha(reveal: r, docked: held.base > 0)
    }

    /// The panel made while the fingers bring it in: where they have it,
    /// from its first frame.
    func made(_ panel: LibraryPanelView, in state: LibraryState) {
        guard let held = drag, held.browser?.library === state else { return }
        dress(panel, held, max(0, held.reveal))
    }

    /// The page's dim made: kept to be moved, and under the fingers as
    /// far up as they are from its first frame.
    func made(_ veil: LibraryVeilView) {
        veils.add(veil)
        guard let held = drag else { return }
        veil.layer?.opacity = Float(LibrarySwipe.veil(reveal: held.reveal))
    }

    /// The motion is over, or something else needs the window as it will
    /// be (Reshape.landNow, another slide starting): the Library in, with
    /// its room, or out. Run inside Reshape's own commit, which lays the
    /// window out for it and lets the page go.
    private func landed() {
        timer?.invalidate()
        timer = nil
        guard let held = drag else { return }
        drag = nil
        guard let browser = held.browser else { return }
        let state = browser.library
        // Landed by someone else with the fingers still down (the window
        // resized, a section picked by a key): the Library is open.
        let opens = (held.goal ?? 1) == 1 && state.section != nil
        note("landed \(opens ? "in" : "out")")
        for veil in veils.allObjects where veil.window === held.window { veil.layer?.opacity = opens ? 1 : 0 }
        if opens {
            browser.layLibraryRoom(held.room)
            state.panel?.alphaValue = 1
            state.panel?.show(held.base + held.room)
        } else {
            state.panel?.show(held.base)
            if state.section != nil { lead(browser) { browser.closeLibrary() } }
        }
    }

    private func lead(_ browser: Browser, _ act: () -> Void) {
        leading = browser
        act()
        leading = nil
    }

    // MARK: - for the bench

    private(set) var trace: [String] = []
    private func note(_ line: @autoclosure () -> String) {
        guard Store.testing else { return }
        trace.append(line())
        if trace.count > 40 { trace.removeFirst(trace.count - 40) }
    }

    /// Where the fingers have the Library, for `bench library`.
    var bench: [String: Any] {
        var out: [String: Any] = ["following": drag != nil && drag?.goal == nil, "settling": drag?.goal != nil,
                                  "holding": Reshape.holding, "trace": trace]
        if let drag {
            out["reveal"] = Double(drag.reveal)
            out["room"] = Double(drag.room)
            // Where the page is drawn, its layers asked, not its layout.
            if let page = drag.browser?.active?.builtPage, let layer = page.layer, let root = drag.window?.contentView?.layer {
                out["pageDrawn"] = Double(layer.convert(CGPoint.zero, to: root).x)
                out["pageLaid"] = Double(page.convert(page.bounds, to: nil).minX)
            }
            if let panel = drag.browser?.library.panel {
                out["extent"] = Double(panel.drawnExtent)
                out["alpha"] = Double(panel.alphaValue)
            }
        }
        return out
    }
}
