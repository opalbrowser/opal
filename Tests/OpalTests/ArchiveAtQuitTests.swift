import AppKit
import Foundation
import Testing
@testable import Opal

/// The browser's tab, not SwiftUI's.
private typealias Tab = Opal.Tab

// Archive today's tabs when Opal quits (LaunchPlan.swift, Tidy.swift's
// QuitArchive, Browser.archiveRowFile and archive(before:),
// BrowserWindows.archiveRows): the stamp a clean quit leaves, what the
// next launch does with it to the row on screen, to a space shown later
// and to the windows that do not reopen, and that every tab that left this
// way is in the Archive and comes back from it.
//
// The archive is every window's (TabArchive.shared), so each test reads
// only the entries of its own site and takes them out after.
@Suite(.serialized, .spacesListAlone)
@MainActor
struct ArchiveAtQuitTests {
    /// When the last run quit: a little while ago, so nothing here is old
    /// enough for the tidy-up that also runs at launch. A whole second,
    /// which is read back from settings as it was written.
    private let stamp = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 600).rounded())
    private var before: Date { stamp.addingTimeInterval(-300) }
    private var after: Date { stamp.addingTimeInterval(60) }
    private var archives: LaunchPlan.Plan { .init(reopensWindows: false, archivesBefore: stamp, asks: false) }
    private let reopens = LaunchPlan.Plan(reopensWindows: true, archivesBefore: nil, asks: false)

    private func entry(_ url: String, seen: Date, pin: String? = nil, kept: Bool = false, shared: Bool = false) -> Session.Entry {
        var entry = Session.Entry(url: url, title: "Title of " + url, pin: pin, name: nil, seen: seen.timeIntervalSince1970)
        if kept { entry.kept = true }
        if shared { entry.shared = true }
        entry.id = UUID().uuidString
        return entry
    }

    /// What the archive keeps of `site`, newest first.
    private func kept(_ site: String, in archive: TabArchive = .shared) -> [ArchivedTab] {
        archive.entries.filter { $0.host == site }
    }

    private func addresses(_ tabs: [Tab]) -> [String] { tabs.compactMap { $0.address?.absoluteString } }

    private func forget(window: UUID, spaces: [UUID]) {
        for space in spaces {
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString)-\(space.uuidString).json"))
        }
        try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
        Store.settings.removeObject(forKey: "window.\(window.uuidString).space")
    }

    /// A window as a launch finds it: its row of the first space on disk,
    /// and one of a second space, "Research", then the window made with
    /// `plan`. The body gets the window, its id and the second space's.
    private func launched(_ site: String, plan: LaunchPlan.Plan, home: [Session.Entry], front: Int? = nil,
                          away: [Session.Entry] = [], awayFront: Int? = nil,
                          _ body: (Browser, UUID, UUID) throws -> Void) throws {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: "spaces")
        let window = UUID()
        let research = Space(id: UUID(), name: "Research", icon: "🔬", ownSignIns: false)
        Session.write(now: true, space: Space.firstID, window: window, .init(tabs: home, front: front))
        if !away.isEmpty { Session.write(now: true, space: research.id, window: window, .init(tabs: away, front: awayFront)) }
        let browser = Browser(windowID: window, launch: plan)
        browser.prefs.usesSpaces = true
        browser.spaces.append(research)
        Spaces.sharing.insert(research.id)
        let wasHand = Browser.pretendHand
        Browser.pretendHand = true
        defer {
            Browser.pretendHand = wasHand
            TabArchive.shared.remove(ids: Set(kept(site).map(\.id)))
            browser.closeLibrary()
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            for tab in browser.everyTab { tab.close() }
            Spaces.sharing.remove(research.id)
            Spaces.pageCounts[research.id] = nil
            Store.settings.set(saved, forKey: "spaces")
            forget(window: window, spaces: [research.id])
        }
        try #require(browser.spaceID == Space.firstID)
        try body(browser, window, research.id)
    }

    // MARK: - the stamp a quit leaves

    private func settings(_ body: (UserDefaults) throws -> Void) rethrows {
        let suite = "archive-at-quit-" + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        try body(store)
    }

    @Test func aCleanQuitWithItOnStampsTheTime() {
        settings { store in
            store.set(true, forKey: LaunchPlan.atQuitKey)
            LaunchPlan.quit(archives: true, at: stamp, in: store)
            #expect(LaunchPlan.quitStamp(in: store) == stamp)
            let later = stamp.addingTimeInterval(3600)
            #expect(LaunchPlan.decided(unclean: false, now: later, in: store)
                == .init(reopensWindows: false, archivesBefore: stamp, asks: false))
            // The quit after that one: its own time, not the first one's.
            LaunchPlan.quit(archives: true, at: later, in: store)
            #expect(LaunchPlan.quitStamp(in: store) == later)
        }
    }

    @Test func withItOffNoStampIsLeft() {
        settings { store in
            LaunchPlan.quit(archives: false, at: stamp, in: store)
            #expect(store.object(forKey: LaunchPlan.stampKey) == nil)
            // Turned off since a quit that stamped: the next quit takes the stamp away.
            store.set(true, forKey: LaunchPlan.atQuitKey)
            LaunchPlan.quit(archives: true, at: stamp, in: store)
            #expect(store.object(forKey: LaunchPlan.stampKey) != nil)
            store.set(false, forKey: LaunchPlan.atQuitKey)
            LaunchPlan.quit(archives: false, at: stamp.addingTimeInterval(60), in: store)
            #expect(store.object(forKey: LaunchPlan.stampKey) == nil)
            #expect(LaunchPlan.decided(unclean: false, now: Date(), in: store).reopensWindows)
        }
    }

    @Test func turningItOffRemovesTheStampAtOnce() {
        let store = Store.settings
        let was = [LaunchPlan.atQuitKey, LaunchPlan.stampKey].map { ($0, store.object(forKey: $0)) }
        defer { for (key, value) in was { store.set(value, forKey: key) } }
        let prefs = Preferences()
        prefs.archivesAtQuit = true
        LaunchPlan.quit(archives: true, at: stamp, in: store)
        #expect(LaunchPlan.quitStamp(in: store) == stamp)
        prefs.archivesAtQuit = false
        #expect(store.object(forKey: LaunchPlan.stampKey) == nil)
    }

    @Test func theSettingFollowsTheOwnerBetweenMacsAndTheStampStaysHere() {
        #expect(SyncShapes.syncs(LaunchPlan.atQuitKey))
        #expect(!SyncShapes.syncs(LaunchPlan.stampKey), "when this Mac quit is this Mac's")
        let store = Store.settings
        let was = [LaunchPlan.atQuitKey, LaunchPlan.stampKey].map { ($0, store.object(forKey: $0)) }
        defer { for (key, value) in was { store.set(value, forKey: key) } }
        store.removeObject(forKey: LaunchPlan.atQuitKey)
        let live = Preferences()
        #expect(!live.archivesAtQuit)
        // As SyncCenter takes settings in: the store first, then a fresh read.
        store.set(true, forKey: LaunchPlan.atQuitKey)
        live.adopt(Preferences())
        #expect(live.archivesAtQuit)
    }

    // MARK: - the row on screen at the next launch

    @Test func atTheNextLaunchTodaysTabsAreInTheArchiveAndPinsStay() throws {
        try #require(Store.testing)
        let site = "quit-launch.test"
        let row = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/kept", seen: before, kept: true),
                   entry("https://\(site)/one", seen: before), entry("https://\(site)/two", seen: before)]
        try launched(site, plan: archives, home: row, front: 2) { browser, window, _ in
            #expect(addresses(browser.tabs) == ["https://\(site)/pin", "https://\(site)/kept"])
            #expect(browser.tabs.first?.pin == "P" && browser.tabs.last?.kept == true)
            #expect(browser.active == nil, "one fresh window: none in front")
            #expect(browser.fieldShowing && browser.asking == .tab)

            let gone = kept(site)
            #expect(Set(gone.map(\.url.absoluteString)) == ["https://\(site)/one", "https://\(site)/two"])
            #expect(gone.allSatisfy { $0.reason == .auto && $0.space == Space.firstID })
            #expect(gone.allSatisfy { $0.batch != nil && $0.batch == gone.first?.batch }, "one batch")
            #expect(gone.first { $0.url.path == "/one" }?.title == "Title of https://\(site)/one")
            #expect(gone.first { $0.url.path == "/one" }?.index == 2, "the place it stood at")

            // The file says so too: a crash a moment later brings none back.
            #expect(Session.read(space: Space.firstID, window: window).tabs.map(\.url)
                == ["https://\(site)/pin", "https://\(site)/kept"])
        }
    }

    @Test func aTabOpenedAfterTheStampStays() throws {
        try #require(Store.testing)
        let site = "quit-newer.test"
        let row = [entry("https://\(site)/old", seen: before), entry("https://\(site)/new", seen: after)]
        try launched(site, plan: archives, home: row, front: 1) { browser, _, _ in
            #expect(addresses(browser.tabs) == ["https://\(site)/new"])
            #expect(kept(site).map(\.url.absoluteString) == ["https://\(site)/old"])
        }
    }

    @Test func aLaunchThatArchivesNothingLeavesTheRowAsItWas() throws {
        try #require(Store.testing)
        let site = "quit-off.test"
        let row = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/one", seen: before),
                   entry("https://\(site)/two", seen: before)]
        try launched(site, plan: reopens, home: row, front: 2) { browser, window, _ in
            #expect(addresses(browser.tabs) == row.map(\.url))
            #expect(browser.active?.address?.absoluteString == "https://\(site)/two")
            #expect(kept(site).isEmpty)
            #expect(Session.read(space: Space.firstID, window: window).tabs.map(\.url) == row.map(\.url))
        }
    }

    /// A page on this Mac is never kept by the Archive (TabArchive.eligible):
    /// it stays in the row, where it can still be found.
    @Test func aTabTheArchiveDoesNotTakeStaysInTheRow() throws {
        try #require(Store.testing)
        let site = "quit-file.test"
        let row = [entry("file:///tmp/quit-file-test.html", seen: before), entry("https://\(site)/one", seen: before)]
        try launched(site, plan: archives, home: row, front: 1) { browser, _, _ in
            #expect(addresses(browser.tabs) == ["file:///tmp/quit-file-test.html"])
            #expect(kept(site).map(\.url.absoluteString) == ["https://\(site)/one"])
            #expect(browser.active == nil)
        }
    }

    // MARK: - a space shown later

    @Test func anUnvisitedSpacesOldTabsAreArchivedWhenItIsShown() throws {
        try #require(Store.testing)
        let site = "quit-space.test"
        let home = [entry("https://\(site)/home/old", seen: before)]
        let away = [entry("https://\(site)/away/pin", seen: before, pin: "P"), entry("https://\(site)/away/old", seen: before),
                    entry("https://\(site)/away/new", seen: after)]
        try launched(site, plan: archives, home: home, front: 0, away: away, awayFront: 1) { browser, window, research in
            #expect(kept(site).map(\.url.path) == ["/home/old"], "only the row that was read")
            #expect(Session.read(space: research, window: window).tabs.count == 3, "the other space's file is untouched until then")

            browser.switchSpace(to: research)
            try #require(browser.spaceID == research)
            #expect(addresses(browser.tabs) == ["https://\(site)/away/pin", "https://\(site)/away/new"],
                    "archived before the row is made: none of the old ones is a tab")
            #expect(browser.active == nil && browser.fieldShowing)
            let gone = kept(site).filter { $0.space == research }
            #expect(gone.map(\.url.path) == ["/away/old"])
            #expect(gone.first?.spaceName == "Research" && gone.first?.reason == .auto)
            #expect(Session.read(space: research, window: window).tabs.map(\.url)
                == ["https://\(site)/away/pin", "https://\(site)/away/new"])
        }
    }

    /// Once a run for each row: what reaches a row's file later (sync from
    /// another Mac, a restore) is not swept away the next time it is read.
    @Test func aRowIsArchivedOnlyTheFirstTimeItIsRead() throws {
        try #require(Store.testing)
        let site = "quit-once.test"
        let away = [entry("https://\(site)/away/old", seen: before)]
        try launched(site, plan: archives, home: [], away: away) { browser, window, research in
            let first = browser.loadRow(research)
            #expect(first.tabs.isEmpty)
            #expect(kept(site).count == 1)
            Session.write(now: true, space: research, window: window,
                          .init(tabs: [entry("https://\(site)/away/later", seen: before)], front: 0))
            let second = browser.loadRow(research)
            defer { second.tabs.forEach { $0.close() } }
            #expect(addresses(second.tabs) == ["https://\(site)/away/later"])
            #expect(kept(site).count == 1)
        }
    }

    /// Soon after a launch that archives, every space's old tabs are in the
    /// Archive, visited or not: the Library never lists as open what the
    /// launch was to put away. Showing the space later archives nothing twice.
    @Test func everySpacesOldTabsAreArchivedWithoutAVisit() throws {
        try #require(Store.testing)
        let site = "quit-every-space.test"
        let away = [entry("https://\(site)/away/pin", seen: before, pin: "P"), entry("https://\(site)/away/old", seen: before),
                    entry("https://\(site)/away/new", seen: after)]
        try launched(site, plan: archives, home: [], away: away, awayFront: 2) { browser, window, research in
            browser.archiveEveryRowFile()
            #expect(kept(site).map(\.url.path) == ["/away/old"])
            #expect(Session.read(space: research, window: window).tabs.map(\.url)
                == ["https://\(site)/away/pin", "https://\(site)/away/new"])
            browser.switchSpace(to: research)
            try #require(browser.spaceID == research)
            #expect(addresses(browser.tabs) == ["https://\(site)/away/pin", "https://\(site)/away/new"])
            #expect(kept(site).count == 1)
        }
    }

    // MARK: - the Archive's file comes first

    /// A row's file loses a tab only once the Archive's file holds it: a
    /// crash between the two leaves it in one of them. Here the Archive
    /// has not read its file yet, as in a launch's first moments.
    @Test func theArchivesFileHasTheTabsBeforeTheRowLosesThem() throws {
        try #require(Store.testing)
        let site = "quit-durable.test"
        let window = UUID()
        defer { forget(window: window, spaces: []) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("archive-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        Session.write(now: true, space: Space.firstID, window: window, .init(tabs: [entry("https://\(site)/a", seen: before)], front: 0))
        let archive = TabArchive(file: file, loading: .deferred)

        _ = BrowserWindows.archiveRows(of: [window], spaces: [(Space.firstID, "Personal")], into: archive)

        #expect(Session.read(space: Space.firstID, window: window).tabs.isEmpty)
        let onDisk = try JSONDecoder().decode([ArchivedTab].self, from: Data(contentsOf: file))
        #expect(onDisk.map(\.url.path) == ["/a"], "written before the row was, not at a later turn of the run loop")
    }

    /// An Archive whose file could not be read or set aside writes nothing
    /// this run. A tab is never taken out of its row for it: the row stays
    /// as it was, and the window can be had back.
    @Test func anArchiveThatCannotBeWrittenLeavesTheRowsAsTheyWere() throws {
        try #require(Store.testing)
        let site = "quit-unwritable.test"
        let window = UUID()
        defer { forget(window: window, spaces: []) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("archive-\(UUID().uuidString).json")
        Session.write(now: true, space: Space.firstID, window: window, .init(tabs: [entry("https://\(site)/a", seen: before)], front: 0))
        let archive = TabArchive(file: file, loading: .deferred)
        archive.finishLoading(.init(entries: [], writable: false))

        let held = BrowserWindows.archiveRows(of: [window], spaces: [(Space.firstID, "Personal")], into: archive)

        #expect(Session.read(space: Space.firstID, window: window).tabs.map(\.url) == ["https://\(site)/a"])
        #expect(held == [window], "still holding its tab: Reopen Closed Window has it")
        #expect(kept(site, in: archive).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        try launched(site, plan: archives, home: [], away: [entry("https://\(site)/away", seen: before)]) { browser, own, research in
            browser.archiveRowFile(research, into: archive)
            #expect(Session.read(space: research, window: own).tabs.map(\.url) == ["https://\(site)/away"])
            #expect(kept(site, in: archive).isEmpty)
        }
    }

    // MARK: - the card, owed to a launch nobody saw

    /// Opal up at login, hidden: nobody is there to answer, so the card
    /// stays owed. It is asked when Opal is shown, once.
    @Test func theCardOwedToAHiddenLaunchIsAskedOnceOpalIsShown() async throws {
        try #require(Store.testing)
        let was = LaunchPlan.now
        defer { LaunchPlan.now = was }
        LaunchPlan.now = .init(reopensWindows: true, archivesBefore: nil, asks: true)
        var asked = 0
        var tasks: [Task<Void, Never>?] = []
        try launched("quit-ask-hidden.test", plan: reopens, home: []) { browser, _, _ in
            tasks.append(LaunchPlan.askIfOwed(first: browser, hidden: true) { _ in asked += 1; return true })
            #expect(tasks.last! == nil && LaunchPlan.now.asks, "still owed")
            tasks.append(LaunchPlan.askIfOwed(first: browser, hidden: false) { _ in asked += 1; return true })
            #expect(tasks.last! != nil && !LaunchPlan.now.asks)
            tasks.append(LaunchPlan.askIfOwed(first: browser, hidden: false) { _ in asked += 1; return true })
            #expect(tasks.last! == nil)
        }
        for task in tasks { await task?.value }
        #expect(asked == 1)
    }

    // MARK: - the windows that do not reopen

    @Test func aSecondWindowsTabsAreInTheArchiveAfterAFreshLaunch() throws {
        try #require(Store.testing)
        let site = "quit-window.test"
        let window = UUID(), research = UUID()
        defer { forget(window: window, spaces: [research]) }
        // Its row of the first space: a kept tab every window has (the
        // first window's list holds it), then its own today's.
        Session.write(now: true, space: Space.firstID, window: window, .init(tabs: [
            entry("https://\(site)/kept", seen: before, kept: true, shared: true),
            entry("https://\(site)/a", seen: before), entry("https://\(site)/b", seen: after),
        ], front: 1))
        Session.write(now: true, space: research, window: window, .init(tabs: [
            entry("https://\(site)/c", seen: before), entry("https://\(site)/pin", seen: before, pin: "P", shared: true),
        ], front: 0))
        let archive = TabArchive(persist: false)

        let held = BrowserWindows.archiveRows(of: [window], spaces: [(Space.firstID, "Personal"), (research, "Research")], into: archive)

        #expect(held.isEmpty, "nothing left in it: the window is forgotten")
        let gone = kept(site, in: archive)
        #expect(Set(gone.map(\.url.path)) == ["/a", "/b", "/c"], "every one of today's, whenever it was looked at: the window is not coming back")
        #expect(gone.allSatisfy { $0.reason == .auto })
        #expect(gone.first { $0.url.path == "/a" }?.space == Space.firstID)
        #expect(gone.first { $0.url.path == "/c" }?.space == research)
        #expect(gone.first { $0.url.path == "/c" }?.spaceName == "Research")
        #expect(Session.read(space: Space.firstID, window: window).tabs.map(\.url) == ["https://\(site)/kept"])
        #expect(Session.read(space: research, window: window).tabs.map(\.url) == ["https://\(site)/pin"])
    }

    @Test func aWindowLeftWithATabTheArchiveDoesNotTakeIsKept() throws {
        try #require(Store.testing)
        let site = "quit-window-file.test"
        let window = UUID(), other = UUID()
        defer { forget(window: window, spaces: []); forget(window: other, spaces: []) }
        Session.write(now: true, space: Space.firstID, window: window, .init(tabs: [
            entry("file:///tmp/quit-window-file-test.html", seen: before), entry("https://\(site)/a", seen: before),
        ], front: 0))
        Session.write(now: true, space: Space.firstID, window: other, .init(tabs: [entry("https://\(site)/b", seen: before)], front: 0))
        let archive = TabArchive(persist: false)

        let held = BrowserWindows.archiveRows(of: [window, other], spaces: [(Space.firstID, "Personal")], into: archive)

        #expect(held == [window], "still to be found with Reopen Closed Window")
        #expect(Set(kept(site, in: archive).map(\.url.path)) == ["/a", "/b"])
        #expect(Session.read(space: Space.firstID, window: window).tabs.map(\.url) == ["file:///tmp/quit-window-file-test.html"])
    }

    // MARK: - back from the Archive

    @Test func anArchivedTabComesBackFromTheArchive() throws {
        try #require(Store.testing)
        let site = "quit-back.test"
        let home = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/one", seen: before)]
        let away = [entry("https://\(site)/away", seen: before)]
        try launched(site, plan: archives, home: home, front: 1, away: away, awayFront: 0) { browser, _, research in
            let one = try #require(kept(site).first { $0.url.path == "/one" })
            browser.restoreArchived(one)
            #expect(addresses(browser.tabs) == ["https://\(site)/pin", "https://\(site)/one"])
            #expect(browser.active?.address?.absoluteString == "https://\(site)/one")
            #expect(!kept(site).contains { $0.id == one.id }, "open again, it is no longer in the Archive")

            // One from a space not shown yet: that space's row is archived
            // as it is read for the switch, and the tab comes back in it.
            browser.switchSpace(to: research)
            let there = try #require(kept(site).first { $0.url.path == "/away" })
            browser.restoreArchived(there)
            #expect(browser.spaceID == research)
            #expect(addresses(browser.tabs) == ["https://\(site)/away"])
            #expect(kept(site).isEmpty)
        }
    }

    // MARK: - archiving what is open now

    @Test func archivingNowPutsAwayTodaysOldTabsHereAndInSpacesAlreadyRead() throws {
        try #require(Store.testing)
        let site = "quit-now.test"
        let home = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/kept", seen: before, kept: true),
                    entry("https://\(site)/one", seen: before), entry("https://\(site)/two", seen: before)]
        let away = [entry("https://\(site)/away/pin", seen: before, pin: "P"), entry("https://\(site)/away/old", seen: before)]
        try launched(site, plan: reopens, home: home, front: 2, away: away, awayFront: 1) { browser, window, research in
            browser.parked[research] = browser.loadRow(research)
            try #require(browser.tabs.count == 4 && browser.parked[research]?.tabs.count == 2)
            try #require(browser.active?.address?.path == "/one")
            let opened = browser.open(URL(string: "https://\(site)/opened")!, foreground: false)
            let cut = Date()
            opened.touch(at: cut.addingTimeInterval(5))

            let batch = browser.archive(before: cut)

            #expect(batch != nil)
            #expect(addresses(browser.tabs) == ["https://\(site)/pin", "https://\(site)/kept", "https://\(site)/opened"])
            #expect(browser.active == nil && browser.fieldShowing)
            #expect(addresses(browser.parked[research]?.tabs ?? []) == ["https://\(site)/away/pin"])
            #expect(browser.parked[research]?.active == nil)
            let gone = kept(site)
            #expect(Set(gone.map(\.url.path)) == ["/one", "/two", "/away/old"])
            #expect(gone.allSatisfy { $0.reason == .auto })
            #expect(gone.first { $0.url.path == "/away/old" }?.space == research)
            #expect(gone.filter { $0.space == Space.firstID }.allSatisfy { $0.batch == batch })
            #expect(Session.read(space: research, window: window).tabs.map(\.url) == ["https://\(site)/away/pin"])
            #expect(browser.archive(before: cut) == nil, "nothing left to archive")
        }
    }

    // MARK: - after an unclean quit

    private var asksFirst: LaunchPlan.Plan { LaunchPlan.plan(unclean: true, afterCrash: .ask, quitStamp: stamp, now: Date()) }

    @Test func startFreshAfterACrashArchivesAsAQuitWould() throws {
        try #require(Store.testing)
        let site = "crash-fresh.test"
        // No quit looked at these, so its time is not asked: all of
        // today's up to this launch go, one looked at since the last
        // clean quit too.
        let plan = LaunchPlan.plan(unclean: true, afterCrash: .fresh, quitStamp: stamp, now: Date())
        #expect(!plan.reopensWindows && !plan.asks)
        let row = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/kept", seen: before, kept: true),
                   entry("https://\(site)/one", seen: before), entry("https://\(site)/two", seen: after)]
        try launched(site, plan: plan, home: row, front: 3) { browser, window, _ in
            #expect(addresses(browser.tabs) == ["https://\(site)/pin", "https://\(site)/kept"])
            #expect(browser.active == nil && browser.fieldShowing)
            let gone = kept(site)
            #expect(Set(gone.map(\.url.path)) == ["/one", "/two"])
            #expect(gone.allSatisfy { $0.reason == .auto })
            #expect(Session.read(space: Space.firstID, window: window).tabs.map(\.url)
                == ["https://\(site)/pin", "https://\(site)/kept"])
        }
    }

    @Test func askReopensFirstAndArchivesOnlyOnStartFresh() throws {
        try #require(Store.testing)
        let site = "crash-ask.test"
        let plan = asksFirst
        #expect(plan.reopensWindows && plan.asks && plan.archivesBefore == nil)
        let home = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/one", seen: before),
                    entry("https://\(site)/two", seen: after)]
        let away = [entry("https://\(site)/away/pin", seen: before, pin: "P"), entry("https://\(site)/away/old", seen: before)]
        // A second window that came back too, as Start Fresh leaves it
        // once shut: its rows in its files.
        let other = UUID()
        defer { forget(window: other, spaces: []) }
        Session.write(now: true, space: Space.firstID, window: other, .init(tabs: [
            entry("https://\(site)/kept", seen: before, kept: true, shared: true), entry("https://\(site)/other", seen: after),
        ], front: 1))
        try launched(site, plan: plan, home: home, front: 1, away: away, awayFront: 1) { browser, window, research in
            // Back as they were, and nothing archived until an answer.
            #expect(addresses(browser.tabs) == home.map(\.url))
            #expect(browser.active?.address?.path == "/one")
            #expect(kept(site).isEmpty)

            let held = LaunchPlan.answered(keep: false, first: browser, others: [other])

            #expect(held.isEmpty)
            #expect(addresses(browser.tabs) == ["https://\(site)/pin"])
            #expect(browser.active == nil && browser.fieldShowing)
            // A space not shown since the launch is put away with the rest.
            #expect(Set(kept(site).map(\.url.path)) == ["/one", "/two", "/other", "/away/old"])
            #expect(kept(site).allSatisfy { $0.reason == .auto })
            #expect(kept(site).contains { $0.url.path == "/away/old" && $0.space == research })
            #expect(Session.read(space: Space.firstID, window: other).tabs.map(\.url) == ["https://\(site)/kept"])
            #expect(Session.read(space: research, window: window).tabs.map(\.url) == ["https://\(site)/away/pin"])
            browser.switchSpace(to: research)
            try #require(browser.spaceID == research)
            #expect(addresses(browser.tabs) == ["https://\(site)/away/pin"])
            #expect(kept(site).count == 4)
        }
    }

    @Test func keepThemChangesNothing() throws {
        try #require(Store.testing)
        let site = "crash-keep.test"
        let plan = asksFirst
        let home = [entry("https://\(site)/pin", seen: before, pin: "P"), entry("https://\(site)/one", seen: before),
                    entry("https://\(site)/two", seen: after)]
        let away = [entry("https://\(site)/away/old", seen: before)]
        let other = UUID()
        defer { forget(window: other, spaces: []) }
        Session.write(now: true, space: Space.firstID, window: other, .init(tabs: [entry("https://\(site)/other", seen: before)], front: 0))
        try launched(site, plan: plan, home: home, front: 2, away: away, awayFront: 0) { browser, window, research in
            let held = LaunchPlan.answered(keep: true, first: browser, others: [other])

            #expect(held.isEmpty)
            #expect(browser.launch == plan)
            #expect(addresses(browser.tabs) == home.map(\.url))
            #expect(browser.active?.address?.path == "/two")
            #expect(kept(site).isEmpty)
            #expect(Session.read(space: Space.firstID, window: other).tabs.map(\.url) == ["https://\(site)/other"])
            browser.switchSpace(to: research)
            try #require(browser.spaceID == research)
            #expect(addresses(browser.tabs) == ["https://\(site)/away/old"])
            #expect(kept(site).isEmpty)
        }
    }

    /// The card's words, and which answers keep everything: all but the
    /// other button. Escape, and the card put away any other way, is no
    /// answer to start fresh.
    @Test func theCardKeepsEverythingUnlessStartFreshIsPressed() {
        let card = LaunchPlan.question
        #expect(card.title == "Opal quit unexpectedly")
        #expect(card.detail == "Your windows and tabs are back as they were.")
        #expect(card.yes == "Keep Them" && card.other == "Start Fresh")
        #expect(card.no.isEmpty, "no third button, and no key of its own for Start Fresh")
        #expect(!card.danger)
        #expect(LaunchPlan.keeps(yes: true, other: false), "Return, Keep Them")
        #expect(LaunchPlan.keeps(yes: false, other: false), "Escape")
        #expect(LaunchPlan.keeps(yes: false, other: true))
        #expect(!LaunchPlan.keeps(yes: true, other: true), "Start Fresh")
    }

    @Test func theChoiceFollowsTheOwnerBetweenMacs() {
        #expect(SyncShapes.syncs(AfterCrash.key))
        let store = Store.settings
        let was = store.object(forKey: AfterCrash.key)
        defer { store.set(was, forKey: AfterCrash.key) }
        store.removeObject(forKey: AfterCrash.key)
        let live = Preferences()
        #expect(live.afterCrash == .resume)
        // As SyncCenter takes settings in: the store first, then a fresh read.
        store.set(AfterCrash.fresh.rawValue, forKey: AfterCrash.key)
        live.adopt(Preferences())
        #expect(live.afterCrash == .fresh)
    }
}
