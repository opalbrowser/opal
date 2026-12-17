import AppKit
import Foundation
import Testing
@testable import Opal

/// Collapse Kept and Expand Kept in ⌘T, as Arc's "Collapse Pinned" and
/// "Expand Pinned" fold the pinned section from its command bar (ARC_SPEC
/// rule 16). The commands are looked up by name, so this compiles on a
/// tree without them and fails there.
@MainActor
@Suite(.serialized, .alone(.spacesList, .side))
struct QueryKeptFoldTests {
    private func withKept(_ body: (Browser, [Tab]) async throws -> Void) async throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let id = UUID(), browser = Browser(windowID: id)
        let keys = ["spaces.folded", "search.suggest", FieldRequest.key, MenuCommands.key]
        let saved = keys.map { Store.settings.object(forKey: $0) }
        let prefs = browser.prefs
        let old = (prefs.sidebar, prefs.usesSpaces, prefs.spaceNames, prefs.sideShut)
        let commands = FieldUnder.shared.commands
        prefs.sidebar = true
        prefs.sideShut = false
        prefs.usesSpaces = true
        prefs.spaceNames = true
        prefs.searchSuggest = false
        prefs.fieldRequests = false
        prefs.menuCommands = false
        FieldUnder.shared.commands = true
        let tabs = (0..<4).map { index in
            let tab = Tab()
            tab.restore(url: URL(string: "https://kept-fold.invalid/\(index)")!, title: "Page \(index)")
            tab.kept = index < 2
            browser.prepare(tab)
            return tab
        }
        browser.lay(tabs)
        browser.activeID = tabs[3].id
        // No space folded by a suite before this one.
        Store.settings.removeObject(forKey: "spaces.folded")
        // Its own folders, not the first window's (Folders.shared).
        browser.takeOwnFolders()
        browser.folderBook.refresh()
        defer {
            browser.dismiss()
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            for tab in tabs { tab.close() }
            browser.lay([])
            prefs.sidebar = old.0; prefs.usesSpaces = old.1; prefs.spaceNames = old.2; prefs.sideShut = old.3
            FieldUnder.shared.commands = commands
            for (key, value) in zip(keys, saved) { Store.settings.set(value, forKey: key) }
            Store.settings.removeObject(forKey: "window.\(id.uuidString).space")
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
        }
        try #require(browser.spacesShown && browser.namesSpaces, "KEPT_FOLD_FIXTURE_INVALID: the space's name must show")
        try #require(browser.folderBook.keeps, "KEPT_FOLD_FIXTURE_INVALID: kept tabs to fold")
        try await body(browser, tabs)
    }

    /// One turn of the main queue: the fold lands a turn after it is asked
    /// for (Folders.toggleSpace).
    private func turn() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    @Test func collapseKeptFoldsAndExpandKeptUnfolds() async throws {
        let collapse = try #require(Command(rawValue: "collapseKept"), "no Collapse Kept command")
        let expand = try #require(Command(rawValue: "expandKept"), "no Expand Kept command")
        #expect(collapse.title == "Collapse Kept")
        #expect(expand.title == "Expand Kept")
        try await withKept { browser, _ in
            let space = browser.spaceID
            #expect(!browser.folderBook.isShut(space, in: browser))
            #expect(collapse.available(in: browser))
            #expect(!expand.available(in: browser))
            collapse.run(in: browser)
            await turn()
            #expect(browser.folderBook.isShut(space, in: browser))
            #expect(!collapse.available(in: browser))
            #expect(expand.available(in: browser))
            expand.run(in: browser)
            await turn()
            #expect(!browser.folderBook.isShut(space, in: browser))
            #expect(collapse.available(in: browser))
        }
    }

    /// Arc's words find them too, ahead of history and the web.
    @Test func arcsWordsLeadTheField() async throws {
        let collapse = try #require(Command(rawValue: "collapseKept"), "no Collapse Kept command")
        let expand = try #require(Command(rawValue: "expandKept"), "no Expand Kept command")
        try await withKept { browser, _ in
            let url = URL(string: "https://kept-fold-history.invalid/collapse")!
            browser.history = History([Visit(url: url.absoluteString, key: Address.pretty(url),
                title: "Collapse Pinned Collapse Kept", count: 200, last: Date(), typed: 100)])
            for words in ["Collapse Kept", "collapse pinned", "Collapse Pinned Tabs"] {
                #expect(collapse.matchesExactly(words, in: browser), "\(words)")
                browser.replaceTyped(words)
                #expect(browser.offers.first?.kind == .command(collapse), "\(words)")
            }
            browser.folderBook.toggleSpace()
            await turn()
            for words in ["Expand Kept", "expand pinned"] {
                browser.replaceTyped(words)
                #expect(browser.offers.first?.kind == .command(expand), "\(words)")
            }
            browser.folderBook.toggleSpace()
            await turn()
        }
    }
}
