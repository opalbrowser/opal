import AppKit
import Foundation
import Testing
@testable import Opal

/// Organize Tabs keeps its action and key for loose tabs in this space.
/// Exercise the field's composed rows, not just catalog scores.
@MainActor
@Suite(.serialized, .alone(.tidy))
struct TidyCommandOffersTests {
    private func withTabs(kept: Bool, _ body: (Browser, [Tab]) throws -> Void) throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let id = UUID(), browser = Browser(windowID: id)
        let suite = "app.opal.browser.test.tidy-commands-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        browser.favorites = FieldFavorites(defaults: defaults)
        let keys = ["tidy.tabs", "search.suggest", FieldRequest.key, MenuCommands.key]
        let saved = keys.map { Store.settings.object(forKey: $0) }
        let answer = TidyTabs.benchAnswer, commands = FieldUnder.shared.commands
        browser.prefs.tidyTabs = true
        browser.prefs.searchSuggest = false
        browser.prefs.fieldRequests = false
        TidyTabs.benchAnswer = "{}"
        FieldUnder.shared.commands = true
        let tabs = (0..<5).map { index in
            let tab = Tab()
            tab.restore(url: URL(string: "https://tidy-command-fixture.invalid/\(index)")!, title: "Page \(index)")
            tab.kept = kept
            browser.prepare(tab)
            return tab
        }
        browser.lay(tabs)
        browser.activeID = tabs[0].id
        defer {
            browser.dismiss()
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            for tab in tabs { tab.close() }
            browser.lay([])
            TidyTabs.benchAnswer = answer
            FieldUnder.shared.commands = commands
            for (key, value) in zip(keys, saved) { Store.settings.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            Store.settings.removeObject(forKey: "window.\(id.uuidString).space")
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
        }
        try body(browser, tabs)
    }

    @Test func namesLeadHistoryAndWebSuggestionsForLooseTabs() throws {
        try withTabs(kept: false) { browser, _ in
            let url = URL(string: "https://tidy-command-history.invalid/organize")!
            browser.history = History([Visit(url: url.absoluteString, key: Address.pretty(url),
                title: "Organize Tabs Tidy Tabs Organize Today's Tabs", count: 200, last: Date(), typed: 100)])
            try #require(browser.canTidyTabs)
            for more in [false, true] {
                browser.prefs.menuCommands = more
                for actions in [false, true] {
                    browser.query.actionsPage = actions
                    for words in ["Organize Tabs", "tidy", "tidy tabs", "Organize Today's Tabs", "Organize Today’s Tabs", "organize today tabs"] {
                        #expect(Command.tidyTabs.matchesExactly(words, in: browser))
                        browser.replaceTyped(words)
                        #expect(browser.offers.first?.kind == .command(.tidyTabs), "\(words), actions=\(actions), more=\(more)")
                        #expect(browser.offers.first?.key == "Organize Tabs")
                        let merged = SearchSuggestions.merge([
                            Suggestion(key: words + " in browsers", title: "", url: nil, kind: .suggested)
                        ], into: browser.offers, lead: browser.query.lead)
                        #expect(merged.list.first?.kind == .command(.tidyTabs))
                        #expect(merged.list.filter { $0.kind == .command(.tidyTabs) }.count == 1)
                    }
                }
            }
        }
    }

    @Test func renamedActionKeepsItsIdentityShortcutAndAvailabilityGates() throws {
        #expect(Command.tidyTabs.title == "Organize Tabs")
        #expect(Command.tidyTabs.shortcutTitle == "Organize Tabs")
        #expect(Command.tidyTabs.shortcutID == "command.tidyTabs")
        #expect(Command.tidyTabs.defaultHotkey == Hotkey("t", [.control, .command]))
        #expect(Command.tidyTabs.keys == (Keymap.shared.keys(for: .tidyTabs)?.text ?? ""))
        #expect(Command.tidyTabs.halves == [.tidyTabs])
        try withTabs(kept: false) { browser, tabs in
            try #require(Command.tidyTabs.available(in: browser))
            browser.prefs.tidyTabs = false
            #expect(!Command.tidyTabs.available(in: browser))
            browser.prefs.tidyTabs = true
            browser.tabsTidying = true
            #expect(!Command.tidyTabs.available(in: browser))
            browser.tabsTidying = false
            browser.lay(Array(tabs.prefix(4)))
            #expect(!Command.tidyTabs.available(in: browser))
            browser.lay(tabs)
            #expect(Command.tidyTabs.available(in: browser))
        }
    }

    @Test func keptOnlyTabsNeverExposeTheOrganizeAction() throws {
        try withTabs(kept: true) { browser, _ in
            #expect(browser.tidyTabsLoose.isEmpty)
            #expect(!browser.canTidyTabs)
            #expect(!Command.tidyTabs.available(in: browser))
            for actions in [false, true] {
                browser.query.actionsPage = actions
                for words in ["Organize Tabs", "tidy tabs", "Organize Today's Tabs"] {
                    browser.replaceTyped(words)
                    #expect(!browser.offers.contains { $0.kind == .command(.tidyTabs) })
                }
            }
        }
    }
}
