import AppKit
import Combine
import SwiftUI

// Past the last space (G5): the swipe that would go to a next space, where
// there is none, brings a New Space hint in from the column's edge, and
// let go far enough it opens the New Space panel in the column's place
// (NewSpacePanel.swift). The mirror of the Library before the first space,
// heard by the same drive and judged by the same claim (LibrarySwipeDrive,
// LibrarySwipe.verdict).
//
// The behavior is Zen's (its add-space swipe: a ring that fills, ready at
// 0.8 of the way, a tap of the trackpad as it becomes ready and as it stops
// being ready), read for what it does and written here. The numbers of the
// look are the approved boards' (design-newspace).
//
// Nothing of the column is laid out on the way: its rows are one layer,
// moved and faded (ColumnPages), and only the hint's own small view reads
// how far the fingers are.

/// The reckoning, with nothing of the window in it.
enum SpaceAddSwipe {
    /// How far the fingers go, in points, for the whole of the way.
    static let reach: CGFloat = 160
    /// Zen's mark: this share of the way, and letting go makes the panel.
    static let enough: CGFloat = 0.8

    /// How far along the fingers are, 1 the whole reach. `travel` is the
    /// trackpad's own, less than none toward a next space; the other way
    /// is nothing.
    static func along(travel: CGFloat) -> CGFloat { max(0, -travel) / reach }

    /// How much of the ring is drawn: full where it is ready.
    static func fill(_ along: CGFloat) -> CGFloat { min(1, max(0, along) / enough) }

    static func ready(_ along: CGFloat) -> Bool { along >= enough }

    /// Letting go opens the panel only when ready: a flick short of it
    /// springs back, since a space is not made by accident.
    static func opens(along: CGFloat) -> Bool { ready(along) }

    /// The rows aside, in points, and how much of them shows, for a ring
    /// `fill` drawn: 70 points and a quarter by the time it is ready.
    static func rowsShift(_ fill: CGFloat) -> CGFloat { 70 * min(1, max(0, fill)) }
    static func rowsFade(_ fill: CGFloat) -> CGFloat { max(0.25, 1 - min(1, max(0, fill)) / 1.1) }

    /// The middle of the hint's ring, in from the column's edge it comes
    /// from, and how much of the hint shows.
    static func hintCenter(_ fill: CGFloat) -> CGFloat { 23.5 + 65.5 * min(1, max(0, fill)) }
    static func hintFade(_ fill: CGFloat) -> CGFloat { min(1, max(0, fill) / 0.25) }

    /// The name a new space is offered, as Settings › Spaces offers it, and
    /// the key it will have: none past the ninth.
    static func offeredName(spaces: Int) -> String { "Space \(spaces + 1)" }
    static func shortcut(spaces: Int) -> String? { spaces < 9 ? "Shortcut: Control-\(spaces + 1)" : nil }
}

/// One window's New Space: the hint under the fingers, then the panel and
/// the space it drafts. Kept beside the browser, not in it.
@MainActor
final class SpaceAdd: ObservableObject {
    private static let all = NSMapTable<Browser, SpaceAdd>.weakToStrongObjects()

    static func of(_ browser: Browser) -> SpaceAdd {
        if let have = all.object(forKey: browser) { return have }
        let made = SpaceAdd(browser)
        all.setObject(made, forKey: browser)
        return made
    }

    private weak var browser: Browser?
    private init(_ browser: Browser) { self.browser = browser }

    // MARK: - the hint

    /// The hint is up, under the fingers or on its way back.
    @Published private(set) var hinting = false
    /// How much of its ring is drawn, and whether letting go makes the panel.
    @Published private(set) var fill: CGFloat = 0
    @Published private(set) var ready = false
    private var along: CGFloat = 0

    // MARK: - the panel

    /// The space being drafted, in Settings › Spaces' own model: the panel
    /// is open while there is one.
    @Published private(set) var form: SpaceForm?
    var isOpen: Bool { form != nil }
    /// The look the draft began with: the window takes the draft's color
    /// once it is another, or picked by hand.
    private var began: SpacePaint?
    /// The window wears the draft's look over its own.
    private var washed = false { didSet { if !washed, tone != nil { tone = nil } } }
    /// That look as the panel's words wear it: the ink of the color under
    /// them, not of the space still on screen. Nil while nothing is worn.
    @Published private(set) var tone: Tone?
    private var watching: AnyCancellable?
    /// What the bench reads of the last one made.
    private(set) var made: UUID?

    /// A space can be made in this window's column now: spaces shown, the
    /// column docked and on its own rows, nothing over it.
    var available: Bool {
        guard let browser else { return false }
        return ColumnKit.on && browser.spacesShown && browser.sideShown > 0 && !browser.inMail && !browser.libraryOpen
    }

    /// Where the swipe past the last space is heard.
    var hints: Bool { available && !isOpen }

    // MARK: - under the fingers

    func begin() {
        guard hints else { return }
        hinting = true
        set(0)
    }

    /// The fingers have gone `travel` points, less than none toward a next space.
    func follow(travel: CGFloat) {
        guard hinting else { return }
        set(SpaceAddSwipe.along(travel: travel))
    }

    /// The fingers lift: the panel, or back.
    func release() {
        guard hinting else { return }
        if SpaceAddSwipe.opens(along: along), open() { return }
        back()
    }

    /// Fingers that will not be heard lifting: back.
    func letGo() { back() }

    private func set(_ along: CGFloat) {
        self.along = along
        let drawn = SpaceAddSwipe.fill(along)
        if fill != drawn { fill = drawn }
        let now = SpaceAddSwipe.ready(along)
        if ready != now {
            ready = now
            // Zen's: a tap as it becomes ready, and as it stops being ready.
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            taps += 1
        }
        rows(drawn)
    }
    /// Taps asked of the trackpad, for the bench.
    private(set) var taps = 0

    private func back() {
        guard hinting else { return }
        along = 0
        withAnimation(LibraryMotion.reduced ? nil : Motion.settle) {
            fill = 0
            ready = false
            hinting = false
        }
        rows(0, over: LibraryMotion.reduced ? 0 : 0.25)
    }

    /// The column's rows where a ring `fill` drawn has them: one layer
    /// moved and faded, nothing laid out. With Reduce Motion they only fade.
    private func rows(_ fill: CGFloat, over duration: CFTimeInterval = 0) {
        guard let browser, let layer = ColumnPages.of(browser)?.layer else { return }
        let shift = LibraryMotion.reduced ? 0 : -SpaceAddSwipe.rowsShift(fill)
        let to = CATransform3DMakeTranslation(shift, 0, 0)
        let fade = Float(SpaceAddSwipe.rowsFade(fill))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if duration > 0 {
            let from = layer.presentation() ?? layer
            let pace = CAMediaTimingFunction(name: .easeOut)
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: from.transform)
            move.toValue = NSValue(caTransform3D: to)
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = from.opacity
            show.toValue = fade
            for animation in [move, show] {
                animation.duration = duration
                animation.timingFunction = pace
            }
            layer.add(move, forKey: "spaceadd.move")
            layer.add(show, forKey: "spaceadd.fade")
        } else {
            layer.removeAnimation(forKey: "spaceadd.move")
            layer.removeAnimation(forKey: "spaceadd.fade")
        }
        layer.transform = to
        layer.opacity = fade
        CATransaction.commit()
    }

    // MARK: - the panel

    /// The panel in the column's place, its name ready to type. False
    /// where there is no column to put it in: Settings › Spaces has the
    /// same page.
    @discardableResult
    func open() -> Bool {
        guard let browser, available else { return false }
        if isOpen { return true }
        // What else has the column or the keys gives way, as it does to
        // the Library (Browser.openLibrary).
        if browser.editing { browser.dismiss() }
        browser.cancelTabEdit()
        if browser.hoard.openAt != nil { browser.hoard.openAt = nil }
        let draft = SpaceForm(new: browser)
        began = draft.paint
        made = nil
        // A turn later: what changed is in the form by then.
        watching = draft.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.looked() }
        }
        along = 0
        withAnimation(LibraryMotion.reduced ? nil : Motion.settle) {
            form = draft
            hinting = false
            fill = 0
            ready = false
        }
        // The foot's dots: a hollow one for the space being made.
        browser.objectWillChange.send()
        // The rows are out of sight under it by then: back where they rest.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.hinting else { return }
            self.rows(0)
        }
        return true
    }

    /// Whether the draft's look is one that was chosen: picked by hand, or
    /// no longer the one it began with (a name typed suggests one).
    var chosen: Bool {
        guard let form else { return false }
        return form.swatchByHand || form.paint != began
    }

    /// The window wears the draft's look while it is being picked, as it
    /// wears a new space's in the tray (SpaceTray.preview): on a color,
    /// where a window wears its space's look at all.
    func looked() {
        guard let browser, let form else { return }
        guard chosen, let paint = SpaceWash.grounded(form.paint, in: browser) else {
            if washed {
                washed = false
                browser.spaceWash.clear(from: 1, duration: 0.2)
            }
            return
        }
        let ink = Tone(paint.color, lifted: true, glass: paint.glass)
        if tone != ink { tone = ink }
        if washed {
            browser.spaceWash.show(paint, opacity: 1)
        } else {
            washed = true
            browser.spaceWash.show(paint, opacity: 0)
            browser.spaceWash.fill(from: 0, duration: 0.2)
        }
    }

    /// Escape, Cancel, the cross, the swipe back: the draft is dropped and
    /// nothing is left of it.
    func cancel() {
        guard let browser, isOpen else { return }
        watching = nil
        began = nil
        if washed {
            washed = false
            browser.spaceWash.clear(from: 1, duration: 0.2)
        }
        withAnimation(LibraryMotion.reduced ? nil : Motion.settle) { form = nil }
        rows(0)
        browser.objectWillChange.send()
        handBackKeys()
    }

    /// The name a draft with none typed is shown, and the key the space
    /// will have.
    var offeredName: String { SpaceAddSwipe.offeredName(spaces: browser?.spaces.count ?? 0) }
    var shortcut: String? { SpaceAddSwipe.shortcut(spaces: browser?.turnOrder.count ?? 0) }

    /// As drawn: Create Space waits for a name.
    var creates: Bool {
        form.map { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    /// Return, or Create Space: the space made as Settings › Spaces makes
    /// it (SpaceForm.make), and the window in it.
    func create() {
        guard let browser, let form, creates else { return }
        let lit = washed
        watching = nil
        began = nil
        washed = false
        // Colors of its own show on a color, as picking them in Settings does.
        if !form.colors.isEmpty { browser.prefs.backdrop = .color }
        withAnimation(LibraryMotion.reduced ? nil : Motion.settle) { self.form = nil }
        rows(0)
        made = form.make(in: browser, named: offeredName, show: true, washed: lit)
        // The window already wore its look: worn under the preview, which
        // then goes with nothing to cross (SpaceTray.make).
        if lit { browser.spaceWash.hide() }
        browser.objectWillChange.send()
        handBackKeys()
    }

    /// The keys back where they were, a turn later, as the Library hands
    /// them back (Browser.closeLibrary).
    private func handBackKeys() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let browser = self.browser, !self.isOpen, !browser.libraryOpen, browser.editingTab == nil else { return }
            if browser.fieldShowing {
                browser.askFocus()
            } else if let page = browser.active?.builtPage, let window = page.window {
                window.makeFirstResponder(page)
            }
        }
    }

    // MARK: - for the bench

    var bench: [String: Any] {
        var out: [String: Any] = ["available": available, "hinting": hinting, "fill": Double(fill), "ready": ready,
                                  "open": isOpen, "creates": creates, "taps": taps, "chosen": chosen, "washed": washed]
        if let browser {
            out["spaces"] = browser.spaces.map(\.name)
            out["current"] = browser.space.name
            if let layer = ColumnPages.of(browser)?.layer {
                out["rowsShift"] = Double((layer.presentation() ?? layer).transform.m41)
                out["rowsFade"] = Double((layer.presentation() ?? layer).opacity)
            }
            if let made, let space = browser.spaces.first(where: { $0.id == made }) {
                let peer = browser.spaces.first { $0.id != made && $0.profileID == space.profileID }
                out["made"] = ["name": space.name, "icon": space.icon, "swatch": space.paint?.picked.rawValue ?? "",
                               "search": space.search ?? "default", "own": space.ownSignIns, "sameAs": peer?.name ?? "",
                               "downloads": DownloadFolder.custom(for: made)?.path ?? "default",
                               "current": browser.spaceID == made] as [String: Any]
            }
        }
        if let form {
            out["form"] = ["name": form.name, "placeholder": offeredName, "icon": form.icon, "swatch": form.swatch.rawValue,
                           "search": form.search ?? "default",
                           "signins": form.profile.flatMap { id in browser?.spaces.first { $0.id == id }?.name } ?? "own",
                           "downloads": form.downloadFolder?.path ?? "default", "shortcut": shortcut ?? ""] as [String: Any]
        }
        return out
    }
}
