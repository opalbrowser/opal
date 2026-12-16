import Foundation
import SwiftUI
import Testing
import WebKit
@testable import Opal

/// What the blocker stopped on a page since it loaded (BlockedHere): counted
/// by site, capped, started again at each navigation, and said on the
/// blocker's row in Site Controls.
@MainActor
@Suite(.serialized)
struct BlockedHereTests {
    private func url(_ text: String) -> URL { URL(string: text)! }

    // MARK: the count

    @Test func eachBlockedLoadIsCountedUnderItsSite() {
        var here = BlockedHere()
        here.note(url("https://stats.g.doubleclick.net/collect?a=1"))
        here.note(url("https://AD.DoubleClick.net/slot"))
        here.note(url("https://www.google-analytics.com/analytics.js"))
        #expect(here.total == 3)
        #expect(here.sites == [.init(host: "doubleclick.net", count: 2), .init(host: "google-analytics.com", count: 1)])
        // No host: counted, under no site.
        here.note(url("data:text/plain,x"))
        #expect(here.total == 4)
        #expect(here.sites.map(\.host) == ["doubleclick.net", "google-analytics.com"])
    }

    @Test func sitesReadMostFirst() {
        var here = BlockedHere()
        for (host, count) in [("b.example", 2), ("zeta.example", 5), ("a.example", 2), ("solo.example", 1)] {
            for _ in 0..<count { here.note(url("https://\(host)/pixel")) }
        }
        // Most first, and the same count by name.
        #expect(here.sites.map(\.host) == ["zeta.example", "a.example", "b.example", "solo.example"])
        #expect(here.sites.map(\.count) == [5, 2, 2, 1])
    }

    @Test func aThousandHostsKeepTheCountAndCapTheList() {
        var here = BlockedHere()
        for n in 0..<1000 { here.note(url("https://tracker\(n).example/x")) }
        #expect(here.total == 1000)
        #expect(here.sites.count == BlockedHere.most)
        #expect(BlockedHere.most == 200)
        // A site already kept still counts; one past the cap is in the total alone.
        here.note(url("https://tracker0.example/again"))
        here.note(url("https://late.example/x"))
        #expect(here.total == 1002)
        #expect(here.sites.first == .init(host: "tracker0.example", count: 2))
        #expect(!here.sites.contains { $0.host == "late.example" })
        #expect(here.sites.count == 200)
    }

    @Test func aNavigationStartsTheCountAgain() {
        let shield = Shield.shared
        let page = WKUserContentController(), other = WKUserContentController()
        #expect(shield.blockedHere(page) == BlockedHere())
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: page)
        shield.blocked(url("https://ad.doubleclick.net/slot2"), on: page)
        // A quiet site's own list blocks for Opal too.
        shield.blocked(url("https://www.google-analytics.com/collect"), on: page, quietly: true)
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: other)
        #expect(shield.blockedHere(page).total == 3)
        #expect(shield.blockedHere(page).sites == [.init(host: "doubleclick.net", count: 2), .init(host: "google-analytics.com", count: 1)])
        // The next page in this tab, asked for and then loaded, starts at
        // nothing; the other tab keeps its own.
        shield.tune(page, for: "news.example")
        shield.committed(page)
        #expect(shield.blockedHere(page) == BlockedHere())
        #expect(shield.blockedHere(other).total == 1)
    }

    /// A link to mail, to another app, to a file that downloads, or one
    /// that fails: the blocker is fitted for where it was heading, as for
    /// any main-frame navigation, and no page loads. The page shown is the
    /// same one, with what was blocked on it.
    @Test func aLinkThatLoadsNoPageKeepsTheCount() {
        let shield = Shield.shared
        let page = WKUserContentController()
        shield.tune(page, for: "news.example")
        shield.committed(page)
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: page)
        shield.blocked(url("https://ad.doubleclick.net/slot2"), on: page)
        shield.blocked(url("https://cdn.taboola.com/loader.js"), on: page)
        // What the delegate does for the link: the policy step, and no
        // commit after it.
        shield.tune(page, for: "files.example")
        #expect(shield.blockedHere(page).total == 3)
        #expect(shield.blockedHere(page).sites == [.init(host: "doubleclick.net", count: 2), .init(host: "taboola.com", count: 1)])
    }

    @Test func aCommittedPageStartsTheCountAgain() {
        let shield = Shield.shared
        let page = WKUserContentController(), other = WKUserContentController()
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: page)
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: other)
        // The old page's parting loads, after the next was asked for, are
        // the old page's: gone with it when the next commits.
        shield.tune(page, for: "next.example")
        shield.blocked(url("https://ad.doubleclick.net/parting"), on: page)
        #expect(shield.blockedHere(page).total == 2)
        shield.committed(page)
        #expect(shield.blockedHere(page) == BlockedHere())
        // The same address blocked on the new page is a new load.
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: page, by: "shield-1-0")
        #expect(shield.blockedHere(page).total == 1)
        #expect(shield.blockedHere(other).total == 1)
    }

    /// A link to #section asks for a navigation and commits no page.
    @Test func aJumpWithinThePageKeepsTheCount() {
        let shield = Shield.shared
        let page = WKUserContentController()
        shield.tune(page, for: "news.example")
        shield.committed(page)
        shield.blocked(url("https://ad.doubleclick.net/slot"), on: page)
        shield.blocked(url("https://ad.doubleclick.net/slot2"), on: page)
        shield.tune(page, for: "news.example")
        #expect(shield.blockedHere(page).total == 2)
        shield.blocked(url("https://ad.doubleclick.net/slot3"), on: page)
        #expect(shield.blockedHere(page).sites == [.init(host: "doubleclick.net", count: 3)])
        // The page loaded again starts at nothing.
        shield.tune(page, for: "news.example")
        shield.committed(page)
        #expect(shield.blockedHere(page) == BlockedHere())
    }

    @Test func aLoadTwoListsBlockIsCountedOnce() {
        let shield = Shield.shared
        let page = WKUserContentController()
        let pixel = url("https://ad.doubleclick.net/pixel.gif")
        // WebKit says so once for each of Opal's lists that blocked the
        // load, one after another.
        shield.blocked(pixel, on: page, by: "shield-0")
        shield.blocked(pixel, on: page, by: "shield-3")
        #expect(shield.blockedHere(page).total == 1)
        // The same address asked for again is another load.
        shield.blocked(pixel, on: page, by: "shield-0")
        shield.blocked(pixel, on: page, by: "shield-3")
        #expect(shield.blockedHere(page).total == 2)
        // Another address, which one list blocks.
        shield.blocked(url("https://ad.doubleclick.net/other.gif"), on: page, by: "shield-3")
        #expect(shield.blockedHere(page).total == 3)
        #expect(shield.blockedHere(page).sites == [.init(host: "doubleclick.net", count: 3)])
        // The next page's first load is its own, the same address or not.
        shield.blocked(pixel, on: page, by: "shield-0")
        shield.tune(page, for: "news.example")
        shield.committed(page)
        shield.blocked(pixel, on: page, by: "shield-3")
        #expect(shield.blockedHere(page).total == 1)
    }

    /// The row around the chevron turns the blocker off for the site and
    /// loads the page again. A press a few points beside the chevron must
    /// open the list: it answers over 44 points across at the row's end
    /// and the row's height through, drawn at 24 as before. The row is
    /// hosted and pressed with mouse events; only its buttons hear those
    /// in a test run (the row's own tap does not), so what is counted is
    /// which presses open the list.
    @Test func aPressBesideTheChevronOpensTheList() async throws {
        #expect(SiteControlsView.Small.side == 24)
        #expect(SiteControlsView.SettingRow.unfoldReach >= 44)
        _ = NSApplication.shared
        final class Heard { var toggled = 0, unfolded = 0 }
        let heard = Heard()
        let row = SiteControlsView.Setting(symbol: "checkmark.shield", title: "Block ads and trackers", said: "On · Opal · 14 blocked", on: true,
                                           act: { heard.toggled += 1 },
                                           folded: ["doubleclick.net · 14", "Since this page loaded. Not saved."],
                                           unfold: { heard.unfolded += 1 })
        let size = NSSize(width: 280, height: 60)
        let host = NSHostingView(rootView: SiteControlsView.SettingRow(row: row).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        func press(_ x: CGFloat, _ y: CGFloat = 30) async throws {
            for (type, pressure) in [(NSEvent.EventType.leftMouseDown, Float(1)), (.leftMouseUp, 0)] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: pressure))
                NSApp.sendEvent(event)
                try await Task.sleep(for: .milliseconds(60))
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        // The chevron is 24 across, 6 in from the row's end: 250 to 274.
        try await press(262)
        #expect(heard.unfolded == 1, "on the chevron")
        try await press(244)
        #expect(heard.unfolded == 2, "6 points beside the chevron")
        try await press(238, 16)
        #expect(heard.unfolded == 3, "12 points beside it, near the row's foot")
        try await press(277, 44)
        #expect(heard.unfolded == 4, "between the chevron and the row's end, near its head")
        try await press(228)
        try await press(120)
        #expect(heard.unfolded == 4, "22 points away and the row's middle are the row's")
        #expect(heard.toggled == 0, "no press here turned the blocker off")
    }

    @Test func eightAreShownAndTheRestCounted() {
        var here = BlockedHere()
        for n in 0..<13 {
            for _ in 0...(13 - n) { here.note(url("https://site\(n).example/x")) }
        }
        let shown = here.shown()
        #expect(shown.sites.map(\.host) == (0..<8).map { "site\($0).example" })
        #expect(shown.more == 5)
        // Eight or fewer: all of them, and nothing more.
        var few = BlockedHere()
        for n in 0..<3 { few.note(url("https://few\(n).example/x")) }
        #expect(few.shown().sites.count == 3)
        #expect(few.shown().more == 0)
        #expect(BlockedHere().shown().sites.isEmpty)
        #expect(BlockedHere().shown().more == 0)
    }

    // MARK: the row in Site Controls

    /// With Opal's own lists blocking and no extension chosen, as a new
    /// copy is. Nothing here waits, so the blocker is put back before any
    /// other test can look.
    private func builtIn(_ check: () -> Void) {
        let shield = Shield.shared
        let chosen = shield.chosen, source = shield.source
        defer { Self.putBack(chosen, source) }
        shield.choose(nil)
        check()
    }

    private static func putBack(_ chosen: String?, _ source: Shield.Blocking) {
        Shield.shared.choose(chosen)
        if case .extension(let id) = source { Shield.shared.landed(id) }
    }

    @Test func theRowSaysHowManyWereBlocked() {
        builtIn {
            #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: true, blocked: 14) == "On · Opal · 14 blocked")
            #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: true, blocked: 1) == "On · Opal · 1 blocked")
            // A private tab counts its own.
            #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: false, blocked: 3) == "On · Opal · 3 blocked")
        }
        // Under the row: a line a site, most first, then where the count is from.
        var here = BlockedHere()
        for (host, count) in [("ad.doubleclick.net", 6), ("www.googletagmanager.com", 3), ("sb.scorecardresearch.com", 2)] {
            for _ in 0..<count { here.note(url("https://\(host)/x")) }
        }
        #expect(SiteControlsView.blockedLines(here) == [
            "doubleclick.net · 6", "googletagmanager.com · 3", "scorecardresearch.com · 2",
            "Since this page loaded. Not saved.",
        ])
        // Eight sites at most, and the rest counted.
        var many = BlockedHere()
        for n in 0..<13 {
            for _ in 0...(13 - n) { many.note(url("https://site\(n).example/x")) }
        }
        let lines = SiteControlsView.blockedLines(many)
        #expect(lines.count == 10)
        #expect(lines.first == "site0.example · 14")
        #expect(lines.suffix(2) == ["and 5 more sites", "Since this page loaded. Not saved."])
        var nine = BlockedHere()
        for n in 0..<9 { nine.note(url("https://nine\(n).example/x")) }
        #expect(SiteControlsView.blockedLines(nine).suffix(2) == ["and 1 more site", "Since this page loaded. Not saved."])
    }

    @Test func nothingBlockedReadsAsToday() {
        builtIn {
            #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: true, blocked: 0) == "On")
            #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: false, blocked: 0) == "On")
        }
        // No lines, so no chevron.
        #expect(SiteControlsView.blockedLines(BlockedHere()).isEmpty)
        // Blocked loads with no site to name: counted, with nothing to list.
        var nameless = BlockedHere()
        nameless.note(url("data:text/plain,x"))
        #expect(SiteControlsView.blockedLines(nameless).isEmpty)
    }

    @Test func anExtensionBlockingShowsNoCount() {
        let shield = Shield.shared
        let chosen = shield.chosen, source = shield.source, handsOver = shield.handsOver
        defer {
            shield.handsOver = handsOver
            Self.putBack(chosen, source)
        }
        let id = "ddkjiahejlhfcafbddmgiahcphecmpfh"
        shield.handsOver = { _, persistent in persistent }
        shield.choose(id)
        shield.landed(id)
        #expect(shield.blocker(persistent: true) == id)
        // Only Opal's own lists say what they stopped.
        #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: true, blocked: 14) == "On · \(Blockers.name(id))")
        // A private tab the extension is not allowed in keeps Opal's lists, and their count.
        #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: false, blocked: 0) == "On · Opal in private tabs")
        #expect(SiteControlsView.blockSaid(site: "news.example", paused: false, persistent: false, blocked: 3) == "On · Opal in private tabs · 3 blocked")
    }

    @Test func pausedHereShowsNoCount() {
        builtIn {
            #expect(SiteControlsView.blockSaid(site: "news.example", paused: true, persistent: true, blocked: 14) == "Off on news.example")
        }
    }
}
