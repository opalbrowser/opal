import AppKit
import Testing
@testable import Opal

/// Arc's drags in the column, through the real page and its grip, with
/// mouse events sent as a hand's (no HID input, an off-screen window):
/// several picked tabs let go on a folded space's name are kept there (as
/// one row already was), and a tab dragged with ⌥ held is copied where it
/// is let go, the tab staying where it was (ARC_SPEC rule 13). Only API the
/// tree had before is used, so these run, and fail, on it.
@MainActor
@Suite(.serialized, .alone(.spacesList, .side))
struct ColumnDragArcHabitsTests {
    private final class EventSurface: NSView {
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {}
    }

    private struct World {
        let browser: Browser
        let page: ColumnPage
        let window: NSWindow
        let kept: [Tab]
        let today: [Tab]
    }

    private func world(kept: Int, today: Int, spaces: Bool, _ check: (World) async throws -> Void) async throws {
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        let prefs = browser.prefs
        let old = (prefs.sidebar, prefs.sideShut, prefs.sideWidth, prefs.usesSpaces, prefs.spaceNames)
        let folded = Store.settings.object(forKey: "spaces.folded")
        prefs.sidebar = true; prefs.sideShut = false; prefs.sideWidth = 240; prefs.usesSpaces = spaces; prefs.spaceNames = true
        func make(_ name: String, _ n: Int, kept: Bool) -> Tab {
            let tab = Tab()
            tab.restore(url: URL(string: "https://arc-drag.invalid/\(name)\(n)")!, title: "\(name) \(n)")
            tab.kept = kept
            browser.prepare(tab)
            return tab
        }
        let keptTabs = (0..<kept).map { make("kept", $0, kept: true) }
        let todayTabs = (0..<today).map { make("today", $0, kept: false) }
        browser.lay(keptTabs + todayTabs)
        browser.activeID = todayTabs.first?.id
        browser.takeOwnFolders()
        browser.folderBook.refresh()
        let window = NSWindow(contentRect: CGRect(x: -30000, y: 0, width: 240, height: 650),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = ColumnPage(browser: browser, space: browser.spaceID)
        page.frame = CGRect(x: 0, y: 0, width: 240, height: 650)
        window.contentView = page
        defer {
            page.hand.grip.watch(false)
            window.close()
            browser.letGoArranging()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.tabs.forEach { $0.close() }
            (keptTabs + todayTabs).forEach { $0.close() }
            prefs.sidebar = old.0; prefs.sideShut = old.1; prefs.sideWidth = old.2; prefs.usesSpaces = old.3; prefs.spaceNames = old.4
            Store.settings.set(folded, forKey: "spaces.folded")
            if let id = browser.windowID {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
                Store.settings.removeObject(forKey: "window.\(id.uuidString).space")
            }
        }
        sync(browser, page)
        let surface = EventSurface(frame: page.bounds)
        page.addSubview(surface, positioned: .above, relativeTo: nil)
        try await check(World(browser: browser, page: page, window: window, kept: keptTabs, today: todayTabs))
    }

    private func sync(_ browser: Browser, _ page: ColumnPage) {
        page.live(ColumnLayout.live(browser), head: ColumnLayout.head(browser),
                  frame: ColumnPages.Frame(lead: ColumnLayout.lead(browser, pins: browser.pinCellCount),
                                           footRoom: 0, top: 36, foot: false),
                  look: ColumnPages.Look(tone: nil, scheme: .light, titleSize: 13, grain: 0))
        page.layoutSubtreeIfNeeded()
    }

    /// Lets the main queue run: folding lands a turn later, a drop a few
    /// tenths of a second later. The test is itself a turn of that queue,
    /// so it waits by giving the turn up, not by running the loop.
    private func wait(_ seconds: TimeInterval) async {
        await withCheckedContinuation { done in
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.resume() }
        }
    }

    private func send(_ type: NSEvent.EventType, _ point: CGPoint, _ world: World, flags: NSEvent.ModifierFlags = []) throws {
        NSApp.sendEvent(try #require(NSEvent.mouseEvent(with: type,
            location: world.page.convert(point, to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: world.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)))
    }

    /// Down on `from`, through `through`, up on the last, with `flags` held.
    private func drag(_ world: World, from start: CGPoint, through points: [CGPoint], flags: NSEvent.ModifierFlags = []) throws {
        try send(.leftMouseDown, start, world, flags: flags)
        try send(.leftMouseDragged, CGPoint(x: start.x, y: start.y + (points.first.map { $0.y > start.y ? 8 : -8 } ?? 8)), world, flags: flags)
        for point in points { try send(.leftMouseDragged, point, world, flags: flags) }
        try send(.leftMouseUp, points.last ?? start, world, flags: flags)
    }

    private func middle(_ tab: Tab, _ world: World) throws -> CGPoint {
        CGPoint(x: 120, y: try #require(world.page.rowMiddle(tab.id.uuidString), "no row for \(tab.title)"))
    }

    // MARK: - several picked tabs on a folded name

    @Test func pickedTabsLetGoOnAFoldedNameAreKeptThere() async throws {
        try await world(kept: 2, today: 4, spaces: true) { world in
            let browser = world.browser
            browser.activeID = world.today[3].id
            browser.extend(to: world.today[1])
            try #require(browser.chosen.map(\.id) == world.today[1...3].map(\.id), "ARC_DRAG_FIXTURE_INVALID: three picked")
            browser.folderBook.toggleSpace()
            await wait(0.1)
            sync(browser, world.page)
            try #require(browser.folderBook.isShut(browser.spaceID, in: browser) && browser.folderBook.shut,
                         "ARC_DRAG_FIXTURE_INVALID: the space folded under its name")
            let name = try #require(world.page.headItems.first { if case .name = $0.kind { true } else { false } },
                                    "ARC_DRAG_FIXTURE_INVALID: the space's name")
            let onName = CGPoint(x: 120, y: name.y + name.height / 2)
            let start = try middle(world.today[2], world)
            try drag(world, from: start, through: [CGPoint(x: 120, y: (start.y + onName.y) / 2), onName])
            await wait(1.0)
            #expect(world.today[1...3].allSatisfy { $0.kept }, "the picked tabs are kept")
            #expect(!world.today[0].kept)
            // At the end of the kept, in the column's order, in no folder.
            #expect(browser.tabs.filter(\.kept).map(\.id) == (world.kept + world.today[1...3]).map(\.id))
            #expect(world.today[1...3].allSatisfy { $0.nest == nil })
            // The space stays folded.
            #expect(browser.folderBook.isShut(browser.spaceID, in: browser))
        }
    }

    // MARK: - ⌥ copies

    @Test func anOptionDraggedTabIsCopiedIntoTheSlotAndStays() async throws {
        try await world(kept: 0, today: 4, spaces: false) { world in
            let browser = world.browser
            let held = world.today[0]
            let start = try middle(held, world)
            let below = try middle(world.today[2], world)
            try drag(world, from: start, through: [CGPoint(x: 120, y: below.y - ColumnLayout.step / 2), CGPoint(x: 120, y: below.y + ColumnLayout.step / 2 - 1)], flags: .option)
            await wait(1.0)
            #expect(browser.tabs.count == 5, "a copy is made")
            #expect(browser.tabs.first?.id == held.id, "the tab stays where it was")
            let copy = browser.tabs.first { tab in !world.today.contains { $0 === tab } }
            #expect(copy?.address == held.address)
            #expect(browser.tabs.firstIndex { $0 === copy } == 3, "the copy lands where it was let go, after Today 2")
            #expect(browser.activeID == copy?.id, "the copy is the one open")
        }
    }

    @Test func anOptionDraggedTabIsCopiedIntoAShutFolder() async throws {
        try await world(kept: 2, today: 3, spaces: false) { world in
            let browser = world.browser
            let nest = Nest(name: "Work", open: false)
            for tab in world.kept { tab.nest = nest }
            browser.folderBook.refresh()
            sync(browser, world.page)
            let folder = try #require(world.page.rowMiddle(nest.key), "ARC_DRAG_FIXTURE_INVALID: the shut folder's row")
            let held = world.today[0]
            let start = try middle(held, world)
            try drag(world, from: start, through: [CGPoint(x: 120, y: (start.y + folder) / 2), CGPoint(x: 120, y: folder)], flags: .option)
            await wait(1.0)
            #expect(browser.tabs.count == 6, "a copy is made")
            #expect(!held.kept && held.nest == nil, "the tab stays today's")
            let copy = browser.tabs.first { tab in !(world.kept + world.today).contains { $0 === tab } }
            #expect(copy?.address == held.address)
            #expect(copy?.nest === nest, "the copy is in the folder")
            #expect(copy?.kept == true)
        }
    }

    @Test func withoutOptionTheTabMovesAsBefore() async throws {
        try await world(kept: 0, today: 4, spaces: false) { world in
            let browser = world.browser
            let held = world.today[0]
            let start = try middle(held, world)
            let below = try middle(world.today[2], world)
            try drag(world, from: start, through: [CGPoint(x: 120, y: below.y - ColumnLayout.step / 2), CGPoint(x: 120, y: below.y + ColumnLayout.step / 2 - 1)])
            await wait(1.0)
            #expect(browser.tabs.count == 4)
            #expect(browser.tabs.map(\.id) == [world.today[1], world.today[2], held, world.today[3]].map(\.id))
        }
    }
}
