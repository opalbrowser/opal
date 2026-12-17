import AppKit
import XCTest
@testable import Opal

/// The update note's "got it" and "not now" in the column, clicked through
/// the window's real hit testing and NSApp's event dispatch, as a hand's
/// click arrives. The owner's 0.9.0 note, with the column on the right,
/// would not go with "got it", only with What's new; not reproduced on
/// 0.9.0's code, so this keeps both words working on either side.
///
/// XCTest, not a Swift Testing suite: the note is UpdateNews.shared's, so
/// while a case runs every column in the process has it written in, and a
/// suite beside it measuring or picturing its own column would see it come
/// and go (LibraryMotionTests did). XCTest's cases run one at a time, and
/// none beside Swift Testing's suites.
@MainActor
final class UpdateNoteClickTests: XCTestCase {
    func testGotItPutsTheNoteAway() async throws {
        for flank in [Flank.left, .right] {
            // A short list, whose blank room under the rows reaches the
            // note, and a long one, whose rows run on under it.
            for count in [2, 60] {
                try await world(count: count, flank: flank) { f in
                    let news = UpdateNews.shared
                    news.bench("updated")
                    try need(news.phase == .updated(version: "1.2", changelog: URL(string: "https://example.com/changelog")))
                    let point = try await f.aside("got it")
                    try f.click(point)
                    try await f.until { news.phase == .none }
                    XCTAssertEqual(news.phase, .none, "got it left the note up (\(flank), \(count) tabs)")
                }
            }
        }
    }

    func testNotNowTucksTheReadyNote() async throws {
        for flank in [Flank.left, .right] {
            for count in [2, 60] {
                try await world(count: count, flank: flank) { f in
                    let news = UpdateNews.shared
                    news.bench("ready")
                    try need(news.phase == .ready(version: "1.2") && !news.tucked)
                    let point = try await f.aside("not now")
                    try f.click(point)
                    try await f.until { news.tucked }
                    XCTAssertTrue(news.tucked, "not now left the note up (\(flank), \(count) tabs)")
                    XCTAssertEqual(news.phase, .ready(version: "1.2"))
                }
            }
        }
    }

    @MainActor private final class Fixture {
        let browser: Browser
        let window: NSWindow
        let column: ColumnView

        init(browser: Browser) {
            let room = NSRect(x: -30_000, y: -30_000, width: 800, height: 650)
            window = NSWindow(contentRect: room, styleMask: [.borderless], backing: .buffered, defer: false)
            column = ColumnView(browser: browser)
            self.browser = browser
            window.isReleasedWhenClosed = false
            let root = NSView(frame: NSRect(origin: .zero, size: room.size))
            root.wantsLayer = true
            window.contentView = root
            column.frame = root.bounds
            root.addSubview(column)
            column.slide(out: true, animated: false)
            // On screen, if far off it: a window that isn't is handed no
            // mouse events.
            window.orderFrontRegardless()
        }

        /// Where the note's aside ("got it", "not now") is, in the window's
        /// points, once it is written out and takes a click: the note is
        /// written from the column's left edge, its room's top over the
        /// foot (UpdateNoteInColumn), laid out by the same sheet the ink
        /// is drawn from.
        func aside(_ words: String) async throws -> NSPoint {
            let root = try XCTUnwrap(window.contentView)
            let said = try XCTUnwrap(UpdateInk.words(UpdateNews.shared.phase))
            try need(said.aside == words, "the note says \(said.aside ?? "nothing") aside")
            let height = column.bounds.height
            let sheet = UpdateInk.Sheet(words: said, origin: CGPoint(x: 14, y: height - SideBar.footHeight - UpdateInk.above),
                                        button: .zero, place: .side)
            let rect = try XCTUnwrap(sheet.aside)
            // With the column on the right, its left edge is the one
            // against the page.
            let left = browser.flank == .right ? column.bounds.width - browser.sideShown : 0
            let point = column.convert(NSPoint(x: left + rect.midX, y: height - rect.midY), to: nil)
            window.layoutIfNeeded(); root.layoutSubtreeIfNeeded()
            // Written out in UpdateInk.writing; its button comes after.
            try await Task.sleep(for: .seconds(UpdateInk.writing + 0.4))
            window.layoutIfNeeded(); root.layoutSubtreeIfNeeded()
            print("UPDATE_NOTE_ASIDE \(words) flank=\(browser.flank) point=\(point) hit=\(SidebarSpaceContextMenuTests.chain(root.hitTest(root.convert(point, from: nil))))")
            return point
        }

        /// A click, down and up, as AppKit hands one over.
        func click(_ point: NSPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                try need(event.window === window)
                SidebarSpaceContextMenuTests.deliver(event)
            }
        }

        /// Long enough for the zigzag and the ink taken back.
        func until(_ done: () -> Bool) async throws {
            for _ in 0..<40 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        }
    }

    private func world(count: Int, flank: Flank, _ check: (Fixture) async throws -> Void) async throws {
        try need(Store.testing && Store.unitTests && Store.world != nil && Store.settings !== UserDefaults.standard,
                 "Isolated serial AppKit unit-test world required before any fixture mutation")
        let world = try XCTUnwrap(Store.world)
        _ = NSApplication.shared
        // The button is the Mac's own: someone at it may be clicking.
        for _ in 0..<200 where NSEvent.pressedMouseButtons != 0 { try await Task.sleep(for: .milliseconds(50)) }
        try need(ColumnKit.on && NSEvent.pressedMouseButtons == 0)
        let news = UpdateNews.shared
        try need(news.phase == .none, "The unit-test host must not have a live update notice")
        Session.settle()
        let domain = world == "test" ? "app.opal.browser.test" : "app.opal.browser.test.\(world)"
        let settings = Store.settings.persistentDomain(forName: domain)
        // A brand-new test world has no folder until something writes into
        // it; the app makes it at launch (Store.harden).
        try FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        let files = try inputFiles()
        let foldersBefore = Folders.shared.browser, sharingBefore = Spaces.sharing
        let pageCountsBefore = Spaces.pageCounts, currentBefore = Spaces.current
        let space = Space(id: UUID(), name: "Note fixture", icon: "N", ownSignIns: false)
        Store.settings.set(false, forKey: "mail")
        Store.settings.set(false, forKey: "search.suggest")
        Folders.writeShut([])
        let browser = Browser(windowID: UUID())
        var fixture: Fixture?
        defer {
            news.bench("none")
            news.pointed = false
            ColumnPages.of(browser)?.stop()
            fixture?.window.close()
            if browser.ownFolders != nil { browser.letGoArranging() }
            browser.letGo(); browser.dropSpare()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.ownFolders?.browser = nil
            Folders.shared.browser = foldersBefore; Spaces.sharing = sharingBefore
            Spaces.pageCounts = pageCountsBefore; Spaces.current = currentBefore
            Session.settle()
            let current: [String: Data]
            do { current = try inputFiles() } catch { XCTFail("\(error)"); current = [:] }
            for name in current.keys where files[name] == nil {
                do { try FileManager.default.removeItem(at: Store.folder.appendingPathComponent(name)) }
                catch { XCTFail("\(error)") }
            }
            for (name, data) in files {
                do { try data.write(to: Store.folder.appendingPathComponent(name), options: .atomic) }
                catch { XCTFail("\(error)") }
            }
            if let settings { Store.settings.setPersistentDomain(settings, forName: domain) }
            else { Store.settings.removePersistentDomain(forName: domain) }
        }
        Folders.shared.browser = foldersBefore
        browser.takeOwnFolders()
        try need(browser.ownFolders != nil && browser.folderBook !== Folders.shared,
                 "The fixture must never refresh or mutate the pre-existing shared book")
        browser.lookForMailSignInLink = {}
        browser.dropSpare(); browser.tabs.forEach { $0.close() }
        browser.prefs.sidebar = true; browser.prefs.sideShut = false
        browser.prefs.sideWidth = 240; browser.prefs.usesSpaces = true
        browser.prefs.sideFlank = flank
        browser.prefs.searchSuggest = false; browser.prefs.fieldRequests = false
        browser.spaces = [Space(id: Space.firstID, name: "First fixture", icon: "F", ownSignIns: false), space]
        browser.parked[Space.firstID] = Parked(tabs: [], active: nil)
        browser.spaceID = space.id
        let tabs = (0..<count).map { n in
            let tab = Tab()
            tab.restore(url: URL(string: "https://update-note.invalid/\(n)")!, title: "Tab \(n)")
            browser.prepare(tab)
            return tab
        }
        browser.lay(tabs); browser.activeID = nil
        browser.folderBook.refresh()
        let made = Fixture(browser: browser)
        fixture = made
        try await check(made)
    }

    private func inputFiles() throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: Store.folder.path).filter {
            $0 == "spaces.json" || $0 == "bookmarks.json" || $0 == "empty-folders.json"
            || (($0.hasPrefix("session") || $0.hasPrefix("spaces-window-")) && $0.hasSuffix(".json"))
        }
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: Store.folder.appendingPathComponent($0))) })
    }
}

/// A condition the case can't go on without: recorded, and the case ends.
private struct Unmet: Error {}

private func need(_ condition: Bool, _ message: @autoclosure () -> String = "",
                  file: StaticString = #filePath, line: UInt = #line) throws {
    guard condition else {
        XCTFail(message(), file: file, line: line)
        throw Unmet()
    }
}
