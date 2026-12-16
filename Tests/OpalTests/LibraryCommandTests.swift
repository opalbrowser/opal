import AppKit
import Foundation
import Testing
@testable import Opal

// Nested in LibraryTests, so the Library's suites run one after another.
extension LibraryTests {
    /// The Library as the field, the menus and the shortcuts list have it:
    /// Show Library and Hide Library, each in the state it changes, found by
    /// name ahead of history and web suggestions, with ⌥⇧L as nobody else's
    /// key (AGENTS.md, "Menu actions stay discoverable in the command field").
    @MainActor
    @Suite(.serialized)
    struct LibraryCommandTests {
        private func withPage(_ body: (Browser, Tab) throws -> Void) rethrows {
            _ = NSApplication.shared
            let browser = Browser(windowID: UUID())
            let suite = "app.opal.browser.test.library-commands-" + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            browser.favorites = FieldFavorites(defaults: defaults)
            let tab = Tab(bench: true)
            let url = URL(string: "https://library-\(UUID().uuidString.lowercased()).example/")!
            tab.restore(url: url, title: "A page")
            browser.lay([tab])
            browser.activeID = tab.id
            let suggestions = browser.prefs.searchSuggest
            let requests = browser.prefs.fieldRequests
            let commands = FieldUnder.shared.commands
            let section = Store.settings.object(forKey: LibraryState.key)
            browser.prefs.searchSuggest = false
            browser.prefs.fieldRequests = false
            FieldUnder.shared.commands = true
            browser.history = History([])
            defer {
                defaults.removePersistentDomain(forName: suite)
                browser.closeLibrary()
                browser.dismiss()
                browser.letGo()
                browser.dozing?.invalidate()
                browser.stuck.timer?.invalidate()
                browser.pressure?.cancel()
                browser.prefs.searchSuggest = suggestions
                browser.prefs.fieldRequests = requests
                FieldUnder.shared.commands = commands
                if let section { Store.settings.set(section, forKey: LibraryState.key) }
                else { Store.settings.removeObject(forKey: LibraryState.key) }
                if let id = browser.windowID {
                    try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
                }
            }
            try body(browser, tab)
        }

        // MARK: - the field

        /// With the experiment off as well as on: the Library is in the half
        /// of the catalog everyone has.
        @Test(arguments: [false, true])
        func typingLibraryOffersShowLibraryFirst(more: Bool) throws {
            try withPage { browser, _ in
                let was = browser.prefs.menuCommands
                defer { browser.prefs.menuCommands = was }
                browser.prefs.menuCommands = more
                // A page visited often under the same word must not lead it.
                let url = URL(string: "https://library.example.test/shelves")!
                browser.history = History([Visit(url: url.absoluteString, key: Address.pretty(url),
                                                 title: "Library", count: 200, last: Date(), typed: 100)])
                #expect(Command.showLibrary.available(in: browser))
                #expect(!Command.hideLibrary.available(in: browser))
                for words in ["library", "Library", "Show Library", "open library", "archive", "archived tabs", "closed tabs"] {
                    browser.replaceTyped(words)
                    #expect(browser.offers.first?.kind == .command(.showLibrary), "\(words): \(browser.offers.prefix(3).map { String(describing: $0.kind) })")
                    #expect(!browser.offers.contains { $0.kind == .command(.hideLibrary) }, "\(words)")
                    let merged = SearchSuggestions.merge([Suggestion(key: words + " near me", title: "", url: nil, kind: .suggested)],
                                                         into: browser.offers, lead: browser.query.lead)
                    #expect(merged.list.first?.kind == .command(.showLibrary), "\(words), with suggestions")
                }
                // Its other words only point at it: History and Downloads are
                // still the places those words name.
                for words in ["history", "downloads"] {
                    browser.replaceTyped(words)
                    #expect(browser.offers.first?.kind != .command(.showLibrary), "\(words)")
                }
            }
        }

        @Test func hideLibraryIsOfferedWhileItIsOpen() throws {
            try withPage { browser, _ in
                browser.openLibrary(at: .history)
                #expect(Command.hideLibrary.available(in: browser))
                #expect(!Command.showLibrary.available(in: browser))
                for words in ["library", "Hide Library", "close library"] {
                    browser.replaceTyped(words)
                    #expect(browser.offers.first?.kind == .command(.hideLibrary), "\(words): \(browser.offers.prefix(3).map { String(describing: $0.kind) })")
                    #expect(!browser.offers.contains { $0.kind == .command(.showLibrary) }, "\(words)")
                }
                Command.hideLibrary.run(in: browser)
                #expect(!browser.libraryOpen)
                Command.showLibrary.run(in: browser)
                #expect(browser.library.section == .history, "where it was left")
                // Run in the wrong state, it does nothing.
                Command.showLibrary.run(in: browser)
                #expect(browser.library.section == .history)
            }
        }

        @Test func theCommandsAreOnePairWithTheShortcutsKey() {
            #expect(Command.showLibrary.title == "Show Library")
            #expect(Command.hideLibrary.title == "Hide Library")
            #expect(MenuCommands.entries[.showLibrary]?.shortcut == .library)
            #expect(MenuCommands.entries[.hideLibrary]?.shortcut == .library)
            #expect(MenuCommands.everyone.isSuperset(of: [.showLibrary, .hideLibrary]))
            #expect(Command.showLibrary.opens)
            #expect(Command.showLibrary.kept == Command.hideLibrary.kept)
            #expect(Command.showLibrary.halves == [.showLibrary, .hideLibrary])
            #expect(Command.showLibrary.keys == Keymap.shared.text(.library))
            let old = Keymap.shared.keys(.library)
            defer { Keymap.shared.set(old, for: .library) }
            let key = Hotkey("f19", [.control, .option, .command])
            Keymap.shared.set(key, for: .library)
            #expect(Command.showLibrary.keys == key.text)
            #expect(Command.hideLibrary.keys == key.text)
        }

        // MARK: - the key

        @Test func optionShiftLIsTheLibrarysAndNobodyElses() throws {
            let item = try #require(Shortcut.byAction[.library])
            let key = Hotkey("l", [.option, .shift])
            #expect(item.key == key)
            #expect(key.text == "⌥⇧L")
            #expect(Keymap.valid(key, for: .library))
            #expect(Shortcut.context(.library) == .browser)
            // In no other row of any group, whatever its context, and not one
            // of the second keys or the Mac's own.
            let others = Shortcut.items.filter { $0.action != .library }
            #expect(!others.contains { $0.key == key || $0.holds.contains(key) })
            #expect(Shortcut.also[key] == nil)
            #expect(Shortcut.fieldAlso[key] == nil)
            #expect(!Shortcut.system.contains(key))
            // Kept ahead of the page: it has no ⌘ in it, and a page would
            // type with it.
            #expect(Shortcut.first.contains(.library))
            #expect(Shortcut.reservesPageKey(.library, readAs: key))
            // In the Window group, with the column's and the chat's.
            let window = try #require(Shortcut.all.first { $0.title == "Window" })
            #expect(window.items.contains { $0.action == .library })
        }

        @Test func theDefaultsHaveNoClashOnIt() throws {
            _ = NSApplication.shared
            let keymap = Keymap.shared
            let saved = Store.settings.object(forKey: "shortcuts")
            defer {
                if let saved { Store.settings.set(saved, forKey: "shortcuts") }
                else { Store.settings.removeObject(forKey: "shortcuts") }
                keymap.adoptStored()
            }
            Store.settings.set([String: String](), forKey: "shortcuts")
            keymap.adoptStored()
            let key = Hotkey("l", [.option, .shift])
            #expect(keymap.keys(.library) == key)
            #expect(keymap.action(for: key) == .library)
            #expect(keymap.clash(key, for: .library) == nil, "nothing else holds ⌥⇧L out of the box")
            // Given another's key, it says whose.
            guard case .taken = keymap.clash(Hotkey("l", [.option, .command]), for: .library) else {
                Issue.record("⌥⌘L is Passwords': the Library must not take it silently")
                return
            }
        }

        @Test func theMenuItemAnswersToBothItsNames() {
            #expect(Shortcut.titled["Show Library"] == .library)
            #expect(Shortcut.titles[.library] == "Show Library")
            #expect(Hotkeys.items.contains { $0.title == "Show Library" && $0.keys == "⌥⇧L" })
            #expect(Hotkeys.action(forTitle: "Show Library") == .library)
            #expect(Hotkeys.action(forTitle: "Hide Library") == .library)
            // A key given to either name in App Shortcuts is the action's.
            let normalized = Hotkeys.normalizedUserKeys(["Hide Library": "^~@l"], visibleTitles: [:])
            #expect(normalized["Show Library"] == "^~@l")
        }
    }
}
