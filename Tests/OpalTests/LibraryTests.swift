import AppKit
import Foundation
import Observation
import SwiftUI
import Testing
@testable import Opal

/// The Library's model (LibraryState.swift), apart from any window: its
/// sections, the rail a window offers, the panel's width, where it opens,
/// and each section's search. The pure half is adapted from the earlier Opal's
/// LibraryTests, the owner's sister browser.
@MainActor
@Suite(.serialized)
struct LibraryTests {
    /// A browser with no window, and the one setting the Library keeps put
    /// back as it was.
    private func withBrowser(private shy: Bool = false, _ body: (Browser) throws -> Void) rethrows {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: LibraryState.key)
        Store.settings.removeObject(forKey: LibraryState.key)
        let id = UUID()
        let browser = Browser(windowID: id, purpose: shy ? .privateOnly : .normal)
        defer {
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            if let saved { Store.settings.set(saved, forKey: LibraryState.key) }
            else { Store.settings.removeObject(forKey: LibraryState.key) }
        }
        try body(browser)
    }

    // MARK: - sections

    @Test func theRailIsInTheDesignsOrderWithSettingsUnderRouting() {
        #expect(LibrarySection.rail(private: false).map(\.title)
                == ["Archive", "History", "Downloads", "Media", "Spaces", "Routing", "Settings"])
        #expect(LibrarySection.archive.width == 860)
        #expect(LibrarySection.settings.width == 860)
        #expect(LibrarySection.spaces.width == 1180, "room for its cards side by side")
        #expect(LibraryMetrics.rail == 104)
        #expect(LibraryMetrics.well == 42)
    }

    @Test func aPrivateWindowLeavesOutWhatItNeverKeeps() {
        #expect(LibrarySection.rail(private: true) == [.history, .downloads, .media, .settings])
        withBrowser(private: true) { browser in
            #expect(browser.libraryRail == [.history, .downloads, .media, .settings])
            // Asked for a section it does not have, it opens where it can.
            browser.openLibrary(at: .archive)
            #expect(browser.library.section == .history)
            browser.openLibrary(at: .spaces)
            #expect(browser.library.section == .history)
            #expect(Store.settings.string(forKey: LibraryState.key) == nil, "a private window leaves nothing behind")
        }
        withBrowser { browser in
            #expect(browser.libraryRail == LibrarySection.allCases)
        }
    }

    @Test func eachSectionSaysWhatItIs() {
        #expect(LibrarySection.archive.subtitle == "Tabs you left alone or closed, kept for 30 days in the space they came from. Private tabs are never kept.")
        #expect(LibrarySection.history.subtitle == "Every page you visited in this profile.")
        #expect(LibrarySection.downloads.subtitle == "Files you downloaded. Drag one out to use it anywhere.")
        #expect(LibrarySection.media.subtitle == "Screenshots, images and videos from Downloads and Pictures. Media never leaves this Mac.")
        #expect(LibrarySection.spaces.subtitle == "Click a space to switch to it. Drag a tab out of the space you are in to move it to another.")
        #expect(LibrarySection.routing.subtitle == "Where links open. The closest match wins.")
        for section in LibrarySection.allCases where section.shown {
            #expect(!LibrarySectionView.empty(section, searching: false).title.isEmpty)
            #expect(LibrarySectionView.empty(section, searching: true).title == "No matches", "one empty state for every search")
        }
        let archive = LibrarySectionView.empty(.archive, searching: false)
        #expect(archive.title == "No archived tabs yet")
        #expect(archive.detail == "Tabs you close show up here for 30 days.")
    }

    // MARK: - the panel's width

    @Test func thePanelKeepsAGlimpseOfThePage() {
        // Room to spare: the section's own width.
        #expect(LibraryMetrics.width(for: .archive, in: 1440) == 860)
        #expect(LibraryMetrics.width(for: .spaces, in: 1440) == 1180)
        // The whole 240 of the page just fits, and one point short of it
        // the glimpse is the small window's 160.
        #expect(LibraryMetrics.width(for: .archive, in: 1100) == 860)
        #expect(LibraryMetrics.width(for: .archive, in: 1099) == 860)
        #expect(LibraryMetrics.width(for: .archive, in: 1000) == 840)
        #expect(LibraryMetrics.width(for: .spaces, in: 1420) == 1180)
        #expect(LibraryMetrics.width(for: .spaces, in: 1300) == 1140)
        // Never narrower than the rail, never wider than the window.
        #expect(LibraryMetrics.width(for: .archive, in: 200) == 104)
        #expect(LibraryMetrics.width(for: .archive, in: 80) == 80)
        #expect(LibraryMetrics.width(for: .archive, in: 0) == 0)
        for window in stride(from: CGFloat(300), through: 2400, by: 50) {
            for section in [LibrarySection.archive, .spaces] {
                let width = LibraryMetrics.width(for: section, in: window)
                #expect(width <= section.width)
                #expect(window - width >= 160, "\(section) in \(window)")
                if window >= section.width + 240 { #expect(width == section.width) }
            }
        }
    }

    @Test func thePagesRoomIsWhatThePanelTakesBeyondTheColumn() {
        withBrowser { browser in
            let sidebar = browser.prefs.sidebar, shut = browser.prefs.sideShut
            defer { browser.prefs.sidebar = sidebar; browser.prefs.sideShut = shut }
            browser.prefs.sidebar = true
            browser.prefs.sideShut = false
            browser.library.across = 1440
            let side = browser.sideShown
            #expect(side > 0)
            browser.openLibrary(at: .archive)
            // No window to slide in: the room is given at once.
            #expect(browser.library.room == 860 - side)
            browser.openLibrary(at: .spaces)
            #expect(browser.library.room == 1180 - side)
            // The column put away under it: the panel takes the whole of it.
            browser.prefs.sideShut = true
            browser.makeLibraryRoom(animated: false)
            #expect(browser.library.room == 1180)
            browser.closeLibrary()
            #expect(browser.library.room == 0)
            // The page's edge stands against the panel, a card or not.
            #expect(browser.libraryEdge(room: 860) == 860)
        }
    }

    /// The room the Library takes is taken from the room the developer
    /// tools' card measures beside the page, in the same pass: a card that
    /// no longer fits beside the page goes under it as the page is laid out,
    /// not a pass later, after a frame beside a page with no room left.
    @Test func theToolsCardGoesUnderThePageInThePassThatGivesTheRoom() {
        withBrowser { browser in
            let saved = Store.settings.object(forKey: "dev.side")
            defer {
                browser.devOpen = false
                if let saved { Store.settings.set(saved, forKey: "dev.side") } else { Store.settings.removeObject(forKey: "dev.side") }
            }
            browser.prefs.devSide = .right
            browser.devOpen = true
            browser.devRoomWidth = 1100
            #expect(browser.devSide == .right, "room enough beside the page")
            let room: CGFloat = 620
            let edge = browser.libraryEdge(room: room) - browser.libraryEdge(room: 0)
            browser.layLibraryRoom(room)
            #expect(browser.library.room == room)
            #expect(browser.devRoomWidth == 1100 - edge)
            #expect(browser.devSide == .bottom, "under the page in the same pass")
            browser.layLibraryRoom(0)
            #expect(browser.devRoomWidth == 1100)
            #expect(browser.devSide == .right, "and beside it again as the room comes back")
        }
    }

    /// The chat asked for puts the Library away, as the Library asked for
    /// puts the chat away: the two are never out together.
    @Test func theChatAskedForPutsTheLibraryAway() async throws {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: LibraryState.key)
        let browser = Browser(windowID: UUID())
        defer {
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            if let id = browser.windowID { try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json")) }
            if let saved { Store.settings.set(saved, forKey: LibraryState.key) } else { Store.settings.removeObject(forKey: LibraryState.key) }
        }
        browser.openLibrary(at: .history)
        #expect(browser.libraryOpen)
        browser.moveChat(open: true)
        #expect(!browser.libraryOpen, "the Library goes as the chat is asked for")
        #expect(browser.library.room == 0)
        _ = try await Loaded.until(2) { browser.chatOpen && !browser.chatMoving }
        #expect(browser.chatOpen)
        browser.openLibrary(at: .history)
        #expect(browser.libraryOpen)
        _ = try await Loaded.until(2) { !browser.chatOpen && !browser.chatMoving }
        #expect(!browser.chatOpen, "the chat goes as the Library is asked for")
        browser.closeLibrary()
    }

    // MARK: - where it opens

    @Test func itOpensWhereItWasLeftAndRemembersAcrossLaunches() {
        withBrowser { browser in
            #expect(!browser.libraryOpen)
            #expect(browser.library.last == .archive, "the first time, the Archive")
            browser.openLibrary()
            #expect(browser.library.section == .archive)
            browser.openLibrary(at: .downloads)
            #expect(browser.library.section == .downloads)
            #expect(Store.settings.string(forKey: LibraryState.key) == "downloads")
            browser.closeLibrary()
            #expect(!browser.libraryOpen)
            #expect(browser.library.last == .downloads)
            browser.toggleLibrary()
            #expect(browser.library.section == .downloads)
            browser.toggleLibrary()
            #expect(!browser.libraryOpen)
            // The next window, or the next launch, reads the same setting.
            #expect(LibraryState().last == .downloads)
            #expect(LibraryState().landing(private: false) == .downloads)
            // Something no section is named: the Archive.
            Store.settings.set("nowhere", forKey: LibraryState.key)
            #expect(LibraryState().last == .archive)
            Store.settings.set("settings", forKey: LibraryState.key)
            #expect(LibraryState().last == .archive, "Settings is a door, never where it opens")
        }
    }

    @Test func aPrivateWindowOpensAtASectionItHas() {
        withBrowser { _ in
            Store.settings.set("spaces", forKey: LibraryState.key)
            let state = LibraryState()
            #expect(state.last == .spaces)
            #expect(state.landing(private: false) == .spaces)
            #expect(state.landing(private: true) == .history)
        }
    }

    /// Settings on the rail shows Settings in the panel (LibrarySettingsTests),
    /// by way of `tuning`, so it is never one of the sections that list
    /// things, nor the one remembered.
    @Test func settingsIsADoorNotASection() {
        #expect(!LibrarySection.settings.shown)
        #expect(LibrarySection.allCases.filter(\.shown) == [.archive, .history, .downloads, .media, .spaces, .routing])
        #expect(LibrarySection.rail(private: false).last == .settings, "directly under Routing")
        #expect(!LibrarySection.settings.searches)
    }

    @Test func openingPutsAwayWhatWouldFightIt() {
        withBrowser { browser in
            let tab = Opal.Tab(bench: true)
            tab.restore(url: URL(string: "https://library.example.test/")!, title: "A page")
            browser.lay([tab])
            browser.activeID = tab.id
            browser.editing = true
            browser.beginTabEdit(tab)
            browser.tabDraft = "half a name"
            #expect(browser.editingTab == tab.id)
            browser.openLibrary(at: .history)
            #expect(!browser.editing, "the field over the page goes")
            #expect(browser.editingTab == nil, "and the name being typed into a tab")
            #expect(browser.tabDraft.isEmpty)
            #expect(browser.library.section == .history)
            #expect(browser.activeID == tab.id)
            #expect(browser.tabs.map(\.id) == [tab.id], "nothing is closed or opened for it")
        }
    }

    // MARK: - each section's search

    @Test func aSectionsSearchIsItsOwnAndIsKeptWhileClosed() {
        withBrowser { browser in
            let state = browser.library
            browser.openLibrary(at: .archive)
            state.query = "kerning"
            browser.openLibrary(at: .history)
            #expect(state.query == "", "the Archive's search doesn't follow you into History")
            state.query = "gemology"
            browser.closeLibrary()
            #expect(state.query == "", "nothing is open to search")
            #expect(state.queries[.archive] == "kerning")
            #expect(state.queries[.history] == "gemology")
            browser.openLibrary()
            #expect(state.section == .history)
            #expect(state.query == "gemology", "it opens as it was left")
        }
    }

    @Test func escapeClearsTheSearchFirstAndThenCloses() {
        withBrowser { browser in
            browser.openLibrary(at: .downloads)
            browser.library.query = "zip"
            browser.escapeLibrary()
            #expect(browser.libraryOpen)
            #expect(browser.library.query == "")
            browser.escapeLibrary()
            #expect(!browser.libraryOpen)
            // Nothing to do while it is away.
            browser.escapeLibrary()
            #expect(!browser.libraryOpen)
        }
    }

    // MARK: - the layout follows the state

    /// A stand-in for a body SwiftUI runs inside a setter: it reads, and
    /// takes its place in line for the next change, right where it is told
    /// of this one, before the property holds its new value.
    private final class InsideTheSetter: @unchecked Sendable {
        private let read: @MainActor () -> Void
        init(_ read: @escaping @MainActor () -> Void) { self.read = read }

        func run() {
            withObservationTracking {
                MainActor.assumeIsolated { read() }
            } onChange: { [self] in
                run()
            }
        }
    }

    /// Observation tells of a change before the property holds it, and
    /// SwiftUI sometimes runs a body right then, inside the setter: it
    /// reads the old value and waits for a change that already happened.
    /// The window stayed laid out for a Library that had gone. A body that
    /// reads through `drawn` is told once more, after the value is in.
    @Test func aBodyRunInsideTheChangeIsToldAgainOnceTheStateHoldsIt() {
        let state = LibraryState()
        var rooms: [CGFloat] = []
        var sections: [LibrarySection?] = []
        InsideTheSetter {
            let drawn = state.drawn
            rooms.append(drawn.room)
            sections.append(drawn.section)
        }.run()
        state.room = 632
        #expect(rooms.first == 0)
        #expect(rooms.last == 632, "the layout reads the room the Library was given: \(rooms)")
        state.section = .history
        #expect(sections.last == .history, "\(sections)")
        state.section = nil
        state.room = 0
        #expect(sections.last == .some(nil))
        #expect(rooms.last == 0, "and takes it back when the Library goes: \(rooms)")
        // Read past `drawn`, the same body is left with what was there
        // before: the fault this guards against.
        var stale: [CGFloat] = []
        InsideTheSetter { stale.append(state.room) }.run()
        state.room = 400
        #expect(stale.last == 0, "told only before the room held 400: \(stale)")
        // A search typed is read the same way.
        state.section = .archive
        var typed: [String] = []
        InsideTheSetter { typed.append(state.search(in: .archive)) }.run()
        state.query = "kerning"
        #expect(typed.last == "kerning", "\(typed)")
    }

    // MARK: - the rail's accent

    @Test func aSpaceWithNoColorTakesTheMacsAccent() {
        let gray = NSColor(srgbRed: 0.89, green: 0.89, blue: 0.9, alpha: 1)
        #expect(LibraryInk.accent(of: gray, dark: true) == Color(nsColor: .controlAccentColor))
        let coral = NSColor(srgbRed: 0xF2 / 255, green: 0x83 / 255, blue: 0x7C / 255, alpha: 1)
        #expect(LibraryInk.accent(of: coral, dark: true) == Color(nsColor: coral))
        #expect(LibraryInk.accent(of: coral, dark: false) != Color(nsColor: coral), "darker over a light panel")
    }
}
