import AppKit
import SwiftUI
import Testing
@testable import Opal

// Nested in LibraryTests, one after another with it: both write the
// layout's settings, which every window's preferences follow.
extension LibraryTests {
    /// The Library coming and going in the real window body, off screen: the
    /// page is carried aside at the size it has and laid out once, where it
    /// lands, and laid out once again before it is carried home; the frames on
    /// the way are neither end. A correct end state alone once hid an animation
    /// that never drew (the earlier Opal's LibraryMotionTests, which this is after; there
    /// the page is slid by SwiftUI, here the page and the panel's edge are both
    /// Core Animation's, so their layers are asked as well as the picture, and
    /// asked whether the two edges are one line on the way).
    @MainActor
    @Suite(.serialized, .alone(.side, .agents))
    struct LibraryMotionTests {
        @MainActor
        private final class Fixture {
            let id = UUID()
            let browser: Browser
            let window: NSWindow
            let host: NSHostingView<ContentView>
            let tab: Opal.Tab
            private let kept: [(String, Any?)]
            private let policy: NSApplication.ActivationPolicy

            init(flank: Flank, shelf: Bool = false) throws {
                try #require(Store.testing && Store.unitTests && Store.settings !== UserDefaults.standard)
                _ = NSApplication.shared
                policy = NSApp.activationPolicy()
                NSApp.setActivationPolicy(.prohibited)
                // Preferences writes these to the shared test defaults: put
                // back exactly, so no later window inherits this one's layout.
                // The bookmarks' row and the tools' card write theirs too.
                kept = ["sidebar", "sidebar.shut", "sidebar.flank", "backdrop", LibraryState.key,
                        "bookmarks.bar", "dev.side", "dev.pane", "dev.detached"].map { ($0, Store.settings.object(forKey: $0)) }
                Store.settings.removeObject(forKey: LibraryState.key)
                browser = Browser(windowID: id)
                browser.prefs.sidebar = true
                browser.prefs.sideShut = false
                browser.prefs.sideFlank = flank
                browser.prefs.bookmarkBar = shelf ? .always : .never
                tab = Tab(bench: true)
                tab.restore(url: URL(string: "data:text/html,<body style='background:rgb(240,238,230)'><h1>Library motion</h1>")!, title: "Motion fixture")
                browser.lay([tab])
                browser.activeID = tab.id
                browser.editing = false
                host = NSHostingView(rootView: ContentView(browser: browser))
                // Titled: the body's strip puts a titlebar accessory on the
                // window, which AppKit refuses on a borderless one. Far off
                // every screen, and in the window server's list all the same:
                // Core Animation runs nothing for a window that isn't.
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

            /// The page's card in front, band, page and paper: what the
            /// Library carries (Reshape.carriers).
            func card() -> PeekSurfaceView? {
                var queue: [NSView] = [host]
                while let view = queue.popLast() {
                    if let found = view as? PeekSurfaceView, !found.isHiddenOrHasHiddenAncestor { return found }
                    queue.append(contentsOf: view.subviews)
                }
                return nil
            }

            func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }

            /// A click at `point` in the window's points from its bottom
            /// left, handed to the window as the Mac hands one.
            func click(at point: CGPoint) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                      pressure: type == .leftMouseUp ? 0 : 1) {
                        window.sendEvent(event)
                    }
                }
            }

            /// What the window draws in views of its own beside the page's
            /// card, for Core Animation to carry with it (SlideHost): the
            /// bookmarks' row, the developer tools' card.
            func hosted() -> [CarriedView] {
                var found: [CarriedView] = []
                var queue: [NSView] = [host]
                while let view = queue.popLast() {
                    if let carried = view as? CarriedView, !carried.isHiddenOrHasHiddenAncestor { found.append(carried) }
                    queue.append(contentsOf: view.subviews)
                }
                return found
            }

            /// The one holding the developer tools' card, on its paper.
            func toolsCard() -> CarriedView? {
                hosted().first { carried in
                    var queue: [NSView] = [carried]
                    while let view = queue.popLast() {
                        if view is PaperView { return true }
                        queue.append(contentsOf: view.subviews)
                    }
                    return false
                }
            }

            /// Where the page's question stands over this window (AskView).
            func asks() -> AskView? {
                AskView.all.allObjects.first { $0.window === window }
            }

            /// The question's card itself, without the room round it for its
            /// shadow, in the window's points from its bottom left.
            func asked() -> CGRect? {
                guard let asks = asks(), asks.showing, let card = asks.subviews.last else { return nil }
                return frame(card).insetBy(dx: AskView.margin, dy: AskView.margin)
            }

            /// What a click at `point`, in the window's points, would reach.
            func hit(_ point: CGPoint) -> NSView? {
                window.contentView?.superview?.hitTest(point)
            }

            /// The window's own drawing, sampled: enough to tell two frames
            /// apart, cheap enough to take several during a third of a second.
            func picture() throws -> [UInt8] {
                layout()
                let rect = host.bounds
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
                host.cacheDisplay(in: rect, to: bitmap)
                let bytes = try #require(bitmap.bitmapData)
                let channels = bitmap.bitsPerPixel / 8
                var samples: [UInt8] = []
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                        let offset = y * bitmap.bytesPerRow + x * channels
                        samples.append(bytes[offset]); samples.append(bytes[offset + 1]); samples.append(bytes[offset + 2])
                    }
                }
                return samples
            }

            func close() {
                browser.closeLibrary()
                browser.closeDevTools()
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

        /// A screen to put the window near, and a Mac that lets things slide.
        private static var slides: Bool {
            TestScreen.available && !LibraryMotion.reduced
        }

        private static func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
            zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 12 ? 1 : 0) }
        }

        /// What is seen while something moves: the window's picture, the card's
        /// frame as laid out, and how far its layer is drawn from there.
        private struct Sample {
            var picture: [UInt8]
            var frame: CGRect
            var carried: Bool
            var drawnAway: CGFloat?
            var room: CGFloat
            /// How much of the panel shows, as drawn, while its edge moves.
            var extent: CGFloat?
            /// When it was taken.
            var at: CFTimeInterval = 0
            /// How far each other view of its own is drawn from where it is
            /// laid out, in the same instant (`watch`'s `others`).
            var others: [CGFloat?] = []
        }

        /// The main actor was taken from the watch while the slide ran:
        /// another suite in the same run held it (a synchronous test there
        /// takes six seconds of it), and the slide went by on the render
        /// server unseen. Nothing said about the motion then; the step is
        /// run again.
        private static func starved(_ samples: [Sample], from start: CFTimeInterval, for seconds: Double) -> Bool {
            // Looked at too seldom while it was on its way to say anything
            // of it: three looks at its layers, two pictures.
            // And the panel in the window while it went: with the main actor
            // that busy SwiftUI had not had the turn that builds it, and the
            // page set off with no panel's edge to keep with.
            let seen = samples.filter { $0.carried && $0.drawnAway != nil }
            return seen.count < 3 || seen.filter { !$0.picture.isEmpty }.count < 2 || !seen.contains { $0.extent != nil }
        }

        /// A step of the motion watched until it was seen: `go` starts it,
        /// `land` waits for it to end, `undo` puts it back for another try.
        private func watched(_ fixture: Fixture, _ card: PeekSurfaceView, others: [NSView] = [], _ go: () -> Void,
                             land: () async throws -> Void, undo: () async throws -> Void) async throws -> [Sample] {
            let seconds = LibraryMotion.pace.duration
            var samples: [Sample] = []
            for attempt in 1...3 {
                go()
                let start = CACurrentMediaTime()
                samples = try await watch(fixture, card, others: others, for: seconds)
                try await land()
                guard Self.starved(samples, from: start, for: seconds), attempt < 3 else { break }
                try await undo()
            }
            return samples
        }

        /// Samples while the slide runs: from when it is asked for until it
        /// has come and gone, or `seconds` after it would have ended had it
        /// set off at once. It sets off a turn after it is asked for, and
        /// that turn can come late with other suites' work queued on the main
        /// actor: a watch of its length from the ask saw it begin as the
        /// watch ended. The layers are asked first, both in the same
        /// instant, and the picture taken after: a picture of the whole
        /// window takes a good part of a frame's time here.
        private func watch(_ fixture: Fixture, _ card: PeekSurfaceView, others: [NSView] = [], for seconds: Double) async throws -> [Sample] {
            var samples: [Sample] = []
            // A turn first: the page sets off a turn after the Library is
            // asked for, and nothing shows before its first commit.
            try await Task.sleep(for: .milliseconds(20))
            let end = CACurrentMediaTime() + seconds + 2
            var begun = false
            while CACurrentMediaTime() < end {
                // What is pending handed to the render server first. Other
                // suites' work queued on the main actor runs job after job
                // with no turn of the run loop between, and so no commit:
                // the slide was on the layer but never committed, its
                // presentation nil at every look, the window never redrawn.
                CATransaction.flush()
                let layer = card.layer
                var sample = Sample(picture: [], frame: fixture.frame(card),
                                    carried: layer?.animation(forKey: "reshape.slide") != nil,
                                    drawnAway: layer?.presentation().map { $0.transform.m41 },
                                    room: fixture.browser.library.room,
                                    extent: fixture.browser.library.panel.flatMap { $0.revealing ? $0.drawnExtent : nil },
                                at: CACurrentMediaTime(),
                                others: others.map { $0.layer?.presentation().map { $0.transform.m41 } })
                // A picture every third time round: the layers are asked
                // often enough to be caught on their way on a busy Mac too.
                if samples.count % 3 == 0 { sample.picture = try fixture.picture() }
                samples.append(sample)
                // Come and gone: one more look at it landed, and done.
                if sample.carried { begun = true } else if begun { break }
                try await Task.sleep(for: .milliseconds(4))
            }
            return samples
        }

        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func thePageIsCarriedAsideAndLaidOutOnce(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank)
            defer { fixture.close() }
            let browser = fixture.browser
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            let card = try #require(fixture.card(), "the page in front has a card")
            let web = fixture.tab.builtPage
            let home = fixture.frame(card)
            let side = browser.sideShown
            #expect(side > 0)
            #expect(browser.library.room == 0)
            let closed = try fixture.picture()

            // Opening.
            let opening = try await watched(fixture, card, {
                browser.openLibrary(at: .archive)
                #expect(browser.library.section == .archive)
                #expect(browser.library.room == 0, "the page is not laid out before it has been carried")
            }, land: {
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            }, undo: {
                browser.closeLibrary()
                _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(450))
            })
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let opened = try fixture.picture()
            let width = browser.libraryWidth(for: .archive)
            #expect(width == 860)
            #expect(browser.library.room == width - side)
            let away = fixture.frame(card)
            #expect(abs(away.width - (home.width - (width - side))) <= 1, "narrower by what the Library took: \(away) from \(home)")
            if flank == .left {
                #expect(abs(away.minX - width) <= 1, "against the panel's edge")
            } else {
                #expect(abs(away.maxX - (fixture.host.bounds.width - width)) <= 1, "against the panel's edge")
            }
            #expect(card.layer.map { CATransform3DIsIdentity($0.transform) } == true, "nothing left on its layer")
            // On the way: carried, at the size it had, and drawn between.
            let carried = opening.filter(\.carried)
            #expect(!carried.isEmpty, "the page's card was handed to Core Animation")
            #expect(carried.allSatisfy { abs($0.frame.width - home.width) <= 1 && $0.room == 0 },
                    "carried at the size it had, laid out only once it landed")
            #expect(Set(opening.map { Int($0.frame.width.rounded()) }).subtracting([Int(home.width.rounded()), Int(away.width.rounded())]).isEmpty,
                    "no size but the one it had and the one it has: \(Set(opening.map { Int($0.frame.width.rounded()) }))")
            let travel = (browser.libraryEdge(room: width - side) - browser.libraryEdge(room: 0)) * flank.sign
            #expect(carried.contains { sample in
                guard let drawn = sample.drawnAway else { return false }
                return abs(drawn) > 1 && abs(drawn) < abs(travel) - 1 && drawn.sign == travel.sign
            }, "drawn part of the way, not at either end: \(carried.map { $0.drawnAway ?? .nan }) of \(travel)")
            #expect(opening.contains { !$0.picture.isEmpty && Self.difference($0.picture, closed) > 1500 && Self.difference($0.picture, opened) > 1500 },
                    "Opening must draw between its ends, not jump straight to the Library")
            // The panel's edge and the page's are one line all the way: where
            // the page's edge on the panel's side is drawn, the panel ends.
            let across = fixture.host.bounds.width
            func gap(_ sample: Sample) -> CGFloat? {
                // Only while both are on their way: before the first commit
                // of a move the render server still has each where it was.
                guard sample.carried, let drawn = sample.drawnAway, let extent = sample.extent,
                      abs(drawn) > 1, abs(drawn) < abs(travel) - 1 else { return nil }
                return flank == .left ? (home.minX + drawn) - extent : (across - extent) - (home.maxX + drawn)
            }
            let openingGaps = opening.compactMap(gap)
            #expect(!openingGaps.isEmpty, "the panel's edge moved with the page")
            #expect(openingGaps.allSatisfy { abs($0) <= 2 }, "no ground between the panel and the page on the way out: \(openingGaps)")

            // Closing.
            let closing = try await watched(fixture, card, {
                browser.closeLibrary()
                #expect(browser.library.section == nil)
                #expect(browser.library.room == 0, "the page has its room back at once")
                fixture.layout()
                #expect(abs(fixture.frame(card).width - home.width) <= 1, "and its size, before anything moves")
            }, land: {
                _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
            }, undo: {
                browser.openLibrary(at: .archive)
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(150))
            })
            try await Task.sleep(for: .milliseconds(450))
            fixture.layout()
            let closedAgain = try fixture.picture()
            #expect(closing.contains { $0.carried }, "carried home by Core Animation")
            #expect(closing.allSatisfy { abs($0.frame.width - home.width) <= 1 }, "one size all the way home")
            #expect(closing.contains { sample in
                guard let drawn = sample.drawnAway else { return false }
                return abs(drawn) > 1 && abs(drawn) < abs(travel) - 1 && drawn.sign == travel.sign
            }, "drawn part of the way home: \(closing.map { $0.drawnAway ?? .nan })")
            #expect(closing.contains { !$0.picture.isEmpty && Self.difference($0.picture, opened) > 1500 && Self.difference($0.picture, closedAgain) > 1500 },
                    "Closing must draw between its ends, not jump straight to the column")
            let closingGaps = closing.compactMap(gap)
            #expect(!closingGaps.isEmpty, "the panel's edge went back with the page")
            #expect(closingGaps.allSatisfy { abs($0) <= 2 }, "nor on the way home: \(closingGaps)")
            // Home: the same card, the same page, where they were.
            let back = fixture.frame(card)
            #expect(abs(back.minX - home.minX) <= 1 && abs(back.width - home.width) <= 1, "\(back) from \(home)")
            #expect(fixture.card() === card, "the same card, never rebuilt")
            #expect(fixture.tab.builtPage === web, "the same page")
            #expect(browser.activeID == fixture.tab.id)
            #expect(browser.tabs.map(\.id) == [fixture.tab.id])
            #expect(Self.difference(closedAgain, closed) < 400, "and the window as it was")
        }

        /// Put away while it is still coming: the newest ask wins, and the
        /// page ends where it started.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides })
        func reversingKeepsTheNewestDestination() async throws {
            let fixture = try Fixture(flank: .left)
            defer { fixture.close() }
            let browser = fixture.browser
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            let card = try #require(fixture.card())
            let home = fixture.frame(card)
            browser.openLibrary(at: .history)
            try await Task.sleep(for: .milliseconds(60))
            browser.closeLibrary()
            try await Task.sleep(for: .milliseconds(40))
            browser.openLibrary(at: .spaces)
            _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            fixture.layout()
            #expect(browser.library.section == .spaces)
            let width = browser.libraryWidth(for: .spaces)
            #expect(abs(fixture.frame(card).minX - width) <= 1)
            browser.closeLibrary()
            try await Task.sleep(for: .milliseconds(50))
            browser.openLibrary(at: .spaces)
            try await Task.sleep(for: .milliseconds(50))
            browser.closeLibrary()
            _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
            fixture.layout()
            #expect(!browser.libraryOpen)
            #expect(browser.library.room == 0)
            let back = fixture.frame(card)
            #expect(abs(back.minX - home.minX) <= 1 && abs(back.width - home.width) <= 1, "\(back) from \(home)")
            #expect(card.layer.map { CATransform3DIsIdentity($0.transform) } == true)
        }

        /// The bookmarks' row and the developer tools' card go aside with the
        /// page and come home with it, drawn where the page is drawn at every
        /// look on the way, not left where they were laid out until the slide
        /// lands. Each drawn in the window's own host, they stood still while
        /// the page went, the card over the page, and jumped as it landed.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func theBookmarksAndTheToolsGoWithThePage(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank, shelf: true)
            defer { fixture.close() }
            let browser = fixture.browser
            // Under the page, where it stays beside the Library's glimpse.
            browser.prefs.devSide = .bottom
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            browser.openDevTools(.errors)
            let up = try await Loaded.until(3) {
                fixture.layout()
                return browser.devOpen && !browser.devMoving && fixture.toolsCard() != nil && fixture.hosted().count >= 2
            }
            try #require(up, "the row and the card each in a view of their own: \(fixture.hosted().map(fixture.frame))")
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            let card = try #require(fixture.card())
            let tools = try #require(fixture.toolsCard())
            let row = try #require(fixture.hosted().first { $0 !== tools }, "the bookmarks' row")
            let others: [NSView] = [row, tools]
            let side = browser.sideShown
            let width = browser.libraryWidth(for: .archive)
            let travel = (browser.libraryEdge(room: width - side) - browser.libraryEdge(room: 0)) * flank.sign

            // Opening.
            let opening = try await watched(fixture, card, others: others, {
                browser.openLibrary(at: .archive)
            }, land: {
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            }, undo: {
                browser.closeLibrary()
                _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(450))
            })
            let out = Self.drift(opening, travel: travel)
            #expect(!out.isEmpty, "seen on their way out with the page")
            #expect(out.allSatisfy { $0 <= 1 }, "drawn with the page on the way out: \(out)")
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            // Landed beside the panel, with the page, not under it.
            let across = fixture.host.bounds.width
            for view in fixture.hosted() {
                let laid = fixture.frame(view)
                if flank == .left {
                    #expect(laid.minX >= width - 1, "beside the panel: \(laid)")
                } else {
                    #expect(laid.maxX <= across - width + 1, "beside the panel: \(laid)")
                }
                #expect(view.layer.map { CATransform3DIsIdentity($0.transform) } == true, "nothing left on its layer")
            }
            #expect(fixture.toolsCard() === tools, "the same card, never rebuilt")

            // Closing.
            let closing = try await watched(fixture, card, others: others, {
                browser.closeLibrary()
            }, land: {
                _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
            }, undo: {
                browser.openLibrary(at: .archive)
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(150))
            })
            let home = Self.drift(closing, travel: travel)
            #expect(!home.isEmpty, "seen on their way home with the page")
            #expect(home.allSatisfy { $0 <= 1 }, "drawn with the page on the way home: \(home)")
        }

        /// How far each of the others was drawn from the page while both
        /// were on their way, the page `travel` points in all.
        private static func drift(_ samples: [Sample], travel: CGFloat) -> [CGFloat] {
            samples.flatMap { sample -> [CGFloat] in
                guard sample.carried, let drawn = sample.drawnAway, abs(drawn) > 1, abs(drawn) < abs(travel) - 1 else { return [] }
                return sample.others.map { other in other.map { abs($0 - drawn) } ?? .infinity }
            }
        }

        /// A page's question hanging from its tab, Developer Mode's here,
        /// goes aside with the page and comes home with it, drawn where the
        /// page is drawn at every look on the way, and once landed stands on
        /// the page beside the panel, under the Library's veil as the page
        /// is. Drawn over the whole window, above the Library, it stood where
        /// it was while the page went, over the panel, undimmed, taking the
        /// clicks that were the veil's.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func thePagesQuestionGoesWithThePage(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank)
            defer { fixture.close() }
            let browser = fixture.browser
            // The page itself in the window, woken from the session it was
            // restored from: the card stands against it.
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            // The browser's own, as a tab it opened is: its stage takes no
            // page of a tab another browser holds.
            browser.prepare(fixture.tab)
            _ = fixture.tab.wake()
            // Drawn again, now with a page to stand on its card.
            fixture.tab.objectWillChange.send()
            let built = try await Loaded.until(5) {
                fixture.layout()
                return fixture.card() != nil && fixture.tab.builtPage?.window === fixture.window && !fixture.tab.loading
            }
            try #require(built, "the page built and loaded, in the window: built \(fixture.tab.builtPage != nil), in a window \(fixture.tab.builtPage?.window != nil)")
            // A question asked while the page loads goes with its document.
            try await Task.sleep(for: .milliseconds(300))
            browser.ask(PageAsk(kind: .devMode, host: "localhost:5173"), on: fixture.tab) { _, _ in }
            let up = try await Loaded.until(3) { fixture.layout(); return fixture.asked() != nil }
            try #require(up, "Developer Mode's card up over the page")
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            let card = try #require(fixture.card())
            let asks = try #require(fixture.asks())
            let before = try #require(fixture.asked())
            let side = browser.sideShown
            let width = browser.libraryWidth(for: .archive)
            let travel = (browser.libraryEdge(room: width - side) - browser.libraryEdge(room: 0)) * flank.sign

            // Opening.
            let opening = try await watched(fixture, card, others: [asks], {
                browser.openLibrary(at: .archive)
            }, land: {
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            }, undo: {
                browser.closeLibrary()
                _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(450))
            })
            let out = Self.drift(opening, travel: travel)
            #expect(!out.isEmpty, "seen on its way out with the page")
            #expect(out.allSatisfy { $0 <= 1 }, "drawn with the page on the way out: \(out)")
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            // Landed on the page beside the panel, not over the panel.
            let page = fixture.frame(card)
            let across = fixture.host.bounds.width
            let landed = try #require(fixture.asked(), "still asking once the Library is out")
            #expect(landed.minX >= page.minX - 1 && landed.maxX <= page.maxX + 1, "on the page: \(landed) on \(page)")
            if flank == .left {
                #expect(landed.minX >= width - 1, "beside the panel: \(landed)")
            } else {
                #expect(landed.maxX <= across - width + 1, "beside the panel: \(landed)")
            }
            #expect(asks.layer.map { CATransform3DIsIdentity($0.transform) } == true, "nothing left on its layer")
            // Under the veil with the page: a click on it is the veil's.
            let hit = fixture.hit(CGPoint(x: landed.midX, y: landed.midY))
            #expect(hit is LibraryVeilView, "under the Library's veil: \(hit.map { "\(type(of: $0))" } ?? "nothing")")
            #expect(fixture.tab.asks.first?.kind == .devMode, "and the question still asked")

            // Closing.
            let closing = try await watched(fixture, card, others: [asks], {
                browser.closeLibrary()
            }, land: {
                _ = try await Loaded.until(3) { card.layer?.animation(forKey: "reshape.slide") == nil }
            }, undo: {
                browser.openLibrary(at: .archive)
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(150))
            })
            let home = Self.drift(closing, travel: travel)
            #expect(!home.isEmpty, "seen on its way home with the page")
            #expect(home.allSatisfy { $0 <= 1 }, "drawn with the page on the way home: \(home)")
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let back = try #require(fixture.asked())
            #expect(abs(back.minX - before.minX) <= 1 && abs(back.minY - before.minY) <= 1, "where it was: \(back) from \(before)")
            let again = fixture.hit(CGPoint(x: back.midX, y: back.midY))
            #expect(again.map { $0.isDescendant(of: asks) } == true, "and its own to click again")
        }

        /// ⌘J's line stands at the page's foot inside the page's own card
        /// (PageFoot), so the Library carries it with the page, out and home,
        /// and it lands on the page beside the panel. Reported with
        /// Developer Mode's card as standing still over the Library; seen in
        /// a test world going with the page, and kept so here.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func asksLineGoesWithThePage(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank)
            let browser = fixture.browser
            let oldBrowser = Agents.shared.browser
            let oldReady = Agents.assumedInTests, oldConnected = Agents.connectedInTests
            let oldAI = browser.prefs.aiUse, oldPlace = browser.prefs.askOpens
            Agents.shared.browser = browser
            Agents.assumedInTests = false
            Agents.connectedInTests = true
            browser.prefs.aiUse = .on
            browser.prefs.askOpens = .line
            defer {
                TaskLine.shared.close()
                browser.prefs.aiUse = oldAI
                browser.prefs.askOpens = oldPlace
                Agents.shared.browser = oldBrowser
                Agents.assumedInTests = oldReady
                Agents.connectedInTests = oldConnected
                fixture.close()
            }
            /// The line's own ground, where a click is the line's (ClickZone).
            func line() -> NSView? {
                guard let card = fixture.card() else { return nil }
                var queue: [NSView] = [card]
                while let view = queue.popLast() {
                    if view is ClickZone.Zone, view.bounds.width >= 400, !view.isHiddenOrHasHiddenAncestor { return view }
                    queue.append(contentsOf: view.subviews)
                }
                return nil
            }
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil && !fixture.tab.isBlank }
            TaskLine.shared.open(on: fixture.tab)
            let up = try await Loaded.until(3) { fixture.layout(); return line() != nil }
            try #require(up, "⌘J's line up at the page's foot, in the page's card")
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            let card = try #require(fixture.card())
            let before = fixture.frame(try #require(line()))
            let width = browser.libraryWidth(for: .archive)

            browser.openLibrary(at: .archive)
            _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let page = fixture.frame(card)
            let across = fixture.host.bounds.width
            let landed = fixture.frame(try #require(line(), "still up with the Library out"))
            #expect(landed.minX >= page.minX - 1 && landed.maxX <= page.maxX + 1, "on the page: \(landed) on \(page)")
            if flank == .left {
                #expect(landed.minX >= width - 1, "beside the panel: \(landed)")
            } else {
                #expect(landed.maxX <= across - width + 1, "beside the panel: \(landed)")
            }

            browser.closeLibrary()
            _ = try await Loaded.until(3) { browser.library.room == 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let back = fixture.frame(try #require(line()))
            #expect(abs(back.minX - before.minX) <= 1 && abs(back.minY - before.minY) <= 1, "where it was: \(back) from \(before)")
        }

        /// The tools' card beside the page goes under it while the Library
        /// leaves the page too little room, and comes back beside it once
        /// the Library has gone, every time. Its room was once taken off
        /// twice when the window was laid out inside the room's own setter,
        /// and the card stayed under the page with the Library away.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides })
        func theToolsCardComesBackBesideThePage() async throws {
            let fixture = try Fixture(flank: .left)
            defer { fixture.close() }
            let browser = fixture.browser
            browser.prefs.devSide = .right
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            browser.openDevTools(.errors)
            let up = try await Loaded.until(3) { fixture.layout(); return browser.devOpen && !browser.devMoving && fixture.toolsCard() != nil }
            try #require(up)
            try await Task.sleep(for: .milliseconds(300))
            fixture.layout()
            try #require(browser.devSide == .right, "beside the page in a window this wide")
            let card = try #require(fixture.card())
            for round in 1...3 {
                browser.openLibrary(at: .archive)
                _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(150))
                fixture.layout()
                #expect(browser.devSide == .bottom, "under the page beside the Library, round \(round)")
                browser.closeLibrary()
                _ = try await Loaded.until(3) { browser.library.room == 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
                try await Task.sleep(for: .milliseconds(300))
                fixture.layout()
                #expect(browser.devSide == .right, "beside the page again, round \(round): room \(browser.devRoomWidth)")
            }
        }

        /// The chat asked for with the Library open puts the Library away:
        /// the column comes in beside a page with its room back, never over
        /// the strip of page the Library leaves. And the Library asked for
        /// with the chat out puts the column away, as it did.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func theChatAndTheLibraryAreNeverOutTogether(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank)
            defer { fixture.close() }
            let browser = fixture.browser
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            try await Task.sleep(for: .milliseconds(400))
            let card = try #require(fixture.card())
            browser.openLibrary(at: .archive)
            _ = try await Loaded.until(3) { browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil }
            #expect(browser.libraryOpen)

            browser.moveChat(open: true)
            #expect(!browser.libraryOpen, "the Library goes as the chat is asked for")
            let came = try await Loaded.until(3) {
                fixture.layout()
                return browser.chatOpen && !browser.chatMoving && browser.library.room == 0
                    && card.layer?.animation(forKey: "reshape.slide") == nil
            }
            try #require(came, "the column out and the page home")
            try await Task.sleep(for: .milliseconds(200))
            fixture.layout()
            let column = try #require(browser.chatColumnView)
            #expect(column.shown)
            let page = fixture.frame(try #require(fixture.card()))
            let chat = fixture.frame(column)
            #expect(page.intersection(chat).width <= 1, "the column beside the page, not over it: \(chat) and \(page)")
            #expect(page.width >= DevLook.pageBeside, "the page keeps its room beside the column: \(page)")

            browser.openLibrary(at: .archive)
            #expect(browser.libraryOpen)
            let went = try await Loaded.until(3) {
                fixture.layout()
                return !browser.chatOpen && !browser.chatMoving && browser.library.room > 0
                    && card.layer?.animation(forKey: "reshape.slide") == nil
            }
            #expect(went, "the column away as the Library comes")
            #expect(browser.chatColumnView.map { !$0.shown } ?? true, "and not drawn beside it")
        }

        /// A file in the air while the Library is open comes down on the
        /// rail's Downloads, in sight on the panel, not on the foot's button
        /// the panel covers; with the Library away, on that button again.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func aFileInTheAirComesDownOnTheRail(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank)
            defer { fixture.close() }
            let browser = fixture.browser
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil && browser.hoard.home != nil }
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            try #require(browser.hoard.home != nil, "the foot's button laid out")
            let door = try #require(browser.hoard.landing, "the foot's button, with the Library away")
            let card = try #require(fixture.card())

            browser.openLibrary(at: .archive)
            _ = try await Loaded.until(3) {
                browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil && browser.library.panel?.revealing == false
            }
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let spot = try #require(browser.hoard.landing)
            let panel = try #require(browser.library.panel)
            let across = fixture.host.bounds.width
            let edge = flank == .left ? spot.x : across - spot.x
            #expect(edge > 0 && edge < LibraryMetrics.rail, "on the rail: \(spot) in \(across)")
            #expect(edge < panel.drawnExtent, "on the part of the panel in sight")
            #expect(abs(spot.y - door.y) > 100, "not at the foot's button under the panel: \(spot), the button \(door)")
            // The rail's Downloads itself: a click where it lands opens it.
            #expect(browser.library.section == .archive)
            fixture.click(at: spot)
            #expect(browser.library.section == .downloads, "a click where it came down opens Downloads: \(spot)")

            browser.closeLibrary()
            _ = try await Loaded.until(3) { browser.library.panel == nil && card.layer?.animation(forKey: "reshape.slide") == nil }
            try await Task.sleep(for: .milliseconds(450))
            let back = try #require(browser.hoard.landing)
            #expect(abs(back.x - door.x) <= 1 && abs(back.y - door.y) <= 1, "the foot's button again: \(back), the button \(door)")
        }

        /// ⌘, in a window already in front: the Library's room is made a
        /// turn after it is asked for, and in the owner's window that turn
        /// came before SwiftUI's that builds the panel. The page went aside
        /// with no panel to move; the panel, built while the page was on its
        /// way, showed the column's width of itself and was told no more:
        /// the rail and part of Settings' list, the window's ground where the
        /// rest should be (E16). A test window is never in front, and asked
        /// for in it Settings brings it forward first, which lays it out, so
        /// that order is made here: the section set, and the room made at
        /// once, before anything has laid the window out.
        @Test(.enabled("no test screen, or Reduce Motion is on and nothing slides") { await Self.slides },
              arguments: [Flank.left, .right])
        func aRoomMadeBeforeThePanelIsBuiltStillShowsThePanelWhole(flank: Flank) async throws {
            // SwiftUI now and then builds the panel within the change itself,
            // which leaves nothing to check: made again in a fresh window.
            for _ in 0..<5 {
                if try await Self.roomBeforePanel(flank: flank) { return }
            }
            Issue.record("SwiftUI built the panel first in every window")
        }

        /// False where SwiftUI built the panel before the room was made.
        private static func roomBeforePanel(flank: Flank) async throws -> Bool {
            let fixture = try Fixture(flank: flank)
            defer { fixture.close() }
            let browser = fixture.browser
            _ = try await Loaded.until(3) { fixture.layout(); return fixture.card() != nil }
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let card = try #require(fixture.card())
            #expect(browser.library.panel == nil, "no panel while the Library is away")

            withAnimation(LibraryMotion.animation) { browser.library.section = .settings }
            guard browser.library.panel == nil else { return false }
            browser.makeLibraryRoom()
            _ = try await Loaded.until(3) {
                browser.library.room > 0 && card.layer?.animation(forKey: "reshape.slide") == nil && browser.library.panel?.revealing == false
            }
            try await Task.sleep(for: .milliseconds(150))
            fixture.layout()
            let panel = try #require(browser.library.panel, "the panel in the window")
            let whole = browser.libraryWidth(for: .settings)
            #expect(abs(panel.drawnExtent - whole) < 1, "the panel shows whole: \(panel.drawnExtent) of \(whole)")
            return true
        }

        /// A file just in stands by the foot's button, risen out of it and
        /// over the row above. It is the button's: a click on the file
        /// itself opens the Library at Downloads, as a click on the button
        /// under it does. It was drawn there and took nothing: the click
        /// went to the rows it stands over, the active tab's as often as
        /// not, and nothing happened (owner, 2026-12-10).
        @Test(arguments: [Flank.left, .right])
        func aClickOnTheFileByTheFootsButtonOpensDownloads(flank: Flank) async throws {
            let fixture = try Fixture(flank: flank)
            let browser = fixture.browser, hoard = browser.hoard
            defer {
                hoard.forgetPretended()
                hoard.seen()
                fixture.close()
            }
            _ = try await Loaded.until(3) { fixture.layout(); return hoard.home != nil }
            hoard.pretend(name: "risen.zip", from: "files.test", got: 4, total: 4)
            hoard.pretendLanded("risen.zip")
            _ = try await Loaded.until(3) { fixture.layout(); return hoard.landed }
            try await Task.sleep(for: .milliseconds(400))
            fixture.layout()
            try #require(hoard.landed, "the file waits by the button")
            let home = try #require(hoard.home, "the foot's button laid out")
            // The file's middle, off the button's as the badge draws it
            // (HoardBadgeView.fileAt), in the window's points from its
            // bottom left.
            let rise = HoardBadgeView.fileAt(top: false)
            let height = fixture.host.bounds.height
            let spot = CGPoint(x: home.midX + rise.width, y: height - (home.midY + rise.height))
            #expect(spot.y > height - home.minY, "the file's middle is above the button: \(spot), the button \(home)")
            #expect(browser.library.section == nil)
            fixture.click(at: spot)
            #expect(browser.library.section == .downloads, "a click on the file opens Downloads: \(spot), the button \(home)")
        }

        /// The pointer resting on the foot's button brings the latest
        /// downloads up out of it, as Arc's come (HoardStack). The cards
        /// had nowhere to come up from: the Library's button never said
        /// where it stood (owner, 2026-12-10).
        @Test func thePointerOnTheFootsButtonBringsTheLatestDownloadsUp() async throws {
            let fixture = try Fixture(flank: .left)
            let browser = fixture.browser, hoard = browser.hoard
            defer {
                hoard.openAt = nil
                hoard.stackWindow?.close()
                hoard.forgetPretended()
                hoard.seen()
                fixture.close()
            }
            _ = try await Loaded.until(3) { fixture.layout(); return hoard.home != nil }
            hoard.pretend(name: "rising.zip", from: "files.test", got: 1, total: 4)
            fixture.layout()
            #expect(hoard.frames[.side] == hoard.home, "the door says where the cards come up from")
            #expect(hoard.openAt == nil)
            // The window the app gives the downloads when it dresses one
            // (Hoard.watch), then the cards as the bench holds them up: the
            // pointer's own way in waits on the column's native tracking,
            // which a window off every screen never has.
            hoard.watch(fixture.window)
            hoard.holdStack(true)
            _ = try await Loaded.until(3) { hoard.openAt == .side }
            #expect(hoard.openAt == .side, "the cards are up")
            #expect(hoard.stackWindow?.isVisible == true)
            // A click on the button is for all of them, in the Library.
            browser.pressLibraryDoor()
            #expect(browser.library.section == .downloads)
            #expect(hoard.openAt == nil, "the cards go as the Library comes")
        }
    }
}
