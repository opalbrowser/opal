import AppKit
import Testing
import WebKit
@testable import Opal

@MainActor @Suite(.serialized)
struct PageCloseSafetyTests {
    @Test func ordinaryUserTabCannotCloseItselfOrLoseItsPin() {
        let browser = Browser(windowID: UUID()), tab = Tab(shy: true, factory: .webKitOnly)
        tab.pin = "F"
        browser.lay([tab])
        browser.activeID = tab.id
        browser.pageClosed(tab.page)
        #expect(browser.tabs.contains { $0 === tab })
        #expect(tab.pin == "F")
        tab.close()
    }

    @Test func pageOpenedTabClosesAndReturnsToItsOpener() {
        let browser = Browser(windowID: UUID())
        let source = Tab(shy: true, factory: .webKitOnly), popup = Tab(shy: true, factory: .webKitOnly)
        popup.opener = source.id
        popup.pageMayClose = true
        browser.lay([source, popup])
        browser.activeID = popup.id
        browser.pageClosed(popup.page)
        #expect(!browser.tabs.contains { $0 === popup })
        #expect(browser.activeID == source.id)
        source.close()
    }
    @Test func browserCreatedChildDoesNotGainClosePermissionFromAncestry() {
        let browser = Browser(windowID: UUID())
        let source = Tab(shy: true, factory: .webKitOnly), child = Tab(shy: true, factory: .webKitOnly)
        child.opener = source.id
        browser.lay([source, child])
        browser.activeID = child.id
        browser.pageClosed(child.page)
        #expect(browser.tabs.contains { $0 === child })
        source.close(); child.close()
    }

    @Test func browserUnloadAcknowledgmentIsConsumedForAnOrdinaryTab() throws {
        let browser = Browser(windowID: UUID()), tab = Tab(shy: true, factory: .webKitOnly)
        browser.lay([tab])
        let web = try #require(tab.page.webKit)
        var answer: Bool?
        let wait = Leaving.Wait { answer = $0 }
        wait.asking = true
        Leaving.waits[ObjectIdentifier(web)] = wait
        defer { Leaving.waits[ObjectIdentifier(web)] = nil; tab.close() }
        WebKitQuestions.closed(web, listener: browser)
        #expect(answer == true && Leaving.waits[ObjectIdentifier(web)] == nil)
        #expect(browser.tabs.contains { $0 === tab })
    }

}

// These fixtures share serialization with the other owners of LinkWindow.all.
extension LinkWindowHandoffTests {
    @Test(arguments: [false, true])
    func onlyPageOpenedSmallWindowsAcceptPageClose(pageOpened: Bool) throws {
        _ = NSApplication.shared
        try #require(Store.testing && LinkWindow.all.isEmpty)
        let browser = Browser(windowID: UUID()), tab = Tab(shy: true, factory: .webKitOnly)
        defer { browser.letGo() }
        tab.opener = UUID()
        tab.pageMayClose = pageOpened
        browser.prepare(tab)
        browser.outside.append(tab)
        LinkWindow.present(tab, for: browser)
        let link = try #require(LinkWindow.all.first { $0.tab === tab })
        link.window.setFrameOrigin(NSPoint(x: -30000, y: 0))
        defer { link.window.close(); link.window.contentView = nil }
        WebKitQuestions.closed(try #require(tab.page.webKit), listener: browser)
        #expect(LinkWindow.all.contains { $0 === link } == !pageOpened)
    }
}
