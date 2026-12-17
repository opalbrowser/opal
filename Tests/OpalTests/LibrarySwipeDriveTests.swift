import AppKit
import SwiftUI
import Testing
@testable import Opal

// Nested in LibraryTests, one after another with it and with
// LibraryMotionTests: all three write the layout's settings.
extension LibraryTests {
    /// Two fingers bringing the Library in and taking it out, in the real
    /// window body, off screen (LibrarySwipeDrive). No trackpad: the moves
    /// are handed to the drive as it reads them off a scroll event. What is
    /// asked is what the motion promises: the page is drawn aside as far as
    /// the fingers have gone and is not laid out on the way, the panel's
    /// edge is on the same line, and it lands in or out by the release rule.
    @MainActor
    @Suite(.serialized, .alone(.spacesList, .side))
    struct LibrarySwipeDriveTests {
        @MainActor
        private final class Fixture {
            let id = UUID()
            let browser: Browser
            let window: NSWindow
            let host: NSHostingView<ContentView>
            let tab: Opal.Tab
            private let kept: [(String, Any?)]
            private let policy: NSApplication.ActivationPolicy
            private var time: TimeInterval = 100

            init(flank: Flank) throws {
                try #require(Store.testing && Store.unitTests && Store.settings !== UserDefaults.standard)
                _ = NSApplication.shared
                policy = NSApp.activationPolicy()
                NSApp.setActivationPolicy(.prohibited)
                kept = ["sidebar", "sidebar.shut", "sidebar.flank", "backdrop", "spaces", LibraryState.key].map { ($0, Store.settings.object(forKey: $0)) }
                Store.settings.removeObject(forKey: LibraryState.key)
                browser = Browser(windowID: id)
                browser.prefs.sidebar = true
                browser.prefs.sideShut = false
                browser.prefs.sideFlank = flank
                tab = Tab(bench: true)
                tab.restore(url: URL(string: "data:text/html,<body style='background:rgb(240,238,230)'><h1>Library swipe</h1>")!, title: "Swipe fixture")
                browser.lay([tab])
                browser.activeID = tab.id
                browser.editing = false
                host = NSHostingView(rootView: ContentView(browser: browser))
                window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 1400, height: 800),
                                  styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                BrowserWindows.shared.register(window, for: browser)
                window.contentView = host
                window.orderFrontRegardless()
            }

            func layout() {
                window.layoutIfNeeded()
                host.layoutSubtreeIfNeeded()
            }

            func card() -> PeekSurfaceView? {
                var queue: [NSView] = [host]
                while let view = queue.popLast() {
                    if let found = view as? PeekSurfaceView, !found.isHiddenOrHasHiddenAncestor { return found }
                    queue.append(contentsOf: view.subviews)
                }
                return nil
            }

            func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }

            /// One move of two fingers, a sixtieth after the last.
            @discardableResult
            func move(_ phase: LibrarySwipeDrive.Move.Phase, dx: CGFloat = 0, dy: CGFloat = 0, at point: NSPoint, tabs: Bool = false,
                      after: TimeInterval = 1.0 / 60) -> LibrarySwipeDrive.Heard {
                time += after
                return LibrarySwipeDrive.shared.take(.init(phase: phase, dx: dx, dy: dy, time: time, point: point, overTabs: tabs),
                                                     in: browser, window: window)
            }

            func close() {
                LibrarySwipeDrive.shared.lift()
                Reshape.landNow()
                browser.closeLibrary()
                Reshape.landNow()
                window.contentView = nil
                window.close()
                BrowserWindows.shared.forgetForTests(browser)
                browser.tabs.forEach { $0.close() }
                browser.letGo()
                browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
                browser.dropSpare()
                for (key, value) in kept {
                    if let value { Store.settings.set(value, forKey: key) } else { Store.settings.removeObject(forKey: key) }
                }
                for suffix in Set([""] + browser.spaces.map({ "-" + $0.id.uuidString })) {
                    try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString)\(suffix).json"))
                }
                try? FileManager.default.removeItem(at: Store.file("spaces-window-\(id.uuidString).json"))
                NSApp.setActivationPolicy(policy)
            }
        }

        private static var slides: Bool {
            TestScreen.available && !LibraryMotion.reduced
        }

        /// The fixture laid out with its page's card in the window.
        private func ready(_ flank: Flank) async throws -> (Fixture, PeekSurfaceView) {
            let fixture = try Fixture(flank: flank)
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            try await Task.sleep(for: .milliseconds(300))
            fixture.layout()
            guard let card = fixture.card() else {
                fixture.close()
                throw CancellationError()
            }
            return (fixture, card)
        }

        /// A point over the column, where the spaces' swipe is heard.
        private func overColumn(_ fixture: Fixture) -> NSPoint {
            NSPoint(x: fixture.browser.flank == .left ? 60 : fixture.host.bounds.width - 60, y: 400)
        }

        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func itFollowsTheFingersInAndIsLaidOutOnce(flank: Flank) async throws {
            let (fixture, card) = try await ready(flank)
            defer { fixture.close() }
            let browser = fixture.browser
            let home = fixture.frame(card)
            let side = browser.sideShown
            let at = overColumn(fixture)
            #expect(LibrarySwipeDrive.onFirstSpace(browser))

            #expect(fixture.move(.began, at: at, tabs: true) == .no)
            #expect(fixture.move(.changed, dx: 20, at: at) == .taken)
            for _ in 0..<9 { fixture.move(.changed, dx: 20, at: at) }
            // 200 points in: open, with no room yet, the page where it was
            // laid out and drawn 200 points aside.
            let section = try #require(browser.library.section)
            let room = browser.libraryWidth(for: section) - side
            #expect(browser.library.room == 0, "not laid out on the way")
            #expect(Reshape.holding)
            fixture.layout()
            #expect(fixture.frame(card) == home, "the page keeps its frame under the fingers")
            let drawn = try #require(card.layer).transform.m41
            #expect(abs(drawn - 200 * flank.sign) <= 1, "drawn as far aside as the fingers went: \(drawn)")
            let panel = try #require(browser.library.panel)
            #expect(abs(panel.drawnExtent - (side + 200)) <= 1, "the panel's edge on the page's: \(panel.drawnExtent)")
            #expect(panel.alphaValue > 0 && panel.alphaValue < 1, "coming up through the column")

            // Past half and let go, resting first: it goes in on the spring.
            for _ in 0..<12 { fixture.move(.changed, dx: 20, at: at) }
            #expect(fixture.move(.ended, at: at, after: 0.2) == .taken)
            #expect(browser.library.room == 0, "still not laid out while it settles")
            _ = try await Loaded.until(3) { !Reshape.holding }
            fixture.layout()
            #expect(browser.library.room == room, "laid out once it is in")
            #expect(CATransform3DIsIdentity(try #require(card.layer).transform))
            #expect(abs(fixture.frame(card).width - (home.width - room)) <= 1)
            #expect(panel.alphaValue == 1)
            // As the render server has it, a frame after it landed.
            _ = try await Loaded.until(1) { abs(panel.drawnExtent - (side + room)) <= 1 }
            #expect(abs(panel.drawnExtent - (side + room)) <= 1)
        }

        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides })
        func aShortSwipeSpringsBack() async throws {
            let (fixture, card) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            let home = fixture.frame(card)
            let at = overColumn(fixture)
            fixture.move(.began, at: at, tabs: true)
            for _ in 0..<5 { fixture.move(.changed, dx: 20, at: at) }
            #expect(browser.library.section != nil)
            fixture.move(.ended, at: at, after: 0.2)
            _ = try await Loaded.until(3) { !Reshape.holding }
            fixture.layout()
            #expect(browser.library.section == nil, "short of half, at rest: back out")
            #expect(browser.library.room == 0)
            #expect(fixture.frame(card) == home)
            #expect(CATransform3DIsIdentity(try #require(card.layer).transform))
        }

        /// A flick a little way goes in all the same.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides })
        func aFlickGoesIn() async throws {
            let (fixture, _) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            let at = overColumn(fixture)
            fixture.move(.began, at: at, tabs: true)
            for _ in 0..<4 { fixture.move(.changed, dx: 30, at: at) }
            fixture.move(.ended, at: at)
            _ = try await Loaded.until(3) { !Reshape.holding }
            #expect(browser.library.section != nil)
            #expect(browser.library.room > 0)
        }

        /// Away from the first space's side, and on any space but the
        /// first, the swipe is the spaces'.
        @Test func theOtherWayAndOtherSpacesAreNotTaken() async throws {
            let (fixture, _) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            let at = overColumn(fixture)
            fixture.move(.began, at: at, tabs: true)
            #expect(fixture.move(.changed, dx: -20, at: at) == .no)
            #expect(fixture.move(.changed, dx: 60, at: at) == .no, "judged once: the spaces' to the end")
            #expect(fixture.move(.ended, at: at) == .no)
            #expect(browser.library.section == nil)

            browser.prefs.usesSpaces = true
            let second = browser.addSpace(named: "Second", ownSignIns: false)
            defer { browser.deleteSpace(second) }
            if browser.spaceID != second { browser.switchSpace(to: second) }
            #expect(!LibrarySwipeDrive.onFirstSpace(browser))
            fixture.move(.began, at: at, tabs: true)
            #expect(fixture.move(.changed, dx: 20, at: at) == .no)
            fixture.move(.ended, at: at)
            #expect(browser.library.section == nil)
        }

        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides })
        func theOppositeSwipeTakesItOut() async throws {
            let (fixture, card) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            let home = fixture.frame(card)
            browser.openLibrary(at: .history)
            _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            Reshape.landNow()
            fixture.layout()
            let room = browser.library.room
            let panel = try #require(browser.library.panel)
            let at = NSPoint(x: fixture.frame(panel).midX, y: 300)

            // Up and down, a little slanted: the list's, and the Library
            // stays as it is.
            #expect(fixture.move(.began, at: at) == .keepOut)
            #expect(fixture.move(.changed, dx: -3, dy: -12, at: at) == .keepOut)
            #expect(fixture.move(.changed, dx: -30, dy: -2, at: at) == .keepOut, "judged once")
            #expect(fixture.move(.ended, at: at) == .keepOut)
            #expect(browser.library.room == room && !Reshape.holding)

            // Sideways: taken once it is clearly so. The page gets its room
            // back at once and is held where it stood.
            fixture.move(.began, at: at)
            #expect(fixture.move(.changed, dx: -4, at: at) == .keepOut, "not enough of a move yet")
            #expect(fixture.move(.changed, dx: -16, at: at) == .taken)
            #expect(browser.library.section == .history)
            #expect(browser.library.room == 0, "its room back, once")
            fixture.layout()
            #expect(fixture.frame(card) == home)
            let drawn = try #require(card.layer).transform.m41
            #expect(abs(drawn - (room - 20)) <= 1, "held where it stood, less the fingers' way: \(drawn)")

            // Let go moving: out.
            for _ in 0..<5 { fixture.move(.changed, dx: -20, at: at) }
            #expect(fixture.move(.ended, at: at) == .taken)
            _ = try await Loaded.until(3) { !Reshape.holding }
            fixture.layout()
            #expect(browser.library.section == nil)
            #expect(browser.library.room == 0)
            #expect(fixture.frame(card) == home)
            #expect(CATransform3DIsIdentity(try #require(card.layer).transform))
        }

        /// Past the last space (G5), heard by the same drive: the New Space
        /// hint follows the fingers, letting go short of the mark takes it
        /// back, past it opens the panel in the column, and the swipe back
        /// puts the panel away. Nothing is made on the way.
        @Test func pastTheLastSpaceItHintsAndOpensThePanel() async throws {
            let (fixture, _) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            browser.prefs.usesSpaces = true
            // The test world's spaces are every fixture's: on its last one,
            // whatever a test before this left there.
            if let last = browser.turnOrder.last, last.id != browser.spaceID { browser.switchSpace(to: last.id) }
            fixture.layout()
            let add = SpaceAdd.of(browser)
            defer { add.cancel() }
            let at = overColumn(fixture)
            let spaces = browser.spaces.count
            #expect(LibrarySwipeDrive.onLastSpace(browser), "\(browser.turnOrder.map(\.name)), on \(browser.space.name)")
            #expect(add.hints, "spaces \(browser.spacesShown), column \(browser.sideShown), mail \(browser.inMail), library \(browser.libraryOpen)")

            // Toward a next space, where there is none: the hint's, and as
            // far along as the fingers.
            #expect(fixture.move(.began, at: at, tabs: true) == .no)
            #expect(fixture.move(.changed, dx: -20, at: at) == .taken)
            #expect(add.hinting && !add.ready)
            for _ in 0..<3 { fixture.move(.changed, dx: -20, at: at) }
            #expect(abs(add.fill - 0.625) < 0.001, "80 points of 160, of a ring full at 0.8: \(add.fill)")
            #expect(browser.library.section == nil && !Reshape.holding, "the page is not carried anywhere")
            // Let go short of the mark: back, and no panel.
            #expect(fixture.move(.ended, at: at) == .taken)
            #expect(!add.hinting && !add.isOpen)

            // Past the mark it is ready; back under it, it no longer is.
            fixture.move(.began, at: at, tabs: true)
            for _ in 0..<7 { fixture.move(.changed, dx: -20, at: at) }
            #expect(add.ready && add.fill == 1)
            fixture.move(.changed, dx: 40, at: at)
            #expect(!add.ready)
            fixture.move(.changed, dx: -40, at: at)
            #expect(add.ready)
            // Let go there: the panel, its draft empty, and no space yet.
            #expect(fixture.move(.ended, at: at) == .taken)
            #expect(add.isOpen && !add.hinting)
            #expect(add.form?.name == "" && !add.creates)
            #expect(browser.spaces.count == spaces)

            // With the panel open the same swipe is not the spaces', and
            // the swipe back, far enough, puts the panel away.
            #expect(fixture.move(.began, at: at, tabs: true) == .keepOut)
            #expect(fixture.move(.changed, dx: -20, at: at) == .keepOut)
            fixture.move(.ended, at: at)
            #expect(add.isOpen)
            #expect(fixture.move(.wheel, dx: -5, at: at, tabs: true) == .keepOut, "nor is a wheel over it")
            fixture.move(.began, at: at, tabs: true)
            #expect(fixture.move(.changed, dx: 20, at: at) == .taken)
            for _ in 0..<7 { fixture.move(.changed, dx: 20, at: at) }
            #expect(fixture.move(.ended, at: at) == .taken)
            #expect(!add.isOpen)
            #expect(browser.spaces.count == spaces, "the draft is dropped")
        }

        /// The panel's draft made: the space Settings › Spaces would make
        /// of the same choices, and the window in it. After it the space
        /// before is no longer the last, and its swipe is the spaces' again.
        @Test func thePanelMakesTheSpaceAndTheSwipeBeforeItIsTheSpaces() async throws {
            let (fixture, _) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            browser.prefs.usesSpaces = true
            fixture.layout()
            let add = SpaceAdd.of(browser)
            defer { add.cancel() }
            let first = browser.spaceID
            let spaces = browser.spaces.count

            #expect(add.open())
            let form = try #require(add.form)
            #expect(!add.creates, "Create Space waits for a name")
            add.create()
            #expect(add.isOpen && browser.spaces.count == spaces)

            form.name = "Made here"
            form.swatch = .coral
            form.swatchByHand = true
            form.search = Engine.duckduckgo.rawValue
            #expect(add.creates && add.chosen)
            add.create()
            #expect(!add.isOpen)
            #expect(browser.spaces.count == spaces + 1)
            let made = try #require(browser.spaces.last)
            defer { browser.deleteSpace(made.id) }
            #expect(made.name == "Made here")
            #expect(made.paint?.picked == .coral)
            #expect(made.search == Engine.duckduckgo.rawValue)
            #expect(made.profileID == browser.spaces.first?.profileID, "the first space's sign-ins, as the draft began")
            #expect(browser.spaceID == made.id, "the window is in it")

            // Back on the space before: no longer the last, so the swipe
            // toward the next is the spaces' own.
            browser.switchSpace(to: first)
            fixture.layout()
            #expect(!LibrarySwipeDrive.onLastSpace(browser))
            let at = overColumn(fixture)
            #expect(fixture.move(.began, at: at, tabs: true) == .no)
            #expect(fixture.move(.changed, dx: -20, at: at) == .no)
            #expect(!add.hinting)
            fixture.move(.ended, at: at)
        }

        /// A wheel over the Library is not the spaces' either.
        @Test func aWheelOverTheLibraryIsKeptFromTheSpaces() async throws {
            let (fixture, _) = try await ready(.left)
            defer { fixture.close() }
            let browser = fixture.browser
            let at = overColumn(fixture)
            #expect(fixture.move(.wheel, dx: 5, at: at) == .no)
            browser.openLibrary(at: .history)
            _ = try await Loaded.until(3) { browser.library.panel != nil }
            fixture.layout()
            #expect(fixture.move(.wheel, dx: 5, at: at) == .keepOut)
        }
    }
}
