import Foundation
import SyncKit
import Testing
@testable import Opal

/// A name and a password in an address (https://name:secret@host) are for
/// the page they open, on this Mac: not for the row's file, nor for sync.
/// The Archive and History already leave them out.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct AddressPasswordTests {
    private static let raw = "https://name:zzsecret@sign-in.invalid:8443/A%2FB?q=x%2Fy#part"
    private static let clean = "https://sign-in.invalid:8443/A%2FB?q=x%2Fy#part"

    init() { SyncShapes.register() }

    private func world(_ check: (Browser) throws -> Void) rethrows {
        let browser = Browser(windowID: UUID())
        defer {
            for tab in browser.tabs { tab.close() }
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
        }
        try check(browser)
    }

    private func tab(_ address: String) -> Tab {
        let tab = Tab(engine: .webKit, factory: .webKitOnly)
        tab.restore(url: URL(string: address)!, title: "Page")
        return tab
    }

    @Test func aTabsRowIsWrittenWithoutThem() throws {
        try world { browser in
            let tab = tab(Self.raw)
            tab.pin = "P"
            tab.home = URL(string: Self.raw)
            let entry = try #require(browser.sessionEntry(tab, id: tab.id))
            #expect(entry.url == Self.clean && entry.home == Self.clean)
            // The tab goes on with its own.
            #expect(tab.address?.absoluteString == Self.raw)
            // An address with none is written as it is, whatever is in it.
            for plain in [Self.clean, "https://sign-in.invalid/@name?to=a:b@c"] {
                let other = self.tab(plain)
                #expect(browser.sessionEntry(other, id: other.id)?.url == plain)
            }
        }
    }

    /// A row an older Opal wrote, of a space not opened since.
    @Test func anOlderRowsAreNotSynced() throws {
        let id = UUID().uuidString
        let row = Session.Shape(tabs: [.init(url: Self.raw, title: "Page", pin: "P", id: id, home: Self.raw)], active: 0)
        let out = SyncShapes.rows([UUID(): row], orders: [:], device: "mac-a")
        #expect(out.tabs[id]?["url"]?.string == Self.clean)
        #expect(out.tabs[id]?["home"]?.string == Self.clean)
    }

    /// The row comes back from sync without them: the page on this Mac that
    /// was opened with them is the same page, and stays as it is.
    @Test func theRowComingBackLeavesTheOpenPageAlone() throws {
        try world { browser in
            let open = tab(Self.raw), front = tab("https://front.invalid/")
            _ = open.page
            browser.lay([open, front])
            browser.activeID = front.id
            let shape = Session.Shape(tabs: try [open, front].map { try #require(browser.sessionEntry($0, id: $0.id)) }, active: 1)
            let before = open.builtPage
            #expect(before != nil)
            browser.adopt(shape, in: browser.spaceID)
            #expect(open.builtPage === before)
            #expect(open.address?.absoluteString == Self.raw)
            // Gone on to another page elsewhere: that page.
            var moved = shape
            moved.tabs[0].url = "https://sign-in.invalid:8443/other"
            browser.adopt(moved, in: browser.spaceID)
            #expect(open.address?.absoluteString == "https://sign-in.invalid:8443/other")
        }
    }

    @Test func anAddressInASettingIsSyncedWithout() throws {
        let template = "https://name:zzsecret@find.invalid/?q=%s&to=a@b"
        let out = SyncShapes.settings(["homepage": Self.raw, "search.custom": template,
                                       "scopes.templates": ["wiki": template, template: "https://plain.invalid/%s"], "look": "dark"])
        #expect(!"\(out)".contains("zzsecret"), "\(out)")
        #expect(out["homepage"]?["value"]?.string == Self.clean)
        #expect(out["search.custom"]?["value"]?.string == "https://find.invalid/?q=%s&to=a@b")
        var space = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: false)
        space.searchCustom = template
        #expect(!"\(SyncShapes.spaces([space], orders: [:]))".contains("zzsecret"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("address-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"learned":[{"id":"x","template":"\#(template)"}],"asked":{"\#(template)":["cats"]}}"#.utf8).write(to: folder.appendingPathComponent("scopes.json"))
        let files = SyncShapes.files(in: folder)
        #expect(files["scopes.json"] != nil && !"\(files)".contains("zzsecret"))
        // Typed as anything else, it is left as it was.
        for plain in ["mailto:me@mail.test", "me@mail.test", "https://a.invalid/@me", "https://a.invalid?to=me@b", ""] { #expect(History.unsigned(plain) == plain) }
    }

    /// What comes back has none: this Mac's own stay, and a change made on
    /// another Mac still comes in.
    @Test func aSettingKeepsItsOwnHere() throws {
        let raw = Value.string(Self.raw), clean = Value.string(Self.clean)
        #expect(SyncShapes.signed(clean, mine: raw) == raw)
        #expect(SyncShapes.signed(.string("https://new.invalid/"), mine: raw) == .string("https://new.invalid/"))
        #expect(SyncShapes.signed(.object(["a": clean, "b": "new"]), mine: .object(["a": raw])) == .object(["a": raw, "b": "new"]))
        // Two that only differ by it: each keeps its own, a change made
        // elsewhere comes in, and there is nothing here to write back.
        let other = Value.string(Self.raw.replacingOccurrences(of: "name:", with: "guest:"))
        #expect(raw != other)
        func action(_ id: String, _ url: Value, _ name: String = "Router") -> Value { .object(["id": .string(id), "url": url, "name": .string(name)]) }
        let mine = Value.array([action("1", raw), action("2", other)])
        let came = Value.array([action("3", "https://new.invalid/"), action("2", clean, "Renamed"), action("1", clean)])
        let taken = SyncShapes.signed(came, mine: mine)
        #expect(taken == .array([action("3", "https://new.invalid/"), action("2", other, "Renamed"), action("1", raw)]))
        #expect(SyncShapes.unsigned(taken) == came)
        let keyed = Value.object([Self.raw: "a", other.string!: "b"])
        let back = SyncShapes.signed(.object([Self.clean: "a", "new": "c"]), mine: keyed)
        #expect(back == .object([Self.raw: "a", other.string!: "b", "new": "c"]) || back == .object([Self.raw: "a", other.string!: "a", "new": "c"]))
        #expect(SyncShapes.unsigned(SyncShapes.signed(SyncShapes.unsigned(keyed), mine: keyed)) == SyncShapes.unsigned(keyed))
        // A password an Opal before this one sent is not taken in.
        #expect(SyncShapes.signed(raw, mine: "https://old.invalid/") == clean)

        let was = Store.settings.object(forKey: "homepage")
        defer { Store.settings.set(was, forKey: "homepage") }
        Store.settings.set(Self.raw, forKey: "homepage")
        let journal = try Journal(path: nil, device: "elsewhere")
        let record = try journal.change(.init(collection: SyncShapes.setting, id: "homepage"), ["value": clean])
        SyncCenter().adopt([record], from: journal)
        #expect(Store.settings.string(forKey: "homepage") == Self.raw)
        let moved = try journal.change(.init(collection: SyncShapes.setting, id: "homepage"), ["value": "https://new.invalid/"])
        SyncCenter().adopt([moved], from: journal)
        #expect(Store.settings.string(forKey: "homepage") == "https://new.invalid/")
    }

    /// Joining: the same page on both Macs is made one. Two accounts' pages
    /// look the same there, without their sign-ins, and are two.
    @Test func joiningNeverDropsAnotherAccountsPage() throws {
        func tell(_ tree: [Bookmark], to journal: Journal) throws {
            let out = SyncShapes.bookmarks(tree, orders: [:])
            try journal.reconcile(SyncShapes.bookmark, SyncShapes.marking(out, signed: SyncShapes.signed(tree), had: journal.living(SyncShapes.bookmark)),
                                  within: { _ in false })
        }
        func send(_ from: Journal, to: Journal) throws {
            _ = try to.receive(from.all(SyncShapes.bookmark).enumerated().map { ($1, Int64($0 + 1)) })
        }
        func left(_ journal: Journal) -> Set<String> {
            SyncCenter().settleJoin(in: journal)
            return Set(journal.living(SyncShapes.bookmark).map(\.id))
        }
        /// What each Mac is left with when both settle, each having the other's.
        func settled(mine: [Bookmark], theirs: [Bookmark]) throws -> (Set<String>, here: Journal) {
            let here = try Journal(path: nil, device: "here"), there = try Journal(path: nil, device: "there")
            try tell(mine, to: here)
            try tell(theirs, to: there)
            let sent = here.all(SyncShapes.bookmark)
            try send(there, to: here)
            _ = try there.receive(sent.enumerated().map { ($1, Int64($0 + 1)) })
            let ours = left(here)
            #expect(ours == left(there), "both Macs agree")
            return (ours, here)
        }
        func page(_ who: String = "", _ scheme: String = "https") -> Bookmark { Bookmark(title: "Router", url: "\(scheme)://\(who)router.invalid/") }
        func ids(_ marks: [Bookmark]) -> Set<String> { Set(marks.map(\.id.uuidString)) }

        let plain = page(), same = page()
        #expect(try settled(mine: [plain], theirs: [same]).0 == [min(plain.id.uuidString, same.id.uuidString)], "the same page, once")
        // Whichever has the lower id: some of these would go by chance.
        for _ in 0..<8 {
            let me = page("me:a@"), guest = page("guest:b@"), old = page("me:a@", "ftp"), plain = page(), bare = page("", "ftp")
            #expect(try settled(mine: [me, guest], theirs: []).0 == ids([me, guest]))
            #expect(try settled(mine: [me], theirs: [plain]).0 == ids([me, plain]))
            #expect(try settled(mine: [plain], theirs: [me]).0 == ids([me, plain]), "the only one with its password is there")
            #expect(try settled(mine: [bare], theirs: [old]).0 == ids([bare, old]))
            #expect(try settled(mine: [plain], theirs: [me, guest]).0 == ids([plain, me, guest]))
        }
        // The mark outlives a Mac that has the page from sync telling it again.
        let me = page("me:a@")
        let here = try Journal(path: nil, device: "here"), there = try Journal(path: nil, device: "there")
        try tell([me], to: there)
        try send(there, to: here)
        try tell(SyncShapes.bookmarks(from: here.all(SyncShapes.bookmark)), to: here)
        #expect(here.living(SyncShapes.bookmark).first?["signed"]?.bool == true)
        #expect(!"\(here.all(SyncShapes.bookmark))".contains("me:a"))
        // A folder on both sides is still one, with what was in either.
        let a = Bookmark(title: "Work", url: nil, children: [page("x.")]), b = Bookmark(title: "Work", url: nil, children: [page("y.")])
        let both = try settled(mine: [a], theirs: [b])
        #expect(both.0.count == 3)
        let keep = min(a.id.uuidString, b.id.uuidString)
        #expect(both.here.living(SyncShapes.bookmark).filter { $0["url"]?.string != nil }.allSatisfy { $0["parent"]?.string == keep })
    }

    /// Pins the same: two accounts' at one address are two, in sync and when
    /// In Every Space makes one row of every space's.
    @Test func twoAccountsPinsAreTwo() throws {
        try world { browser in
            let pins = ["me:a@", "guest:b@"].map { tab("https://\($0)router.invalid/") }
            for pin in pins { pin.pin = "R" }
            let entries = try pins.map { try #require(browser.sessionEntry($0, id: $0.id)) }
            #expect(entries.allSatisfy { $0.signed == true && !$0.url.contains("@") })
            let journal = try Journal(path: nil, device: "here")
            let space = UUID()
            _ = try SyncCenter.receive([], into: journal, localRows: [space: .init(tabs: entries, active: 0)], device: "here")
            #expect(journal.living(SyncShapes.tab).filter { $0["signed"]?.bool == true }.count == 2)
            SyncCenter().settleJoin(in: journal)
            #expect(journal.living(SyncShapes.tab).count == 2)

            browser.lay(pins)
            let row = browser.pinsToShare().flatMap { $0 }
            #expect(row.count == 2)
            #expect(SharedPins.merge([row]) { $0.busy ? nil : $0.address }.kept.count == 2)
            // The same one in another window is one.
            #expect(SharedPins.merge([row, row]) { $0.busy ? nil : $0.address }.kept.count == 2)
        }
    }

    /// A favorite, a routine's pages and a folder's feed hold whole
    /// addresses too.
    @Test func whatElseHoldsAnAddressSyncsWithout() throws {
        let favorites: [[String: Any]] = [["id": "page:" + Self.raw, "name": "Mine"], ["id": "do:newTab"]]
        let out = SyncShapes.settings([FieldFavorites.key: favorites])
        #expect(out[FieldFavorites.key] != nil && !"\(out)".contains("zzsecret"), "\(out)")
        let mine = try #require(SyncShapes.plist(favorites)), came = try #require(out[FieldFavorites.key]?["value"])
        #expect(SyncShapes.signed(came, mine: mine) == mine)

        var routine = Routine(id: "zz-address", when: "daily 9:00", prompt: "Look", last: nil)
        routine.tabs = [Self.raw, "https://plain.invalid/"]
        let records = SyncShapes.routines([routine], device: "here")
        #expect(!"\(records)".contains("zzsecret"))
        #expect(records["zz-address"]?["tabs"]?.array == [.string(Self.clean), "https://plain.invalid/"])

        let folder = UUID().uuidString, space = UUID(), id = UUID().uuidString
        let entry = Session.Entry(url: "https://plain.invalid/", title: "Post", kept: true, folder: folder, folderName: "Feed",
                                  folderLive: Live(source: "feed", host: Self.raw), id: id)
        let here = Session.Shape(tabs: [entry], active: 0)
        let rows = SyncShapes.rows([space: here], orders: [:], device: "here")
        #expect(rows.folders[folder]?["live"] != nil && !"\(rows)".contains("zzsecret"))
        let journal = try Journal(path: nil, device: "elsewhere")
        try journal.reconcile(SyncShapes.tab, rows.tabs)
        try journal.reconcile(SyncShapes.folder, rows.folders)
        let back = SyncShapes.row(space, tabs: journal.all(SyncShapes.tab), folders: journal.all(SyncShapes.folder), pairs: [], here: here, device: "here")
        #expect(back.tabs.first?.folderLive?.host == Self.raw, "this Mac's own stays")
    }

    @Test func aBookmarkKeepsItsOwnHereAndSyncsWithout() throws {
        let inside = Bookmark(title: "Router", url: Self.raw)
        let folder = Bookmark(title: "Home", url: nil, children: [inside])
        let out = SyncShapes.bookmarks([folder], orders: [:])
        #expect(out[inside.id.uuidString]?["url"]?.string == Self.clean)

        // What sync gives back is this Mac's bookmark: its sign-in stays.
        var back = folder
        back.children?[0].url = Self.clean
        back.children?[0].title = "Router, renamed"
        let kept = Bookmarks.keepingSignIns(back.children ?? [], from: [folder])
        #expect(kept.first?.url == Self.raw && kept.first?.title == "Router, renamed")
        // Pointed somewhere else on another Mac: there.
        back.children?[0].url = "https://elsewhere.invalid/"
        #expect(Bookmarks.keepingSignIns(back.children ?? [], from: [folder]).first?.url == "https://elsewhere.invalid/")
    }
}
