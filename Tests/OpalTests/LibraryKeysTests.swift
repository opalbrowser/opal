import AppKit
import Testing
@testable import Opal

/// The Library's keys through the window's own key monitor
/// (ContentView.take, LibraryKeys): Escape, ⌘W and its own key put it away,
/// ⌘L and ⌘T put it away on their way to the field, and with it away every
/// one of them does what it always did. Nested with the other keyboard
/// fixtures, which share the keymap.
extension QuestionKeysTests {
    @MainActor @Suite(.serialized)
    struct LibraryKeysTests {
        private func withWindow(_ body: @MainActor (Browser, ContentView, Opal.Tab) async throws -> Void) async throws {
            _ = NSApplication.shared
            let map = Keymap.shared
            let system = Hotkeys.userKeys()
            let saved = [Shortcut.Action.library, .closeTab, .openAddress, .newTab].map { ($0, map.chosen[$0.rawValue]) }
            let section = Store.settings.object(forKey: LibraryState.key)
            let id = UUID(), browser = Browser(windowID: id)
            map.take(system: [:])
            for (action, _) in saved { map.reset(action) }
            let tab = Opal.Tab(bench: true)
            tab.restore(url: URL(string: "https://library-keys.example.test/")!, title: "A page")
            let other = Opal.Tab(bench: true)
            other.restore(url: URL(string: "https://library-keys.example.test/other")!, title: "Another")
            browser.lay([tab, other])
            browser.activeID = tab.id
            defer {
                for (action, key) in saved {
                    if let key { map.set(Hotkey(stored: key), for: action) } else { map.reset(action) }
                }
                map.take(system: system)
                if let section { Store.settings.set(section, forKey: LibraryState.key) }
                else { Store.settings.removeObject(forKey: LibraryState.key) }
                browser.closeLibrary()
                browser.dismiss()
                browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
                browser.tabs.forEach { $0.close() }
                browser.letGo()
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            }
            try await body(browser, ContentView(browser: browser), tab)
        }

        private func press(_ key: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                         timestamp: 0, windowNumber: 0, context: nil,
                                         characters: key, charactersIgnoringModifiers: key,
                                         isARepeat: repeated, keyCode: code))
        }

        /// A key through the window's monitor: whether it was taken.
        private func take(_ view: ContentView, _ key: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [],
                          repeated: Bool = false) throws -> Bool {
            view.take(try press(key, code: code, flags, repeated: repeated))
        }

        @Test func itsOwnKeyOpensAndClosesIt() async throws {
            try await withWindow { browser, view, _ in
                try #expect(take(view, "l", code: 37, [.option, .shift]))
                #expect(browser.library.section == .archive)
                // Held down, it goes once: no flicker shut again.
                try #expect(take(view, "l", code: 37, [.option, .shift], repeated: true))
                #expect(browser.libraryOpen)
                try #expect(take(view, "l", code: 37, [.option, .shift]))
                #expect(!browser.libraryOpen)
            }
        }

        /// The Library opens in this window, unseen under a video that has
        /// the screen in WebKit's: its key leaves that first, as ⌘T does.
        @Test func itsKeyIsOneThatLeavesAPagesFullScreen() {
            #expect(ContentView.leavesPageFullScreen.contains(.library))
            #expect(ContentView.leavesPageFullScreen.contains(.newTab))
        }

        /// View › Show Library, as its key: the video gives the screen back
        /// first, pressed again meanwhile it still opens once, and a Library
        /// that was open under the video stays open.
        @Test(arguments: [false, true]) func theMenuLeavesAVideosFullScreenFirst(open: Bool) async throws {
            try await withWindow { browser, _, _ in
                let tab = browser.open(URL(string: "about:blank#video")!, foreground: true)
                _ = try await Loaded.until(5) { tab.built != nil && !tab.loading }
                try #require(tab.built != nil && browser.active === tab)
                if open { browser.openLibrary() }
                tab.immersed = true
                browser.pressLibrary()
                #expect(browser.libraryOpen == open && browser.leavingPageFullScreen)
                browser.pressLibrary()
                let held = try press("l", code: 37, [.option, .shift], repeated: true)
                let again = try press("l", code: 37, [.option, .shift])
                #expect(ContentView.waitsForFullScreen(held, browser: browser))
                #expect(ContentView.waitsForFullScreen(again, browser: browser))
                tab.immersed = false
                #expect(try await Loaded.until(5) { !browser.leavingPageFullScreen })
                #expect(browser.libraryOpen)
                #expect(!ContentView.waitsForFullScreen(again, browser: browser))
                // With no video, the menu item shuts it again.
                browser.pressLibrary()
                #expect(!browser.libraryOpen)
            }
        }

        @Test func itsOwnShortcutOpensWhileNativeTextIsMarked() async throws {
            try await withWindow { browser, view, _ in
                let window = NSWindow(contentRect: NSRect(x: -30000, y: 0, width: 300, height: 100),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.makeFirstResponder(nil); window.close() }
                let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 40))
                window.contentView?.addSubview(editor)
                #expect(window.makeFirstResponder(editor))
                editor.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
                #expect(editor.hasMarkedText())
                let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: [.option, .shift], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: "L", charactersIgnoringModifiers: "l", isARepeat: false, keyCode: 37))
                #expect(view.take(event))
                #expect(browser.libraryOpen)
            }
        }

        @Test func aRemappedKeyIsTheOneHeard() async throws {
            try await withWindow { browser, view, _ in
                Keymap.shared.set(Hotkey("y", [.control, .option, .command]), for: .library)
                try #expect(take(view, "y", code: 16, [.control, .option, .command]))
                #expect(browser.libraryOpen)
                try #expect(take(view, "y", code: 16, [.control, .option, .command]))
                #expect(!browser.libraryOpen)
                // Its old key is nobody's now, and opens nothing.
                _ = try take(view, "l", code: 37, [.option, .shift])
                #expect(!browser.libraryOpen)
            }
        }

        @Test func escapeClearsTheSearchThenClosesAndIsNobodysAfter() async throws {
            try await withWindow { browser, view, tab in
                browser.openLibrary(at: .history)
                browser.library.query = "gemology"
                try #expect(take(view, "\u{1b}", code: 53))
                #expect(browser.libraryOpen, "the first Escape only clears what was typed")
                #expect(browser.library.query == "")
                try #expect(take(view, "\u{1b}", code: 53))
                #expect(!browser.libraryOpen)
                #expect(browser.activeID == tab.id)
                #expect(browser.tabs.count == 2)
            }
        }

        @Test func closeTabClosesTheLibraryAndNotATab() async throws {
            try await withWindow { browser, view, tab in
                browser.openLibrary(at: .downloads)
                try #expect(take(view, "w", code: 13, .command))
                #expect(!browser.libraryOpen)
                #expect(browser.tabs.count == 2, "no tab was closed for it")
                #expect(browser.activeID == tab.id)
                // With the Library away, ⌘W is Close Tab again.
                try #expect(take(view, "w", code: 13, .command))
                _ = try await Loaded.until(2) { browser.tabs.count == 1 }
                #expect(browser.tabs.count == 1)
                #expect(!browser.tabs.contains { $0.id == tab.id })
            }
        }

        @Test func openAddressAndNewTabCloseItAndGoOn() async throws {
            try await withWindow { browser, view, _ in
                browser.openLibrary(at: .archive)
                #expect(!browser.editing)
                try #expect(take(view, "l", code: 37, .command))
                #expect(!browser.libraryOpen)
                #expect(browser.editing, "⌘L went on to raise the field")
                browser.dismiss()
                // Opening the Library puts the field away again.
                browser.editing = true
                browser.openLibrary()
                #expect(!browser.editing)
                try #expect(take(view, "t", code: 17, .command))
                #expect(!browser.libraryOpen)
                #expect(browser.fieldShowing, "⌘T went on to the field")
            }
        }

        /// With no tab in front the field waits under the Library. ⌘T
        /// there asks for it: the Library goes and the field is up, never
        /// put away as by a second ⌘T.
        @Test func newTabsKeyOverAWaitingFieldShowsIt() async throws {
            try await withWindow { browser, view, _ in
                browser.activeID = nil
                browser.askNew()
                browser.typed = "half a search"
                #expect(browser.active == nil && browser.fieldShowing)
                browser.openLibrary(at: .archive)
                try #expect(take(view, "t", code: 17, .command))
                #expect(!browser.libraryOpen)
                #expect(browser.fieldShowing && browser.typed == "half a search", "the field that waited is the one asked for")
            }
        }

        @Test func otherKeysPassThroughIt() async throws {
            try await withWindow { browser, view, _ in
                browser.openLibrary(at: .archive)
                // A letter typed into its search is the search's.
                try #expect(!take(view, "a", code: 0))
                #expect(browser.libraryOpen)
            }
        }
    }
}
