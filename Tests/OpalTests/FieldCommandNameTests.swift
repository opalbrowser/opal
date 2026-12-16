import AppKit
import Foundation
import Testing
@testable import Opal

/// E9: "Delete Space" typed whole put Delete Space… on top of the field's
/// list, yet Return's row, the one chosen, was the search under it. The
/// title as the list shows it ends in the menu's "…", and the words were
/// held to it letter for letter. A command that acts is Return's row when
/// called by its whole title, however its "…" or "’" is typed. An
/// address, words that name no command, a start of a title ("delete
/// spa", as FieldFavoritesTests has "site cont") and another name of it
/// ("refresh") keep the row they had.
@MainActor
@Suite(.serialized)
struct FieldCommandNameTests {
    private func withSpaces(more: Bool, _ body: (Browser, Tab) throws -> Void) throws {
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        let suite = "app.opal.browser.test.command-names-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        browser.favorites = FieldFavorites(defaults: defaults)
        let tab = Tab(bench: true)
        tab.restore(url: URL(string: "https://command-names-\(UUID().uuidString.lowercased()).example/")!, title: "A page")
        browser.lay([tab])
        browser.activeID = tab.id
        let spaces = browser.spaces
        let prefs = (browser.prefs.searchSuggest, browser.prefs.fieldRequests, browser.prefs.menuCommands, browser.prefs.usesSpaces)
        let under = FieldUnder.shared
        let matches = (under.tabs, under.pages, under.commands)
        browser.prefs.searchSuggest = false
        browser.prefs.fieldRequests = false
        browser.prefs.menuCommands = more
        browser.prefs.usesSpaces = true
        under.tabs = true; under.pages = true; under.commands = true
        // A second space, so the one on screen can be deleted.
        browser.spaces.append(Space(id: UUID(), name: "Command names fixture", icon: "", ownSignIns: false))
        browser.history = History([])
        defer {
            defaults.removePersistentDomain(forName: suite)
            browser.dismiss()
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            browser.spaces = spaces
            browser.prefs.searchSuggest = prefs.0
            browser.prefs.fieldRequests = prefs.1
            browser.prefs.menuCommands = prefs.2
            browser.prefs.usesSpaces = prefs.3
            under.tabs = matches.0; under.pages = matches.1; under.commands = matches.2
            if let id = browser.windowID {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            }
        }
        try body(browser, tab)
    }

    /// The row Return takes, the one drawn chosen.
    private func chosen(_ browser: Browser) -> Suggestion? {
        browser.query.lead.flatMap { browser.offers.indices.contains($0) ? browser.offers[$0] : nil }
    }

    private func rows(_ browser: Browser) -> String {
        "lead \(String(describing: browser.query.lead)): " + browser.offers.prefix(5).map { "\($0.key) [\($0.kind)]" }.joined(separator: ", ")
    }

    /// With More Commands in the Field off as well as on: Delete Space is
    /// in the half of the catalog everyone has.
    @Test(arguments: [false, true])
    func deleteSpaceCalledByNameIsReturnsRow(more: Bool) throws {
        try withSpaces(more: more) { browser, _ in
            try #require(Command.deleteSpace.available(in: browser))
            try #require(!Command.deleteSpace.opens(in: browser))
            for words in ["Delete Space", "delete space", "Delete Space…", "Delete Space...", "delete  space ", "DELETE SPACE"] {
                browser.replaceTyped(words)
                #expect(chosen(browser)?.kind == .command(.deleteSpace), "\(words): \(rows(browser))")
                #expect(browser.query.lead == 0, "\(words): \(rows(browser))")
                // The engine's guesses come in under it, and it stays chosen.
                let merged = SearchSuggestions.merge([Suggestion(key: words + " mac", title: "", url: nil, kind: .suggested)],
                                                     into: browser.offers, lead: browser.query.lead)
                #expect(merged.lead.map { merged.list[$0].kind } == .command(.deleteSpace), "\(words), with suggestions")
            }
        }
    }

    /// Every command available here that acts rather than opens, typed by
    /// the title its row shows, as a person types it: no "…", a straight
    /// apostrophe. Import Opal Passwords is picked by hand on purpose
    /// (ApplePasswordImportCommandTests). A kept tab in front brings
    /// Don’t Keep Tab, typed "don't keep tab".
    @Test(arguments: [false, true], [false, true])
    func everyActionCalledByItsTitleIsReturnsRow(more: Bool, kept: Bool) throws {
        try withSpaces(more: more) { browser, tab in
            tab.kept = kept
            defer { tab.kept = false }
            let acting = Command.allCases.filter {
                $0.available(in: browser) && !$0.opens(in: browser) && $0 != .importOpalPasswords
            }
            try #require(acting.contains(.deleteSpace))
            if kept { try #require(acting.contains(.releaseTab)) }
            for command in acting {
                let shown = command.title(in: browser)
                let typed = shown.replacingOccurrences(of: "’", with: "'")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "…"))
                for words in Set([shown, typed]) {
                    browser.replaceTyped(words)
                    #expect(chosen(browser)?.kind == .command(command), "\(command) as \(words): \(rows(browser))")
                }
            }
        }
    }

    /// What must stay as it was: an address goes where it says, words that
    /// name no command are searched, and a start of a title, or a
    /// command's other name, lists it without making it Return's row.
    @Test(arguments: [false, true])
    func addressesWordsAndStartsKeepTheirRow(more: Bool) throws {
        try withSpaces(more: more) { browser, _ in
            browser.replaceTyped("example.com")
            #expect(chosen(browser)?.kind == .address, "\(rows(browser))")
            #expect(chosen(browser)?.url?.host() == "example.com", "\(rows(browser))")
            for words in ["rice cooker", "how to delete a space in arc", "delete", "delete spa", "delete my account", "close"] {
                browser.replaceTyped(words)
                #expect(chosen(browser)?.isUnderWords == true, "\(words): \(rows(browser))")
            }
            // An action's other name: Return still searches
            // (MenuCommandCatalogTests.rankingAnActionAliasDoesNotGiveItDefaultReturn).
            browser.replaceTyped("refresh")
            #expect(browser.offers.contains { $0.kind == .command(.reload) }, "\(rows(browser))")
            #expect(chosen(browser)?.isUnderWords == true, "\(rows(browser))")
        }
    }
}
