import AppKit
import SyncKit
import Testing
@testable import Opal

/// A Mac joining iCloud, for the first time or again, keeps what only it
/// has: a delivery says what iCloud knows, and nothing about the rest.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct SyncJoinKeepsTests {
    private func page(_ name: String) -> Bookmark { .site(name, URL(string: "https://\(name.lowercased()).invalid/")!, added: nil) }

    private func folder(_ name: String, _ children: [Bookmark], space: UUID? = nil, key: String? = nil) -> Bookmark {
        var out = Bookmark(title: name, url: nil, children: children)
        out.space = space
        out.importKey = key
        return out
    }

    /// A journal another Mac told this tree to, as the first fetch leaves it.
    private func journal(told tree: [Bookmark]) throws -> Journal {
        let there = try Journal(path: nil, device: "there"), here = try Journal(path: nil, device: "here")
        try there.reconcile(SyncShapes.bookmark, SyncShapes.bookmarks(tree, orders: [:]))
        _ = try here.receive(there.all(SyncShapes.bookmark).enumerated().map { ($1, Int64($0 + 1)) })
        return here
    }

    private func bookmarks(_ tree: [Bookmark], _ check: () throws -> Void) rethrows {
        let was = Bookmarks.shared.roots
        defer { Bookmarks.shared.replaceAll(with: was); Bookmarks.settle() }
        Bookmarks.shared.replaceAll(with: tree)
        try check()
    }

    private func titles(_ tree: [Bookmark]) -> [String] { tree.flatMap { [$0.title] + titles($0.children ?? []) } }

    @Test func aFirstFetchKeepsTheBookmarksOnlyThisMacHas() throws {
        let mine = [page("One"), folder("Work", [page("Two")]), page("Three")], theirs = page("Theirs")
        let journal = try journal(told: [theirs])
        try bookmarks(mine) {
            SyncCenter().adopt(journal.living(SyncShapes.bookmark), from: journal)
            #expect(Set(titles(Bookmarks.shared.roots)) == ["One", "Work", "Two", "Three", "Theirs"])
            #expect(Bookmarks.shared.roots.first { $0.title == "Work" }?.children?.map(\.title) == ["Two"])
            // And on disk, which is what a quit leaves.
            Bookmarks.settle()
            let saved = try JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: Store.file("bookmarks.json")))
            #expect(saved == Bookmarks.shared.roots)
            // Told to the journal next, they go up and nothing is removed.
            try journal.reconcile(SyncShapes.bookmark, SyncShapes.bookmarks(Bookmarks.shared.roots, orders: [:]))
            #expect(journal.all(SyncShapes.bookmark).allSatisfy { $0.alive() })
            #expect(journal.living(SyncShapes.bookmark).count == 5)
        }
    }

    /// Joined again after editing while sync was off: the same ids come
    /// back, and what was added meanwhile stays in its folder.
    @Test func joiningAgainKeepsWhatWasAddedMeanwhile() throws {
        let one = page("One"), two = page("Two"), gone = page("Gone"), added = page("Added")
        let work = folder("Work", [one, two])
        let journal = try journal(told: [work, gone])
        try journal.remove(.init(collection: SyncShapes.bookmark, id: gone.id.uuidString))
        var edited = work
        edited.children = [one, added, two]
        try bookmarks([edited, gone, page("Loose")]) {
            SyncCenter().adopt(journal.living(SyncShapes.bookmark), from: journal)
            let tree = Bookmarks.shared.roots
            #expect(tree.first { $0.id == work.id }?.children?.map(\.title) == ["One", "Added", "Two"])
            #expect(titles(tree).contains("Loose"))
            #expect(!titles(tree).contains("Gone"), "removed elsewhere, it goes")
            let once = tree
            SyncCenter().adopt(journal.living(SyncShapes.bookmark), from: journal)
            #expect(Bookmarks.shared.roots == once, "the same again")
        }
    }

    /// A page of the first fetch at a time: the folder's own record last.
    @Test func aFetchInPagesLosesNothing() throws {
        let inside = page("Inside"), work = folder("Work", [inside]), mine = page("Mine")
        let there = try Journal(path: nil, device: "there"), here = try Journal(path: nil, device: "here")
        try there.reconcile(SyncShapes.bookmark, SyncShapes.bookmarks([work], orders: [:]))
        let sent = there.all(SyncShapes.bookmark).sorted { a, _ in a.id == inside.id.uuidString }
        var held = work
        held.children?.append(mine)
        try bookmarks([held]) {
            for (at, record) in sent.enumerated() {
                let came = try here.receive([(record, Int64(at + 1))])
                SyncCenter().adopt(came, from: here)
                #expect(Set(titles(Bookmarks.shared.roots)) == ["Work", "Inside", "Mine"])
            }
            #expect(Bookmarks.shared.roots.count == 1)
            #expect(Set(Bookmarks.shared.roots[0].children?.map(\.title) ?? []) == ["Inside", "Mine"])
        }
    }

    /// A folder is the same on both sides by where it stands, its space and
    /// the profile it was brought in from, not by its name alone.
    @Test func foldersOfOneNameInTwoPlacesAreTwo() throws {
        func settled(mine: [Bookmark], theirs: [Bookmark]) throws -> Set<String> {
            let here = try journal(told: theirs)
            try here.reconcile(SyncShapes.bookmark, SyncShapes.bookmarks(mine, orders: [:]), within: { _ in false })
            try bookmarks(mine + theirs) { SyncCenter().settleJoin(in: here) }
            return Set(here.living(SyncShapes.bookmark).map(\.id))
        }
        func ids(_ tree: [Bookmark]) -> Set<String> { Set(tree.flatMap { [$0.id.uuidString] + ids($0.children ?? []) }) }

        let mine = [folder("Work", [folder("Links", [page("A")])])], theirs = [folder("Personal", [folder("Links", [page("A")])])]
        #expect(try settled(mine: mine, theirs: theirs) == ids(mine + theirs))
        let ours = [folder("Bar", [page("A")], space: UUID(), key: "Arc:1")], other = [folder("Bar", [page("B")], space: UUID(), key: "Arc:2")]
        #expect(try settled(mine: ours, theirs: other) == ids(ours + other))
        // The same path is still one, all the way down.
        let a = [folder("Work", [folder("Links", [page("A")])])], b = [folder("Work", [folder("Links", [page("A")])])]
        #expect(try settled(mine: a, theirs: b).count == 3)
    }

    /// A space no window has opened since launch: its row is its file.
    @Test func aRowNotOpenKeepsTheTabsOnlyItHas() throws {
        func entry(_ name: String, kept: Bool = false, id: UUID? = UUID()) throws -> Session.Entry {
            let made = try JSONDecoder().decode(Session.Entry.self, from: JSONSerialization.data(withJSONObject: [
                "url": "https://\(name).invalid/", "title": name, "kept": kept, "id": id?.uuidString as Any? ?? NSNull()
            ]))
            return made
        }
        let shared = try entry("shared", kept: true), today = try entry("today"), theirs = try entry("theirs", kept: true)
        let mine = try entry("mine", kept: true), gone = try entry("gone", kept: true), loose = try entry("loose"), old = try entry("old", kept: true, id: nil)
        let here = Session.Shape(tabs: [mine, shared, gone, old, loose], active: 4, pairs: [.init(first: 0, second: 4, share: 0.5)])
        let came = Session.Shape(tabs: [shared, theirs, today], active: 0, pairs: [.init(first: 0, second: 2, share: 0.5)])
        let held = Set([shared, theirs, today, gone].compactMap(\.id))
        let out = SyncShapes.keeping(here, in: came, held: held)
        #expect(out.tabs.map(\.title) == ["shared", "theirs", "mine", "old", "today", "loose"])
        #expect(out.pairs?.map { [out.tabs[$0.first].title, out.tabs[$0.second].title] } == [["shared", "today"], ["mine", "loose"]])
        #expect(SyncShapes.keeping(out, in: came, held: held).tabs.map(\.title) == out.tabs.map(\.title), "the same again")
        #expect(SyncShapes.keeping(.init(tabs: [], active: 0), in: came, held: held).tabs.map(\.title) == came.tabs.map(\.title))
    }

    private func kept(_ keys: [String], _ check: () async throws -> Void) async rethrows {
        let was = keys.map { ($0, Store.settings.object(forKey: $0)) }
        defer { for (key, value) in was { if let value { Store.settings.set(value, forKey: key) } else { Store.settings.removeObject(forKey: key) } } }
        try await check()
    }

    /// Opal quit in the middle of joining, after the journal took a page of
    /// the first fetch and before it was drawn: what came is drawn at the
    /// next launch. Read as missing here, it went from every other Mac.
    @Test func joiningCutShortRemovesNothingFromICloud() async throws {
        let cloud = MemoryCloud()
        let there = try ICloudTransportTests.Mac("there", cloud: cloud), here = try ICloudTransportTests.Mac("here", cloud: cloud)
        let theirs = page("Theirs"), mine = page("Mine"), away = Space(id: UUID(), name: "Away", icon: "🌊", ownSignIns: true)
        var read = SyncCenter.Flush(collections: [SyncShapes.space, SyncShapes.bookmark])
        read.spaces = [away]
        read.bookmarks = [theirs]
        try SyncCenter.tell(read, into: there.journal)
        try await there.live()
        try await there.sync()

        let spaces = Spaces.read(), was = Bookmarks.shared.roots
        defer { Spaces.write(spaces); Bookmarks.shared.replaceAll(with: was); Bookmarks.settle() }
        Bookmarks.shared.replaceAll(with: [mine])
        try await kept([SyncCenter.cloudJoinedKey]) {
            let center = SyncCenter()
            defer { center.turnOffCloud() }
            // This Mac's journal takes what comes and draws none of it.
            center.wear(here.transport, joining: here.journal)
            try await here.live()
            let told = SyncKit.Record.Key(collection: SyncShapes.bookmark, id: mine.id.uuidString)
            for _ in 0..<400 where here.journal.record(told) == nil { try await Task.sleep(nanoseconds: 5_000_000) }
            #expect(here.journal.record(told) != nil, "its own went up")
            #expect(Set(titles(Bookmarks.shared.roots)) == ["Mine", "Theirs"])
            #expect(Spaces.read().contains { $0.id == away.id })
            #expect(here.journal.record(.init(collection: SyncShapes.bookmark, id: theirs.id.uuidString))?.alive() == true)
            #expect(here.journal.record(.init(collection: SyncShapes.space, id: away.id.uuidString))?.alive() == true)
            // And to the other Mac, which still has both.
            try await here.sync()
            try await there.sync()
            #expect(there.journal.living(SyncShapes.space).contains { $0.id == away.id.uuidString })
            #expect(Set(there.journal.living(SyncShapes.bookmark).map(\.id)) == [mine.id.uuidString, theirs.id.uuidString])
        }
    }

    /// As it was before joining, to go back to: a copy that can't be made
    /// whole never takes the place of one that was.
    @Test func whatWasHereBeforeJoiningCanBePutBack() async throws {
        let spaces = Spaces.read(), was = Bookmarks.shared.roots
        defer {
            Spaces.write(spaces); Bookmarks.shared.replaceAll(with: was); Bookmarks.settle()
            for url in [SyncCenter.snapshots, SyncCenter.earlier] { try? FileManager.default.removeItem(at: url) }
        }
        try await kept(["sync.snapshot"]) {
            let mine = [page("One"), folder("Work", [page("Two")])]
            Bookmarks.shared.replaceAll(with: mine)
            SyncCenter.snapshot()
            let center = SyncCenter()
            #expect(center.canUndoJoining)
            let file = SyncCenter.snapshots.appendingPathComponent("bookmarks.json")
            #expect(try JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: file)) == mine, "the last change was written first")

            // One that can't be read can't be pictured: the first one stays.
            let damaged = Store.folder.appendingPathComponent("session-\(UUID().uuidString).json")
            try Data("{}".utf8).write(to: damaged)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: damaged.path)
            defer { try? FileManager.default.removeItem(at: damaged) }
            Bookmarks.shared.replaceAll(with: [page("Later")])
            #expect(!SyncCenter.snapshot(), "which joining waits for")
            #expect(try JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: file)) == mine)

            // Sync already off: only what was here is put back.
            center.undoJoining()
            #expect(Bookmarks.shared.roots == mine)
            #expect(!center.canUndoJoining)
        }
    }

    /// A folder only this Mac has, in one iCloud has, with another of
    /// iCloud's moved into it: what is new at the bottom stays too.
    @Test func whatIsNewUnderAFolderMovedIntoANewOneStays() {
        let old = page("Old"), recipes = folder("Recipes", [old]), bar = folder("Bar", [recipes])
        var moved = recipes, home = folder("Home", []), here = bar
        moved.children = [old, page("New")]
        home.children = [moved, page("Beside"), folder("Deep", [page("Deeper")])]
        here.children = [home]
        let held = Set([bar, recipes, old].map(\.id.uuidString))
        for mine in [[here], [home, bar]] {
            let out = SyncShapes.keeping(mine, in: [bar], held: held)
            #expect(titles(out).sorted() == ["Bar", "Beside", "Deep", "Deeper", "Home", "New", "Old", "Recipes"])
            #expect(SyncShapes.keeping(out, in: [bar], held: held) == out, "the same again")
        }
    }

    private func routine(_ id: String) -> Routine { Routine(id: id, when: "daily 9:00", prompt: "Do \(id)", last: nil, title: id) }

    /// iCloud's first routine doesn't take the place of this Mac's.
    @Test func aFirstFetchKeepsTheRoutinesOnlyThisMacHas() throws {
        let was = Routines.shared.all
        defer { Routines.shared.adopt(was) }
        Routines.shared.adopt([routine("mine1"), routine("gone1")])
        let there = try Journal(path: nil, device: "there"), here = try Journal(path: nil, device: "here")
        try SyncShapes.reconcileRoutines(there, [routine("their"), routine("gone1")], device: "there")
        try SyncShapes.reconcileRoutines(there, [routine("their")], device: "there")
        _ = try here.receive(there.all(SyncShapes.routine).enumerated().map { ($1, Int64($0 + 1)) })
        SyncCenter().adopt(here.living(SyncShapes.routine), from: here)
        #expect(Set(Routines.shared.all.map(\.id)) == ["mine1", "their"], "one removed elsewhere goes")
        let saved = try JSONDecoder().decode([Routine].self, from: Data(contentsOf: Store.file("routines.json")))
        #expect(Set(saved.map(\.id)) == ["mine1", "their"])
    }

    private func entry(_ name: String, pin: String? = nil, id: UUID = UUID()) throws -> Session.Entry {
        var fields: [String: Any] = ["url": "https://\(name).invalid/", "title": name, "kept": pin == nil, "id": id.uuidString]
        if let pin { fields["pin"] = pin }
        return try JSONDecoder().decode(Session.Entry.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    /// Two Macs on one iCloud, this one joining it. `there`: what the other
    /// had, told in turn, each time whole.
    private func joins(_ there: [SyncCenter.Flush], resuming: Bool, spaces: [Space], without: SyncCategory? = nil, _ check: (Journal, Journal) async throws -> Void) async throws {
        let cloud = MemoryCloud()
        let other = try ICloudTransportTests.Mac("there", cloud: cloud), here = try ICloudTransportTests.Mac("here", cloud: cloud)
        for read in there { try SyncCenter.tell(read, into: other.journal) }
        try await other.live()
        try await other.sync()
        let was = Spaces.read()
        defer { Spaces.write(was) }
        Spaces.write(spaces)
        try await kept([SyncCenter.cloudJoinedKey, SyncCategory.preferenceKey]) {
            Store.settings.removeObject(forKey: SyncCenter.cloudJoinedKey)
            let center = SyncCenter()
            defer { center.turnOffCloud() }
            if let without { center.setSync(without, enabled: false) }
            center.wear(here.transport, joining: here.journal, resuming: resuming)
            try await here.live()
            for _ in 0..<400 where !Store.settings.bool(forKey: SyncCenter.cloudJoinedKey) { try await Task.sleep(nanoseconds: 5_000_000) }
            for _ in 0..<400 where spaces.contains(where: { here.journal.record(.init(collection: SyncShapes.space, id: $0.id.uuidString)) == nil }) {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            if let without {
                Store.settings.removeObject(forKey: SyncCenter.cloudJoinedKey)
                center.setSync(without, enabled: true)
                for _ in 0..<400 where !Store.settings.bool(forKey: SyncCenter.cloudJoinedKey) { try await Task.sleep(nanoseconds: 5_000_000) }
            }
            try await here.sync()
            try await other.sync()
            try await check(here.journal, other.journal)
        }
    }

    /// Personal is the same space on every Mac. Deleted on one, it stays on
    /// a Mac joining with tabs of its own in it, and goes from one whose
    /// tabs there iCloud had.
    @Test(arguments: [true, false], [true, false]) func aSpaceDeletedElsewhereKeepsWhatOnlyThisMacHas(resuming: Bool, own: Bool) async throws {
        let personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false), away = Space(id: UUID(), name: "Away", icon: "🌊", ownSignIns: true)
        let row = Session.read(space: Space.firstID), tab = try entry("only-here")
        defer { Session.write(now: true, space: Space.firstID, row); Session.settle() }
        Session.write(now: true, space: Space.firstID, .init(tabs: [tab], active: 0))
        Session.settle()
        var before = SyncCenter.Flush(collections: [SyncShapes.space, SyncShapes.tab]), after = before
        before.spaces = [personal, away]
        // The flush reads a row from its file: the other Mac had the tab.
        before.rows = own ? [] : [Space.firstID]
        after.spaces = [away]
        after.rows = []
        try await joins([before, after], resuming: resuming, spaces: [personal]) { here, there in
            #expect(Spaces.read().contains { $0.id == away.id })
            #expect(Spaces.read().contains { $0.id == Space.firstID } == own)
            #expect(there.living(SyncShapes.space).contains { $0.id == Space.firstID.uuidString } == own)
            if own { #expect(Session.read(space: Space.firstID).tabs.map(\.title) == ["only-here"]) }
        }
    }

    /// Deleted on another Mac while sync was off here: turned on again, it
    /// goes here too, rather than coming back on every Mac.
    @Test func aBookmarkDeletedWhileSyncWasOffStaysDeleted() async throws {
        let old = page("Old"), mine = page("Mine"), was = Bookmarks.shared.roots
        defer { Bookmarks.shared.replaceAll(with: was); Bookmarks.settle() }
        Bookmarks.shared.replaceAll(with: [old, mine])
        var before = SyncCenter.Flush(collections: [SyncShapes.bookmark]), after = before
        before.bookmarks = [old]
        after.bookmarks = []
        try await joins([before, after], resuming: false, spaces: Spaces.read()) { _, there in
            #expect(titles(Bookmarks.shared.roots) == ["Mine"])
            #expect(there.living(SyncShapes.bookmark).map(\.id) == [mine.id.uuidString])
        }
    }

    /// Pins shared by every space have a file of their own, and joining can
    /// turn the sharing off: going back brings both.
    @Test func goingBackBringsTheSharedPins() async throws {
        let row = Session.read(space: Space.firstID), pins = Session.read(space: Space.pinsID), spaces = Spaces.read()
        defer {
            Session.write(now: true, space: Space.firstID, row); Session.write(now: true, space: Space.pinsID, pins); Session.settle()
            Spaces.write(spaces)
            for url in [SyncCenter.snapshots, SyncCenter.earlier] { try? FileManager.default.removeItem(at: url) }
        }
        try await kept(["sync.snapshot", SharedPins.key]) {
            let pin = try entry("pin", pin: "P"), tab = try entry("tab")
            for shared in [true, false] {
                Store.settings.set(shared, forKey: SharedPins.key)
                Session.write(now: true, space: Space.pinsID, .init(tabs: shared ? [pin] : [], active: 0))
                Session.write(now: true, space: Space.firstID, .init(tabs: shared ? [tab] : [pin, tab], active: 0))
                #expect(SyncCenter.snapshot())
                // As joining leaves them when the account has it the other way.
                Store.settings.set(!shared, forKey: SharedPins.key)
                Session.write(now: true, space: Space.pinsID, .init(tabs: shared ? [] : [pin], active: 0))
                Session.write(now: true, space: Space.firstID, .init(tabs: shared ? [pin, tab] : [tab], active: 0))
                SyncCenter().undoJoining()
                #expect(Store.settings.bool(forKey: SharedPins.key) == shared)
                #expect(Session.read(space: Space.pinsID).tabs.map(\.title) == (shared ? ["pin"] : []))
                #expect(Session.read(space: Space.firstID).tabs.map(\.title) == (shared ? ["tab"] : ["pin", "tab"]))
            }
        }
    }

    /// A Mac with no bookmarks and one space had no files of them: going
    /// back is to that. And the copy is put aside, not thrown away, when
    /// another is made or it has been used.
    @Test func goingBackToNothingAndTheCopyBefore() async throws {
        let spaces = Spaces.read(), was = Bookmarks.shared.roots, list = Store.file("spaces.json"), marks = Store.file("bookmarks.json")
        defer {
            Spaces.write(spaces); Bookmarks.shared.replaceAll(with: was); Bookmarks.settle()
            for url in [SyncCenter.snapshots, SyncCenter.earlier] { try? FileManager.default.removeItem(at: url) }
        }
        try await kept(["sync.snapshot"]) {
            Bookmarks.shared.replaceAll(with: [])
            Bookmarks.settle()
            for url in [list, marks] { try? FileManager.default.removeItem(at: url) }
            let had = Spaces.read().map(\.id)
            #expect(SyncCenter.snapshot())
            Bookmarks.shared.replaceAll(with: [page("Theirs")])
            Spaces.write(Spaces.read() + [Space(id: UUID(), name: "Away", icon: "🌊", ownSignIns: true)])
            SyncCenter().undoJoining()
            #expect(Bookmarks.shared.roots.isEmpty)
            #expect(Spaces.read().map(\.id) == had)
            #expect(FileManager.default.fileExists(atPath: SyncCenter.earlier.path))
            try FileManager.default.removeItem(at: SyncCenter.earlier)

            Bookmarks.shared.replaceAll(with: [page("First")])
            #expect(SyncCenter.snapshot())
            Bookmarks.shared.replaceAll(with: [page("Second")])
            #expect(SyncCenter.snapshot())
            @MainActor func held(_ url: URL) throws -> [String] { try titles(JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: url.appendingPathComponent("bookmarks.json")))) }
            let now = try held(SyncCenter.snapshots), before = try held(SyncCenter.earlier)
            #expect(now == ["Second"] && before == ["First"])
            // On and off again within the week: the first is still there.
            #expect(SyncCenter.snapshot())
            #expect(try held(SyncCenter.earlier) == ["First"])
        }
    }

    /// The same for a kind left off while joining and turned on after.
    @Test func aBookmarkDeletedElsewhereStaysDeletedWhenBookmarksAreTurnedOnLater() async throws {
        let old = page("Old"), mine = page("Mine"), theirs = page("Theirs"), was = Bookmarks.shared.roots
        defer { Bookmarks.shared.replaceAll(with: was); Bookmarks.settle() }
        Bookmarks.shared.replaceAll(with: [old, mine])
        var before = SyncCenter.Flush(collections: [SyncShapes.bookmark]), after = before
        before.bookmarks = [old]
        after.bookmarks = [theirs]
        try await joins([before, after], resuming: false, spaces: Spaces.read(), without: .bookmarks) { _, there in
            #expect(titles(Bookmarks.shared.roots).sorted() == ["Mine", "Theirs"])
            #expect(Set(there.living(SyncShapes.bookmark).map(\.id)) == [mine.id.uuidString, theirs.id.uuidString])
        }
    }

    /// Deleted and renamed here while the first fetch was still coming in:
    /// the end of it doesn't put either back.
    @Test func whatChangesHereWhileJoiningStaysChanged() async throws {
        let a = page("A"), b = page("B"), was = Bookmarks.shared.roots
        defer { Bookmarks.shared.replaceAll(with: was); Bookmarks.settle() }
        Bookmarks.shared.replaceAll(with: [])
        let here = try ICloudTransportTests.Mac("here", cloud: MemoryCloud())
        try await kept([SyncCenter.cloudJoinedKey]) {
            Store.settings.removeObject(forKey: SyncCenter.cloudJoinedKey)
            let center = SyncCenter()
            defer { center.turnOffCloud() }
            center.wear(here.transport, joining: here.journal, resuming: false)
            let there = try Journal(path: nil, device: "there")
            try there.reconcile(SyncShapes.bookmark, SyncShapes.bookmarks([a, b], orders: [:]))
            let came = there.all(SyncShapes.bookmark).enumerated().map { (record: $1, version: Int64($0 + 1)) }, deliver = here.transport.deliver
            await withCheckedContinuation { done in DispatchQueue.global().async { deliver?(came); done.resume() } }
            #expect(titles(Bookmarks.shared.roots).sorted() == ["A", "B"])
            var renamed = b
            renamed.title = "Renamed"
            Bookmarks.shared.replaceAll(with: [renamed])
            try await here.live()
            for _ in 0..<400 where !Store.settings.bool(forKey: SyncCenter.cloudJoinedKey) { try await Task.sleep(nanoseconds: 5_000_000) }
            #expect(titles(Bookmarks.shared.roots) == ["Renamed"])
            #expect(here.journal.living(SyncShapes.bookmark).compactMap { $0["title"]?.string } == ["Renamed"])
        }
    }

    /// A second window's tabs of today never sync: a space one of them is
    /// in stays, deleted elsewhere or not.
    @Test func aSpaceWithTabsInAnotherWindowStays() async throws {
        let window = UUID(), personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false), work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)
        Session.write(now: true, space: work.id, window: window, .init(tabs: [try entry("second")], active: 0))
        Session.settle()
        defer { try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString)-\(work.id.uuidString).json")) }
        var before = SyncCenter.Flush(collections: [SyncShapes.space]), after = before
        before.spaces = [personal, work]
        after.spaces = [personal]
        try await joins([before, after], resuming: false, spaces: [personal, work]) { _, there in
            #expect(Spaces.read().contains { $0.id == work.id })
            #expect(there.living(SyncShapes.space).contains { $0.id == work.id.uuidString })
        }
    }

    /// Two tabs iCloud has loose, filed in a new folder while sync was off:
    /// the folder stays, and goes to iCloud. One deleted elsewhere doesn't.
    @Test func aFolderOnlyThisMacHasKeepsTheTabsInIt() throws {
        let folder = UUID().uuidString
        let loose = [try entry("a"), try entry("x"), try entry("b")]
        var mine = loose
        for at in [0, 2] { mine[at].folder = folder; mine[at].folderName = "Trip"; mine[at].folderOpen = true }
        var theirs = loose
        theirs[0].title = "renamed"
        let pairs = [Session.Pair(first: 0, second: 1, share: 0.5)]
        let out = SyncShapes.filing(.init(tabs: mine, front: 2), in: .init(tabs: theirs, front: 2, pairs: pairs), held: [])
        #expect(out.tabs.map(\.title) == ["x", "renamed", "b"], "what iCloud says of a tab, in this Mac's folder")
        #expect(out.tabs.map(\.folder) == [nil, folder, folder] && out.tabs[1].folderName == "Trip")
        #expect(out.front == 2 && out.pairs?.map(\.first) == [1] && out.pairs?.map(\.second) == [0])
        #expect(SyncShapes.filing(.init(tabs: mine, front: 2), in: .init(tabs: theirs, front: 2), held: [folder]).tabs.allSatisfy { $0.folder == nil })
        theirs[0].folder = "theirs"
        #expect(SyncShapes.filing(.init(tabs: mine, front: 2), in: .init(tabs: theirs, front: 2), held: []).tabs.map(\.folder) == ["theirs", nil, folder])
    }

    /// The same with a window holding the row, and a tab of its own beside.
    @Test(arguments: [false, true]) func aFolderMadeWhileSyncWasOffStaysOnJoining(live: Bool) async throws {
        let space = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true), folder = UUID().uuidString
        let row = Session.read(space: Space.firstID)
        defer { Session.write(now: true, space: Space.firstID, row); Session.settle() }
        let tabs = [try entry("a"), try entry("b")]
        Session.write(now: true, space: space.id, .init(tabs: tabs, active: 0))
        Session.settle()
        var read = SyncCenter.Flush(collections: [SyncShapes.space, SyncShapes.tab])
        read.spaces = [space]
        read.rows = [space.id]
        let cloud = MemoryCloud(), other = try ICloudTransportTests.Mac("there", cloud: cloud), here = try ICloudTransportTests.Mac("here", cloud: cloud)
        try SyncCenter.tell(read, into: other.journal)
        try await other.live()
        try await other.sync()
        var filed = tabs
        for at in filed.indices { filed[at].folder = folder; filed[at].folderName = "Trip"; filed[at].folderOpen = true }
        Session.write(now: true, space: space.id, .init(tabs: filed, active: 0))
        Session.settle()
        let was = Spaces.read()
        defer { Spaces.write(was) }
        Spaces.write([space])
        let browser = live ? Browser() : nil
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if let browser {
            BrowserWindows.shared.register(window, for: browser)
            try #require(browser.holdsRow(of: space.id) && browser.tabs.map { $0.nest?.name } == ["Trip", "Trip"])
        }
        defer {
            if let browser {
                browser.tabs.forEach { $0.close() }
                window.close()
                BrowserWindows.shared.forgetForTests(browser)
                browser.letGo()
            }
        }
        try await kept([SyncCenter.cloudJoinedKey, "spaces", "space"]) {
            Store.settings.removeObject(forKey: SyncCenter.cloudJoinedKey)
            let center = SyncCenter()
            defer { center.turnOffCloud() }
            center.wear(here.transport, joining: here.journal, resuming: false)
            try await here.live()
            for _ in 0..<400 where !Store.settings.bool(forKey: SyncCenter.cloudJoinedKey) { try await Task.sleep(nanoseconds: 5_000_000) }
            if let browser { #expect(browser.tabs.map { $0.nest?.name } == ["Trip", "Trip"]) }
            #expect(Session.read(space: space.id).tabs.map(\.folderName) == ["Trip", "Trip"])
            #expect(here.journal.living(SyncShapes.folder).map(\.id) == [folder])
        }
    }

    /// Kept for its own tab, and another space's news arrives before the
    /// journal is told: it stays kept.
    @Test func aKeptSpaceStaysKeptUntilItIsTold() throws {
        let personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false), away = Space(id: UUID(), name: "Away", icon: "🌊", ownSignIns: true)
        let was = Spaces.read(), row = Session.read(space: Space.firstID)
        defer { Spaces.write(was); Session.write(now: true, space: Space.firstID, row); Session.settle() }
        Spaces.write([personal])
        Session.write(now: true, space: Space.firstID, .init(tabs: [try entry("only-here")], active: 0))
        Session.settle()
        let there = try Journal(path: nil, device: "there"), here = try ICloudTransportTests.Mac("here", cloud: MemoryCloud())
        try there.reconcile(SyncShapes.space, SyncShapes.spaces([personal, away], orders: [:]))
        try there.reconcile(SyncShapes.space, SyncShapes.spaces([away], orders: [:]))
        _ = try here.journal.receive(there.all(SyncShapes.space).enumerated().map { ($1, Int64($0 + 1)) })
        let center = SyncCenter()
        center.wear(here.transport, joining: here.journal)
        center.adopt(here.journal.all(SyncShapes.space), from: here.journal)
        #expect(Spaces.read().contains { $0.id == Space.firstID })
        center.endJoining()
        center.adopt(here.journal.living(SyncShapes.space), from: here.journal)
        #expect(Spaces.read().contains { $0.id == Space.firstID })
    }

    /// A copy from before copies said how the pins were.
    @Test func goingBackWithAnOlderCopyBringsTheSharedPins() async throws {
        let row = Session.read(space: Space.firstID), pins = Session.read(space: Space.pinsID), spaces = Spaces.read()
        defer {
            Session.write(now: true, space: Space.firstID, row); Session.write(now: true, space: Space.pinsID, pins); Session.settle()
            Spaces.write(spaces)
            for url in [SyncCenter.snapshots, SyncCenter.earlier] { try? FileManager.default.removeItem(at: url) }
        }
        try await kept(["sync.snapshot", SharedPins.key, SharedPins.decidedKey]) {
            let pin = try entry("pin", pin: "P"), tab = try entry("tab")
            Store.settings.set(true, forKey: SharedPins.key)
            Session.write(now: true, space: Space.pinsID, .init(tabs: [pin], active: 0))
            Session.write(now: true, space: Space.firstID, .init(tabs: [tab], active: 0))
            #expect(SyncCenter.snapshot())
            try FileManager.default.removeItem(at: SyncCenter.snapshots.appendingPathComponent("before.json"))
            Store.settings.set(false, forKey: SharedPins.key)
            Session.write(now: true, space: Space.pinsID, .init(tabs: [], active: 0))
            Session.write(now: true, space: Space.firstID, .init(tabs: [pin, tab], active: 0))
            SyncCenter().undoJoining()
            #expect(Store.settings.bool(forKey: SharedPins.key))
            #expect(Session.read(space: Space.pinsID).tabs.map(\.title) == ["pin"])
        }
    }
}
