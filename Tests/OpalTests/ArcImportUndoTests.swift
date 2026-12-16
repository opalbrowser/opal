import Foundation
import Testing
@testable import Opal

// D3: the import's report, and Undo Import. A whole import from a made-up
// Arc folder (ArcImportFixture: two spaces, pins, a folder, three link
// rules, a dozen archived tabs), into a test's world: what the report
// counts, that a second import adds nothing, and that Undo Import takes
// out only what the import added and you have not changed since.
//
// The scenarios follow Kaizu's Undo of its Arc import (exactly this
// import's items; a space only when it is unused and unchanged); the code
// and the tests are this repo's own.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct ArcImportUndoTests {
    typealias Fixture = ArcImportFixture

    @MainActor
    struct World {
        let browser: Browser
        let source: Chromium.Source
        let tag: String
        let ledger: ImportLedger
        let archive: TabArchive

        @discardableResult
        func bringIn() -> ImportBatch {
            let places = (try? TabImport.places(in: source)) ?? []
            return TabBringer.run(places, withOpen: true, asSpaces: true, from: source, into: browser,
                                  ledger: ledger, archive: archive, offer: false)
        }

        func undo() throws -> ImportUndone {
            let batch = try #require(ledger.undoable)
            let done = browser.undoImport(batch, archive: archive)
            ledger.took(back: batch, said: done.words)
            return done
        }

        func space(_ name: String) -> Space? { browser.spaces.first { $0.name == "\(name) \(tag)" } }
        var routes: [LinkRoute] { LinkRoutes.shared.routes.filter { $0.site.contains(tag) } }
        func row(_ id: UUID) -> Session.Shape { Session.read(space: id, window: browser.windowID) }
        func keys(_ id: UUID) -> Set<String> { ArcImportSpaceTests.shown(browser, id) }
        func page(_ path: String) -> String { TabImport.key(URL(string: "https://\(tag)-\(path)")!) }
    }

    /// A browser with spaces on, a made-up Arc beside it, and an archive,
    /// a ledger and rules that are put back as they were.
    private func world(_ body: (World) throws -> Void) throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        let tag = "u\(UUID().uuidString.prefix(6).lowercased())"
        let previous = Spaces.read()
        let pins = Session.read(space: Space.pinsID)
        let fixture = try Fixture.write(tag: tag)
        let browser = Browser()
        let spacesWere = browser.prefs.usesSpaces
        defer {
            for route in LinkRoutes.shared.routes where route.site.contains(tag) { LinkRoutes.shared.remove(route.site) }
            for space in browser.spaces where space.origin?.hasPrefix("Arc:\(tag)") == true || space.name.hasSuffix(tag) { Session.erase(space: space.id) }
            browser.prefs.usesSpaces = spacesWere
            Spaces.write(previous)
            Session.write(now: true, space: Space.pinsID, pins)
            try? FileManager.default.removeItem(at: fixture.folder)
        }
        try body(World(browser: browser, source: fixture.source, tag: tag,
                       ledger: ImportLedger(persist: false), archive: TabArchive(persist: false)))
    }

    // MARK: - the report

    /// What one import of the fixture says it found and did.
    @Test func theReportCountsEveryKind() throws {
        try world { world in
            let batch = world.bringIn()
            let report = batch.report
            #expect(report[.spaces].found == 2)
            #expect(report[.spaces].added == 2)
            #expect(report[.pins].found == 2)
            #expect(report[.pins].added == 2)
            #expect(report[.tabs].found == 6)
            #expect(report[.tabs].added == 6)
            #expect(report[.folders].found == 1)
            #expect(report[.folders].added == 1)
            #expect(report[.rules].found == 3)
            #expect(report[.rules].added == 2)
            #expect(report[.rules].skipped == [.init(what: "peek.\(world.tag).test", reason: "It opens Little Arc, and a rule here names a space", count: 1)])
            #expect(report[.archived].found == 12)
            #expect(report[.archived].added == 8)
            #expect(report[.archived].skipped == [.init(what: nil, reason: "Not a web page", count: 1), .init(what: nil, reason: "Older than 30 days", count: 3)])
            #expect(report[.archived].counts == "12 found · 8 added · 4 skipped")
            #expect(report.summary == "2 spaces, 2 pins, 1 folder, 6 tabs, 2 link rules, 8 archived tabs")
            #expect(report.notes.count == 1)
            // And it is what is there.
            let alpha = try #require(world.space("Alpha")), beta = try #require(world.space("Beta"))
            #expect(world.keys(alpha.id).isSuperset(of: [world.page("alpha.test/one"), world.page("alpha.test/three"), world.page("mail.test/inbox")]))
            #expect(world.keys(beta.id).isSuperset(of: [world.page("beta.test/one"), world.page("beta.test/two")]))
            #expect(Set(world.routes.map(\.site)) == ["*meet.\(world.tag).test*", "\(world.tag).test/standup"])
            #expect(world.routes.first { $0.site.hasPrefix("*meet") }?.space == alpha.id)
            #expect(world.routes.allSatisfy { $0.opensInMain == true })
            #expect(world.archive.entries.count == 8)
            #expect(Set(world.archive.entries.compactMap(\.space)) == [alpha.id, beta.id])
            // Every one of them is tagged with the run.
            #expect(batch.spaces.map(\.id) == [alpha.id, beta.id])
            #expect(batch.tabs.count == 8)
            #expect(batch.routes.count == 2)
            #expect(batch.archived.count == 8)
            #expect(world.ledger.undoable?.id == batch.id)
            #expect(world.ledger.last?.id == batch.id)
        }
    }

    /// The same Arc brought again: nothing added, of any kind, and the
    /// first import is still the one Undo Import takes back.
    @Test func bringingAgainAddsNothing() throws {
        try world { world in
            let first = world.bringIn()
            let spaces = world.browser.spaces.count
            let again = world.bringIn()
            #expect(again.report.addedCount == 0)
            #expect(again.report.summary == "Nothing new")
            #expect(again.report[.spaces].present == 2)
            #expect(again.report[.pins].present == 2)
            #expect(again.report[.tabs].present == 6)
            #expect(again.report[.rules].present == 2)
            #expect(again.report[.archived].present == 8)
            #expect(!again.undoable)
            #expect(world.browser.spaces.count == spaces)
            #expect(world.routes.count == 2)
            #expect(world.archive.entries.count == 8)
            #expect(world.ledger.last?.id == again.id)
            #expect(world.ledger.undoable?.id == first.id)
            // An archived tab opened again here does not come back either.
            let one = try #require(world.archive.entries.first)
            world.archive.remove(ids: [one.id])
            let third = world.bringIn()
            #expect(third.report[.archived].added == 0)
            #expect(world.archive.entries.count == 7)
        }
    }

    // MARK: - undo

    /// Undo Import straight after: everything the import added is gone,
    /// and what was here before it is as it was.
    @Test func undoTakesBackWhatTheImportAdded() throws {
        try world { world in
            let browser = world.browser
            // Yours, from before: a space with a tab, a rule, an archived tab.
            let mine = Space(id: UUID(), name: "Mine \(world.tag)", icon: "", ownSignIns: false)
            browser.spaces.append(mine)
            let own = Session.Entry(url: "https://\(world.tag)-mine.test/kept", title: "Mine", pin: nil, name: nil, seen: nil)
            Session.write(now: true, space: mine.id, window: browser.windowID, Session.Shape(tabs: [own], front: 0))
            LinkRoutes.shared.set("mine.\(world.tag).test", to: mine.id)
            let old = ArchivedTab(id: UUID(), url: URL(string: "https://\(world.tag)-mine.test/archived")!, title: "Mine", at: Date(), reason: .closed, space: mine.id, spaceName: mine.name)
            world.archive.add(old)
            let before = browser.spaces.count

            world.bringIn()
            #expect(browser.spaces.count == before + 2)
            // Unrelated edits since: a tab, a rule and an archived tab of yours.
            var row = world.row(mine.id)
            row.tabs.append(Session.Entry(url: "https://\(world.tag)-mine.test/later", title: "Later", pin: nil, name: nil, seen: nil))
            Session.write(now: true, space: mine.id, window: browser.windowID, row)
            LinkRoutes.shared.set("later.\(world.tag).test", to: mine.id)
            let later = ArchivedTab(id: UUID(), url: URL(string: "https://\(world.tag)-mine.test/closed-later")!, title: "Later", at: Date(), reason: .auto, space: mine.id, spaceName: mine.name)
            world.archive.add(later)

            let done = try world.undo()
            #expect(done.spaces == 2)
            #expect(done.tabs == 8)
            #expect(done.rules == 2)
            #expect(done.archived == 8)
            #expect(done.tabsKept == 0)
            #expect(done.spacesKept.isEmpty)
            #expect(done.words == "Removed 2 spaces, 8 tabs, 2 link rules and 8 archived tabs")
            // The import's are gone.
            #expect(world.space("Alpha") == nil)
            #expect(world.space("Beta") == nil)
            #expect(browser.spaces.count == before)
            #expect(!browser.spaces.contains { $0.origin?.hasPrefix("Arc:\(world.tag)") == true })
            // Yours are all here.
            #expect(world.row(mine.id).tabs.map(\.url) == ["https://\(world.tag)-mine.test/kept", "https://\(world.tag)-mine.test/later"])
            #expect(Set(world.routes.map(\.site)) == ["mine.\(world.tag).test", "later.\(world.tag).test"])
            #expect(Set(world.archive.entries.map(\.id)) == [old.id, later.id])
            // Nothing left to undo, and it may all come again.
            #expect(world.ledger.undoable == nil)
            #expect(world.ledger.undone == done.words)
            let again = world.bringIn()
            #expect(again.report[.spaces].added == 2)
            #expect(again.report[.archived].added == 8)
            #expect(again.report[.rules].added == 2)
        }
    }

    /// Changed since, it is yours: a tab renamed, one moved out of its
    /// folder, one browsed on, a rule sent elsewhere all stay, and so does
    /// the space they are in.
    @Test func undoLeavesWhatYouChanged() throws {
        try world { world in
            let browser = world.browser
            world.bringIn()
            let alpha = try #require(world.space("Alpha")), beta = try #require(world.space("Beta"))
            var row = world.row(alpha.id)
            let renamed = try #require(row.tabs.firstIndex { $0.url.hasSuffix("alpha.test/one") })
            row.tabs[renamed].name = "My own name"
            let moved = try #require(row.tabs.firstIndex { $0.url.hasSuffix("alpha.test/three") })
            #expect(row.tabs[moved].folderName == "Reading")
            row.tabs[moved].folder = nil
            row.tabs[moved].folderName = nil
            row.tabs[moved].folderPath = nil
            Session.write(now: true, space: alpha.id, window: browser.windowID, row)
            // The rule to Alpha now opens Beta.
            LinkRoutes.shared.set("*meet.\(world.tag).test*", to: beta.id)

            let done = try world.undo()
            // Alpha stays, with the two you changed; the rest of it went.
            let left = world.row(alpha.id).tabs
            #expect(Set(left.map(\.url)) == ["https://\(world.tag)-alpha.test/one", "https://\(world.tag)-alpha.test/three"])
            #expect(left.first { $0.url.hasSuffix("/one") }?.name == "My own name")
            #expect(world.space("Alpha") != nil)
            // Beta stays too: a rule of yours opens it.
            #expect(world.space("Beta") != nil)
            #expect(world.row(beta.id).tabs.isEmpty)
            #expect(done.spacesKept.sorted() == [alpha.name, beta.name].sorted())
            #expect(done.spaces == 0)
            #expect(done.tabsKept == 2)
            #expect(done.tabs == 6)
            #expect(world.routes.map(\.site) == ["*meet.\(world.tag).test*"])
            #expect(done.rules == 1)
            #expect(done.rulesKept == 1)
            #expect(done.words == "Removed 6 tabs, 1 link rule and 8 archived tabs. Kept 2 spaces, 2 tabs and 1 link rule you have changed or used")
        }
    }

    /// A space the import made that you have used since is never removed:
    /// one you opened a tab in keeps that tab, one you renamed keeps its
    /// name, though the import's own tabs leave both.
    @Test func undoNeverDeletesASpaceYouHaveUsed() throws {
        try world { world in
            let browser = world.browser
            world.bringIn()
            let alpha = try #require(world.space("Alpha")), beta = try #require(world.space("Beta"))
            // A tab of your own in Alpha.
            var row = world.row(alpha.id)
            row.tabs.append(Session.Entry(url: "https://\(world.tag)-mine.test/new", title: "New", pin: nil, name: nil, seen: nil))
            Session.write(now: true, space: alpha.id, window: browser.windowID, row)
            // Beta renamed.
            browser.renameSpace(beta.id, to: "Renamed \(world.tag)")

            let done = try world.undo()
            #expect(done.spaces == 0)
            #expect(done.tabs == 8)
            #expect(browser.spaces.contains { $0.id == alpha.id })
            #expect(browser.spaces.contains { $0.id == beta.id })
            #expect(world.row(alpha.id).tabs.map(\.url) == ["https://\(world.tag)-mine.test/new"])
            #expect(world.row(beta.id).tabs.isEmpty)
            #expect(browser.spaces.first { $0.id == beta.id }?.name == "Renamed \(world.tag)")
            #expect(Set(done.spacesKept) == [alpha.name, "Renamed \(world.tag)"])
            // An archived tab of your own from Alpha would keep it too:
            // the import's own went, so none points at it now.
            #expect(!world.archive.entries.contains { $0.space == alpha.id })
        }
    }

    /// A space of yours that took the import's tabs, by its name, is never
    /// removed, and keeps what was in it.
    @Test func undoNeverDeletesASpaceThatWasHereBefore() throws {
        try world { world in
            let browser = world.browser
            let mine = Space(id: UUID(), name: "Alpha \(world.tag)", icon: "", ownSignIns: false)
            browser.spaces.append(mine)
            let own = Session.Entry(url: "https://\(world.tag)-mine.test/kept", title: "Mine", pin: nil, name: nil, seen: nil)
            Session.write(now: true, space: mine.id, window: browser.windowID, Session.Shape(tabs: [own], front: 0))
            let batch = world.bringIn()
            #expect(batch.report[.spaces].added == 1)
            #expect(batch.report[.spaces].present == 1)
            #expect(world.row(mine.id).tabs.count > 1)

            let done = try world.undo()
            #expect(done.spaces == 1)
            #expect(browser.spaces.contains { $0.id == mine.id })
            #expect(world.row(mine.id).tabs.map(\.url) == [own.url])
            #expect(world.space("Beta") == nil)
        }
    }

    /// Tabs laid into the row on screen are taken out of it without a
    /// word kept of them, and the tab in front stays whatever it is.
    @Test func undoTakesTabsOutOfTheRowOnScreen() throws {
        try world { world in
            let browser = world.browser
            let places = try TabImport.places(in: world.source)
            let alpha = try #require(places.first { $0.name == "Alpha \(world.tag)" })
            let before = browser.tabs.map(\.id)
            let run = ImportRun(from: "Arc", window: browser.windowID)
            // One place alone goes into the row on screen.
            browser.bring([alpha], withOpen: true, asSpaces: false, signIns: false, from: world.source, run: run)
            world.ledger.keep(run.batch)
            #expect(run.batch.spaces.isEmpty)
            #expect(run.report[.spaces].present == 1)
            let laid = browser.tabs.filter { !before.contains($0.id) }
            #expect(laid.filter { $0.everywhere == nil }.count == (browser.showsShared(browser.spaceID) ? 4 : 6))
            // One of them in front.
            let front = try #require(laid.last { $0.everywhere == nil })
            browser.activeID = front.id

            let done = try world.undo()
            #expect(done.tabs == run.batch.tabs.count - 1)
            #expect(done.tabsKept == 1)
            #expect(browser.tabs.filter { !before.contains($0.id) && $0.everywhere == nil }.map(\.id) == [front.id])
            #expect(before.allSatisfy { id in browser.tabs.contains { $0.id == id } })
            // Taken back, not closed: the Archive has no word of them.
            #expect(!TabArchive.shared.entries.contains { $0.url.absoluteString.contains(world.tag) })
            #expect(browser.spaces.contains { $0.id == browser.spaceID })
        }
    }

    // MARK: - the rule, by itself

    @Test func aTabIsTheImportsWhileItLooksAsItWasLaid() {
        let space = UUID()
        let added = ImportBatch.AddedTab(space: space, key: "example.com/a", name: nil, folder: ["Reading"], standing: .kept)
        let look = ImportedLook(key: "example.com/a", name: nil, folder: ["Reading"], standing: .kept)
        #expect(look.matches(added))
        #expect(look.added(in: space) == added)
        var other = look
        other.name = "Mine"
        #expect(!other.matches(added))
        other = look
        other.folder = []
        #expect(!other.matches(added))
        other = look
        other.folder = ["Work", "Reading"]
        #expect(!other.matches(added))
        other = look
        other.standing = .pin
        #expect(!other.matches(added))
        other = look
        other.key = "example.com/b"
        #expect(!other.matches(added))
        other.key = nil
        #expect(!other.matches(added))
    }

    /// One tab goes for each page brought: a second tab of yours at the
    /// same page stays, and the one in front is spared.
    @Test func oneTabGoesForEachPageBrought() {
        let space = UUID()
        func added(_ key: String) -> ImportBatch.AddedTab { .init(space: space, key: key, standing: .open) }
        func look(_ key: String) -> ImportedLook { .init(key: key, name: nil, folder: [], standing: .open) }
        let row = ["a", "b", "a", "c"]
        #expect(Browser.importedPlaces(in: row, of: [added("a"), added("c")], look: look) == [0, 3])
        #expect(Browser.importedPlaces(in: row, of: [added("a"), added("a")], look: look) == [0, 2])
        #expect(Browser.importedPlaces(in: row, of: [added("z")], look: look).isEmpty)
        #expect(Browser.importedPlaces(in: row, of: [added("a"), added("b")], look: look, sparing: { $0 == "b" }) == [0])
    }

    /// A row's file without some of its lines: the tab in front and the
    /// pairs still name the same tabs.
    @Test func aRowsFileIsCutWithoutLosingItsPlace() {
        func entry(_ n: Int) -> Session.Entry { .init(url: "https://example.com/\(n)", title: "\(n)", pin: nil, name: nil, seen: nil) }
        let shape = Session.Shape(tabs: (0..<6).map(entry), active: 4, pairs: [.init(first: 0, second: 1, share: 0.5), .init(first: 4, second: 5, share: 0.4)])
        let cut = Browser.cutting([1, 2], from: shape)
        #expect(cut.tabs.map(\.title) == ["0", "3", "4", "5"])
        #expect(cut.front == 2)
        #expect(cut.pairs?.count == 1)
        #expect(cut.pairs?.first?.first == 2)
        #expect(cut.pairs?.first?.second == 3)
        // The one in front gone: none in front, never another by accident.
        let lost = Browser.cutting([4], from: shape)
        #expect(lost.front == nil)
        #expect(lost.pairs?.count == 1)
    }

    // MARK: - the ledger

    /// A run that added nothing leaves the earlier one to undo; a run
    /// taken back lets its archived tabs come again.
    @Test func theLedgerKeepsWhatCanBeTakenBack() {
        let ledger = ImportLedger(persist: false)
        var first = ImportBatch(source: "Arc")
        first.archived = [UUID()]
        first.arcArchive = ["arc-1"]
        ledger.keep(first)
        let empty = ImportBatch(source: "Arc")
        ledger.keep(empty)
        #expect(ledger.last?.id == empty.id)
        #expect(ledger.undoable?.id == first.id)
        #expect(ledger.arcArchived == ["arc-1"])
        ledger.took(back: first, said: "Removed 1 archived tab")
        #expect(ledger.undoable == nil)
        #expect(ledger.last == nil)
        #expect(ledger.undone == "Removed 1 archived tab")
        #expect(ledger.arcArchived.isEmpty)
    }

    /// The ledger is a file of its own, read back as it was written.
    @Test func theLedgerIsReadBackFromItsFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("opal-imports-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var batch = ImportBatch(source: "Arc")
        batch.routes = [LinkRoute(site: "*example.com*", space: UUID(), opensInMain: true)]
        batch.report.skip(.rules, "It opens Little Arc, and a rule here names a space", what: "peek.example.com")
        ImportLedger(file: file).keep(batch)
        let read = ImportLedger(file: file)
        #expect(read.undoable?.id == batch.id)
        #expect(read.undoable?.routes == batch.routes)
        #expect(read.last?.report.plain.contains("peek.example.com") == true)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func theReportSaysItselfInWords() {
        var report = ImportReport()
        report[.tabs] = .init(kind: .tabs, found: 12, added: 9, present: 2)
        report.skip(.tabs, "Brought before and closed here since")
        report[.history] = .init(kind: .history, found: 400, how: "merged with what was here")
        report[.spaces] = .init(kind: .spaces, found: 2, added: 2)
        report.skip(.archived, "Older than 30 days", count: 3)
        report.skip(.archived, "Older than 30 days", count: 2)
        #expect(report[.tabs].counts == "12 found · 9 added · 2 already here · 1 skipped")
        #expect(report[.history].counts == "400 found, merged with what was here")
        #expect(report[.archived].skipped == [.init(what: nil, reason: "Older than 30 days", count: 5)])
        #expect(report.shown.map(\.kind) == [.spaces, .tabs, .archived, .history])
        #expect(report.summary == "2 spaces, 9 tabs")
        #expect(report.brief == "2 spaces, 9 tabs")
        var long = report
        long[.rules] = .init(kind: .rules, found: 3, added: 2)
        #expect(long.summary == "2 spaces, 9 tabs, 2 link rules")
        #expect(long.brief == "2 spaces, 9 tabs and more")
        #expect(report.addedCount == 11)
        #expect(ImportReport().summary == "Nothing new")
        var undone = ImportUndone()
        #expect(undone.words == "Nothing of the import was left to remove")
        undone.tabs = 1
        #expect(undone.words == "Removed 1 tab")
    }
}
