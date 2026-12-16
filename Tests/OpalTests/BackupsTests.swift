import Foundation
import Testing
import SyncKit
@testable import Opal

/// Dated copies of the sidebar and the way back from one
/// (docs/opal-roadmap.md, B1 and B2): what a copy holds, how many are kept,
/// a restore that brings back a deleted space with its pins, and the files
/// kept as found after a quit that was not clean. Each in a folder of its
/// own: nothing here touches the test world's files.
struct BackupsTests {
    private struct World {
        let data: URL
        let backups: URL
        let personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)
        let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)

        func file(_ name: String) -> URL { data.appendingPathComponent(name) }

        func name(_ space: Space) -> String {
            space.id == Space.firstID ? "session.json" : "session-\(space.id.uuidString).json"
        }

        func list(_ spaces: [Space]) throws {
            try JSONEncoder().encode(spaces).write(to: file("spaces.json"))
        }

        /// A row of `pins` pins, `kept` kept tabs and `tabs` of today's.
        func row(_ space: Space, pins: Int = 0, kept: Int = 0, tabs: Int = 1, mark: String = "") throws {
            var entries: [Session.Entry] = []
            for n in 0..<pins { entries.append(.init(url: "https://\(space.name.lowercased()).test/pin/\(n)\(mark)", title: "Pin \(n)", pin: "\(n)")) }
            for n in 0..<kept { entries.append(.init(url: "https://\(space.name.lowercased()).test/kept/\(n)\(mark)", title: "Kept \(n)", kept: true)) }
            for n in 0..<tabs { entries.append(.init(url: "https://\(space.name.lowercased()).test/tab/\(n)\(mark)", title: "Tab \(n)")) }
            try JSONEncoder().encode(Session.Shape(tabs: entries, active: 0)).write(to: file(name(space)))
        }

        func shape(_ space: Space) -> Session.Shape? {
            (try? Data(contentsOf: file(name(space)))).flatMap { try? JSONDecoder().decode(Session.Shape.self, from: $0) }
        }

        func spaces() -> [Space]? { SpaceRecovery.read(at: file("spaces.json")) }

        func names() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: data.path)) ?? []).sorted()
        }

        /// Two spaces, Work with two pins, three kept tabs and four of today's.
        func fill() throws {
            try list([personal, work])
            try row(personal, tabs: 2)
            try row(work, pins: 2, kept: 3, tabs: 4)
        }
    }

    private func world(_ body: (World) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backups-\(UUID())")
        let world = World(data: root.appendingPathComponent("data"), backups: root.appendingPathComponent("data/Backups"))
        try FileManager.default.createDirectory(at: world.data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(world)
    }

    /// With sync on, the launch that restores tells sync before the asking
    /// is over: a tab the journal holds as closed comes back under a new id
    /// (SyncRestore; the two Macs are SyncStaleReturnTests').
    @Test func aRestoreAtLaunchGivesAClosedTabANewID() throws {
        try world { world in
            SyncShapes.register()
            let closed = UUID().uuidString, open = UUID().uuidString
            try world.list([world.personal])
            try JSONEncoder().encode(Session.Shape(tabs: [
                .init(url: "https://closed.test/", title: "closed", kept: true, id: closed),
                .init(url: "https://open.test/", title: "open", kept: true, id: open),
            ], active: 0)).write(to: world.file("session.json"))
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            // Sync's own file, where the launch finds it: beside the rows.
            let journal = try Journal(path: world.file(SyncCenter.cloudJournal).path, device: "mac")
            try journal.reconcile(SyncShapes.tab, [closed: ["url": "https://closed.test/"], open: ["url": "https://open.test/"]])
            try journal.reconcile(SyncShapes.tab, [open: ["url": "https://open.test/"]])

            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: noon(minute: 1)))
            let suite = "app.opal.browser.test.backups-\(UUID().uuidString)"
            let settings = try #require(UserDefaults(suiteName: suite))
            defer { settings.removePersistentDomain(forName: suite) }
            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings, now: noon(minute: 2)) == copy)
            let ids = world.shape(world.personal)?.tabs.compactMap(\.id) ?? []
            #expect(ids.count == 2 && ids[1] == open, "the open tab keeps its id")
            #expect(ids.first != closed && UUID(uuidString: ids.first ?? "") != nil, "the closed one has a new one")
            #expect(world.shape(world.personal)?.tabs.map(\.url) == ["https://closed.test/", "https://open.test/"])
            // The launch is told sync took part, for what it says of the restore.
            #expect(Backups.outcome(in: world.backups)?.synced == true)
            #expect(SyncRestore.on(in: world.data))
            // A launch cut short after the files were put back does it all
            // again from the copy: the same new id, not a second one.
            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: noon(minute: 3)))
            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings, now: noon(minute: 4)) == copy)
            #expect(world.shape(world.personal)?.tabs.compactMap(\.id) == ids)
            // The removal is still one, and sync's file is no part of a copy.
            #expect(journal.record(.init(collection: SyncShapes.tab, id: closed))?.alive() == false)
            #expect(Backups.held(by: copy) == ["session.json", "spaces.json"])
        }
    }

    /// Noon on a day in June, and the days after it: a day apart is a
    /// different day on the clock whatever the time zone does.
    private func noon(day: Int = 0, minute: Int = 0) -> Date {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!
        return start.addingTimeInterval(Double(day) * 86_400 + Double(minute) * 60)
    }

    /// A launch, with a restore perhaps asked for, its settings its own.
    private func launch(_ world: World, now: Date) throws -> URL? {
        let suite = "app.opal.browser.test.backups-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        return Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings, now: now)
    }

    private func point(_ url: URL, in world: World) throws -> Backups.Point {
        try #require(Backups.list(in: world.backups).first { $0.url == url })
    }

    private func asked(in world: World) -> Bool {
        FileManager.default.fileExists(atPath: Backups.marker(in: world.backups).path)
    }

    private func mode(_ url: URL) -> Int? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue
    }

    /// Something that is no file where a file of the sidebar goes: nothing
    /// can be renamed into its place.
    private func block(_ file: URL) throws {
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try Data("in the way".utf8).write(to: file.appendingPathComponent("in the way"))
    }

    /// A write that fails once, asked from whatever thread writes.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var left = true
        func take() -> Bool {
            lock.withLock {
                defer { left = false }
                return left
            }
        }
    }

    // MARK: what a copy is

    @Test func aBackupKeepsTheProfilesFile() throws {
        try world { world in
            try world.fill()
            #expect(Backups.keeps(Profiles.fileName))
            #expect(!Backups.keeps("space-profiles.unreadable-\(UUID().uuidString).json"))
            let names = try JSONEncoder().encode([BrowsingProfile(id: world.work.id, name: "Office", edited: 10)])
            try names.write(to: world.file(Profiles.fileName))
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            #expect(Backups.held(by: copy)?.contains(Profiles.fileName) == true)
            #expect(try Data(contentsOf: copy.appendingPathComponent(Profiles.fileName)) == names)
        }
    }

    @Test func aCopyHoldsTheSidebarsFilesAndNothingElse() throws {
        try world { world in
            try world.fill()
            let window = "session-window-\(UUID().uuidString).json"
            for name in [window, "windows.json", "empty-folders.json"] { try Data("{}".utf8).write(to: world.file(name)) }
            // Beside them, and none of a backup's business.
            for name in ["history.json", "bookmarks.json", "session.json.previous", "session.unreadable-1-\(UUID().uuidString).json"] {
                try Data("[]".utf8).write(to: world.file(name))
            }
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            #expect(copy.lastPathComponent == Backups.stamp(noon()) + "-quit")
            #expect(Backups.held(by: copy) == ["empty-folders.json", "session-\(world.work.id.uuidString).json", window,
                                               "session.json", "spaces.json", "windows.json"].sorted())
            #expect(try FileManager.default.contentsOfDirectory(atPath: copy.path).count == 6)
            #expect(try Data(contentsOf: copy.appendingPathComponent("spaces.json")) == Data(contentsOf: world.file("spaces.json")))
            #expect(Backups.holds(copy) == Backups.Holds(spaces: 2, pinned: 5, tabs: 6))
            let listed = Backups.list(in: world.backups)
            #expect(listed.map(\.reason) == [.quit])
            #expect(listed.first?.date == noon())
            // Nothing half made is left beside it.
            #expect(try FileManager.default.contentsOfDirectory(atPath: world.backups.path) == [copy.lastPathComponent])
        }
    }

    @Test func nothingToCopyMakesNoCopy() throws {
        try world { world in
            try Data("[]".utf8).write(to: world.file("history.json"))
            #expect(Backups.take(.daily, from: world.data, into: world.backups, now: noon()) == nil)
            #expect(Backups.list(in: world.backups).isEmpty)
        }
    }

    @Test func theSameFilesAreNotCopiedTwice() throws {
        try world { world in
            try world.fill()
            let first = Backups.take(.daily, from: world.data, into: world.backups, now: noon())
            #expect(Backups.take(.quit, from: world.data, into: world.backups, now: noon(minute: 5)) == first)
            #expect(Backups.list(in: world.backups).count == 1)
            try world.row(world.work, pins: 2, kept: 3, tabs: 5)
            #expect(Backups.take(.quit, from: world.data, into: world.backups, now: noon(minute: 10)) != first)
            #expect(Backups.list(in: world.backups).map(\.reason) == [.quit, .daily])
            // The copy a restore promises is always its own.
            _ = Backups.take(.restore, from: world.data, into: world.backups, now: noon(minute: 15), fresh: true)
            #expect(Backups.list(in: world.backups).map(\.reason) == [.restore, .quit, .daily])
        }
    }

    @Test func theDailyCopyIsTakenOnceADayAtMost() throws {
        try world { world in
            try world.fill()
            let first = try #require(Backups.daily(from: world.data, into: world.backups, now: noon()))
            #expect(first.lastPathComponent.hasSuffix("-daily"))
            // Later the same day, the sidebar moved on: today has its copy.
            try world.row(world.personal, tabs: 5)
            #expect(Backups.daily(from: world.data, into: world.backups, now: noon(minute: 90)) == nil)
            // A day with a copy of any kind has its copy.
            _ = Backups.take(.quit, from: world.data, into: world.backups, now: noon(day: 1))
            try world.row(world.personal, tabs: 6)
            #expect(Backups.daily(from: world.data, into: world.backups, now: noon(day: 1, minute: 5)) == nil)
            // The next day with none gets one.
            #expect(Backups.daily(from: world.data, into: world.backups, now: noon(day: 2)) != nil)
            #expect(Backups.list(in: world.backups).map(\.reason) == [.daily, .quit, .daily])
        }
    }

    // MARK: what a copy holds, space by space

    /// Pins in every space are a row of their own, which no space's line
    /// counts: they get a line, first, so a copy that holds them says so.
    @MainActor
    @Test func aPointsPreviewNamesThePinsEverySpaceHas() throws {
        try world { world in
            try world.fill()
            let pins = (0..<3).map { Session.Entry(url: "https://pins.test/\($0)", title: "Pin \($0)", pin: "\($0)") }
            try JSONEncoder().encode(Session.Shape(tabs: pins, active: 0))
                .write(to: world.file("session-\(Space.pinsID.uuidString).json"))
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            let preview = Backups.preview(copy)
            #expect(preview.first == Backups.Held(space: "In every space", pinned: 3, tabs: 0, everySpace: true))
            #expect(preview.dropFirst().allSatisfy { !$0.everySpace })
            #expect(RestoreData.lines(Array(preview.prefix(1))) == "In every space: 3 pinned")
        }
    }


    @Test func aPointsPreviewNamesItsSpaces() throws {
        try world { world in
            try world.fill()
            // A space with no row yet, listed between the two, and the row
            // of a space the list no longer names.
            let later = Space(id: UUID(), name: "Later", icon: "🌱", ownSignIns: false)
            try world.list([world.work, later, world.personal])
            try world.row(Space(id: UUID(), name: "Gone", icon: "👻", ownSignIns: false), tabs: 3)
            // Another window's row repeats the pins: it is not counted twice.
            try Data(contentsOf: world.file(world.name(world.work)))
                .write(to: world.file("session-window-\(UUID().uuidString)-\(world.work.id.uuidString).json"))
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            // In the list's order: what is above each space's line, and under it.
            #expect(Backups.preview(copy) == [
                Backups.Held(space: "Work", pinned: 5, tabs: 4),
                Backups.Held(space: "Later", pinned: 0, tabs: 0),
                Backups.Held(space: "Personal", pinned: 0, tabs: 2),
            ])
            // A copy with no list of spaces names none.
            try FileManager.default.removeItem(at: copy.appendingPathComponent("spaces.json"))
            #expect(Backups.preview(copy).isEmpty)
        }
    }

    // MARK: how many are kept

    @Test func copiesAreKeptForFourteenDays() throws {
        try world { world in
            try world.fill()
            for day in 0..<20 {
                try world.row(world.personal, tabs: 1, mark: "?day=\(day)")
                #expect(Backups.take(.daily, from: world.data, into: world.backups, now: noon(day: day)) != nil)
            }
            let kept = Backups.list(in: world.backups)
            #expect(kept.count == 14)
            // The newest fourteen days, newest first.
            #expect(kept.map(\.date) == (6..<20).reversed().map { noon(day: $0) })
            // Each still what it was that day.
            let oldest = try #require(kept.last)
            let row = try JSONDecoder().decode(Session.Shape.self, from: Data(contentsOf: oldest.url.appendingPathComponent("session.json")))
            #expect(row.tabs.first?.url.hasSuffix("?day=6") == true)
        }
    }

    @Test func aDayKeepsItsFirstCopyAndItsNewest() throws {
        try world { world in
            try world.fill()
            for minute in 0..<15 {
                try world.row(world.personal, tabs: 1, mark: "?minute=\(minute)")
                _ = Backups.take(.removal, from: world.data, into: world.backups, now: noon(minute: minute))
            }
            // The day after, a single copy: the day before is left as it was.
            try world.row(world.personal, tabs: 1, mark: "?next")
            _ = Backups.take(.daily, from: world.data, into: world.backups, now: noon(day: 1))
            let kept = Backups.list(in: world.backups).filter { $0.day == String(Backups.stamp(noon()).prefix(10)) }
            #expect(kept.count == Backups.aDay)
            #expect(kept.map(\.date) == ((6..<15).reversed() + [0]).map { noon(minute: $0) })
            #expect(Backups.list(in: world.backups).count == Backups.aDay + 1)
        }
    }

    // MARK: how long they are kept (Keep backups for)

    /// Settings of its own for a choice: the test world's are everyone's.
    private func settings(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "app.opal.browser.test.backups-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        try body(settings)
    }

    /// A copy a day for `days` days, none pruned as it is taken.
    private func fill(_ world: World, days: Int) throws {
        try world.fill()
        for day in 0..<days {
            try world.row(world.personal, tabs: 1, mark: "?day=\(day)")
            #expect(Backups.take(.daily, from: world.data, into: world.backups, now: noon(day: day), prunes: false) != nil)
        }
    }

    @Test func fourteenDaysIsStillTheUsual() throws {
        #expect(BackupDays.key == "backups.days")
        #expect(BackupDays.allCases.map(\.rawValue) == [7, 14, 30, 90])
        try settings { settings in
            // Nothing chosen, or a number that is no choice: fourteen.
            #expect(BackupDays.saved(in: settings) == .twoWeeks)
            settings.set(5, forKey: BackupDays.key)
            #expect(BackupDays.saved(in: settings) == .twoWeeks)
            settings.set(30, forKey: BackupDays.key)
            #expect(BackupDays.saved(in: settings) == .month)
        }
        // What the copies are pruned by is the choice, and nobody has made one here.
        #expect(Backups.days == BackupDays.saved.rawValue)
        #expect(Backups.days == 14)
        // At fourteen, pruning keeps what it kept before there was a choice.
        try world { world in
            try fill(world, days: 20)
            Backups.prune(in: world.backups, days: BackupDays.twoWeeks.rawValue)
            #expect(Backups.list(in: world.backups).map(\.date) == (6..<20).reversed().map { noon(day: $0) })
        }
    }

    @Test func aShorterTimePrunesAtOnce() throws {
        try world { world in
            try fill(world, days: 14)
            #expect(Backups.list(in: world.backups).count == 14)
            try settings { settings in
                BackupDays.choose(.week, settings: settings, backups: world.backups)
                #expect(BackupDays.saved(in: settings) == .week)
                // The newest seven days, with no copy taken to bring it about.
                #expect(Backups.list(in: world.backups).map(\.date) == (7..<14).reversed().map { noon(day: $0) })
                // A longer time takes nothing away, and brings nothing back.
                BackupDays.choose(.quarter, settings: settings, backups: world.backups)
                #expect(BackupDays.saved(in: settings) == .quarter)
                #expect(Backups.list(in: world.backups).count == 7)
            }
        }
    }

    /// The copy a restore is waiting to put back and the one saved before
    /// it, both days too old whatever the time chosen.
    @Test(arguments: BackupDays.allCases)
    func thePendingAndBeforePointsAreNeverPruned(days: BackupDays) throws {
        try world { world in
            try fill(world, days: days.rawValue + 3)
            let all = Backups.list(in: world.backups)
            let before = all[all.count - 1], pending = all[all.count - 2], old = all[all.count - 3]
            try JSONEncoder().encode(Backups.Pending(point: pending.id, saved: true, before: before.id))
                .write(to: Backups.marker(in: world.backups))
            Backups.prune(in: world.backups, days: days.rawValue)
            let kept = Backups.list(in: world.backups)
            #expect(kept.count == days.rawValue + 2)
            #expect(kept.suffix(2).map(\.id) == [pending.id, before.id])
            #expect(!kept.contains(old))
            #expect(asked(in: world))
        }
    }

    // MARK: restoring

    @Test func aRestoreBringsBackADeletedSpaceAndItsPins() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))

            // Since then: Work deleted, its row with it; a space made, and
            // Personal's row moved on, its last good copy beside it.
            let later = Space(id: UUID(), name: "Later", icon: "🌱", ownSignIns: false)
            try world.list([world.personal, later])
            try FileManager.default.removeItem(at: world.file(world.name(world.work)))
            try world.row(later, tabs: 3)
            try world.row(world.personal, tabs: 7)
            try Data("{}".utf8).write(to: world.file("session.json.previous"))
            try Data("[]".utf8).write(to: world.file("history.json"))

            let before = try #require(try Backups.restore(copy, to: world.data, backups: world.backups, now: noon(minute: 30)))

            // The space is back, by its name and id, with its pins, its kept tabs and the rest.
            #expect(world.spaces() == [world.personal, world.work])
            let row = try #require(world.shape(world.work))
            #expect(row.tabs.filter { $0.pin != nil }.map(\.url) == ["https://work.test/pin/0", "https://work.test/pin/1"])
            #expect(row.tabs.filter { $0.kept == true }.count == 3)
            #expect(row.tabs.count == 9)
            #expect(world.shape(world.personal)?.tabs.count == 2)
            // The sidebar is the copy's and nothing else's; the rest of the folder is untouched.
            #expect(world.names() == ["Backups", "history.json", world.name(world.work), "session.json", "spaces.json"].sorted())

            // What was there is a copy of its own: restoring it undoes the restore.
            #expect(Backups.list(in: world.backups).first?.url == before)
            #expect(Backups.list(in: world.backups).first?.reason == .restore)
            #expect(Backups.holds(before) == Backups.Holds(spaces: 2, pinned: 0, tabs: 10))
            _ = try Backups.restore(before, to: world.data, backups: world.backups, now: noon(minute: 40))
            #expect(world.spaces() == [world.personal, later])
            #expect(world.shape(later)?.tabs.count == 3)
            #expect(world.shape(world.personal)?.tabs.count == 7)
            #expect(world.shape(world.work) == nil)
        }
    }

    @Test func aCopyThatDoesNotReadIsNotRestored() throws {
        try world { world in
            try world.fill()
            let bad = world.backups.appendingPathComponent(Backups.stamp(noon()) + "-quit")
            try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
            try Data("{\"tabs\": [".utf8).write(to: bad.appendingPathComponent("session.json"))
            #expect(Backups.holds(bad) == nil)
            #expect(throws: Backups.RestoreError.unreadable) {
                try Backups.restore(bad, to: world.data, backups: world.backups, now: noon(minute: 1))
            }
            // Nothing replaced, and nothing saved for a restore that did not happen.
            #expect(world.spaces() == [world.personal, world.work])
            #expect(world.shape(world.work)?.tabs.count == 9)
            #expect(Backups.list(in: world.backups).map(\.reason) == [.quit])
        }
    }

    /// One space's file damaged in the copy: what that space has now stays,
    /// and its last good copy, and the launch says what did not come back.
    @MainActor @Test func aDamagedSpaceInTheCopyLeavesTheOneInUse() throws {
        try world { world in
            try world.fill()
            let name = world.name(world.work)
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            try Data("{\"tabs\": [".utf8).write(to: copy.appendingPathComponent(name))
            try world.row(world.personal, tabs: 7)
            try world.row(world.work, pins: 1, tabs: 1)
            try Data(contentsOf: world.file(name)).write(to: world.file(name + ".previous"))

            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: noon(minute: 1)))
            #expect(try launch(world, now: noon(minute: 1)) == copy)
            // The space that reads is the copy's; the damaged one is as it was.
            #expect(world.shape(world.personal)?.tabs.count == 2)
            #expect(world.shape(world.work)?.tabs.count == 2)
            #expect(world.names().contains(name + ".previous"))
            #expect(!world.names().contains { $0.hasSuffix(".restoring") })

            let outcome = try #require(Backups.outcome(in: world.backups))
            #expect(outcome.missed == ["Work"])
            let told = RestoreData.said(outcome)
            #expect(told.title == "The backup was only partly restored")
            #expect(told.text.contains("Work") && told.text.contains("choose Restore Data…"))
        }
    }

    /// The list of spaces damaged in the copy: put back, every space would
    /// lose its name and look. Refused, and nothing changes.
    @Test func aCopyWithADamagedListIsRefused() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            try Data("[{".utf8).write(to: copy.appendingPathComponent("spaces.json"))
            try world.row(world.personal, tabs: 7)
            let was = try Data(contentsOf: world.file("spaces.json"))
            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: noon(minute: 1)))
            #expect(try launch(world, now: noon(minute: 1)) == nil)
            #expect(try Data(contentsOf: world.file("spaces.json")) == was)
            #expect(world.shape(world.personal)?.tabs.count == 7)
            #expect(Backups.outcome(in: world.backups)?.why == .unreadable)
        }
    }

    /// A row some of whose tabs read comes back with those, and is named.
    @Test func aRowThatReadsInPartComesBackAndIsNamed() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            try Data(#"{"tabs":[{"url":"https://work.test/a","title":"A"},{"url":3}],"active":0}"#.utf8)
                .write(to: copy.appendingPathComponent(world.name(world.work)))
            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: noon(minute: 1)))
            _ = try launch(world, now: noon(minute: 1))
            let row = try Data(contentsOf: world.file(world.name(world.work)))
            #expect(Session.decode(row)?.tabs.map(\.title) == ["A"])
            #expect(Backups.outcome(in: world.backups)?.missed == ["Work"])
        }
    }

    /// The space is there now, and its file in the copy never read: a
    /// whole copy says nothing of this.
    @MainActor @Test func aWholeCopyMissesNothing() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: noon(minute: 1)))
            _ = try launch(world, now: noon(minute: 1))
            let outcome = try #require(Backups.outcome(in: world.backups))
            #expect(outcome.missed == nil)
            #expect(RestoreData.said(outcome).title == "Your sidebar was restored")
        }
    }

    @Test func aRestoreAskedForIsDoneAtTheNextLaunch() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            try world.list([world.personal])
            try FileManager.default.removeItem(at: world.file(world.name(world.work)))

            let suite = "app.opal.browser.test.backups-\(UUID().uuidString)"
            let settings = try #require(UserDefaults(suiteName: suite))
            defer { settings.removePersistentDomain(forName: suite) }
            // Work was deleted a moment ago: its row and sign-ins are still to be erased.
            let other = UUID().uuidString
            settings.set([other, world.work.id.uuidString + ":own"], forKey: "spaces.erasing-soon")
            settings.set([world.work.id.uuidString, other], forKey: "spaces.erasing")
            settings.set([world.work.id.uuidString: 1.0, other: 2.0], forKey: "spaces.erasing-later")

            // Nothing asked for, nothing done.
            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings) == nil)
            let point = try #require(Backups.list(in: world.backups).first { $0.url == copy })
            #expect(Backups.ask(point, backups: world.backups))
            #expect(FileManager.default.fileExists(atPath: Backups.marker(in: world.backups).path))

            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings) == copy)
            #expect(world.spaces() == [world.personal, world.work])
            #expect(world.shape(world.work)?.tabs.count == 9)
            // The space brought back is not erased after all; another still is.
            #expect(settings.stringArray(forKey: "spaces.erasing-soon") == [other])
            #expect(settings.stringArray(forKey: "spaces.erasing") == [other])
            #expect(settings.dictionary(forKey: "spaces.erasing-later") as? [String: Double] == [other: 2.0])
            // What was there was saved first, and the asking is over.
            let before = try #require(Backups.list(in: world.backups).first)
            #expect(before.reason == .restore)
            #expect(!FileManager.default.fileExists(atPath: Backups.marker(in: world.backups).path))
            // What happened is kept for the launch to say, until it has.
            #expect(Backups.outcome(in: world.backups) == Backups.Outcome(point: copy.lastPathComponent, restored: true, before: before.id))
            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings) == nil)
            #expect(Backups.outcome(in: world.backups)?.restored == true)
            Backups.told(in: world.backups)
            #expect(Backups.outcome(in: world.backups) == nil)
        }
    }

    // MARK: a restore never loses the copy it restores

    @Test func restoringTheOldestDayKeepsTheCopyRestored() throws {
        try world { world in
            try world.fill()
            for day in 0..<Backups.days {
                try world.row(world.personal, tabs: 1, mark: "?day=\(day)")
                _ = Backups.take(.daily, from: world.data, into: world.backups, now: noon(day: day))
            }
            let oldest = try #require(Backups.list(in: world.backups).last)
            #expect(oldest.date == noon())
            // A fifteenth day, with no copy yet: the one saved before the
            // restore is its first, and a fifteenth day is a day too many.
            try world.row(world.personal, tabs: 3, mark: "?now")
            let now = noon(day: Backups.days)
            #expect(Backups.ask(oldest, backups: world.backups, now: now))
            #expect(try launch(world, now: now) == oldest.url)
            #expect(world.shape(world.personal)?.tabs.first?.url.hasSuffix("?day=0") == true)
            // The copy restored is still there, and the way back with it.
            #expect(FileManager.default.fileExists(atPath: oldest.url.path))
            let before = try #require(Backups.list(in: world.backups).first)
            #expect(before.reason == .restore)
            #expect(Backups.holds(before.url) == Backups.Holds(spaces: 2, pinned: 5, tabs: 7))
            #expect(Backups.outcome(in: world.backups) == Backups.Outcome(point: oldest.id, restored: true, before: before.id))
        }
    }

    @Test func restoringOnADayFullOfCopiesKeepsTheCopyRestored() throws {
        try world { world in
            try world.fill()
            for minute in 0..<Backups.aDay {
                try world.row(world.personal, tabs: 1, mark: "?minute=\(minute)")
                _ = Backups.take(.removal, from: world.data, into: world.backups, now: noon(minute: minute))
            }
            let all = Backups.list(in: world.backups)
            #expect(all.count == Backups.aDay)
            // The ninth newest: the one that one more copy today pushes out.
            let chosen = all[Backups.aDay - 2]
            let now = noon(minute: 30)
            #expect(Backups.ask(chosen, backups: world.backups, now: now))
            #expect(try launch(world, now: now) == chosen.url)
            #expect(world.shape(world.personal)?.tabs.first?.url.hasSuffix("?minute=1") == true)
            #expect(FileManager.default.fileExists(atPath: chosen.url.path))
            #expect(Backups.list(in: world.backups).first?.reason == .restore)
            #expect(Backups.outcome(in: world.backups)?.restored == true)
        }
    }

    @Test func withTheClockBehindACopyIsNotPrunedAsItIsTaken() throws {
        try world { world in
            try world.fill()
            for day in 1...Backups.days {
                try world.row(world.personal, tabs: 1, mark: "?day=\(day)")
                _ = Backups.take(.daily, from: world.data, into: world.backups, now: noon(day: day))
            }
            // The clock set back to before every copy there is: the new
            // one's day is the fifteenth, the one that goes.
            try world.row(world.personal, tabs: 2, mark: "?behind")
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            #expect(FileManager.default.fileExists(atPath: copy.path))

            // A restore then: what is there is saved first, and the copy of
            // it is still there when the restore is done.
            try world.row(world.personal, tabs: 3, mark: "?now")
            let newest = try #require(Backups.list(in: world.backups).first)
            let now = noon(minute: 5)
            #expect(Backups.ask(newest, backups: world.backups, now: now))
            #expect(try launch(world, now: now) == newest.url)
            #expect(world.shape(world.personal)?.tabs.first?.url.hasSuffix("?day=\(Backups.days)") == true)
            let outcome = try #require(Backups.outcome(in: world.backups))
            #expect(outcome.restored)
            let before = world.backups.appendingPathComponent(try #require(outcome.before))
            #expect(Backups.holds(before) == Backups.Holds(spaces: 2, pinned: 5, tabs: 7))
            #expect(FileManager.default.fileExists(atPath: newest.url.path))
        }
    }

    // MARK: a restore that does not happen

    @Test func aRestoreAskedForTooLongAgoIsNotDone() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            try world.row(world.personal, tabs: 7)
            let point = try point(copy, in: world)
            // Asked for, and the browser did not come back for half an hour.
            #expect(Backups.ask(point, backups: world.backups, now: noon(minute: 1)))
            #expect(try launch(world, now: noon(minute: 31)) == nil)
            #expect(world.shape(world.personal)?.tabs.count == 7)
            #expect(!asked(in: world))
            // Nothing saved for a restore that did not happen, and it is said.
            #expect(Backups.list(in: world.backups).map(\.reason) == [.quit])
            #expect(Backups.outcome(in: world.backups) == Backups.Outcome(point: point.id, restored: false, why: .late))

            // Nor one that does not say when it was asked for.
            try JSONEncoder().encode(Backups.Pending(point: point.id)).write(to: Backups.marker(in: world.backups))
            #expect(try launch(world, now: noon(minute: 32)) == nil)
            #expect(world.shape(world.personal)?.tabs.count == 7)
            #expect(!asked(in: world))

            // Asked for a moment ago, it is done.
            #expect(Backups.ask(point, backups: world.backups, now: noon(minute: 40)))
            #expect(try launch(world, now: noon(minute: 42)) == copy)
            #expect(world.shape(world.personal)?.tabs.count == 2)
            #expect(Backups.outcome(in: world.backups)?.restored == true)
        }
    }

    @Test func aFileThatWillNotGoBackStopsTheRestoreAndIsSaid() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            // Since then: Work deleted, a space made.
            let later = Space(id: UUID(), name: "Later", icon: "🌱", ownSignIns: false)
            try world.list([world.personal, later])
            try FileManager.default.removeItem(at: world.file(world.name(world.work)))
            try world.row(later, tabs: 3)
            try Data("{}".utf8).write(to: world.file("spaces.json.previous"))
            // Personal's row, the second of the copy's three, cannot be replaced.
            try block(world.file("session.json"))

            let now = noon(minute: 30)
            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: now))
            #expect(try launch(world, now: now) == nil)
            // Work's row went back before the one that would not.
            #expect(world.shape(world.work)?.tabs.count == 9)
            // Nothing after it was touched, and nothing the copy does not
            // hold was taken away: the list is as it was, the space made
            // since has its row, the last good copy is where it was.
            #expect(world.spaces() == [world.personal, later])
            #expect(world.shape(later)?.tabs.count == 3)
            #expect(FileManager.default.fileExists(atPath: world.file("spaces.json.previous").path))
            #expect(world.names().allSatisfy { !$0.hasSuffix(".restoring") })
            // Said, with the copy that goes back to what was there.
            let outcome = try #require(Backups.outcome(in: world.backups))
            #expect(!outcome.restored)
            #expect(outcome.why == .partial)
            let before = try #require(Backups.list(in: world.backups).first)
            #expect(before.reason == .restore)
            #expect(outcome.before == before.id)
            #expect(Backups.held(by: before.url) == ["session-\(later.id.uuidString).json", "session.json", "spaces.json"].sorted())
            #expect(!asked(in: world))
        }
    }

    @Test func whenTheFirstFileWillNotGoBackNothingIsChanged() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            let later = Space(id: UUID(), name: "Later", icon: "🌱", ownSignIns: false)
            try world.list([world.personal, later])
            try world.row(later, tabs: 3)
            try world.row(world.personal, tabs: 7)
            // Work's row, the first of the copy's three.
            try block(world.file(world.name(world.work)))

            let now = noon(minute: 30)
            #expect(Backups.ask(try point(copy, in: world), backups: world.backups, now: now))
            #expect(try launch(world, now: now) == nil)
            #expect(world.spaces() == [world.personal, later])
            #expect(world.shape(world.personal)?.tabs.count == 7)
            #expect(world.shape(later)?.tabs.count == 3)
            #expect(world.names().allSatisfy { !$0.hasSuffix(".restoring") })
            #expect(Backups.outcome(in: world.backups)?.why == .notPlaced)
            #expect(Backups.outcome(in: world.backups)?.restored == false)
        }
    }

    // MARK: as the browser quits

    @Test func theCopyAtQuitHasAListThatWasStillOwed() throws {
        try world { world in
            try world.fill()
            let spaces = [world.personal, world.work, Space(id: UUID(), name: "Third", icon: "🌱", ownSignIns: false)]
            let list = world.file("spaces.json")
            let once = Once()
            // The disk refuses the list once: it waits for its retry.
            let wrote = try SpaceRecovery.save(spaces, JSONEncoder().encode(spaces), at: list, put: { data, to in
                if to == list, once.take() { throw CocoaError(.fileWriteOutOfSpace) }
                try data.write(to: to, options: .atomic)
            })
            #expect(!wrote)
            let copy = try #require(Backups.quitCopy(from: world.data, into: world.backups, now: noon()))
            let listed = try JSONDecoder().decode([Space].self, from: Data(contentsOf: copy.appendingPathComponent("spaces.json")))
            #expect(listed == spaces)
            #expect(world.spaces() == spaces)
        }
    }

    // MARK: who can read them

    @Test func theCopiesAreForThisAccountOnly() throws {
        try world { world in
            try world.fill()
            let previous = world.file("session.json.previous")
            try Data("{}".utf8).write(to: previous)
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            let found = try #require(Backups.keepAsFound(from: world.data, into: world.backups, now: noon()))
            let folders = [world.backups, copy, found.deletingLastPathComponent(), found]
            for folder in folders { #expect(mode(folder) == 0o700, "\(folder.lastPathComponent)") }
            for name in try FileManager.default.contentsOfDirectory(atPath: copy.path) {
                #expect(mode(copy.appendingPathComponent(name)) == 0o600, "\(name)")
            }
            // Ones made before that was so are tightened at launch.
            for folder in folders { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: previous.path)
            Store.harden(at: world.data)
            for folder in folders { #expect(mode(folder) == 0o700, "\(folder.lastPathComponent), tightened") }
            #expect(mode(previous) == 0o600)
        }
    }

    @Test func aCopyLeftHalfMadeIsSweptAway() throws {
        try world { world in
            try world.fill()
            let unclean = world.backups.appendingPathComponent("Unclean")
            var old: [URL] = [], new: [URL] = []
            for folder in [world.backups, unclean] {
                let left = folder.appendingPathComponent(".\(UUID().uuidString).partial"), making = folder.appendingPathComponent(".\(UUID().uuidString).partial")
                for partial in [left, making] { try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true) }
                try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: left.path)
                old.append(left)
                new.append(making)
            }
            _ = Backups.take(.quit, from: world.data, into: world.backups, now: noon())
            _ = Backups.keepAsFound(from: world.data, into: world.backups, now: noon())
            // Hours old, nothing is still making them; a minute old, something may be.
            for partial in old { #expect(!FileManager.default.fileExists(atPath: partial.path), "\(partial.deletingLastPathComponent().lastPathComponent)") }
            for partial in new { #expect(FileManager.default.fileExists(atPath: partial.path)) }
        }
    }

    @Test func aLaunchCutShortInARestoreDoesItAgainWithoutSavingTwice() throws {
        try world { world in
            try world.fill()
            let copy = try #require(Backups.take(.quit, from: world.data, into: world.backups, now: noon()))
            // Half replaced when the launch died: the list is the copy's, the row is not there yet.
            try FileManager.default.removeItem(at: world.file(world.name(world.work)))
            try JSONEncoder().encode(Backups.Pending(point: copy.lastPathComponent, saved: true))
                .write(to: Backups.marker(in: world.backups))
            let suite = "app.opal.browser.test.backups-\(UUID().uuidString)"
            let settings = try #require(UserDefaults(suiteName: suite))
            defer { settings.removePersistentDomain(forName: suite) }

            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings) == copy)
            #expect(world.shape(world.work)?.tabs.count == 9)
            // No copy of the half-replaced files.
            #expect(Backups.list(in: world.backups).map(\.reason) == [.quit])
        }
    }

    @Test func aRestoreThatNamesNoCopyChangesNothing() throws {
        try world { world in
            try world.fill()
            try FileManager.default.createDirectory(at: world.backups, withIntermediateDirectories: true)
            let gone = "2026-01-01T000000-quit"
            try JSONEncoder().encode(Backups.Pending(point: gone, asked: Date().timeIntervalSince1970))
                .write(to: Backups.marker(in: world.backups))
            let suite = "app.opal.browser.test.backups-\(UUID().uuidString)"
            let settings = try #require(UserDefaults(suiteName: suite))
            defer { settings.removePersistentDomain(forName: suite) }
            #expect(Backups.restoreAtLaunch(to: world.data, backups: world.backups, settings: settings) == nil)
            #expect(world.spaces() == [world.personal, world.work])
            #expect(world.shape(world.work)?.tabs.count == 9)
            #expect(!FileManager.default.fileExists(atPath: Backups.marker(in: world.backups).path))
            // Nothing saved for a restore that could not be, and it is said.
            #expect(Backups.list(in: world.backups).isEmpty)
            #expect(Backups.outcome(in: world.backups) == Backups.Outcome(point: gone, restored: false, why: .unreadable))
        }
    }

    // MARK: after a quit that was not clean

    @Test func theLedgerKnowsAnUncleanQuitFromACleanOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("backups-ledger-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let run = CrashSessionLedger.Run(started: Date(), observed: Date(), version: "1", build: 1, os: "27.0", pid: 1)
        let first = CrashSessionLedger(folder: folder)
        #expect(!first.endedUnclean)
        try first.begin(run)
        // The next launch, the first having died: its marker is still there.
        #expect(CrashSessionLedger(folder: folder).endedUnclean)
        try first.finish()
        #expect(!CrashSessionLedger(folder: folder).endedUnclean)
    }

    @Test func afterAnUncleanQuitTheFilesAreKeptAsFound() throws {
        try world { world in
            try world.fill()
            // As a crash can leave them: a row cut short, its last good copy, one set aside before.
            let cut = Data("{\"tabs\": [{\"url\": \"https://work.te".utf8)
            try cut.write(to: world.file(world.name(world.work)))
            try Data("previous".utf8).write(to: world.file(world.name(world.work) + ".previous"))
            try Data("aside".utf8).write(to: world.file("spaces.unreadable-\(UUID().uuidString).json"))
            try Data("[]".utf8).write(to: world.file("history.json"))
            let before = world.names()

            let found = try #require(Backups.keepAsFound(from: world.data, into: world.backups, now: noon()))
            #expect(found.deletingLastPathComponent().lastPathComponent == "Unclean")
            let kept = try FileManager.default.contentsOfDirectory(atPath: found.path).sorted()
            #expect(kept == before.filter { $0 != "history.json" })
            for name in kept {
                #expect(try Data(contentsOf: found.appendingPathComponent(name)) == Data(contentsOf: world.file(name)), "\(name)")
            }
            // Nothing in the folder was read, repaired or written.
            #expect(world.names() == (before + ["Backups"]).sorted())
            #expect(try Data(contentsOf: world.file(world.name(world.work))) == cut)
            // Not a copy a restore offers.
            #expect(Backups.list(in: world.backups).isEmpty)

            // The last ten are kept.
            for minute in 1...12 { _ = Backups.keepAsFound(from: world.data, into: world.backups, now: noon(minute: minute)) }
            let all = try FileManager.default.contentsOfDirectory(atPath: world.backups.appendingPathComponent("Unclean").path).sorted()
            #expect(all.count == Backups.found)
            #expect(all.last == Backups.stamp(noon(minute: 12)))
        }
    }
}
