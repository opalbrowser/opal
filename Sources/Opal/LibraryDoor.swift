import SwiftUI

/// The Library's door in the column's foot: a click opens it at the section
/// last looked at (Browser.openLibrary). Modelled on Mail's door there
/// (MailDoor), and after the earlier Opal's foot button
/// (search-browser/Sources/Opal/LibraryFootButton.swift).
///
/// It is the downloads' button too. The one that stood beside it
/// (HoardSlot) is retired: the Library's Downloads has its place (owner,
/// 2026-12-07). Its cards are back, under the pointer resting on this door
/// (HoardStack; owner, 2026-12-10). So what that button showed is shown
/// here, by the same parts (HoardBadge, Hoard.swift): the ring of what is
/// coming, in the button's place; the file that just came in, risen out of
/// its corner; a failure's red. Files in the air land on it (Hoard.home).
/// And while any of that is there, a click opens the Library at Downloads
/// (Browser.pressLibraryDoor), on the door or on the file risen out of it.
struct LibraryDoor: View {
    let browser: Browser
    /// Heard only when a download starts, lands, fails or ends: the ring's
    /// steps go to the badge's own layers (Hoard.Gauge).
    @ObservedObject private var hoard: Hoard
    @ObservedObject private var shortcut = Keymap.shared.slot(.library)
    /// The pointer is on the file that waits by the door.
    @State private var onFile = false
    /// Where this door stands, to say so again under the pointer.
    @State private var place: CGRect?

    init(browser: Browser) {
        self.browser = browser
        hoard = browser.hoard
    }

    var body: some View {
        Door(icon: "books.vertical", hot: onFile, help: "Library", keys: shortcut.keys?.text ?? "") { browser.pressLibraryDoor() }
            // A file lands: the door takes it in, down a little and back,
            // as the downloads' own mark did (HoardButton).
            .keyframeAnimator(initialValue: CGFloat(0), trigger: hoard.bumps) { door, dip in
                door.offset(y: dip)
            } keyframes: { _ in
                CubicKeyframe(2, duration: 0.1)
                SpringKeyframe(0, duration: 0.3, spring: Spring(response: 0.26, dampingRatio: 0.62))
            }
            // In the door's place and past its edges, taking no presses and
            // no room.
            .overlay {
                HoardBadge(hoard: hoard, gauge: hoard.gauge, top: false)
                    .frame(width: HoardBadge.room, height: HoardBadge.room)
                    .allowsHitTesting(false)
            }
            // The file that just came in is the door's too. It stands past
            // the door's square, where it took nothing: a click on it is a
            // click on the door, and the pointer on it lights the door
            // (Hoard.risen; the rows under it leave it the pointer).
            .overlay {
                if hoard.risen != nil {
                    let rise = HoardBadgeView.fileAt(top: false)
                    Button { browser.pressLibraryDoor() } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .frame(width: HoardBadgeView.icon, height: HoardBadgeView.icon)
                    .offset(x: rise.width, y: rise.height)
                    .onHover {
                        onFile = $0
                        hoard.hover(.side, $0)
                    }
                    .onDisappear { onFile = false }
                    .accessibilityHidden(true)
                }
            }
            // Where files in the air come down, and where the latest come
            // up from under the pointer (Hoard.present, HoardStack).
            // More than one door is made (a space's column coming in has
            // its own): the one last laid out, or under the pointer, is the
            // one. A door going takes nothing with it: the copy that goes
            // is often the last to have spoken, and the door that stays
            // would be left with nowhere for its cards to come up from.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                place = frame
                claim(frame)
            }
            // The pointer resting on the door: the latest downloads come up
            // out of it, as Arc's do, and go once it has left them and the
            // door (Hoard.hover). A click is still for all of them, in the
            // Library. They were retired with the downloads' own button on
            // 2026-12-07 and asked back by the owner on 2026-12-10.
            .onHover { inside in
                if inside, let place { claim(place) }
                hoard.hover(.side, inside)
            }
            .accessibilityLabel("Library")
            .accessibilityValue(hoard.fresh ? LibraryDoor.said(hoard) : "")
    }

    private func claim(_ frame: CGRect) {
        hoard.home = frame
        hoard.frames[.side] = frame
    }

    /// What the badge shows, in words.
    @MainActor static func said(_ hoard: Hoard) -> String {
        let going = hoard.going.count
        if going > 0 { return going == 1 ? "1 download in progress" : "\(going) downloads in progress" }
        if hoard.unseen { return "A download failed" }
        return hoard.landed ? "Download finished" : ""
    }
}

extension Hoard {
    /// Something of the downloads nobody has looked at yet: one coming,
    /// one just in whose file still waits by the button, or one that
    /// failed. While it is so the Library's button leads to Downloads.
    var fresh: Bool { !going.isEmpty || filling || landed || unseen }
}

extension Browser {
    /// The foot's button: the Library put away if it is open; opened at
    /// Downloads while a download is coming, has just come in or has
    /// failed unseen; at the section last looked at otherwise.
    func pressLibraryDoor() {
        if libraryOpen {
            closeLibrary()
        } else if hoard.fresh {
            showDownloads()
        } else {
            openLibrary()
        }
    }

    /// The Library at Downloads: where every button of the downloads leads
    /// now, the chip's and the strip's too (Hoard.press).
    func showDownloads() {
        if hoard.openAt != nil { hoard.openAt = nil }
        openLibrary(at: .downloads)
    }

    /// Where a file in the air comes down while the Library is open, in the
    /// window's points from its bottom left (Hoard.landing): the rail's
    /// Downloads. The panel covers the foot's button, and a file flown into
    /// it vanished under the panel; the rail's well is in sight the whole
    /// time the Library is out, it is the first of the panel uncovered as
    /// it comes, it says where the file went, and a click there lists it.
    /// With Downloads open it is the lit tab, and the file's row comes into
    /// the list beside it as the file lands. Nil while the Library is away
    /// or going, or its rail not yet laid out: the foot's button then, or
    /// the strip's, as before.
    var libraryLanding: CGPoint? {
        guard library.section != nil, let panel = library.panel, panel.window != nil,
              let well = library.downloadsWell, !well.isEmpty else { return nil }
        var spot = CGPoint(x: well.midX, y: well.midY)
        // Scrolled out of the rail's sight in a short window: at the end of
        // the rail it went past, still on the panel.
        if let shown = library.railShown, shown.height > well.height {
            spot.y = min(max(spot.y, shown.minY + well.height / 2), shown.maxY - well.height / 2)
        }
        return panel.host.convert(spot, to: nil)
    }
}
