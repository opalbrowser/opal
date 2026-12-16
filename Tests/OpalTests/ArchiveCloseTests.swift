import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Opal

/// The browser's tab, not SwiftUI's.
private typealias Tab = Opal.Tab

// The window's side of the Library's Archive (LibraryArchive.swift, the
// hooks in Browser.keepGhosts, reopen and bringBack, Tidy.tidy): what goes
// into the archive as a tab leaves the row, under which space and why, what
// never does, what takes an entry out again, and where Open Again puts a
// tab. The store itself is TabArchiveTests'.
//
// The archive is every window's, one for the app (TabArchive.shared), so
// each test reads only the entries of its own site and takes them out after.
@Suite(.serialized, .spacesListAlone)
@MainActor
struct ArchiveCloseTests {
    /// A window with two spaces: three tabs on screen in the first, three
    /// parked in the second.
    private func world(_ site: String, private shy: Bool = false,
                       _ body: (Browser, UUID, UUID, [Tab], [Tab]) throws -> Void) rethrows {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: "spaces")
        let tidy = Store.settings.object(forKey: "tidy.after")
        let window = UUID()
        let browser = Browser(windowID: window, purpose: shy ? .privateOnly : .normal)
        browser.prefs.usesSpaces = true
        let home = browser.spaceID
        let away = Space(id: UUID(), name: "Research", icon: "🔬", ownSignIns: false)
        browser.spaces.append(away)
        Spaces.sharing.insert(away.id)
        func tabs(_ prefix: String, _ count: Int) -> [Tab] {
            (0..<count).map { index in
                let tab = Tab(shy: shy)
                tab.restore(url: URL(string: "https://\(site)/\(prefix)/\(index)")!, title: "\(prefix) \(index)")
                browser.prepare(tab)
                return tab
            }
        }
        let here = tabs("home", 3), there = tabs("research", 3)
        browser.lay(here)
        browser.activeID = here[0].id
        if !shy { browser.parked[away.id] = Parked(tabs: there, active: there[0].id) }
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
            Spaces.sharing.remove(away.id)
            Spaces.pageCounts[away.id] = nil
            Store.settings.set(saved, forKey: "spaces")
            Store.settings.set(tidy, forKey: "tidy.after")
            for space in [home, away.id] {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString)-\(space.uuidString).json"))
            }
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
            Store.settings.removeObject(forKey: "window.\(window.uuidString).space")
        }
        try body(browser, home, away.id, here, there)
    }

    /// What the archive keeps of `site`, newest first.
    private func kept(_ site: String) -> [ArchivedTab] {
        TabArchive.shared.entries.filter { $0.host == site }
    }

    // MARK: - what goes in

    @Test func aClosedTabIsOneEntryUnderItsSpace() throws {
        try #require(Store.testing)
        let site = "archive-close.test"
        world(site) { browser, home, _, here, _ in
            #expect(kept(site).isEmpty)
            browser.close(here[1])
            let entries = kept(site)
            #expect(entries.count == 1)
            let entry = entries.first
            #expect(entry?.reason == .closed)
            #expect(entry?.space == home)
            #expect(entry?.spaceName == browser.spaces.first { $0.id == home }?.name)
            #expect(entry?.url.absoluteString == "https://\(site)/home/1")
            #expect(entry?.title == "home 1")
            #expect(entry?.index == 1)
            #expect(entry?.id == browser.ghosts.last?.id, "under its ghost's id, for ⇧⌘T to take it out by")
        }
    }

    @Test func severalClosedTogetherShareABatchAndAFoldersName() throws {
        try #require(Store.testing)
        let site = "archive-batch.test"
        world(site) { browser, _, _, here, _ in
            let nest = Nest(name: "Trip research", search: "trip research")
            here[1].nest = nest
            here[2].nest = nest
            browser.close([here[1], here[2]])
            let entries = kept(site)
            #expect(entries.count == 2)
            #expect(entries.allSatisfy { $0.batch != nil && $0.batch == entries[0].batch })
            #expect(entries.allSatisfy { $0.folder == "Trip research" })
            let rows = LibraryArchive.rows(entries)
            #expect(rows.count == 1, "a folder that left whole is one line")
            #expect(rows.first?.title == "Trip research, 2 tabs")
            #expect(rows.first?.tabs.map(\.title) == ["home 1", "home 2"], "in the order of their rows")
            #expect(LibraryArchive.rows(entries, folding: false).count == 2, "a line a tab while searching")
        }
    }

    @Test func aTabClosedInASpaceNotOnScreenIsFiledUnderThatSpace() throws {
        try #require(Store.testing)
        let site = "archive-elsewhere.test"
        world(site) { browser, _, away, _, there in
            browser.closeElsewhere(there[1])
            let entry = kept(site).first
            #expect(kept(site).count == 1)
            #expect(entry?.space == away, "the space it was parked in, not the one on screen")
            #expect(entry?.spaceName == "Research")
        }
    }

    @Test func aDeletedSpacesPagesAreFiledUnderItAndComeBackHere() throws {
        try #require(Store.testing)
        let site = "archive-deleted-space.test"
        try world(site) { browser, home, away, here, there in
            browser.deleteSpace(away)
            #expect(!browser.spaces.contains { $0.id == away })
            let entries = kept(site)
            #expect(entries.count == there.count)
            #expect(entries.allSatisfy { $0.space == away && $0.spaceName == "Research" && $0.reason == .closed },
                    "under the space they were in, by the name it had")
            #expect(entries.allSatisfy { $0.batch != nil && $0.batch == entries.first?.batch })
            // Its space is gone: one opened again comes back where the window is.
            browser.restoreArchived(try #require(entries.first))
            #expect(browser.spaceID == home)
            #expect(browser.tabs.count == here.count + 1)
            #expect(kept(site).count == there.count - 1)
        }
    }

    @Test func aDeletedSpaceBroughtBackTakesItsPagesOutOfTheArchive() throws {
        try #require(Store.testing)
        let site = "archive-undeleted-space.test"
        world(site) { browser, _, away, _, there in
            browser.deleteSpace(away, undoable: true)
            #expect(kept(site).count == there.count)
            #expect(browser.undoWindow())
            #expect(browser.spaces.contains { $0.id == away })
            #expect(kept(site).isEmpty, "its pages are in it again")
        }
    }

    @Test func anAgedTabTidiedIsAnAutoEntry() throws {
        try #require(Store.testing)
        let site = "archive-tidy.test"
        world(site) { browser, home, _, here, _ in
            Store.settings.set(3600.0, forKey: "tidy.after")
            browser.ageForTidy(hours: 13)
            browser.tidy()
            #expect(browser.tabs.map(\.id) == [here[0].id], "the page on screen stays")
            let entries = kept(site)
            #expect(entries.count == 2)
            #expect(entries.allSatisfy { $0.reason == .auto })
            #expect(entries.allSatisfy { $0.space == home })
            #expect(LibraryArchive.rows(entries).map(\.tag) == ["Auto", "Auto"])
        }
    }

    @Test func clearByHandIsClosedNotAuto() throws {
        try #require(Store.testing)
        let site = "archive-clear.test"
        world(site) { browser, _, _, _, _ in
            browser.tidyNow()
            let entries = kept(site)
            #expect(entries.count == 2)
            #expect(entries.allSatisfy { $0.reason == .closed }, "Clear is the person's own")
        }
    }

    // MARK: - what never does

    @Test func aPrivateTabMakesNoEntry() throws {
        try #require(Store.testing)
        let site = "archive-private.test"
        world(site, private: true) { browser, _, _, here, _ in
            browser.close(here[1])
            #expect(!browser.tabs.contains { $0 === here[1] })
            #expect(kept(site).isEmpty)
            #expect(browser.ghosts.isEmpty)
        }
    }

    @Test func aScriptsOrAnAgentsOwnTabMakesNoEntry() throws {
        try #require(Store.testing)
        let site = "archive-bench.test"
        world(site) { browser, _, _, here, _ in
            let bench = Tab(bench: true)
            bench.restore(url: URL(string: "https://\(site)/bench")!, title: "An agent's page")
            browser.prepare(bench)
            browser.lay(here + [bench])
            browser.close(bench)
            #expect(!browser.tabs.contains { $0 === bench })
            #expect(kept(site).isEmpty)
            #expect(browser.ghosts.last?.url.path == "/bench", "Recently Closed keeps it, as before")
        }
    }

    @Test func aPageThatIsNotTheWebsMakesNoEntry() throws {
        try #require(Store.testing)
        let site = "archive-scheme.test"
        world(site) { browser, _, _, here, _ in
            let file = Tab()
            file.restore(url: URL(string: "file:///tmp/\(site)/notes.txt")!, title: "notes.txt")
            let signed = Tab()
            signed.restore(url: URL(string: "https://name:secret@\(site)/in")!, title: "Signed in")
            browser.prepare(file)
            browser.prepare(signed)
            browser.lay(here + [file, signed])
            let before = TabArchive.shared.entries.count
            browser.close(file)
            browser.close(signed)
            #expect(TabArchive.shared.entries.count == before)
            #expect(kept(site).isEmpty)
        }
    }

    // MARK: - what takes one out

    @Test func reopenTakesTheEntryOut() throws {
        try #require(Store.testing)
        let site = "archive-reopen.test"
        world(site) { browser, _, _, here, _ in
            browser.close(here[2])
            #expect(kept(site).count == 1)
            browser.reopen()
            #expect(browser.tabs.contains { $0.address?.path == "/home/2" })
            #expect(kept(site).isEmpty)
        }
    }

    @Test func reopeningABatchTakesAllOfItOut() throws {
        try #require(Store.testing)
        let site = "archive-reopen-batch.test"
        world(site) { browser, _, _, here, _ in
            browser.close([here[1], here[2]])
            #expect(kept(site).count == 2)
            browser.reopen()
            #expect(browser.tabs.count == 3)
            #expect(kept(site).isEmpty)
        }
    }

    @Test func untidyTakesTheEntriesOut() throws {
        try #require(Store.testing)
        let site = "archive-untidy.test"
        world(site) { browser, _, _, _, _ in
            Store.settings.set(3600.0, forKey: "tidy.after")
            browser.ageForTidy(hours: 13)
            browser.tidy()
            #expect(kept(site).count == 2)
            browser.untidy()
            #expect(browser.tabs.count == 3)
            #expect(kept(site).isEmpty)
        }
    }

    @Test func theDozenOfRecentlyClosedIsNotTheArchives() throws {
        try #require(Store.testing)
        let site = "archive-dozen.test"
        world(site) { browser, _, _, here, _ in
            let more = (0..<14).map { index -> Tab in
                let tab = Tab()
                tab.restore(url: URL(string: "https://\(site)/more/\(index)")!, title: "more \(index)")
                browser.prepare(tab)
                return tab
            }
            browser.lay(here + more)
            for tab in more { browser.close(tab) }
            #expect(browser.ghosts.count == 12)
            #expect(kept(site).count == 14, "the cut is Recently Closed's alone")
        }
    }

    @Test func clearingHistoryClearsTheArchive() throws {
        try #require(Store.testing)
        let site = "archive-history.test"
        world(site) { browser, _, _, here, _ in
            browser.close(here[1])
            #expect(kept(site).count == 1)
            TabArchive.shared.clear(since: Date().addingTimeInterval(-3600))
            #expect(kept(site).isEmpty)
        }
    }

    // MARK: - Open Again

    @Test func restoringBringsTheTabBackToItsRowAndTakesTheEntryOut() throws {
        try #require(Store.testing)
        let site = "archive-restore.test"
        try world(site) { browser, home, _, here, _ in
            browser.close(here[1])
            let entry = try #require(kept(site).first)
            browser.openLibrary(at: .archive)
            #expect(browser.library.section == .archive)
            browser.restoreArchived(entry)
            #expect(browser.spaceID == home)
            #expect(browser.tabs.map { $0.address?.path } == ["/home/0", "/home/1", "/home/2"], "where it stood")
            #expect(browser.active?.address?.path == "/home/1", "in front")
            #expect(kept(site).isEmpty)
            #expect(browser.ghosts.isEmpty, "as ⇧⌘T would have: not offered a second time")
            #expect(browser.library.section == nil, "the Library is put away to show it")
        }
    }

    @Test func restoringGoesBackToTheSpaceItLeft() throws {
        try #require(Store.testing)
        let site = "archive-restore-space.test"
        try world(site) { browser, home, away, here, there in
            browser.close(here[2])
            let entry = try #require(kept(site).first)
            browser.switchSpace(to: away)
            #expect(browser.spaceID == away)
            browser.restoreArchived(entry)
            #expect(browser.spaceID == home, "back in the space it left")
            #expect(browser.tabs.map { $0.address?.path } == ["/home/0", "/home/1", "/home/2"])
            #expect(browser.parked[away]?.tabs.count == there.count, "nothing opened in the space it was restored from")
            #expect(kept(site).isEmpty)
        }
    }

    @Test func oneFromAnotherLaunchOpensAtTheEndOfItsSpacesRow() throws {
        try #require(Store.testing)
        let site = "archive-restore-cold.test"
        try world(site) { browser, home, away, _, there in
            // As read from the file: no window has its ghost.
            let cold = ArchivedTab(url: URL(string: "https://\(site)/research/9")!, title: "research 9", space: away,
                                   spaceName: "Research", index: 1)
            TabArchive.shared.add(cold)
            #expect(browser.spaceID == home)
            browser.restoreArchived(try #require(kept(site).first))
            #expect(browser.spaceID == away)
            #expect(browser.tabs.count == there.count + 1)
            #expect(browser.tabs.last?.address?.path == "/research/9")
            #expect(browser.activeID == browser.tabs.last?.id)
            #expect(kept(site).isEmpty)
        }
    }

    @Test func aMissingSpaceRestoresIntoTheOneOnScreen() throws {
        try #require(Store.testing)
        let site = "archive-restore-gone.test"
        try world(site) { browser, home, _, here, _ in
            let gone = ArchivedTab(url: URL(string: "https://\(site)/gone/1")!, title: "From a deleted space", space: UUID(),
                                   spaceName: "Deleted")
            TabArchive.shared.add(gone)
            browser.restoreArchived(try #require(kept(site).first))
            #expect(browser.spaceID == home)
            #expect(browser.tabs.count == here.count + 1)
            #expect(browser.tabs.last?.address?.path == "/gone/1")
            #expect(kept(site).isEmpty)
        }
    }

    @Test func withSpacesOffATabComesBackWhereTheWindowIs() throws {
        try #require(Store.testing)
        let site = "archive-restore-refused.test"
        try world(site) { browser, home, away, here, _ in
            let cold = ArchivedTab(url: URL(string: "https://\(site)/research/9")!, title: "research 9", space: away)
            TabArchive.shared.add(cold)
            browser.prefs.usesSpaces = false
            defer { browser.prefs.usesSpaces = true }
            browser.restoreArchived(try #require(kept(site).first))
            #expect(browser.spaceID == home, "the switch was refused")
            #expect(browser.tabs.count == here.count + 1)
            #expect(kept(site).isEmpty)
        }
    }

    @Test func aFolderThatLeftWholeComesBackTogether() throws {
        try #require(Store.testing)
        let site = "archive-restore-folder.test"
        try world(site) { browser, _, _, here, _ in
            let nest = Nest(name: "Trip research", search: "trip research")
            here[1].nest = nest
            here[2].nest = nest
            browser.close([here[1], here[2]])
            let row = try #require(LibraryArchive.rows(kept(site)).first)
            #expect(row.tabs.count == 2)
            browser.restoreArchived(row.tabs)
            #expect(browser.tabs.map { $0.address?.path } == ["/home/0", "/home/1", "/home/2"])
            #expect(browser.tabs.filter { $0.nest === nest }.count == 2, "back in their folder")
            #expect(kept(site).isEmpty)
        }
    }

    @Test func forgetTakesTheEntryOutAndOpensNothing() throws {
        try #require(Store.testing)
        let site = "archive-forget.test"
        try world(site) { browser, _, _, here, _ in
            browser.close(here[1])
            let entry = try #require(kept(site).first)
            browser.forgetArchived([entry])
            #expect(kept(site).isEmpty)
            #expect(browser.tabs.count == 2)
        }
    }

    // MARK: - what the section lists

    @Test func theSectionListsThisSpaceOrEverySpaceAndWhatMatches() throws {
        try #require(Store.testing)
        let site = "archive-listed.test"
        world(site) { browser, _, _, here, there in
            browser.close(here[1])
            browser.closeElsewhere(there[2])
            @MainActor func mine() -> [ArchiveRow] { browser.libraryArchiveRows.rows.filter { $0.tabs[0].host == site } }
            #expect(mine().map(\.title) == ["research 2", "home 1"], "every space's, newest first")
            browser.library.archiveHere = true
            #expect(mine().map(\.title) == ["home 1"])
            browser.library.archiveHere = false
            browser.library.queries[.archive] = "research \(site)"
            #expect(browser.libraryArchiveRows.searching)
            #expect(browser.libraryArchiveRows.rows.map(\.title) == ["research 2"], "every word, in the title or the site")
            browser.library.queries[.archive] = "nothing-has-this-word"
            #expect(browser.libraryArchiveRows.rows.isEmpty)
            browser.library.queries[.archive] = nil
        }
    }

    @Test func theCountLineAndTheTimeOfARow() {
        #expect(LibraryArchive.count(0) == "0 results")
        #expect(LibraryArchive.count(1) == "1 result")
        #expect(LibraryArchive.count(3) == "3 results")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 15))!
        let lastWeek = calendar.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 9))!
        // The app's dates are English in the Mac's own order: "Oct 12" or "12 Oct".
        let day = LibraryArchive.time(lastWeek, now: now, calendar: calendar)
        #expect(day.contains("Oct") && day.contains("12") && !day.contains(":"), "the day, under a month's heading: \(day)")
        #expect(LibraryArchive.time(now, now: now, calendar: calendar).contains(":"), "the time, under a day's")
    }

    // MARK: - a line as drawn

    /// A line at rest ends in its time; under the pointer, in Open Again and
    /// Forget. Drawn off screen both ways; with OPAL_SHOTS naming a folder,
    /// the pictures are left there to be looked at.
    @Test func aLineUnderThePointerIsDrawnWithItsTwoButtons() throws {
        _ = NSApplication.shared
        let tab = ArchivedTab(url: URL(string: "https://linear.app/pricing")!, title: "Pricing on Linear", space: UUID(), spaceName: "Work")
        let folder = (0..<4).map { ArchivedTab(url: URL(string: "https://trip.example/\($0)")!, title: "Trip \($0)", folder: "Trip research") }
        func picture(_ row: ArchiveRow, hot: Bool) throws -> NSBitmapImageRep {
            let line = ArchiveLine(row: row, time: "15:20", space: .init(name: "Work", color: .green), sited: true, hot: hot,
                                   again: {}, forget: {})
            let host = NSHostingView(rootView: line.frame(width: 700).background(Palette.ground).environment(\.colorScheme, .dark))
            host.frame = NSRect(x: 0, y: 0, width: 700, height: ArchiveLine.height)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let cold = try picture(ArchiveRow(tabs: [tab], folder: nil), hot: false)
        let hot = try picture(ArchiveRow(tabs: [tab], folder: nil), hot: true)
        let whole = try picture(ArchiveRow(tabs: folder, folder: "Trip research"), hot: false)
        #expect(cold.tiffRepresentation != hot.tiffRepresentation, "under the pointer it is drawn another way")
        if let shots = ProcessInfo.processInfo.environment["OPAL_SHOTS"] {
            for (name, rep) in [("line-cold", cold), ("line-hot", hot), ("line-folder", whole)] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name + ".png"))
            }
        }
    }

    // MARK: - the chat column

    @Test func openingTheLibraryPutsTheChatColumnAway() async throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let window = UUID()
        let browser = Browser(windowID: window)
        defer {
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
        }
        browser.chatOpen = true
        browser.openLibrary(at: .archive)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!browser.chatOpen, "the Library and the chat are not out together")
        browser.closeLibrary()
        try await Task.sleep(for: .milliseconds(400))
        #expect(!browser.chatOpen, "putting the Library away does not bring it back")
    }
}
