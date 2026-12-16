import AppKit
import Foundation
import Testing
@testable import Opal

// The window's side of the Library's Spaces (LibrarySpaces.swift): a card
// for every space, in the spaces' order, each with its own rows, the one on
// screen from the window's tabs, a parked one from its parked row, one not
// opened since launch from its file with no tab made for it; a click going
// to the space, or to the tab clicked, and putting the Library away; a tab
// of the space on screen let go on another card moving there. What a card's
// lines are made of is LibrarySpacesModelTests'.
@Suite(.serialized, .spacesListAlone)
@MainActor
struct LibrarySpacesTests {
    /// A window in Personal with a pin, a kept tab, a kept tab in the folder
    /// Trip and two of today's; Work and Travel beside it, in that order.
    @MainActor private final class World {
        let window = UUID()
        let browser: Browser
        let work: UUID
        let travel: UUID
        let tabs: [Tab]
        let trip = Nest(name: "Trip")
        private let spaces = Store.settings.object(forKey: "spaces")
        private let pins = Store.settings.object(forKey: SharedPins.key)
        private let section = Store.settings.object(forKey: LibraryState.key)
        private let list = try? Data(contentsOf: Store.file("spaces.json"))

        init() {
            _ = NSApplication.shared
            Store.settings.set(false, forKey: SharedPins.key)
            Spaces.write([Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)])
            browser = Browser(windowID: window)
            browser.prefs.usesSpaces = true
            let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: false)
            let travel = Space(id: UUID(), name: "Travel", icon: "airplane", ownSignIns: false)
            browser.spaces += [work, travel]
            Spaces.write(browser.spaces)
            self.work = work.id
            self.travel = travel.id
            let titles = ["Mail", "Linear", "Flights", "GRDB", "Sparkle"]
            var made: [Tab] = []
            for title in titles {
                let tab = Tab()
                tab.restore(url: URL(string: "https://library-spaces.test/\(title.lowercased())")!, title: title)
                browser.prepare(tab)
                made.append(tab)
            }
            made[0].pin = "M"
            made[1].kept = true
            made[2].kept = true
            made[2].nest = trip
            tabs = made
            browser.lay(made)
            browser.activeID = made[3].id
        }

        func page(_ title: String) -> Tab {
            let tab = Tab()
            tab.restore(url: URL(string: "https://library-spaces.test/\(title.lowercased())")!, title: title)
            browser.prepare(tab)
            return tab
        }

        func close() {
            browser.closeLibrary()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            Store.settings.set(spaces, forKey: "spaces")
            Store.settings.set(pins, forKey: SharedPins.key)
            Store.settings.set(section, forKey: LibraryState.key)
            if let list { try? list.write(to: Store.file("spaces.json"), options: .atomic) }
            else { try? FileManager.default.removeItem(at: Store.file("spaces.json")) }
            _ = Spaces.read()
            for id in [work, travel] {
                Spaces.pageCounts[id] = nil
                try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString)-\(id.uuidString).json"))
            }
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
            Store.settings.removeObject(forKey: "window.\(window.uuidString).space")
        }
    }

    /// A card's lines as the tests say them: a tab's title, a step in for
    /// each folder it is in; "[Name]" a folder.
    private func said(_ rows: [LibrarySpaceRow]) -> [String] {
        rows.map { String(repeating: "  ", count: $0.depth) + ($0.kind == .folder ? "[\($0.title)]" : $0.title) }
    }

    // MARK: - the cards

    @Test func everySpaceIsACardInTheSpacesOrderWithItsOwnRows() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        // Work opened since launch and parked; Travel only ever in its file.
        let old = world.page("Old")
        browser.parked[world.work] = Parked(tabs: [old], active: old.id)
        let lisbon = UUID().uuidString
        Session.write(now: true, space: world.travel, window: world.window, Session.Shape(tabs: [
            Session.Entry(url: "https://library-spaces.test/lisbon", title: "Lisbon", kept: true, id: lisbon),
            Session.Entry(url: "https://library-spaces.test/tram", title: "Tram 28", id: UUID().uuidString),
        ], front: 1))

        let cards = browser.librarySpaceCards()
        #expect(cards.map(\.space.name) == ["Personal", "Work", "Travel"])
        #expect(cards.map(\.source) == [.screen, .parked, .saved])
        #expect(cards.map(\.onScreen) == [true, false, false])
        #expect(said(cards[0].lists.pinned) == ["Mail", "Linear", "[Trip]", "  Flights"])
        #expect(said(cards[0].lists.tabs) == ["GRDB", "Sparkle"])
        #expect(cards[0].lists.pinned[0].id == world.tabs[0].id.uuidString)
        #expect(said(cards[1].lists.tabs) == ["Old"] && cards[1].lists.pinned.isEmpty)
        #expect(said(cards[2].lists.pinned) == ["Lisbon"])
        #expect(said(cards[2].lists.tabs) == ["Tram 28"])
        #expect(cards[2].lists.pinned[0].id == lisbon)

        // Reading is all it did: no row made for Travel, no page woken, the
        // window where it was.
        #expect(browser.parked[world.travel] == nil)
        #expect(browser.spaceID == Space.firstID)
        #expect((world.tabs + [old]).allSatisfy { $0.asleep && $0.builtPage == nil })
    }

    @Test func whatIsNoSpacesOwnIsNotOnItsCard() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        // One of the pins every space shares, and a tab that has been nowhere.
        let shared = world.page("Everywhere")
        shared.pin = "E"
        shared.everywhere = UUID()
        let blank = Tab()
        browser.prepare(blank)
        browser.lay([shared] + world.tabs + [blank])
        let card = try #require(browser.librarySpaceCards().first)
        #expect(said(card.lists.pinned) == ["Mail", "Linear", "[Trip]", "  Flights"])
        #expect(said(card.lists.tabs) == ["GRDB", "Sparkle"])
        #expect(card.lists.count == 5)
    }

    @Test func aSpaceWithNothingInItIsAnEmptyCard() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let cards = world.browser.librarySpaceCards()
        #expect(cards[1].lists.isEmpty && cards[2].lists.isEmpty)
        #expect(cards[1].source == .saved, "never opened, and no file yet")
    }

    @Test func withSpacesOffTheOneSpaceIsTheOnlyCard() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        browser.prefs.usesSpaces = false
        let cards = browser.librarySpaceCards()
        #expect(cards.map(\.space.name) == ["Personal"])
        #expect(cards[0].onScreen)
        #expect(said(cards[0].lists.tabs) == ["GRDB", "Sparkle"])
    }

    @Test func aSpaceWearsItsOwnColorAndAGrayOneNone() {
        #expect(LibrarySpaceTint.colored(Swatch.coral.color(dark: false, custom: .white)))
        #expect(LibrarySpaceTint.colored(Swatch.sky.color(dark: false, custom: .white)))
        #expect(!LibrarySpaceTint.colored(Swatch.gray.color(dark: false, custom: .white)))
        #expect(!LibrarySpaceTint.colored(Swatch.plain.color(dark: false, custom: .white)))
        #expect(!LibrarySpaceTint.colored(nil), "a space from before spaces had a color")
    }

    // MARK: - a click

    @Test func aClickOnACardGoesToItsSpaceAndPutsTheLibraryAway() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        browser.openLibrary(at: .spaces)
        #expect(browser.library.section == .spaces)
        browser.goFromLibrary(to: world.work)
        #expect(browser.spaceID == world.work)
        #expect(browser.library.section == nil)
        // And back: the row it left is parked, and is that card's now.
        browser.openLibrary(at: .spaces)
        let cards = browser.librarySpaceCards()
        #expect(cards.map(\.source) == [.parked, .screen, .saved])
        #expect(said(cards[0].lists.tabs) == ["GRDB", "Sparkle"])
    }

    @Test func aClickOnTheSpaceOnScreenOnlyPutsTheLibraryAway() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        browser.openLibrary(at: .spaces)
        browser.goFromLibrary(to: Space.firstID)
        #expect(browser.spaceID == Space.firstID)
        #expect(browser.activeID == world.tabs[3].id)
        #expect(browser.library.section == nil)
    }

    @Test func aClickOnATabBringsThatTabToTheFrontInItsSpace() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        // On screen: the tab picked, where the window is.
        browser.openLibrary(at: .spaces)
        browser.goFromLibrary(to: Space.firstID, tab: world.tabs[4].id.uuidString)
        #expect(browser.spaceID == Space.firstID && browser.activeID == world.tabs[4].id)
        #expect(browser.library.section == nil)

        // Parked: its space, and that tab rather than the one left in front.
        let a = world.page("A"), b = world.page("B")
        browser.parked[world.work] = Parked(tabs: [a, b], active: a.id)
        browser.openLibrary(at: .spaces)
        browser.goFromLibrary(to: world.work, tab: b.id.uuidString)
        #expect(browser.spaceID == world.work && browser.activeID == b.id)
        #expect(browser.library.section == nil)

        // From its file: the tab its row is made with.
        let tram = UUID()
        Session.write(now: true, space: world.travel, window: world.window, Session.Shape(tabs: [
            Session.Entry(url: "https://library-spaces.test/lisbon", title: "Lisbon", id: UUID().uuidString),
            Session.Entry(url: "https://library-spaces.test/tram", title: "Tram 28", id: tram.uuidString),
        ], front: 0))
        browser.openLibrary(at: .spaces)
        let row = try #require(browser.librarySpaceCards().last?.lists.tabs.last)
        #expect(row.title == "Tram 28")
        browser.goFromLibrary(to: world.travel, tab: row.id)
        #expect(browser.spaceID == world.travel)
        #expect(browser.active?.label == "Tram 28")

        // A folder's line, or a tab that has gone since: the space alone.
        browser.openLibrary(at: .spaces)
        browser.goFromLibrary(to: Space.firstID, tab: "folder-or-gone")
        #expect(browser.spaceID == Space.firstID && browser.library.section == nil)
    }

    // MARK: - a tab let go on another card

    @Test func aTabOfTheSpaceOnScreenLetGoOnAnotherCardMovesThere() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        browser.openLibrary(at: .spaces)
        let grdb = world.tabs[3]
        #expect(browser.moveFromLibrary(tab: grdb.id.uuidString, from: Space.firstID, to: world.work))
        #expect(!browser.tabs.contains { $0 === grdb })
        #expect(browser.parked[world.work]?.tabs.contains { $0 === grdb } == true)
        #expect(browser.spaceID == Space.firstID, "the window stays where it is")
        #expect(browser.library.section == .spaces, "and the Library stays out")
        let cards = browser.librarySpaceCards()
        #expect(said(cards[0].lists.tabs) == ["Sparkle"])
        #expect(said(cards[1].lists.tabs) == ["GRDB"])
        // Work's file says so too, which is what a relaunch reads.
        #expect(Session.read(space: world.work, window: world.window).tabs.map(\.title) == ["GRDB"])
    }

    @Test func nothingElseLetGoOnACardMoves() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        let old = world.page("Old")
        browser.parked[world.work] = Parked(tabs: [old], active: old.id)
        // A parked row's tab: the window moves only what is in its own row.
        #expect(!browser.moveFromLibrary(tab: old.id.uuidString, from: world.work, to: world.travel))
        #expect(!browser.moveFromLibrary(tab: old.id.uuidString, from: world.work, to: Space.firstID))
        #expect(browser.parked[world.work]?.tabs.count == 1)
        // Onto its own card, a folder's line, a space that is not there.
        #expect(!browser.moveFromLibrary(tab: world.tabs[3].id.uuidString, from: Space.firstID, to: Space.firstID))
        #expect(!browser.moveFromLibrary(tab: world.trip.id.uuidString, from: Space.firstID, to: world.work))
        #expect(!browser.moveFromLibrary(tab: world.tabs[3].id.uuidString, from: Space.firstID, to: UUID()))
        #expect(browser.tabs.count == 5)
    }

    // MARK: - the bench

    @Test func theBenchReadsTheCardsAndPressesWhatAClickDoes() throws {
        try #require(Store.testing)
        let world = World()
        defer { world.close() }
        let browser = world.browser
        browser.openLibrary(at: .spaces)
        let read = Bench.librarySpaces(browser)
        let cards = try #require(read["cards"] as? [[String: Any]])
        #expect(cards.map { $0["name"] as? String } == ["Personal", "Work", "Travel"])
        #expect(cards[0]["onScreen"] as? Bool == true)
        #expect(cards[0]["count"] as? Int == 5)
        #expect((cards[0]["pinned"] as? [[String: Any]])?.count == 4)

        // A tab moved, by its place among the card on screen's lines.
        #expect(Bench.libraryDo(browser, ["what": "spaces.move", "value": "5 Work"]) == nil)
        #expect(browser.parked[world.work]?.tabs.map(\.label) == ["Sparkle"])
        #expect(Bench.libraryDo(browser, ["what": "spaces.move", "value": "2 Work"]) != nil, "a folder's line moves nothing")
        #expect(Bench.libraryDo(browser, ["what": "spaces.move", "value": "0 Nowhere"]) != nil)

        // A tab's line pressed, then a card.
        #expect(Bench.libraryDo(browser, ["what": "spaces.tab", "value": "0 Work"]) == nil)
        #expect(browser.spaceID == world.work && browser.active?.label == "Sparkle")
        #expect(browser.library.section == nil)
        browser.openLibrary(at: .spaces)
        #expect(Bench.libraryDo(browser, ["what": "spaces.go", "value": "Personal"]) == nil)
        #expect(browser.spaceID == Space.firstID && browser.library.section == nil)
        #expect(Bench.libraryDo(browser, ["what": "spaces.go", "value": "Nowhere"]) != nil)
    }
}
