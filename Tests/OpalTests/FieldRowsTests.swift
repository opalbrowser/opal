import Foundation
import Testing
import WebKit
@testable import Opal

// How many rows the field lists (FieldRows): one number, six to twelve,
// eight unless changed. At eight the empty field and the typed list stand
// exactly as they did before there was a number to change.
@MainActor
struct FieldRowsTests {
    private let plenty: [FieldSection: Int] = [.recent: 12, .actions: 12, .frequent: 12]

    // MARK: the number

    @Test func theUsualEightChangesNothing() {
        #expect(FieldRows.usual == 8)
        // What FieldSectionsTests expects of the eight, fed from the number.
        let rows = FieldRows.usual
        let shares = FieldSections.shares(left: rows, have: plenty, order: FieldSection.allCases, off: [], rows: rows)
        #expect(shares == [.recent: 3, .actions: 2, .frequent: 3])
        let tight = FieldSections.shares(left: rows - 4, have: plenty, order: FieldSection.allCases, off: [], rows: rows)
        #expect(tight == [.recent: 3, .actions: 1, .frequent: 0])
        // A list with less than its share still leaves its rows empty.
        let few = FieldSections.shares(left: rows, have: [.recent: 1, .actions: 12, .frequent: 12],
                                       order: FieldSection.allCases, off: [], rows: rows)
        #expect(few == [.recent: 1, .actions: 2, .frequent: 3])
        let off = FieldSections.shares(left: rows, have: [.recent: 5, .actions: 12], order: FieldSection.allCases,
                                       off: [.frequent], rows: rows)
        #expect(off == [.recent: 5, .actions: 3])
        // Left unsaid, the number is the usual one.
        #expect(FieldSections.shares(left: rows, have: plenty, order: FieldSection.allCases, off: []) == shares)
        #expect(FieldRows.places(rows) == 5)
    }

    @Test func moreRowsGiveTheSectionsMoreRoom() {
        // Past the eight the room left goes down the list as it stands.
        let twelve = FieldSections.shares(left: 12, have: plenty, order: FieldSection.allCases, off: [], rows: 12)
        #expect(twelve == [.recent: 7, .actions: 2, .frequent: 3])
        let order: [FieldSection] = [.frequent, .actions, .recent, .reading, .now, .favorites]
        let nine = FieldSections.shares(left: 9, have: plenty, order: order, off: [], rows: 9)
        #expect(nine == [.recent: 3, .actions: 2, .frequent: 4])
        // A list that runs out leaves the rest to the next.
        let short = FieldSections.shares(left: 12, have: [.recent: 4, .actions: 12, .frequent: 12],
                                         order: FieldSection.allCases, off: [], rows: 12)
        #expect(short == [.recent: 4, .actions: 2, .frequent: 6])
        // Fewer than eight: the lists keep their order of claim, the last one squeezed.
        let six = FieldSections.shares(left: 6, have: plenty, order: FieldSection.allCases, off: [], rows: 6)
        #expect(six == [.recent: 3, .actions: 2, .frequent: 1])
    }

    @Test func aNumberOutOfRangeIsClamped() {
        #expect(FieldRows.clamped(3) == 6)
        #expect(FieldRows.clamped(40) == 12)
        #expect(FieldRows.clamped(6) == 6 && FieldRows.clamped(8) == 8 && FieldRows.clamped(12) == 12)
        #expect(FieldRows.range == 6...12)
    }

    @Test func typedPlacesAreThreeFewerThanTheRows() {
        #expect(FieldRows.places(8) == 5)
        #expect(FieldRows.places(6) == 3)
        #expect(FieldRows.places(12) == 9)
        // A number out of range is clamped first.
        #expect(FieldRows.places(2) == 3 && FieldRows.places(99) == 9)
    }

    // MARK: saved, and followed between Macs

    @Test func theSavedNumberIsReadClamped() {
        let suite = "app.opal.browser.test.rows-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(FieldRows.saved(in: defaults) == 8, "unset is the usual")
        defaults.set(10, forKey: FieldRows.key)
        #expect(FieldRows.saved(in: defaults) == 10)
        defaults.set(3, forKey: FieldRows.key)
        #expect(FieldRows.saved(in: defaults) == 6)
        defaults.set(40, forKey: FieldRows.key)
        #expect(FieldRows.saved(in: defaults) == 12)
        defaults.set("many", forKey: FieldRows.key)
        #expect(FieldRows.saved(in: defaults) == 8, "not a number is the usual")
    }

    @Test func theNumberFollowsBetweenMacs() {
        #expect(FieldRows.key == "field.rows")
        #expect(SyncShapes.syncs(FieldRows.key))
        let kept = Store.settings.object(forKey: FieldRows.key)
        defer { Store.settings.set(kept, forKey: FieldRows.key) }
        Store.settings.removeObject(forKey: FieldRows.key)
        let here = Preferences()
        #expect(here.fieldRows == 8)
        // Sync writes the store, then hands the live preferences a fresh read.
        Store.settings.set(11, forKey: FieldRows.key)
        here.adopt(Preferences())
        #expect(here.fieldRows == 11)
        #expect(FieldRows.shown == 11)
        // Changed here, it is saved for the field and for the other Mac.
        here.fieldRows = 9
        #expect(Store.settings.integer(forKey: FieldRows.key) == 9)
        #expect(FieldRows.shown == 9)
    }

    // MARK: Settings

    @Test func resultsShownIsInSettingsSearch() throws {
        let item = try #require(SettingsItem.all.first { $0.id == "field-rows" })
        #expect(item.page == .search, "Settings › Field")
        #expect(item.title == "Results shown")
        #expect(item.score("results shown") != nil)
        #expect(item.score("rows") != nil)
        #expect(item.score("how many") != nil)
        #expect(NativeActions.classification(item) == "read_write")
    }

    @Test func anAgentSetsTheNumberWithinItsRange() throws {
        let kept = Store.settings.object(forKey: FieldRows.key)
        defer { Store.settings.set(kept, forKey: FieldRows.key) }
        Store.settings.removeObject(forKey: FieldRows.key)
        let setting = try #require(NativeSetting.all.first { $0.id == "field-rows" })
        let prefs = Preferences()
        #expect(setting.read(prefs) == .number(8))
        try setting.write(prefs, .number(12))
        #expect(prefs.fieldRows == 12)
        #expect(FieldRows.shown == 12)
        #expect(setting.read(prefs) == .number(12))
        #expect(setting.saved == .number(12))
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .number(13)) }
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .number(5)) }
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .number(7.5)) }
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .number(.infinity)) }
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .string("many")) }
        #expect(prefs.fieldRows == 12, "a number refused changes nothing")
    }

    // MARK: the lists

    private func window() -> (Browser, () -> Void) {
        let id = UUID(), browser = Browser(windowID: id)
        let store = WKWebsiteDataStore.nonPersistent()
        let tabs = ["one", "two", "three", "four", "five"].enumerated().map { index, name in
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = store
            let tab = Tab(configuration: configuration)
            tab.restore(url: URL(string: "https://\(name).rows.test/")!, title: name)
            tab.touch(at: Date(timeIntervalSince1970: TimeInterval(index)))
            return tab
        }
        browser.history = History(["news", "code", "mail"].enumerated().map { index, name in
            Visit(url: "https://\(name).rows.test/", key: "\(name).rows.test", title: name, count: 40 - index, last: Date())
        })
        browser.lay(tabs)
        let noticing = Hints.shared.suggesting
        Hints.shared.suggesting = false
        return (browser, {
            Hints.shared.suggesting = noticing
            for tab in tabs { tab.close() }
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
        })
    }

    @Test func theEmptyFieldListsAsManyAsAsked() {
        let (browser, done) = window()
        defer { done() }
        let usual = browser.quietRows(rows: FieldRows.usual)
        #expect(usual.filter { $0.kind == .open }.count == 3, "Recent Tabs' usual three")
        #expect(usual.count <= 8)
        let more = browser.quietRows(rows: 12)
        #expect(more.filter { $0.kind == .open }.count == 5, "every tab there is, past the three")
        #expect(more.count == usual.count + 2)
        let fewer = browser.quietRows(rows: 6)
        #expect(fewer.count <= 6)
        #expect(fewer.filter { $0.kind == .open }.count == 3)
    }

    @Test func frequentRunsPastEightOnlyWhenAsked() {
        func history() -> History {
            History((0..<14).map { index in
                Visit(url: "https://site\(index).rows.test/", key: "site\(index).rows.test", title: "Site \(index)", count: 60 - index, last: Date())
            })
        }
        #expect(history().frequent(8).count == 8)
        #expect(history().frequent(12).count == 12)
        // The day's list is kept once: eight asked for first, twelve after,
        // and the eight are the first of the twelve.
        let both = history()
        let eight = both.frequent(8).map(\.key)
        #expect(eight.count == 8)
        #expect(both.frequent(12).count == 12)
        #expect(Array(both.frequent(12).map(\.key).prefix(8)) == eight)
        let space = UUID(), kept = History([])
        for index in 0..<14 {
            for _ in 0..<3 { kept.record(URL(string: "https://place\(index).rows.test/")!, title: "Place \(index)", space: space) }
        }
        #expect(kept.frequent(8, space: space).count == 8)
        #expect(kept.frequent(12, space: space).count == 12)
    }

    /// The box under the field is as tall as the rows asked for, so the
    /// ninth to twelfth are on screen and not under its foot; at the usual
    /// eight it is the height it always was. A short window still ends the
    /// card above its own foot.
    @Test func theBoxIsAsTallAsTheRowsAskedFor() {
        #expect(Omnibox.bodyHeight(rows: 8) == Omnibox.bodyHeight)
        #expect(Omnibox.bodyHeight(rows: 12) == Omnibox.bodyHeight + 4 * Omnibox.rowHeight)
        #expect(Omnibox.bodyHeight(rows: 6) == Omnibox.bodyHeight - 2 * Omnibox.rowHeight)
        #expect(Omnibox.bodyHeight(rows: 40) == Omnibox.bodyHeight(rows: 12))
        #expect(Omnibox.placeRoom(in: 1400, rows: 12) == Omnibox.bodyHeight(rows: 12))
        #expect(Omnibox.placeRoom(in: 1400, rows: 8) == Omnibox.bodyHeight)
        #expect(Omnibox.top(in: 1400, rows: 8) == Omnibox.top(in: 1400, rows: 12), "a tall window: the field stays where it was")
        #expect(Omnibox.placeRoom(in: 500, rows: 12) <= 500 - Omnibox.top(in: 500, rows: 12) - Omnibox.fieldHeight - 16)
    }
}
