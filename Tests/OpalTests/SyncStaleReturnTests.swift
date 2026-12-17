import Foundation
import Testing
import WebKit
import SyncKit
import struct SyncKit.Record
@testable import Opal

/// Register 2589 (feedback #2032): a Mac away for two weeks comes back and
/// its old pins must not undo what the other Mac did meanwhile. A is only a
/// journal; B is this test's Store (its spaces and session files), taking
/// the catch-up page by page as SyncCenter's delivery does: its rows told to
/// the journal first, the page merged, the page written into its files.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct SyncStaleReturnTests {
    init() { SyncShapes.register() }

    /// Each test's own B: the first space alone, its row and the shared
    /// pins' row empty, and what the test world held before put back byte
    /// for byte after. The first space's row is session.json, the session
    /// there always was, which `Session.erase` never removes; a test that
    /// only erased its spaces' rows left its pins there, and the next test
    /// took them for B's own (register 2589's card, retired from 0.46.34).
    @MainActor private final class World {
        static let first = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)
        private static var files: [URL] {
            ["spaces.json", "session.json", "session-\(Space.pinsID.uuidString).json"].map(Store.file)
        }
        private let kept: [URL: Data]
        private let settings: (spaces: Any?, every: Any?)

        init(sharedPins: Bool) {
            Session.settle()
            kept = Dictionary(uniqueKeysWithValues: World.files.compactMap { url in (try? Data(contentsOf: url)).map { (url, $0) } })
            settings = (Store.settings.object(forKey: "spaces"), Store.settings.object(forKey: SharedPins.key))
            Store.settings.set(true, forKey: "spaces")
            Store.settings.set(sharedPins, forKey: SharedPins.key)
            Spaces.write([World.first])
            Session.write(now: true, space: Space.firstID, .init(tabs: [], front: nil))
            Session.erase(space: Space.pinsID)
            Session.settle()
        }

        /// The rows of the spaces the test was given, then the files and
        /// settings as they were.
        func close() {
            Session.settle()
            for space in Spaces.read() where space.id != Space.firstID { Session.erase(space: space.id) }
            for url in World.files {
                if let data = kept[url] { try? data.write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
            }
            if let value = settings.spaces { Store.settings.set(value, forKey: "spaces") } else { Store.settings.removeObject(forKey: "spaces") }
            if let value = settings.every { Store.settings.set(value, forKey: SharedPins.key) } else { Store.settings.removeObject(forKey: SharedPins.key) }
        }
    }

    /// The server as sync-server keeps it: the latest of each record, a
    /// version per record and one sequence per account.
    final class Wire {
        var items: [Record.Key: (record: Record, version: Int64, seq: Int64)] = [:]
        var seq: Int64 = 0

        /// What a device has made and not sent, taken when its base is the
        /// server's version; the others come back as conflicts.
        func push(_ journal: Journal) throws -> [(record: Record, version: Int64)] {
            var taken: [(record: Record, version: Int64)] = [], conflicts: [(record: Record, version: Int64)] = []
            for (record, base) in journal.pending(limit: 100_000) {
                let have = items[record.key]
                if (have?.version ?? 0) == base {
                    seq += 1
                    items[record.key] = (record, base + 1, seq)
                    taken.append((record, base + 1))
                } else if let have {
                    conflicts.append((have.record, have.version))
                }
            }
            try journal.sent(taken)
            return conflicts
        }

        /// The catch-up after `cursor`, in pages of `page`, by sequence.
        func pages(after cursor: Int64, page: Int = 500) -> [[(record: Record, version: Int64)]] {
            let after = items.values.filter { $0.seq > cursor }.sorted { $0.seq < $1.seq }
            return stride(from: 0, to: after.count, by: page).map { at in
                after[at..<min(at + page, after.count)].map { ($0.record, $0.version) }
            }
        }
    }

    /// B's rows as SyncCenter reads them: each space's file, the first
    /// space's with the shared pins folded in while they head it.
    private func localRows() -> [UUID: Session.Shape] {
        SyncCenter.rows(Spaces.read().map(\.id), pinsShown: SharedPins.sentAsFirst)
    }

    private func orders(_ collection: String, in journal: Journal) -> [String: String] {
        Dictionary(journal.living(collection).compactMap { record in record["order"]?.string.map { (record.id, $0) } },
                   uniquingKeysWith: { a, _ in a })
    }

    /// A's files told to its journal, as A's flush does.
    private func tell(_ a: Journal, spaces: [Space], rows: [UUID: Session.Shape]) throws {
        try a.reconcile(SyncShapes.space, SyncShapes.spaces(spaces, orders: orders(SyncShapes.space, in: a)))
        let out = SyncShapes.rows(rows, orders: orders(SyncShapes.tab, in: a), device: "mac-a")
        try a.reconcile(SyncShapes.tab, out.tabs)
        try a.reconcile(SyncShapes.folder, out.folders)
        try a.reconcile(SyncShapes.pair, out.pairs)
    }

    /// B's line: what B's files say told to its journal before the hello,
    /// the catch-up page by page, then what B made goes up, its conflicts
    /// merged on B as the client's are (they come through the same delivery).
    private func comeBack(_ b: Journal, cursor: inout Int64, wire: Wire, center: SyncCenter) throws {
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        for page in wire.pages(after: cursor) {
            let changed = try SyncCenter.receive(page, into: b, localRows: localRows(), device: "mac-b")
            center.adopt(changed, from: b)
        }
        cursor = wire.seq
        for _ in 0..<4 {
            let conflicts = try wire.push(b)
            if conflicts.isEmpty { break }
            let changed = try SyncCenter.receive(conflicts, into: b, localRows: localRows(), device: "mac-b")
            center.adopt(changed, from: b)
        }
        // A save of B's rows after it all: nothing more of A's may go.
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        _ = try wire.push(b)
    }

    private func pins(_ journal: Journal) -> [String] {
        journal.living(SyncShapes.tab).filter { $0["pin"] != nil }
            .sorted { ($0["parent"]?.string ?? "", $0["order"]?.string ?? "", $0.id) < ($1["parent"]?.string ?? "", $1["order"]?.string ?? "", $1.id) }
            .compactMap { $0["url"]?.string }
    }

    private func scenario(shared: Bool) throws {
        #expect(Store.testing)
        let world = World(sharedPins: shared)
        defer { world.close() }
        let home = [World.first]
        let work = Space(id: UUID(), name: "Work", icon: "W", ownSignIns: false)
        let first = Space.firstID
        func pin(_ name: String, _ id: String) -> Session.Entry {
            .init(url: "https://\(name).stale.test/", title: name, pin: String(name.prefix(1)).uppercased(), id: id)
        }
        let ids = (0..<12).map { _ in UUID().uuidString }
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()

        // Both Macs have three pins in the first space.
        var aSpaces = home
        var aRows: [UUID: Session.Shape] = [first: .init(tabs: [pin("mail", ids[0]), pin("cal", ids[1]), pin("music", ids[2])], active: 0)]
        try tell(a, spaces: aSpaces, rows: aRows)
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        _ = try a.receive(wire.pages(after: 0).flatMap { $0 })
        var aCursor = wire.seq
        #expect(pins(b) == pins(a))
        #expect(localRows()[first]?.tabs.compactMap(\.id).filter { ids.contains($0) } == [ids[0], ids[1], ids[2]])

        // B goes away. Over two weeks A adds pins, moves them about and
        // takes one away, makes a space with pins of its own and renames it
        // later, and browses (history, so the catch-up runs to pages).
        aRows[first] = .init(tabs: [pin("cal", ids[1]), pin("mail", ids[0]), pin("docs", ids[3]), pin("figma", ids[4])], active: 0)
        try tell(a, spaces: aSpaces, rows: aRows)
        _ = try wire.push(a)
        aSpaces = home + [work]
        aRows[work.id] = .init(tabs: [pin("jira", ids[5]), pin("slack", ids[6])], active: 0)
        try tell(a, spaces: aSpaces, rows: aRows)
        _ = try wire.push(a)
        for n in 0..<700 {
            try a.change(.init(collection: SyncShapes.visit, id: "page-\(n).stale.test"),
                         ["url": .string("https://page-\(n).stale.test/"), "title": .string("Page \(n)"), "last": .number(Date().timeIntervalSince1970)])
        }
        _ = try wire.push(a)
        aRows[first] = .init(tabs: [pin("cal", ids[1]), pin("mail", ids[0]), pin("docs", ids[3]), pin("figma", ids[4]), pin("linear", ids[7])], active: 0)
        try tell(a, spaces: aSpaces, rows: aRows)
        _ = try wire.push(a)
        var renamed = work
        renamed.name = "Work and clients"
        aSpaces = home + [renamed]
        try tell(a, spaces: aSpaces, rows: aRows)
        _ = try wire.push(a)
        let want = pins(a)
        #expect(want.count == 7)

        // B, with its two-week-old files and journal, comes back.
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        _ = try a.receive(wire.pages(after: aCursor).flatMap { $0 })
        aCursor = wire.seq
        #expect(pins(a) == want, "A's pins after B came back")
        #expect(pins(b) == want, "B's pins after it came back")
        let shown = Set(Spaces.read().flatMap { SharedPins.syncRow($0.id, pinsShown: SharedPins.on).tabs.filter { $0.pin != nil }.map(\.url) })
        #expect(shown == Set(want), "B's files show A's pins")
    }

    /// The catch-up of two weeks runs for a while, and an idle Mac relaunches
    /// for the update it just downloaded (Updater.restartWhenAway): a page
    /// is in the journal, its rows not yet in the files. At the relaunch the
    /// files are older than the journal, and must not be taken for edits.
    @Test func aRelaunchBetweenThePageAndItsRowsKeepsTheOtherMacsPins() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let home = [World.first]
        let first = Space.firstID
        func pin(_ name: String, _ id: String) -> Session.Entry {
            .init(url: "https://\(name).stale.test/", title: name, pin: String(name.prefix(1)).uppercased(), id: id)
        }
        let ids = (0..<6).map { _ in UUID().uuidString }
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        try tell(a, spaces: home, rows: [first: .init(tabs: [pin("mail", ids[0]), pin("cal", ids[1])], active: 0)])
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        _ = try a.receive(wire.pages(after: 0).flatMap { $0 })
        let aCursor = wire.seq

        // Away: A sets up three more pins and moves one.
        try tell(a, spaces: home, rows: [first: .init(tabs: [pin("cal", ids[1]), pin("docs", ids[2]), pin("mail", ids[0]),
                                                                 pin("figma", ids[3]), pin("jira", ids[4])], active: 0)])
        _ = try wire.push(a)
        let want = pins(a)

        // Back: the page goes into the journal, and Opal quits before its rows
        // are written (no adopt).
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        for page in wire.pages(after: cursor) {
            _ = try SyncCenter.receive(page, into: b, localRows: localRows(), device: "mac-b")
        }
        // The relaunch: its files told to the journal before the hello, the
        // catch-up again from the cursor it had (it never moved), then up.
        // What the journal holds and the files never drew is drawn
        // (SyncCenter.drawUnshown, after begin's flush).
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        center.adopt([SyncShapes.tab, SyncShapes.folder, SyncShapes.pair].flatMap { b.unshown($0) }, from: b)
        for page in wire.pages(after: cursor) {
            let changed = try SyncCenter.receive(page, into: b, localRows: localRows(), device: "mac-b")
            center.adopt(changed, from: b)
        }
        cursor = wire.seq
        for _ in 0..<4 {
            let conflicts = try wire.push(b)
            if conflicts.isEmpty { break }
            center.adopt(try SyncCenter.receive(conflicts, into: b, localRows: localRows(), device: "mac-b"), from: b)
        }
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        _ = try wire.push(b)
        _ = try a.receive(wire.pages(after: aCursor).flatMap { $0 })
        #expect(pins(a) == want, "A's pins after B's relaunch")
        #expect(pins(b) == want, "B's pins after its relaunch")
        #expect(localRows()[first]?.tabs.filter { $0.pin != nil }.map(\.url) == want, "B's files show them after its relaunch")
    }

    /// A pin, a kept tab in a folder and two kept tabs sharing the window,
    /// as either Mac's files say them.
    private func named(_ ids: [String], folder: String, tab: String?, folderName: String, open: Bool, share: Double) -> [UUID: Session.Shape] {
        [Space.firstID: .init(tabs: [
            .init(url: "https://mail.stale.test/", title: "mail", pin: "M", name: tab, id: ids[0]),
            .init(url: "https://rome.stale.test/", title: "rome", kept: true, folder: folder, folderName: folderName, folderOpen: open, id: ids[1]),
            .init(url: "https://left.stale.test/", title: "left", kept: true, id: ids[2]),
            .init(url: "https://right.stale.test/", title: "right", kept: true, id: ids[3]),
        ], front: 0, pairs: [.init(first: 2, second: 3, share: share)])]
    }

    private func undrawn(_ journal: Journal) -> [Record] {
        [SyncShapes.tab, SyncShapes.folder, SyncShapes.pair].flatMap { journal.unshown($0) }
    }

    /// What the other Mac changed that isn't where a thing stands (a tab's
    /// name, a folder's name and whether it is open, how two tabs share the
    /// window) is in the journal when Opal quits before its rows are
    /// written. The relaunch draws it: the line brings the same records
    /// again unchanged, so nothing else would (the 0.10.0 audit's fourth
    /// finding).
    @Test func aRelaunchBetweenThePageAndItsRowsKeepsTheOtherMacsNames() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let home = [World.first]
        let first = Space.firstID
        let ids = (0..<4).map { _ in UUID().uuidString }
        let folder = UUID().uuidString
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        try tell(a, spaces: home, rows: named(ids, folder: folder, tab: nil, folderName: "Trips", open: true, share: 0.5))
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        #expect(Session.read(space: first).tabs.first { $0.id == ids[1] }?.folderName == "Trips")
        #expect(Session.read(space: first).pairs?.first?.share == 0.5)

        // A names the pin and the folder, shuts the folder and drags the divider.
        try tell(a, spaces: home, rows: named(ids, folder: folder, tab: "Inbox", folderName: "Travel", open: false, share: 0.3))
        _ = try wire.push(a)

        // The page goes into B's journal, and Opal quits before its rows
        // are written (no adopt).
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        for page in wire.pages(after: cursor) {
            _ = try SyncCenter.receive(page, into: b, localRows: localRows(), device: "mac-b")
        }
        // The relaunch: the files told to the journal, what they never drew
        // drawn, then the same page again from the cursor that never moved.
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        center.adopt(undrawn(b), from: b)
        for page in wire.pages(after: cursor) {
            center.adopt(try SyncCenter.receive(page, into: b, localRows: localRows(), device: "mac-b"), from: b)
        }
        let row = Session.read(space: first)
        #expect(row.tabs.first { $0.id == ids[0] }?.name == "Inbox", "the pin's name")
        #expect(row.tabs.first { $0.id == ids[1] }?.folderName == "Travel", "the folder's name")
        #expect(row.tabs.first { $0.id == ids[1] }?.folderOpen == false, "the folder shut")
        #expect(row.pairs?.first?.share == 0.3, "the pair's share")
        // Once the files say it, nothing is left to draw: no record is
        // drawn again at every launch.
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        #expect(undrawn(b).isEmpty, "nothing left undrawn")
    }

    /// A name given here before the relaunch is an edit, and stays: the
    /// other Mac's name for the same pin, in the journal and never drawn,
    /// doesn't come over it.
    @Test func aNameGivenHereBeforeTheRelaunchStays() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let home = [World.first]
        let first = Space.firstID
        let ids = (0..<4).map { _ in UUID().uuidString }
        let folder = UUID().uuidString
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        try tell(a, spaces: home, rows: named(ids, folder: folder, tab: nil, folderName: "Trips", open: true, share: 0.5))
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        try tell(a, spaces: home, rows: named(ids, folder: folder, tab: "Inbox", folderName: "Trips", open: true, share: 0.5))
        _ = try wire.push(a)
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        for page in wire.pages(after: cursor) {
            _ = try SyncCenter.receive(page, into: b, localRows: localRows(), device: "mac-b")
        }
        // Here, before the relaunch: the person names the pin themselves.
        var mine = Session.read(space: first)
        if let at = mine.tabs.firstIndex(where: { $0.id == ids[0] }) { mine.tabs[at].name = "Mine" }
        Session.write(now: true, space: first, mine)
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        center.adopt(undrawn(b), from: b)
        #expect(Session.read(space: first).tabs.first { $0.id == ids[0] }?.name == "Mine", "the files keep the name given here")
        #expect(b.record(.init(collection: SyncShapes.tab, id: ids[0]))?["name"]?.string == "Mine", "and it goes up")
    }

    /// What the person does here still goes: a pin that just came, closed
    /// once its row is drawn (the flush right after adopt reads it back),
    /// a pin renamed, and one moved.
    @Test func editsMadeHereStillGoUp() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let home = [World.first]
        let first = Space.firstID
        func pin(_ name: String, _ id: String) -> Session.Entry {
            .init(url: "https://\(name).stale.test/", title: name, pin: String(name.prefix(1)).uppercased(), id: id)
        }
        let ids = (0..<4).map { _ in UUID().uuidString }
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        try tell(a, spaces: home, rows: [first: .init(tabs: [pin("mail", ids[0]), pin("cal", ids[1]), pin("docs", ids[2])], active: 0)])
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        // A new pin from A, drawn here, then read back as the app does.
        try tell(a, spaces: home, rows: [first: .init(tabs: [pin("mail", ids[0]), pin("cal", ids[1]), pin("docs", ids[2]), pin("jira", ids[3])], active: 0)])
        _ = try wire.push(a)
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        #expect(Session.read(space: first).tabs.compactMap(\.id) == [ids[0], ids[1], ids[2], ids[3]])
        // Here: jira closed, mail renamed, docs moved to the front.
        var row = Session.read(space: first)
        row.tabs.removeAll { $0.id == ids[3] }
        if let at = row.tabs.firstIndex(where: { $0.id == ids[0] }) { row.tabs[at].name = "Inbox" }
        if let at = row.tabs.firstIndex(where: { $0.id == ids[2] }) { row.tabs.insert(row.tabs.remove(at: at), at: 0) }
        Session.write(now: true, space: first, row)
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        #expect(b.record(.init(collection: SyncShapes.tab, id: ids[3]))?.alive() == false, "a pin closed here is removed")
        #expect(b.record(.init(collection: SyncShapes.tab, id: ids[0]))?["name"]?.string == "Inbox", "a name given here goes")
        #expect(pins(b) == ["https://docs.stale.test/", "https://mail.stale.test/", "https://cal.stale.test/"], "a move made here goes")
    }

    // MARK: #909, pins gone from Personal on the Mac, still on the iPhone

    /// The spaces as this Mac's flush tells them to its journal.
    private func tellSpaces(_ journal: Journal) throws {
        try journal.reconcile(SyncShapes.space, SyncShapes.spaces(Spaces.read(), orders: orders(SyncShapes.space, in: journal)))
    }

    /// The pins this Mac shows in Personal: its own, and the shared ones
    /// while a window shows them there (Browser.showsShared), read by a
    /// window made now.
    private func macShows() -> Set<String> {
        let shared = macShowsShared() ? Session.read(space: Space.pinsID).tabs.map(\.url) : []
        return Set(shared + Session.read(space: Space.firstID).tabs.filter { $0.pin != nil }.map(\.url))
    }

    /// Whether a window made now shows the shared pins in Personal.
    private func macShowsShared() -> Bool {
        let id = UUID()
        let window = Browser(windowID: id)
        defer {
            window.letGo()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            Store.settings.removeObject(forKey: "window.\(id.uuidString).space")
        }
        return window.showsShared(Space.firstID)
    }

    /// #909: Settings › Spaces › Personal › Sign-ins › Its own on the iPhone,
    /// with Pins In Every Space on the Mac. The Mac stopped showing the
    /// shared pins in Personal and went on sending them as its pins, so the
    /// iPhone kept them; one pinned again in Personal was taken out of it
    /// at the next change of Personal's from the iPhone.
    @Test func personalGivenItsOwnSignInsOnThePhoneKeepsItsPinsOnTheMac() throws {
        #expect(Store.testing)
        let world = World(sharedPins: true)
        defer { world.close() }
        let first = Space.firstID
        func pin(_ name: String, _ id: String) -> Session.Entry {
            .init(url: "https://\(name).909.test/", title: name, pin: String(name.prefix(1)).uppercased(), id: id)
        }
        let ids = (0..<3).map { _ in UUID().uuidString }
        Session.write(now: true, space: Space.pinsID, .init(tabs: [pin("mail", ids[0]), pin("cal", ids[1])], active: 0))
        let wire = Wire()
        let mac = try Journal(path: nil, device: "mac-b")
        let phone = try Journal(path: nil, device: "phone")
        let center = SyncCenter()
        var cursor: Int64 = 0
        try tellSpaces(mac)
        try comeBack(mac, cursor: &cursor, wire: wire, center: center)
        _ = try phone.receive(wire.pages(after: 0).flatMap { $0 })
        var phoneCursor = wire.seq
        #expect(Set(pins(phone)) == ["https://mail.909.test/", "https://cal.909.test/"])
        #expect(macShows() == Set(pins(phone)))

        let sharedStore = Spaces.store(for: first)
        // The iPhone gives Personal its own sign-ins (PhoneSync.setSpaceSignIns).
        try phone.change(.init(collection: SyncShapes.space, id: first.uuidString), ["ownSignIns": .bool(true), "signInWith": .null])
        _ = try wire.push(phone)
        let phoneChoice = try #require(phone.record(.init(collection: SyncShapes.space, id: first.uuidString)))
        try comeBack(mac, cursor: &cursor, wire: wire, center: center)
        try tellSpaces(mac)
        _ = try wire.push(mac)
        _ = try phone.receive(wire.pages(after: phoneCursor).flatMap { $0 })
        phoneCursor = wire.seq
        #expect(macShows() == Set(pins(phone)), "the Mac shows in Personal the pins the iPhone lists there")
        #expect(Spaces.read().first(where: \.isFirst)?.ownSignIns == true, "the iPhone choice is preserved on the Mac")
        #expect(phone.record(.init(collection: SyncShapes.space, id: first.uuidString))?["ownSignIns"]?.bool == true,
                "the Mac does not rewrite the iPhone cookie-profile choice")
        #expect(Spaces.store(for: first) === sharedStore, "the Mac keeps its existing website store")
        let echoed = try #require(phone.record(.init(collection: SyncShapes.space, id: first.uuidString)))
        #expect(echoed.stamps["ownSignIns"] == phoneChoice.stamps["ownSignIns"])
        #expect(echoed.stamps["signInWith"] == phoneChoice.stamps["signInWith"], "no fabricated profile-choice edit goes back to the iPhone")

        // Pinned again in Personal on the Mac: a shared pin while Personal
        // shows them (Browser.settleShared), Personal's own otherwise.
        let docs = pin("docs", ids[2])
        if macShowsShared() {
            var shared = Session.read(space: Space.pinsID)
            shared.tabs.append(docs)
            Session.write(now: true, space: Space.pinsID, shared)
        } else {
            var row = Session.read(space: first)
            row.tabs.insert(docs, at: 0)
            Session.write(now: true, space: first, row)
        }
        try comeBack(mac, cursor: &cursor, wire: wire, center: center)
        _ = try phone.receive(wire.pages(after: phoneCursor).flatMap { $0 })
        phoneCursor = wire.seq
        // Then the iPhone opens a page in Personal.
        let page = UUID().uuidString
        try phone.change(.init(collection: SyncShapes.tab, id: page),
                         SyncTab(id: page, space: first.uuidString, order: "Z", url: "https://news.909.test/", title: "News").fields)
        _ = try wire.push(phone)
        try comeBack(mac, cursor: &cursor, wire: wire, center: center)
        _ = try phone.receive(wire.pages(after: phoneCursor).flatMap { $0 })
        let all: Set<String> = ["https://mail.909.test/", "https://cal.909.test/", "https://docs.909.test/"]
        #expect(Set(pins(phone)) == all)
        #expect(macShows() == all, "a pin made again in Personal stays there on the Mac")
    }

    /// Shared pins left in their file with Pins In Each Space (turned off by
    /// sync while no window was open): hidden on the Mac but sent as
    /// Personal's, so only the iPhone showed them. They are Personal's now,
    /// shown where they are sent, none lost.
    @Test func sharedPinsLeftBehindWithPinsOffGoToPersonalOnTheMacToo() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let first = Space.firstID
        func pin(_ name: String) -> Session.Entry {
            .init(url: "https://\(name).909.test/", title: name, pin: String(name.prefix(1)).uppercased(), id: UUID().uuidString)
        }
        Session.write(now: true, space: Space.pinsID, .init(tabs: [pin("mail")], active: 0))
        Session.write(now: true, space: first, .init(tabs: [pin("docs")], active: 0))
        let wire = Wire()
        let mac = try Journal(path: nil, device: "mac-b")
        let phone = try Journal(path: nil, device: "phone")
        var cursor: Int64 = 0
        try tellSpaces(mac)
        try comeBack(mac, cursor: &cursor, wire: wire, center: SyncCenter())
        _ = try phone.receive(wire.pages(after: 0).flatMap { $0 })
        #expect(Set(pins(phone)) == ["https://mail.909.test/", "https://docs.909.test/"], "none lost")
        #expect(macShows() == Set(pins(phone)), "the Mac shows in Personal the pins the iPhone lists there")
    }

    /// An older build could materialize Personal's records after sharing
    /// stopped, leaving the very same pin in both files. An interrupted
    /// hand-back also leaves both copies. Restoring must not mint a second
    /// tab identity; a newer destination title/address and both pairs stay.
    @Test func residualPinsAlreadyInPersonalAreRecoveredOnlyOnce() throws {
        try #require(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        func entry(_ name: String, id: String = UUID().uuidString, pin: Bool = true) -> Session.Entry {
            .init(url: "https://\(name).909.test/", title: name, pin: pin ? "P" : nil, id: id)
        }
        let old = entry("old-mail")
        let other = entry("calendar")
        // A deliberately distinct pin at the same address is not a duplicate.
        let sameAddress = entry("calendar")
        let own = entry("docs")
        let page = entry("news", pin: false)
        var newer = old
        newer.url = "https://new-mail.909.test/"
        newer.title = "Renamed mail"
        newer.pin = nil // An intentional Unpin is a newer destination choice.
        Session.write(now: true, space: Space.pinsID,
                      .init(tabs: [old, other, sameAddress], active: 0,
                            pairs: [.init(first: 0, second: 1, share: 0.4)]))
        Session.write(now: true, space: Space.firstID,
                      .init(tabs: [newer, own, page], front: 1,
                            pairs: [.init(first: 1, second: 2, share: 0.6)]))
        #expect(SharedPins.handBack(to: Space.firstID))
        Session.settle()
        let recovered = Session.read(space: Space.firstID)
        #expect(recovered.tabs.map(\.id) == [old.id, other.id, sameAddress.id, own.id, page.id])
        #expect(recovered.tabs[0].title == "Renamed mail")
        #expect(recovered.tabs[0].url == newer.url)
        #expect(recovered.tabs[0].pin == nil, "the existing tab keeps its intentional Unpin")
        #expect(recovered.front == 3, "the selected destination tab stays selected")
        #expect(recovered.tabs[3].id == own.id)
        let pairs = recovered.pairs ?? []
        #expect(pairs.contains { $0.first == 0 && $0.second == 1 && $0.share == 0.4 })
        #expect(pairs.contains { $0.first == 3 && $0.second == 4 && $0.share == 0.6 })
        #expect(pairs.count == 2)
        #expect(Session.read(space: Space.pinsID).tabs.isEmpty)
        #expect(!SharedPins.handBack(to: Space.firstID), "the durable move is idempotent")
    }

    /// Failure to replace the destination is not permission to empty the
    /// source. A directory at session.json makes the real atomic write
    /// fail, while the shared-pins file remains independently writable.
    @Test func aFailedPersonalWriteKeepsTheResidualPinsOnDisk() throws {
        try #require(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let pin = Session.Entry(url: "https://mail.909.test/", title: "Mail", pin: "M", id: UUID().uuidString)
        Session.write(now: true, space: Space.pinsID, .init(tabs: [pin], active: 0))
        Session.settle()
        let source = Store.file("session-\(Space.pinsID.uuidString).json")
        let original = try Data(contentsOf: source)
        let destination = Store.file("session.json")
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        // Remove the obstruction before World's kept session is restored.
        defer { try? FileManager.default.removeItem(at: destination) }
        #expect(SharedPins.handBack(to: Space.firstID))
        #expect(Session.read(space: Space.pinsID).tabs.map(\.id) == [pin.id],
                "a failed destination cannot publish an empty pending source to sync")
        Session.settle()
        #expect(try Data(contentsOf: source) == original, "failed copy never clears its durable source")
        #expect(Session.read(space: Space.pinsID).tabs.map(\.id) == [pin.id])
    }

    @Test func recoveryKeepsSharedSelectionAndTheDestinationPair() throws {
        try #require(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        func pin(_ name: String) -> Session.Entry {
            .init(url: "https://\(name).909.test/", title: name, pin: "P", id: UUID().uuidString)
        }
        let mail = pin("mail"), calendar = pin("calendar"), docs = pin("docs")
        func recover(front: Int?) -> Session.Shape {
            Session.write(now: true, space: Space.pinsID,
                          .init(tabs: [mail, calendar, docs], active: 0,
                                pairs: [.init(first: 0, second: 1, share: 0.4)]))
            Session.write(now: true, space: Space.firstID,
                          .init(tabs: [mail, docs], front: front,
                                pairs: [.init(first: 0, second: 1, share: 0.6)]))
            _ = SharedPins.handBack(to: Space.firstID)
            Session.settle()
            return Session.read(space: Space.firstID)
        }
        let selected = recover(front: -2)
        #expect(selected.front == 1, "the selected shared pin follows its identity")
        let pairs = selected.pairs ?? []
        #expect(pairs.count == 1, "a tab cannot belong to the stale source pair as well")
        #expect(pairs.first?.first == 0 && pairs.first?.second == 2 && pairs.first?.share == 0.6,
                "the destination's pair wins the conflict")
        #expect(recover(front: nil).front == nil, "no selected tab stays no selected tab")
    }

    /// A legacy or imported link can put Personal in another real store.
    /// Shared pins retain their canonical wire parent even though that
    /// particular row must not display them. No sign-in choice is repaired.
    @Test func privateLinkedPersonalKeepsItsStoreAndTheSharedWireOwner() throws {
        try #require(Store.testing)
        let world = World(sharedPins: true)
        defer { world.close() }
        let profile = UUID()
        var first = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: true)
        first.signInWith = profile
        let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: false)
        Spaces.write([first, work])
        let ownStore = Spaces.store(for: first.id)
        #expect(ownStore.identifier == profile)
        #expect(ownStore !== Store.websites)
        func pin(_ name: String) -> Session.Entry {
            .init(url: "https://\(name).909.test/", title: name, pin: "P", id: UUID().uuidString)
        }
        let shared = pin("shared"), personal = pin("private"), workPin = pin("work")
        Session.write(now: true, space: Space.pinsID, .init(tabs: [shared], active: 0))
        Session.write(now: true, space: first.id, .init(tabs: [personal], active: 0))
        Session.write(now: true, space: work.id, .init(tabs: [workPin], active: 0))
        let browser = Browser(windowID: UUID())
        defer {
            browser.letGo()
            if let window = browser.windowID {
                for space in [first.id, work.id] {
                    let suffix = space == Space.firstID ? "" : "-\(space.uuidString)"
                    try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString)\(suffix).json"))
                }
                Store.settings.removeObject(forKey: "window.\(window.uuidString).space")
            }
        }
        browser.spaces = [first, work]
        #expect(!browser.showsShared(first.id))
        #expect(browser.showsShared(work.id))
        // Exercise the production collector's file branch, not a copied predicate.
        browser.parked.removeValue(forKey: work.id)
        Session.write(now: true, space: work.id, window: browser.windowID, .init(tabs: [workPin], active: 0))
        let collected = browser.pinsToShare().flatMap { $0.map(\.entry.url) }
        #expect(!collected.contains(personal.url))
        #expect(collected.contains(workPin.url))
        #expect(SharedPins.sentAsFirst)
        let row = try #require(localRows()[first.id])
        #expect(Set(row.tabs.compactMap(\.id)) == Set([shared.id, personal.id].compactMap { $0 }))
        let journal = try Journal(path: nil, device: "private-linked-first")
        try tell(journal, spaces: Spaces.read(), rows: localRows())
        #expect(journal.living(SyncShapes.tab).contains { $0.id == shared.id && $0["parent"]?.string == first.id.uuidString })
        let choice = try #require(journal.record(.init(collection: SyncShapes.space, id: first.id.uuidString)))
        #expect(choice["ownSignIns"]?.bool == true)
        #expect(choice["signInWith"]?.string == profile.uuidString)
        #expect(Spaces.read().first(where: \.isFirst) == first)
        #expect(Spaces.store(for: first.id) === ownStore)
    }

    /// Recovery follows the existing Pins Off heir policy, including an
    /// imported private home: copy only the pin rows, never replace that
    /// space's profile, cookies, or its already saved ordinary page.
    @Test func residualRecoveryKeepsThePrivateHomeProfileAndCookies() async throws {
        try #require(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let profile = UUID()
        var first = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: true)
        first.signInWith = profile
        let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)
        Spaces.write([first, work])
        let store = Spaces.store(for: first.id)
        #expect(store.identifier == profile)
        let cookie = try #require(HTTPCookie(properties: [.name: "pins909-session", .value: "fixture-only", .domain: "profile.909.test", .path: "/"]))
        await store.httpCookieStore.setCookie(cookie)
        defer { Task { @MainActor in await store.httpCookieStore.deleteCookie(cookie) } }
        let pin = Session.Entry(url: "https://mail.909.test/", title: "Mail", pin: "M", id: UUID().uuidString)
        let page = Session.Entry(url: "https://form.909.test/", title: "Existing page", pin: nil, id: UUID().uuidString)
        Session.write(now: true, space: Space.pinsID, .init(tabs: [pin], active: 0))
        Session.write(now: true, space: first.id, .init(tabs: [page], active: 0))
        #expect(!SharedPins.sentAsFirst)
        Session.settle()
        let restored = Session.read(space: first.id)
        #expect(restored.tabs.map(\.id) == [pin.id, page.id])
        #expect(restored.tabs.last?.url == page.url && restored.tabs.last?.title == page.title)
        #expect(restored.front == 1)
        #expect(Session.read(space: Space.pinsID).tabs.isEmpty)
        #expect(!SharedPins.handBack(to: first.id))
        #expect(Spaces.read() == [first, work])
        #expect(Spaces.store(for: first.id) === store)
        let cookies = await store.httpCookieStore.allCookies()
        #expect(cookies.contains { $0.name == cookie.name && $0.value == cookie.value })
    }

    // MARK: Restore Data with sync on

    /// B's sidebar files as a backup holds them.
    private func sidebar() -> [String: Data] {
        Session.settle()
        var out: [String: Data] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Store.folder.path)) ?? [] where Backups.keeps(name) {
            out[name] = try? Data(contentsOf: Store.file(name))
        }
        return out
    }

    /// A restore as Backups.restoreAtLaunch does it, on the rows of B's own
    /// spaces only (the test world's other files stay): what is there saved
    /// first, the copy's files put in place, a space's row the copy doesn't
    /// hold gone, then sync told (SyncRestore).
    private func restore(_ copy: [String: Data], journal b: Journal) throws {
        let before = FileManager.default.temporaryDirectory.appendingPathComponent("restore-before-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: before) }
        let now = sidebar()
        try now["spaces.json"]?.write(to: before.appendingPathComponent("spaces.json"))
        for (name, data) in copy { try data.write(to: Store.file(name), options: .atomic) }
        for name in now.keys where copy[name] == nil { try FileManager.default.removeItem(at: Store.file(name)) }
        SyncRestore.take(in: Store.folder, was: before, journals: [b])
    }

    /// The launch after it: B's spaces and rows told to its journal, what
    /// the rows never drew drawn, the line caught up, and A given the news.
    private func relaunch(_ b: Journal, _ a: Journal, cursor: inout Int64, wire: Wire, center: SyncCenter) throws {
        try b.reconcile(SyncShapes.space, SyncShapes.spaces(Spaces.read(), orders: orders(SyncShapes.space, in: b)))
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        center.adopt(undrawn(b), from: b)
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        _ = try a.receive(wire.pages(after: 0).flatMap { $0 })
    }

    private func addresses(_ journal: Journal) -> [String] {
        journal.living(SyncShapes.tab).compactMap { $0["url"]?.string }.sorted()
    }

    /// A backup put back with sync on (the 0.10.0 audit's third finding).
    /// Sync never takes a closed tab back under its old id, so what the
    /// backup held and was closed since comes back under new ids, its
    /// folder and its split view with it, on both Macs. What came since
    /// the backup stays: the other Mac's new tab and new space aren't
    /// closed for missing from an older copy. A second restore of the same
    /// backup brings nothing twice.
    @Test func aRestoredBackupBringsBackWhatWasClosedAndKeepsWhatCameSince() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let first = Space.firstID
        let ids = (0..<4).map { _ in UUID().uuidString }
        let folder = UUID().uuidString
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        try tell(a, spaces: [World.first], rows: named(ids, folder: folder, tab: nil, folderName: "Trips", open: true, share: 0.5))
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        let backup = sidebar()
        #expect(Session.read(space: first).tabs.count == 4)

        // Since the backup, on A: the folder's tab and the two side by side
        // closed, the pin named, a tab kept, and a space made with a tab.
        let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: false)
        defer { Session.erase(space: work.id) }
        let fresh = UUID().uuidString, page = UUID().uuidString
        try tell(a, spaces: [World.first, work], rows: [
            first: .init(tabs: [
                .init(url: "https://mail.stale.test/", title: "mail", pin: "M", name: "Inbox", id: ids[0]),
                .init(url: "https://new.stale.test/", title: "new", kept: true, id: fresh),
            ], front: 0),
            work.id: .init(tabs: [.init(url: "https://work.stale.test/", title: "work", kept: true, id: page)], front: 0),
        ])
        _ = try wire.push(a)
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        #expect(Session.read(space: first).tabs.map(\.url) == ["https://mail.stale.test/", "https://new.stale.test/"])
        #expect(Session.read(space: work.id).tabs.map(\.url) == ["https://work.stale.test/"])
        #expect(b.record(.init(collection: SyncShapes.tab, id: ids[1]))?.alive() == false)

        let everything = ["https://left.stale.test/", "https://mail.stale.test/", "https://new.stale.test/",
                          "https://right.stale.test/", "https://rome.stale.test/", "https://work.stale.test/"]
        var restored: [String?] = []
        for round in ["the restore", "the same backup restored again"] {
            try restore(backup, journal: b)
            try relaunch(b, a, cursor: &cursor, wire: wire, center: center)

            let row = Session.read(space: first)
            #expect(row.tabs.map(\.url).sorted() == Array(everything.dropLast()), "B's row after \(round)")
            let rome = row.tabs.first { $0.url == "https://rome.stale.test/" }
            #expect(rome?.id != nil && rome?.id != ids[1], "the closed tab under a new id after \(round)")
            #expect(rome?.folder == folder && rome?.folderName == "Trips", "in its folder after \(round)")
            let sides = (row.pairs ?? []).map { [row.tabs[$0.first].url, row.tabs[$0.second].url] }
            #expect(sides == [["https://left.stale.test/", "https://right.stale.test/"]], "side by side after \(round)")
            #expect(row.pairs?.first?.share == 0.5)
            #expect(Spaces.read().map(\.id) == [first, work.id], "the space made since after \(round)")
            #expect(Session.read(space: work.id).tabs.map(\.url) == ["https://work.stale.test/"], "its tab after \(round)")
            // The removal stays a removal, and both Macs hold each page once.
            #expect(b.record(.init(collection: SyncShapes.tab, id: ids[1]))?.alive() == false)
            #expect(addresses(b) == everything, "B's journal after \(round)")
            #expect(addresses(a) == everything, "A's journal after \(round)")
            #expect(a.living(SyncShapes.space).map(\.id).sorted() == [first.uuidString, work.id.uuidString].sorted())
            #expect(a.living(SyncShapes.pair).count == 1, "A's split view after \(round)")
            #expect(a.living(SyncShapes.folder).map(\.id) == [folder], "A's folder after \(round)")
            restored.append(rome?.id)
        }
        #expect(restored.count == 2 && restored[0] == restored[1], "the same new id both times")
        // Once drawn, nothing is drawn again at the next launch.
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        #expect(undrawn(b).isEmpty, "nothing left undrawn")
    }

    /// The one thing a restore with sync on doesn't bring back: two tabs
    /// both still open, taken out of their split view since the backup.
    /// A split view's removal is as final as a tab's and it has no id of
    /// its own to renew, so the tabs stay, apart, and nothing is drawn or
    /// undone again at the launch after.
    @Test func aRestoredSplitViewOfTabsStillOpenStaysApart() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let first = Space.firstID
        let ids = (0..<2).map { _ in UUID().uuidString }
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        func rows(split: Bool) -> [UUID: Session.Shape] {
            [first: .init(tabs: [
                .init(url: "https://left.stale.test/", title: "left", kept: true, id: ids[0]),
                .init(url: "https://right.stale.test/", title: "right", kept: true, id: ids[1]),
            ], front: 0, pairs: split ? [.init(first: 0, second: 1, share: 0.5)] : nil)]
        }
        try tell(a, spaces: [World.first], rows: rows(split: true))
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        let backup = sidebar()
        #expect(Session.read(space: first).pairs?.count == 1)
        try tell(a, spaces: [World.first], rows: rows(split: false))
        _ = try wire.push(a)
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        #expect((Session.read(space: first).pairs ?? []).isEmpty)
        // A split view taken apart on the other Mac is done with once the
        // rows show it: it was kept as shown, and undone again at every
        // launch, for its tabs standing where it no longer says it does.
        #expect(undrawn(b).isEmpty, "the split view taken apart is done with")

        try restore(backup, journal: b)
        try relaunch(b, a, cursor: &cursor, wire: wire, center: center)
        let row = Session.read(space: first)
        #expect(row.tabs.compactMap(\.id) == ids, "both tabs, under the ids they had")
        #expect((row.pairs ?? []).isEmpty, "apart")
        #expect(addresses(a) == ["https://left.stale.test/", "https://right.stale.test/"] && a.living(SyncShapes.pair).isEmpty)
        _ = try SyncCenter.receive([], into: b, localRows: localRows(), device: "mac-b")
        #expect(undrawn(b).isEmpty, "nothing left undrawn")
    }

    /// Closed again after the restore, and restored again: a third id, the
    /// second one's removal as final as the first's.
    @Test func aRestoredTabClosedAndRestoredAgainComesBackOnce() throws {
        #expect(Store.testing)
        let world = World(sharedPins: false)
        defer { world.close() }
        let first = Space.firstID
        let id = UUID().uuidString
        let wire = Wire()
        let a = try Journal(path: nil, device: "mac-a")
        let b = try Journal(path: nil, device: "mac-b")
        let center = SyncCenter()
        let kept: [UUID: Session.Shape] = [first: .init(tabs: [.init(url: "https://rome.stale.test/", title: "rome", kept: true, id: id)], front: 0)]
        let none: [UUID: Session.Shape] = [first: .init(tabs: [], front: nil)]
        try tell(a, spaces: [World.first], rows: kept)
        _ = try wire.push(a)
        var cursor: Int64 = 0
        try comeBack(b, cursor: &cursor, wire: wire, center: center)
        let backup = sidebar()
        var seen: [String] = [id]
        for round in 1...2 {
            // Closed on A; B takes the removal.
            try tell(a, spaces: [World.first], rows: none)
            _ = try wire.push(a)
            try comeBack(b, cursor: &cursor, wire: wire, center: center)
            #expect(Session.read(space: first).tabs.isEmpty, "closed before restore \(round)")
            try restore(backup, journal: b)
            try relaunch(b, a, cursor: &cursor, wire: wire, center: center)
            let now = Session.read(space: first).tabs.compactMap(\.id)
            #expect(now.count == 1 && !seen.contains(now.first ?? id), "a new id at restore \(round)")
            #expect(addresses(a) == ["https://rome.stale.test/"] && addresses(b) == addresses(a), "once on both at restore \(round)")
            seen += now
        }
    }

    @Test func aMacBackFromTwoWeeksKeepsTheOtherMacsPinsEachSpace() throws {
        try scenario(shared: false)
    }

    @Test func aMacBackFromTwoWeeksKeepsTheOtherMacsPinsEverySpace() throws {
        try scenario(shared: true)
    }
}
