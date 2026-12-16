import AppKit
import Foundation
import Testing
@testable import Opal

/// A homepage for new windows (Homepage.swift): which addresses are kept,
/// and where one opens. A window that opens with no tab in front and was
/// asked to open it gets the page; with none set the field asks as it
/// always did. Never a private window, ⌘T or a switch of space.
@MainActor @Suite(.serialized, .spacesListAlone)
struct HomepageTests {
    private let home = URL(string: "https://homepage.test/start")!

    private func forget(_ id: UUID) {
        try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
    }

    private func window(homepage: URL?, purpose: BrowserWindowPurpose = .normal, atLaunch: Homepage.AtLaunch? = nil,
                        row: [Session.Entry] = [], front: Int? = nil, _ body: (Browser) throws -> Void) rethrows {
        _ = NSApplication.shared
        let id = UUID()
        if !row.isEmpty { Session.write(now: true, space: Space.firstID, window: id, .init(tabs: row, front: front)) }
        let browser = Browser(windowID: id, purpose: purpose, homepage: homepage, atLaunch: atLaunch)
        defer {
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            forget(id)
        }
        try body(browser)
    }

    private func entry(_ url: String) -> Session.Entry {
        var entry = Session.Entry(url: url, title: url, pin: nil, name: nil, seen: Date().timeIntervalSince1970)
        entry.id = UUID().uuidString
        return entry
    }

    // MARK: - what is kept

    @Test func onlyWebAddressesAreKept() {
        #expect(Homepage.url("example.com")?.absoluteString == "https://example.com")
        #expect(Homepage.url("  https://example.com/start?tab=1  ")?.absoluteString == "https://example.com/start?tab=1")
        #expect(Homepage.url("http://localhost:3000")?.absoluteString == "http://localhost:3000")
        #expect(Homepage.url("javascript:alert(1)") == nil)
        #expect(Homepage.url("file:///etc/passwd") == nil)
        #expect(Homepage.url("/etc/passwd") == nil)
        #expect(Homepage.url("about:blank") == nil)
        #expect(Homepage.url("data:text/html,<p>hi</p>") == nil)
        #expect(Homepage.url("two words") == nil)
        #expect(Homepage.url("") == nil)
        #expect(Homepage.url("   ") == nil)
    }

    /// What Settings' line saves: an address as it will open, nothing for
    /// an empty line, and no change (nil) for anything else typed.
    @Test func theLineSavesAnAddressClearsWhenEmptyAndRefusesTheRest() {
        #expect(Homepage.kept("example.com") == "https://example.com")
        #expect(Homepage.kept("") == "")
        #expect(Homepage.kept("  ") == "")
        #expect(Homepage.kept("javascript:alert(1)") == nil)
        #expect(Homepage.kept("file:///etc/passwd") == nil)
    }

    @Test func theSavedAddressIsReadFromSettingsAndABadOneIsNone() {
        let suite = "homepage-" + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        #expect(Homepage.saved(in: store) == nil, "none until one is set")
        store.set("https://example.com/start", forKey: Homepage.key)
        #expect(Homepage.saved(in: store)?.absoluteString == "https://example.com/start")
        // Whatever got into the key, from sync or by hand: never opened.
        store.set("javascript:alert(1)", forKey: Homepage.key)
        #expect(Homepage.saved(in: store) == nil)
        store.set("file:///etc/passwd", forKey: Homepage.key)
        #expect(Homepage.saved(in: store) == nil)
        store.set("", forKey: Homepage.key)
        #expect(Homepage.saved(in: store) == nil)
    }

    /// With a word no window would open, so that no other suite's window
    /// made meanwhile can take it for a homepage.
    @Test func thePreferenceKeepsTheLineAndFollowsTheOwnerBetweenMacs() {
        #expect(SyncShapes.syncs(Homepage.key))
        let store = Store.settings
        let was = store.object(forKey: Homepage.key)
        defer { store.set(was, forKey: Homepage.key) }
        store.removeObject(forKey: Homepage.key)
        let live = Preferences()
        #expect(live.homepage.isEmpty)
        live.homepage = "not an address"
        #expect(store.string(forKey: Homepage.key) == "not an address")
        #expect(Homepage.saved == nil)
        // As SyncCenter takes settings in: the store first, then a fresh read.
        store.set("still not an address", forKey: Homepage.key)
        live.adopt(Preferences())
        #expect(live.homepage == "still not an address")
    }

    // MARK: - where it opens

    @Test func anEmptyHomepageLeavesTheFieldAsToday() {
        window(homepage: nil) { browser in
            #expect(browser.tabs.isEmpty)
            #expect(browser.active == nil)
            #expect(browser.fieldShowing && browser.fresh && browser.asking == .tab)
        }
    }

    @Test func aNewWindowOpensTheHomepage() {
        window(homepage: home) { browser in
            #expect(browser.tabs.count == 1)
            #expect(browser.active?.address == home)
            #expect(!browser.fieldShowing)
        }
    }

    /// A window whose row has tabs and none in front, as a launch finds one
    /// left on the field: the homepage, in front, after the others.
    @Test func aWindowLeftWithNoneInFrontOpensIt() {
        window(homepage: home, row: [entry("https://homepage-row.test/a")], front: nil) { browser in
            #expect(browser.tabs.count == 2)
            #expect(browser.active?.address == home)
        }
    }

    @Test func aWindowWithATabInFrontDoesNotOpenIt() {
        window(homepage: home, row: [entry("https://homepage-row.test/a")], front: 0) { browser in
            #expect(browser.tabs.count == 1)
            #expect(browser.active?.address?.absoluteString == "https://homepage-row.test/a")
        }
    }

    @Test func aPrivateWindowNeverOpensIt() {
        window(homepage: home, purpose: .privateOnly) { browser in
            #expect(browser.tabs.isEmpty && browser.active == nil)
            #expect(browser.fieldShowing)
        }
    }

    /// ⌘T asks with the field, and closing the last tab leaves the field:
    /// neither opens the homepage again.
    @Test func aNewTabAndAnEmptiedWindowDoNotOpenIt() throws {
        try window(homepage: home) { browser in
            let first = try #require(browser.active)
            browser.newTab()
            #expect(browser.tabs.count == 1 && browser.asked == .tab && browser.fieldShowing)
            browser.dismiss()
            browser.close(first)
            #expect(browser.tabs.isEmpty && browser.active == nil && browser.fieldShowing)
        }
    }

    /// A space shown for the first time with nothing in its row: the field
    /// asks, as it does today. The homepage is the window's start only.
    @Test func aSwitchOfSpaceDoesNotOpenIt() throws {
        try #require(Store.testing)
        let saved = Store.settings.object(forKey: "spaces")
        let research = Space(id: UUID(), name: "Research", icon: "🔬", ownSignIns: false)
        let wasHand = Browser.pretendHand
        Browser.pretendHand = true
        var made: UUID?
        defer {
            Browser.pretendHand = wasHand
            Spaces.sharing.remove(research.id)
            Spaces.pageCounts[research.id] = nil
            Store.settings.set(saved, forKey: "spaces")
            if let made {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(made.uuidString)-\(research.id.uuidString).json"))
                Store.settings.removeObject(forKey: "window.\(made.uuidString).space")
            }
        }
        try window(homepage: home) { browser in
            made = browser.windowID
            browser.prefs.usesSpaces = true
            browser.spaces.append(research)
            Spaces.sharing.insert(research.id)
            #expect(browser.active?.address == home)
            browser.switchSpace(to: research.id)
            try #require(browser.spaceID == research.id)
            #expect(browser.tabs.isEmpty && browser.active == nil, "no homepage in a space switched to")
            for tab in browser.everyTab { tab.close() }
        }
    }

    // MARK: - beside a link from another app

    private let link = URL(string: "https://homepage-link.test/article")!

    /// A launch a link made: the first window opens no homepage, so the
    /// link's tab is the only one. Only a link waiting for a tab in the
    /// window says the launch was for it.
    @Test func aLaunchForALinkDoesNotOpenTheHomepage() {
        #expect(Homepage.yields(linksWaiting: 1))
        #expect(Homepage.yields(linksWaiting: 3))
        #expect(!Homepage.yields(linksWaiting: 0), "a plain launch opens it as ever")
        // No link has come to a test run: a window made here opens its own.
        #expect(!Links.cameForLink)
    }

    /// A link that launched Opal and went to its small window waits for no
    /// tab: the main window opens the homepage, as it did before 0.16.1.
    @Test func aLinkForTheSmallWindowLeavesTheHomepage() {
        #expect(!Homepage.yields(linksWaiting: 0), "the link came, and none waits for a tab")
        window(homepage: home, atLaunch: .init(linkWaiting: false)) { browser in
            #expect(browser.tabs.count == 1)
            #expect(browser.active?.address == home)
        }
    }

    /// The window a launch made while a link waits for a tab in it comes
    /// up on the field, no homepage: the link lands there alone.
    @Test func aWindowMadeWithALinkWaitingOpensNoHomepage() {
        window(homepage: home, atLaunch: .init(linkWaiting: true)) { browser in
            #expect(browser.tabs.isEmpty)
            #expect(browser.active == nil)
            #expect(browser.launchHomepage == nil)
            browser.land(link)
            #expect(browser.tabs.count == 1 && browser.active?.address == link)
        }
    }

    /// The window was up, its homepage in front, before the link that
    /// launched the app reached it: the link lands, and the homepage
    /// nobody has used closes behind it. One tab, the link's.
    @Test func aLinkThatLandsAfterTheHomepageTakesItsPlace() throws {
        try window(homepage: home, atLaunch: .init()) { browser in
            let first = try #require(browser.active)
            #expect(browser.launchHomepage == first.id)
            browser.land(link)
            #expect(browser.tabs.count == 1)
            #expect(browser.active?.address == link)
            #expect(!browser.tabs.contains { $0.id == first.id })
            #expect(browser.launchHomepage == nil)
            // The next link is a tab like any other, beside this one.
            browser.land(URL(string: "https://homepage-link.test/second")!)
            #expect(browser.tabs.count == 2)
        }
    }

    /// Somewhere gone by hand in the homepage's tab, or another tab in
    /// front of it: it is in use, and a link gets a tab of its own.
    @Test func aHomepageYouHaveUsedStays() throws {
        try window(homepage: home, atLaunch: .init()) { browser in
            let first = try #require(browser.active)
            #expect(browser.launchHomepage == first.id)
            first.go(to: URL(string: "https://homepage.test/elsewhere")!)
            #expect(browser.launchHomepage == nil, "gone somewhere by hand")
            browser.land(link)
            #expect(browser.tabs.count == 2)
            #expect(browser.tabs.contains { $0.id == first.id })
            #expect(browser.active?.address == link)
        }
        try window(homepage: home, atLaunch: .init()) { browser in
            let first = try #require(browser.active)
            #expect(browser.launchHomepage == first.id)
            let other = browser.open(URL(string: "https://homepage-row.test/other")!, foreground: true)
            #expect(browser.active?.id == other.id)
            browser.land(link)
            #expect(browser.tabs.count == 3, "the homepage behind another tab stays")
            #expect(browser.tabs.contains { $0.id == first.id })
        }
        // A window with no homepage has none to give way.
        window(homepage: nil) { browser in
            #expect(browser.launchHomepage == nil)
            browser.land(link)
            #expect(browser.tabs.count == 1 && browser.active?.address == link)
        }
    }

    /// Only the link the launch came for: a homepage that has stood a
    /// while is the person's to keep, and a link that comes then gets a
    /// tab of its own beside it.
    @Test func aHomepageThatHasStoodAWhileStays() async throws {
        _ = NSApplication.shared
        let id = UUID()
        let browser = Browser(windowID: id, homepage: home, atLaunch: .init(patience: 0.05))
        defer {
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            forget(id)
        }
        let first = try #require(browser.active)
        #expect(browser.launchHomepage == first.id)
        try await Task.sleep(for: .milliseconds(400))
        #expect(browser.launchHomepage == nil)
        browser.land(link)
        #expect(browser.tabs.count == 2)
        #expect(browser.tabs.contains { $0.id == first.id })
    }

    /// Something typed in the homepage and not sent: it is in use, though
    /// nobody has gone anywhere in it, and the link gets a tab of its own.
    @Test func aHomepageBeingTypedInStays() throws {
        try window(homepage: home, atLaunch: .init()) { browser in
            let first = try #require(browser.active)
            #expect(browser.launchHomepage == first.id)
            first.draft = true
            browser.land(link)
            #expect(browser.tabs.count == 2)
            #expect(browser.tabs.contains { $0.id == first.id })
            #expect(browser.active?.address == link)
        }
    }

    /// Scrolled down: somebody is reading it.
    @Test func aScrolledHomepageStays() throws {
        try window(homepage: home, atLaunch: .init()) { browser in
            let first = try #require(browser.active)
            #expect(browser.launchHomepage == first.id)
            first.scrolled(to: 240, of: 3000)
            browser.land(link)
            #expect(browser.tabs.count == 2)
            #expect(browser.tabs.contains { $0.id == first.id })
        }
    }

    /// ⌘N's window and the Dock's New Window were asked for by hand, not
    /// made by a launch: their homepage is never a link's to take.
    @Test func aNewWindowsHomepageNeverGivesWay() throws {
        try window(homepage: home) { browser in
            let first = try #require(browser.active)
            #expect(first.address == home)
            #expect(browser.launchHomepage == nil)
            browser.land(link)
            #expect(browser.tabs.count == 2)
            #expect(browser.tabs.contains { $0.id == first.id })
        }
        #expect(BrowserWindows.atLaunch(restoring: true, launching: true) != nil, "a window the launch brought back")
        #expect(BrowserWindows.atLaunch(restoring: true, launching: false) == nil, "Reopen Closed Window")
        #expect(BrowserWindows.atLaunch(restoring: false, launching: false) == nil, "⌘N")
    }

    /// ⌘N asks for the homepage; a window made to take a link or a tab
    /// dragged out does not, so it opens with that alone.
    @Test func onlyAWindowThatAsksGetsIt() {
        #expect(BrowserWindows.homepage(asked: true, restoring: false, purpose: .normal, saved: home) == home)
        #expect(BrowserWindows.homepage(asked: false, restoring: true, purpose: .normal, saved: home) == home)
        #expect(BrowserWindows.homepage(asked: false, restoring: false, purpose: .normal, saved: home) == nil)
        #expect(BrowserWindows.homepage(asked: true, restoring: false, purpose: .privateOnly, saved: home) == nil)
        #expect(BrowserWindows.homepage(asked: true, restoring: false, purpose: .normal, saved: nil) == nil)
    }
}
