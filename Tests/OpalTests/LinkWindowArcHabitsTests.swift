import AppKit
import Foundation
import Testing
@testable import Opal

/// Little Arc's habits in a small window for a link from another app: the
/// same link again brings back the window it has (ARC_SPEC rule 125), and
/// one closed with ⌘W keeps its page in the Archive (rule 123). Only API
/// the tree had before is used, so these run, and fail, on it.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct LinkWindowArcHabitsTests {
    static func withBrowser(purpose: BrowserWindowPurpose = .normal, _ body: (Browser) async throws -> Void) async throws {
        _ = NSApplication.shared
        let previousWindow = Links.window
        let windowID = UUID()
        let browser = Browser(windowID: windowID, purpose: purpose)
        let shell = NSWindow(contentRect: NSRect(x: -30000, y: 0, width: 700, height: 500),
                             styleMask: [.titled], backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        shell.orderFront(nil)
        Links.window = shell
        let before = Set(LinkWindow.all.map(ObjectIdentifier.init))
        defer {
            for link in LinkWindow.all where !before.contains(ObjectIdentifier(link)) {
                link.window.close()
                link.window.contentView = nil
            }
            browser.letGo()
            shell.close()
            shell.contentView = nil
            Links.window = previousWindow
            for space in browser.spaces {
                let suffix = space.id == Space.firstID ? "" : "-\(space.id.uuidString)"
                try? FileManager.default.removeItem(at: Store.file("session-window-\(windowID.uuidString)\(suffix).json"))
            }
        }
        try await body(browser)
    }

    /// Off every screen, so nothing of the owner's is covered.
    static func shown(_ url: URL, for browser: Browser) throws -> LinkWindow {
        LinkWindow.show(url, for: browser)
        let link = try #require(LinkWindow.all.last)
        link.window.setFrameOrigin(NSPoint(x: -30000, y: 0))
        return link
    }

    static func turn() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    static func archived(_ url: URL) -> [ArchivedTab] { TabArchive.shared.entries.filter { $0.url == url } }

    static func forget(_ url: URL) {
        TabArchive.shared.remove(ids: Set(archived(url).map(\.id)))
    }

    @Test func theSameLinkAgainBringsBackItsWindow() async throws {
        try await Self.withBrowser { browser in
            let url = URL(string: "https://little-again.invalid/\(UUID().uuidString)")!
            let count = LinkWindow.all.count
            let first = try Self.shown(url, for: browser)
            LinkWindow.show(url, for: browser)
            #expect(LinkWindow.all.count == count + 1, "a second window for the same link")
            #expect(LinkWindow.all.last === first)
            #expect(first.window.isVisible)
            // Another link has a window of its own.
            let other = try Self.shown(URL(string: "https://little-again.invalid/other-\(UUID().uuidString)")!, for: browser)
            #expect(other !== first)
            #expect(LinkWindow.all.count == count + 2)
        }
    }

    @Test func aChangedDestinationOrStoreNeedsItsOwnWindow() async throws {
        try #require(Store.testing)
        try await Self.withBrowser { browser in
            let work = UUID()
            Spaces.sharing.insert(work)
            defer {
                Spaces.sharing.remove(work)
                Spaces.erase(work)
            }
            let url = URL(string: "about:blank#\(UUID())")!
            let personal = try Self.shown(url, for: browser)
            LinkWindow.show(url, for: browser, home: work)
            let shared = try #require(LinkWindow.all.last)
            shared.window.setFrameOrigin(NSPoint(x: -30000, y: 0))
            #expect(shared.tab.id != personal.tab.id)
            #expect(personal.downloadSpace == browser.spaceID)
            #expect(shared.downloadSpace == work)
            #expect(shared.tab.store.identifier == Store.websites.identifier)

            Spaces.sharing.remove(work)
            LinkWindow.show(url, for: browser, home: work)
            let separate = try #require(LinkWindow.all.last)
            separate.window.setFrameOrigin(NSPoint(x: -30000, y: 0))
            #expect(separate.tab.id != shared.tab.id)
            #expect(separate.tab.store === Spaces.store(for: work))
            #expect(shared.tab.store.identifier == Store.websites.identifier)
            LinkWindow.show(url, for: browser, home: work)
            #expect(LinkWindow.all.last === separate)
        }
    }

    @Test func privateReuseKeepsItsJarAndOtherLinksGetTheirOwn() async throws {
        try await Self.withBrowser(purpose: .privateOnly) { browser in
            let url = URL(string: "about:blank#\(UUID())")!
            let first = try Self.shown(url, for: browser)
            let count = LinkWindow.all.count
            LinkWindow.show(url, for: browser)
            #expect(LinkWindow.all.count == count)
            #expect(LinkWindow.all.last === first)
            let other = try Self.shown(URL(string: "about:blank#\(UUID())")!, for: browser)
            #expect(!first.tab.store.isPersistent && !other.tab.store.isPersistent)
            #expect(first.tab.store !== other.tab.store)
        }
    }

    @Test func closedByHandItsPageIsInTheArchive() async throws {
        try await Self.withBrowser { browser in
            let url = URL(string: "https://little-archive.invalid/\(UUID().uuidString)")!
            defer { Self.forget(url) }
            let link = try Self.shown(url, for: browser)
            link.close()
            await Self.turn()
            #expect(!LinkWindow.all.contains { $0 === link }, "the window closed")
            let entries = Self.archived(url)
            #expect(entries.count == 1, "the page is in the Archive")
            #expect(entries.first?.reason == .closed)
            #expect(entries.first?.space == browser.spaceID)
        }
    }

    /// Kept with Open, the page is a tab, not an archived one.
    @Test func keptItIsNotArchived() async throws {
        try await Self.withBrowser { browser in
            let url = URL(string: "https://little-kept.invalid/\(UUID().uuidString)")!
            defer { Self.forget(url) }
            let link = try Self.shown(url, for: browser)
            link.keep()
            await Self.turn()
            link.window.close()
            await Self.turn()
            #expect(Self.archived(url).isEmpty)
        }
    }
}
