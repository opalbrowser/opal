import AppKit
import Testing
@testable import Opal

// A slide is its own window's: another window's slide, or a browser with no
// window at all, must not land it before its time. One slot for the whole
// app once did, and the Library's slide in one window was snapped to its end
// whenever anything slid anywhere else (LibraryMotionTests failed beside
// NativeControlTests, whose window-less browsers move their head band).
@MainActor
@Suite(.serialized)
struct ReshapeWindowsTests {
    /// A window with one carrier in it, layer-backed, as the page's card is.
    @MainActor private final class Fixture {
        let window: NSWindow
        let page: NSView

        init() {
            window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            root.wantsLayer = true
            page = NSView(frame: NSRect(x: 20, y: 20, width: 300, height: 200))
            page.wantsLayer = true
            root.addSubview(page)
            window.contentView = root
            Reshape.carriers.add(page)
        }

        var sliding: Bool { page.layer?.animation(forKey: "reshape.slide") != nil }

        func close() {
            Reshape.landNow()
            Reshape.carriers.remove(page)
            window.contentView = nil
            window.close()
        }
    }

    @Test func aBrowserWithNoWindowLandsNoOtherWindowsSlide() {
        let a = Fixture()
        defer { a.close() }
        var landed = 0
        Reshape.slide(in: a.window, by: CGSize(width: 120, height: 0), pace: .reshape) { landed += 1 }
        #expect(a.sliding)
        #expect(landed == 0)

        // A browser with no window moving its head band (Browser.moveHead).
        var other = 0
        Reshape.slide(in: nil, down: 30, pace: .arrive) { other += 1 }
        #expect(other == 1, "with no window, its own change is laid at once")
        #expect(a.sliding, "and the other window's slide goes on")
        #expect(landed == 0)
    }

    @Test func anotherWindowsSlideLandsNotThisOne() {
        let a = Fixture(), b = Fixture()
        defer { a.close(); b.close() }
        var landedA = 0, landedB = 0
        Reshape.slide(in: a.window, by: CGSize(width: 120, height: 0), pace: .reshape) { landedA += 1 }
        Reshape.slide(in: b.window, by: CGSize(width: -80, height: 0), pace: .reshape) { landedB += 1 }
        #expect(a.sliding && b.sliding, "both on their way")
        #expect(landedA == 0 && landedB == 0)

        // A second slide in the same window still lands the first: each
        // starts from a window laid out where it shows.
        Reshape.slide(in: a.window, by: CGSize(width: 40, height: 0), pace: .reshape) {}
        #expect(landedA == 1, "the first in its own window landed")
        #expect(landedB == 0 && b.sliding, "the other window's untouched")
    }

    /// Over the whole window and placed against the page, as a page's
    /// question is (AskView): it goes with the page only when the Library
    /// pushes the page aside.
    @MainActor private final class Aside: NSView, ReshapeAside {
        var told = 0
        /// Its layer still drawn where it was carried when it was told.
        var carriedWhenTold: Bool?

        func follow() {
            told += 1
            carriedWhenTold = layer.map { !CATransform3DIsIdentity($0.transform) }
        }
    }

    /// A page's question goes aside with the page when the Library takes
    /// room, and is told to stand against the page again once the window is
    /// laid out where the page lands, in the same commit, while it is still
    /// drawn where it was carried. Down under the band with the lights it
    /// stays with its tab: it is not the page's to carry there.
    @Test func whatGoesAsideGoesWithTheLibraryAlone() throws {
        let a = Fixture()
        defer { a.close() }
        let root = try #require(a.window.contentView)
        let aside = Aside(frame: root.bounds)
        aside.wantsLayer = true
        root.addSubview(aside)
        Reshape.asides.add(aside)
        defer { Reshape.asides.remove(aside) }
        func slid() -> Bool { aside.layer?.animation(forKey: "reshape.slide") != nil }

        // Down under the band with the lights (Browser.moveHead).
        Reshape.slide(in: a.window, down: 30, pace: .arrive) {}
        #expect(a.sliding && !slid(), "the page down, the question where it was")
        Reshape.landNow(in: a.window)
        #expect(aside.told == 0)

        // Aside, by the Library.
        var landed = 0
        Reshape.slide(in: a.window, by: CGSize(width: 120, height: 0), pace: .reshape, aside: true) { landed += 1 }
        #expect(a.sliding && slid(), "aside with the page")
        #expect(aside.told == 0, "nothing to stand against until the page lands")
        Reshape.landNow(in: a.window)
        #expect(landed == 1 && aside.told == 1, "told once it landed")
        #expect(aside.carriedWhenTold == true, "while still drawn where it was carried")
        #expect(aside.layer.map { CATransform3DIsIdentity($0.transform) } == true, "and let go after")

        // Home: the window laid out first, the question told, then both
        // drawn from where they were.
        var laid = 0
        Reshape.settle(in: a.window, from: CGSize(width: 120, height: 0), pace: .reshape, aside: true) { laid += 1 }
        #expect(laid == 1 && aside.told == 2)
        #expect(a.sliding && slid(), "home with the page")
        Reshape.landNow(in: a.window)
    }

    @Test func landNowInAWindowLandsThatWindowAlone() {
        let a = Fixture(), b = Fixture()
        defer { a.close(); b.close() }
        var landedA = 0, landedB = 0
        Reshape.slide(in: a.window, by: CGSize(width: 120, height: 0), pace: .reshape) { landedA += 1 }
        Reshape.slide(in: b.window, by: CGSize(width: 120, height: 0), pace: .reshape) { landedB += 1 }
        Reshape.landNow(in: a.window)
        #expect(landedA == 1 && !a.sliding)
        #expect(landedB == 0 && b.sliding)
        Reshape.landNow()
        #expect(landedB == 1 && !b.sliding, "and with no window named, every one")
    }
}
