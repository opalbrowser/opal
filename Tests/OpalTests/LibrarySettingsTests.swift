import AppKit
import Foundation
import Testing
@testable import Opal

/// Settings as a section of the Library (LibrarySettings.swift): every way
/// in goes through `tuning` and lands in the window that asked, leaving it
/// by any way puts `tuning` back, and there is one Settings however many
/// windows there are. Nested with the Library's own, which keep the same
/// setting.
extension LibraryTests {
    @MainActor @Suite(.serialized)
    struct LibrarySettingsTests {
        private func withBrowsers(_ count: Int = 1, private shy: Bool = false, _ body: ([Browser]) throws -> Void) rethrows {
            _ = NSApplication.shared
            let kept = [LibraryState.key, "settings.page", "settings.row"].map { ($0, Store.settings.object(forKey: $0)) }
            kept.forEach { Store.settings.removeObject(forKey: $0.0) }
            let ids = (0..<count).map { _ in UUID() }
            let browsers = ids.map { Browser(windowID: $0, purpose: shy ? .privateOnly : .normal) }
            defer {
                for (browser, id) in zip(browsers, ids) {
                    browser.tuning = false
                    browser.closeLibrary()
                    browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
                    browser.letGo(); browser.dropSpare()
                    try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
                }
                for (key, value) in kept {
                    if let value { Store.settings.set(value, forKey: key) } else { Store.settings.removeObject(forKey: key) }
                }
            }
            try body(browsers)
        }

        @Test func tuningOpensTheLibraryAtSettings() {
            withBrowsers { browsers in
                let browser = browsers[0]
                browser.tuning = true
                #expect(browser.library.section == .settings)
                #expect(SettingsWindow.shared.shown)
                #expect(SettingsWindow.shared.browser === browser)
                #expect(SettingsWindow.shared.model?.page == .general)
                browser.tuning = false
                #expect(browser.library.section == nil, "Settings put away closes the Library it was in")
                #expect(!SettingsWindow.shared.shown)
            }
        }

        @Test func theRailsSettingsIsTheSameWayIn() {
            withBrowsers { browsers in
                let browser = browsers[0]
                browser.openLibrary(at: .history)
                browser.openLibrary(at: .settings)
                #expect(browser.tuning)
                #expect(browser.library.section == .settings)
                #expect(SettingsWindow.shared.model != nil)
            }
        }

        @Test func leavingSettingsAnyWayPutsTuningBack() {
            withBrowsers { browsers in
                let browser = browsers[0]
                browser.tuning = true
                browser.openLibrary(at: .history)
                #expect(!browser.tuning, "another section picked")
                #expect(browser.library.section == .history, "and the Library stays, on that section")

                browser.tuning = true
                browser.closeLibrary()
                #expect(!browser.tuning, "the Library closed")

                browser.tuning = true
                browser.toggleLibrary()
                #expect(!browser.tuning, "its own key")
                #expect(browser.library.section == nil)
            }
        }

        @Test func everyRouteLandsOnItsPageAndRow() throws {
            try withBrowsers { browsers in
                let browser = browsers[0]
                browser.openSettings(.privacy)
                #expect(browser.library.section == .settings)
                #expect(SettingsWindow.shared.model?.page == .privacy)

                // Already open: a page asked for is gone to, the Library stays.
                SettingsWindow.shared.show(.appearance, for: browser)
                #expect(SettingsWindow.shared.model?.page == .appearance)
                #expect(browser.library.section == .settings)

                browser.tuning = false
                browser.openSettings(row: "show-opal")
                #expect(browser.tuning)
                #expect(SettingsWindow.shared.model?.page == .general)
                #expect(SettingsWindow.shared.model?.spot?.id == "show-opal")

                browser.tuning = false
                let place = try #require(ChromePages.typed("chrome://settings/privacy"))
                ChromePages.open(place, in: browser, from: nil)
                #expect(SettingsWindow.shared.model?.page == .privacy)
                #expect(browser.library.section == .settings)
            }
        }

        @Test func escapeClearsTheSearchBeforeItClosesTheLibrary() throws {
            try withBrowsers { browsers in
                let browser = browsers[0]
                browser.openSettings(.shortcuts)
                let model = try #require(SettingsWindow.shared.model)
                model.search = "dark"
                model.shortcutFilters.search = "reload"
                browser.escapeLibrary()
                #expect(model.search.isEmpty)
                #expect(browser.library.section == .settings)
                #expect(model.shortcutFilters.search == "reload", "one thing at a time")
                #expect(model.page == .shortcuts)
                browser.escapeLibrary()
                #expect(model.shortcutFilters.search.isEmpty)
                #expect(browser.library.section == .settings)
                browser.escapeLibrary()
                #expect(browser.library.section == nil)
                #expect(!browser.tuning)
            }
        }

        @Test func thereIsOneSettingsAndItGoesToTheWindowThatAsked() {
            withBrowsers(2) { browsers in
                let first = browsers[0], second = browsers[1]
                first.openSettings(.appearance)
                second.openSettings(.privacy)
                #expect(second.library.section == .settings)
                #expect(second.tuning)
                #expect(first.library.section == nil, "it left the window it was in")
                #expect(!first.tuning)
                #expect(SettingsWindow.shared.browser === second)
                #expect(SettingsWindow.shared.model?.page == .privacy)
                // The other window's Library closing is not Settings closing.
                first.openLibrary(at: .history)
                first.closeLibrary()
                #expect(second.tuning)
                #expect(second.library.section == .settings)
            }
        }

        @Test func aPrivateWindowHasSettingsToo() {
            withBrowsers(private: true) { browsers in
                let browser = browsers[0]
                #expect(browser.libraryRail.contains(.settings))
                browser.tuning = true
                #expect(browser.library.section == .settings)
                #expect(Store.settings.string(forKey: LibraryState.key) == nil, "a private window leaves nothing behind")
            }
        }

        @Test func settingsIsNeverWhereTheLibraryLands() {
            withBrowsers { browsers in
                let browser = browsers[0]
                browser.openLibrary(at: .downloads)
                browser.tuning = true
                browser.tuning = false
                #expect(browser.library.last == .downloads)
                browser.openLibrary()
                #expect(browser.library.section == .downloads)
            }
        }

        @Test func aNarrowPanelTurnsTheListIntoAMenu() {
            #expect(LibrarySettings.pages == 196)
            // The panel as it opens in a window with room: 860 less the rail.
            #expect(LibrarySettings.wide(LibrarySection.settings.width - LibraryMetrics.rail))
            #expect(LibrarySettings.wide(627))
            #expect(!LibrarySettings.wide(626))
            // A window 700 wide leaves the panel 540, and Settings 436.
            let panel = LibraryMetrics.width(for: .settings, in: 700)
            #expect(!LibrarySettings.wide(panel - LibraryMetrics.rail))
        }

        @Test func thePagesSwitchIsHiddenWhereItHasNothingToTurnOff() throws {
            try withBrowsers { browsers in
                let browser = browsers[0]
                browser.openSettings(.spaces)
                let model = try #require(SettingsWindow.shared.model)
                #expect(model.sheet == .spaces)
                #expect(LibrarySettings.master(.spaces, model, browser.prefs)?.title == "Spaces")
                model.open(space: SpacePlace.new)
                #expect(LibrarySettings.master(.spaces, model, browser.prefs) == nil)
                model.go(.general)
                #expect(LibrarySettings.master(.general, model, browser.prefs) == nil)
                #expect(!LibrarySettings.ownTools(model))
                model.go(.shortcuts)
                #expect(LibrarySettings.ownTools(model))
                #expect(LibrarySettings.master(.spaces, model, nil) == nil)
            }
        }
    }
}
