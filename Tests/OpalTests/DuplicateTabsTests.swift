import AppKit
import Foundation
import Testing
@testable import Opal

/// Close Duplicate Tabs (roadmap F14): which tabs go, and which one stays.
@MainActor
@Suite(.serialized)
struct DuplicateTabsTests {
    private func row(_ address: String?, held: Bool = false) -> DuplicateTabs.Row {
        .init(id: UUID(), address: address, held: held)
    }

    @Test func theFirstOfEachPageStays() {
        let rows = [row("https://a.test/"), row("https://b.test/"), row("https://a.test/"), row("https://a.test/"), row("https://b.test/")]
        #expect(DuplicateTabs.extras(rows) == [rows[2].id, rows[3].id, rows[4].id])
    }

    @Test func aHeldCopyStaysInsteadOfTheFirst() {
        let rows = [row("https://a.test/"), row("https://a.test/", held: true), row("https://a.test/")]
        #expect(DuplicateTabs.extras(rows) == [rows[0].id, rows[2].id])
    }

    @Test func heldCopiesAreNeverClosed() {
        let rows = [row("https://a.test/", held: true), row("https://a.test/", held: true), row("https://a.test/")]
        #expect(DuplicateTabs.extras(rows) == [rows[2].id])
    }

    @Test func tabsWithNoPageAndPagesOpenOnceAreLeft() {
        let rows = [row(nil), row(nil), row("https://a.test/"), row("https://b.test/")]
        #expect(DuplicateTabs.extras(rows).isEmpty)
    }

    /// In a window: the tab in front, a pin and a named tab stay though
    /// each shows the page twice; the page with or without its fragment is
    /// one page; the command is there only while something would close.
    @Test func aWindowKeepsTheFrontThePinnedAndTheNamed() {
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        func tab(_ address: String) -> Tab {
            let tab = Tab()
            tab.restore(url: URL(string: address)!, title: address)
            return tab
        }
        let pin = tab("https://a.dupes.test/")
        pin.pin = "A"
        let named = tab("https://b.dupes.test/")
        named.name = "Mine"
        let loose = [tab("https://a.dupes.test/"), tab("https://a.dupes.test/#part"), tab("https://b.dupes.test/"),
                     tab("https://c.dupes.test/"), tab("https://c.dupes.test/"), tab("https://d.dupes.test/")]
        browser.lay([pin, named] + loose)
        browser.activeID = loose[4].id
        #expect(browser.duplicateTabs.map(\.id) == [loose[0].id, loose[1].id, loose[2].id, loose[3].id])
        #expect(browser.canCloseDuplicates)
        #expect(Command.closeDuplicateTabs.available(in: browser))
        #expect(MenuCommands.everyone.contains(.closeDuplicateTabs))
        browser.lay([pin, named, loose[4], loose[5]])
        #expect(browser.duplicateTabs.isEmpty)
        #expect(!Command.closeDuplicateTabs.available(in: browser))
    }

    @Test func theNoticeCountsTheTabs() {
        #expect(DuplicateTabs.words(1) == "Closed 1 duplicate tab")
        #expect(DuplicateTabs.words(3) == "Closed 3 duplicate tabs")
    }
}
