import Foundation
import SyncKit

// Dated copies of the files that say what is where: the list of spaces, each
// space's row (its pins, kept tabs, folders and today's tabs), the rows of
// the other windows, the windows themselves and the folders with nothing in
// them. With no sync there is no second copy of a sidebar anywhere, so the
// browser keeps its own, as Arc does for Help > Restore Data.
//
//   Backups/<yyyy-MM-dd>T<HHmmss>-<why>/<name>   the files as they were then
//   Backups/Unclean/<the same>/<name>            the files as they were found
//                                                after a quit that was not
//                                                clean, damaged ones and last
//                                                good copies included
//   Backups/restore.json                         a restore asked for, done at
//                                                the next launch (`restoreAtLaunch`)
//   Backups/restore-result.json                  how that went, until the
//                                                launch has said so (`Outcome`)
//
// A copy is taken once a day while the browser runs, as it quits, before a
// space is removed from the list, and before a restore replaces anything.
// One more is the copy a backup file is zipped from, or one taken in from
// such a file (BackupFile.swift).
// The last 14 days that have copies are kept, or as many as Settings says
// (BackupDays), and in a day its first copy and its newest nine. Plain copies, not hard links: a link shares the
// file's bytes, and anything that ever wrote the file in place would spoil
// its backup with it. They are a few kilobytes each.
//
// The folder holds the addresses of tabs, as the rows themselves do; it is in
// the browser's own folder, its folders are for this account only (0700, the
// files in them 0600, Store.harden for ones from before), and nothing sends
// it anywhere.
//
// The shape of `take`, a folder filled beside the others and given its name
// with one rename, never published half made, is the earlier Opal's (search-browser) Backups.swift; the
// days kept and the reason for copies are Search's `Backups` (both MIT,
// Copyright (c) 2026 Office Commun, already in THIRD_PARTY_NOTICES.md).

/// How long copies are kept, Settings' "Keep backups for": on each Mac its
/// own, since the copies are.
enum BackupDays: Int, CaseIterable {
    case week = 7, twoWeeks = 14, month = 30, quarter = 90

    static let key = "backups.days"
    static var saved: BackupDays { saved(in: Store.settings) }

    /// Fourteen with nothing chosen, as it was before there was a choice.
    static func saved(in settings: UserDefaults) -> BackupDays {
        BackupDays(rawValue: settings.integer(forKey: key)) ?? .twoWeeks
    }

    /// Chosen in Settings: kept, and the copies now too old go at once
    /// instead of at the next copy taken.
    static func choose(_ days: BackupDays, settings: UserDefaults = Store.settings, backups: URL = Backups.folder) {
        settings.set(days.rawValue, forKey: key)
        Backups.prune(in: backups, days: days.rawValue)
    }
}

enum Backups {
    /// How many days that have copies are kept: 14, as Search keeps them,
    /// until Settings says another (BackupDays).
    static var days: Int { BackupDays.saved.rawValue }
    /// How many of one day: its first, and the newest after it.
    static let aDay = 10
    /// How many sets of files kept as found after an unclean quit.
    static let found = 10
    /// How long after a restore is asked for a launch still does it. The
    /// browser reopens within seconds of the asking; one that comes back
    /// an hour later, the reopening having failed, must not replace a
    /// sidebar with a copy its owner has stopped expecting.
    static let patience: TimeInterval = 600

    /// Why a copy was taken, the end of its folder's name.
    enum Reason: String, CaseIterable {
        case daily
        case quit
        case removal = "before-removal"
        case restore = "before-restore"
        /// The copy a backup file was zipped from, and one taken in from
        /// such a file (BackupFile).
        case export
        case imported = "from-a-file"
    }

    /// One dated copy.
    struct Point: Equatable, Identifiable {
        var url: URL
        var date: Date
        var reason: Reason?
        var id: String { url.lastPathComponent }
        /// yyyy-MM-dd, the day it counts towards.
        var day: String { String(id.prefix(10)) }
    }

    /// What a copy holds, for a list of them: spaces, the tabs pinned or
    /// kept above the line, and the rest.
    struct Holds: Equatable {
        var spaces: Int
        var pinned: Int
        var tabs: Int
    }

    static var folder: URL { Store.file("Backups") }

    /// The files a copy holds, by their name in the browser's folder. Not
    /// one set aside as unreadable, nor a last good copy: a backup is of
    /// the files in use.
    static func keeps(_ name: String) -> Bool {
        // The profiles' names go with the spaces that are in them.
        if ["spaces.json", "windows.json", "empty-folders.json", "session.json", Profiles.fileName].contains(name) { return true }
        return name.hasPrefix("session-") && name.hasSuffix(".json") && !name.contains(".unreadable-")
    }

    /// Everything about the sidebar in the folder, the files in use and
    /// what stands beside them: what is kept as found after an unclean quit.
    static func beside(_ name: String) -> Bool {
        guard name.hasSuffix(".json") || name.hasSuffix(".json.previous") else { return false }
        return ["session", "spaces", "windows", "empty-folders"].contains { name.hasPrefix($0) }
    }

    private static let lock = NSLock()

    // MARK: taking

    /// The files as they are now, copied into a new folder named for when
    /// and why. Nil when there was nothing to copy or a file could not be:
    /// an incomplete copy is never given a name or counted. A copy the same
    /// as the newest one is not made twice (`fresh` makes it anyway, for
    /// the one a restore promises). The copies too many are pruned after,
    /// never the one just made; not at all with `prunes` off, for a restore,
    /// which prunes once it is done.
    @discardableResult
    static func take(_ reason: Reason, from data: URL = Store.folder, into backups: URL = folder,
                     now: Date = Date(), fresh: Bool = false, prunes: Bool = true) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        // Without the whole listing, some rows would be left out of a copy
        // that looked complete.
        guard let all = try? manager.contentsOfDirectory(atPath: data.path) else { return nil }
        let names = all.filter(keeps).sorted()
        guard !names.isEmpty else { return nil }
        if !fresh, let newest = list(in: backups).first, same(newest.url, as: data, names) { return newest.url }
        let name = stamp(now) + "-" + reason.rawValue
        var into = backups.appendingPathComponent(name, isDirectory: true)
        // Two in the same second: the second beside the first.
        var again = 1
        while manager.fileExists(atPath: into.path) {
            again += 1
            into = backups.appendingPathComponent("\(name)-\(again)", isDirectory: true)
        }
        guard copy(names, from: data, to: into, staging: backups) else { return nil }
        if prunes { prune(in: backups, keeping: [into.lastPathComponent]) }
        return into
    }

    /// After a quit that was not clean: every file about the sidebar as it
    /// was found, before anything reads, repairs or writes one. Vane's
    /// `preserveLaunch` (MIT, Copyright (c) 2026 Nuh Naci Kusculu).
    @discardableResult
    static func keepAsFound(from data: URL = Store.folder, into backups: URL = folder, now: Date = Date()) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        guard let all = try? manager.contentsOfDirectory(atPath: data.path) else { return nil }
        let names = all.filter(beside).sorted()
        guard !names.isEmpty else { return nil }
        let unclean = backups.appendingPathComponent("Unclean", isDirectory: true)
        var into = unclean.appendingPathComponent(stamp(now), isDirectory: true)
        var again = 1
        while manager.fileExists(atPath: into.path) {
            again += 1
            into = unclean.appendingPathComponent("\(stamp(now))-\(again)", isDirectory: true)
        }
        guard copy(names, from: data, to: into, staging: unclean) else { return nil }
        let kept = ((try? manager.contentsOfDirectory(atPath: unclean.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        for old in kept.dropLast(found) { try? manager.removeItem(at: unclean.appendingPathComponent(old)) }
        sweep(unclean)
        return into
    }

    /// For this account only, as the browser's folder is.
    private static let own: [FileAttributeKey: Any] = [.posixPermissions: 0o700]

    /// `names` copied from `data` into a folder made beside `into` and
    /// given its name with one rename: whole, or not there.
    private static func copy(_ names: [String], from data: URL, to into: URL, staging: URL) -> Bool {
        let manager = FileManager.default
        let partial = staging.appendingPathComponent(".\(UUID().uuidString).partial", isDirectory: true)
        do {
            try manager.createDirectory(at: staging, withIntermediateDirectories: true, attributes: own)
            try manager.createDirectory(at: partial, withIntermediateDirectories: false, attributes: own)
            for name in names {
                let to = partial.appendingPathComponent(name)
                try manager.copyItem(at: data.appendingPathComponent(name), to: to)
                // A copy has its original's permissions, and a row written
                // whole is anybody's to read until the next launch.
                if (try? to.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                    try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to.path)
                }
            }
            try manager.moveItem(at: partial, to: into)
            return true
        } catch {
            NSLog("Opal: a backup could not be made: %@", String(describing: error))
            try? manager.removeItem(at: partial)
            return false
        }
    }

    /// Whether a copy holds exactly these files of `data`, byte for byte.
    private static func same(_ point: URL, as data: URL, _ names: [String]) -> Bool {
        guard held(by: point) == names else { return false }
        return names.allSatisfy {
            guard let copy = try? Data(contentsOf: point.appendingPathComponent($0)),
                  let now = try? Data(contentsOf: data.appendingPathComponent($0)) else { return false }
            return copy == now
        }
    }

    // MARK: listing

    /// The copies there are, newest first.
    static func list(in backups: URL = folder) -> [Point] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []
        return names.compactMap { name -> Point? in
            guard let date = date(of: name) else { return nil }
            let reason = Reason.allCases.first { name.dropFirst(18).hasPrefix($0.rawValue) }
            return Point(url: backups.appendingPathComponent(name, isDirectory: true), date: date, reason: reason)
        }
        .sorted { $0.id > $1.id }
    }

    /// The files a copy holds, in order. Nil when it cannot be listed.
    static func held(by point: URL) -> [String]? {
        (try? FileManager.default.contentsOfDirectory(atPath: point.path))?.filter(keeps).sorted()
    }

    /// What a copy holds, from the rows of the first window of each space
    /// it lists: another window's row repeats the pins and kept tabs. Nil
    /// for a copy with no row that reads, or with a damaged list of spaces,
    /// which a restore refuses.
    static func holds(_ point: URL) -> Holds? {
        guard let names = held(by: point) else { return nil }
        let spaces = (try? Data(contentsOf: point.appendingPathComponent("spaces.json")))
            .flatMap { try? JSONDecoder().decode([Space].self, from: $0) }
        // A list that is there and doesn't read: put back, it would leave
        // every space without its name, its look or its sign-ins.
        guard spaces != nil || !names.contains("spaces.json") else { return nil }
        var holds = Holds(spaces: max(spaces?.count ?? 1, 1), pinned: 0, tabs: 0)
        var read = false
        for name in names where name.hasPrefix("session") && !name.hasPrefix("session-window-") {
            guard let data = try? Data(contentsOf: point.appendingPathComponent(name)),
                  let shape = Session.decode(data) else { continue }
            read = true
            for tab in shape.tabs {
                if tab.pin != nil || tab.kept == true { holds.pinned += 1 } else { holds.tabs += 1 }
            }
        }
        return read ? holds : nil
    }

    /// The same of the files in use.
    static func holdsNow(in data: URL = Store.folder) -> Holds? { holds(data) }

    /// What a copy holds of one space, for the question before a restore.
    struct Held: Equatable {
        let space: String
        let pinned: Int
        let tabs: Int
        /// The pins every space has (SharedPins), no space's own.
        var everySpace = false
    }

    /// One for each space the copy lists, in the list's order, counted
    /// from the row of its first window as `holds` counts. A space with
    /// no row that reads holds nothing; a copy with no list names none.
    static func preview(_ point: URL) -> [Held] {
        guard let spaces = (try? Data(contentsOf: point.appendingPathComponent("spaces.json")))
            .flatMap({ try? JSONDecoder().decode([Space].self, from: $0) }) else { return [] }
        func row(_ name: String) -> [Session.Entry] {
            (try? Data(contentsOf: point.appendingPathComponent(name))).flatMap(Session.decode)?.tabs ?? []
        }
        // The pins every space has are a row of their own (SharedPins),
        // which no space's line counts: first, where the pins are.
        let everywhere = row("session-\(Space.pinsID.uuidString).json").count
        let shared = everywhere > 0 ? [Held(space: "In every space", pinned: everywhere, tabs: 0, everySpace: true)] : []
        return shared + spaces.map { space in
            let tabs = row(space.id == Space.firstID ? "session.json" : "session-\(space.id.uuidString).json")
            let pinned = tabs.filter { $0.pin != nil || $0.kept == true }.count
            return Held(space: space.name, pinned: pinned, tabs: tabs.count - pinned)
        }
    }

    // MARK: pruning

    /// The last `days` days that have copies, and in each its first copy
    /// and its newest: a day of many (a dozen spaces deleted one by one)
    /// still has the one from before any of it. Copies left half made by
    /// a quit in the middle go too.
    ///
    /// Never one of `keeping`, by its folder's name, nor the copy a restore
    /// is waiting to put back or the one saved before it: a copy just taken
    /// can be the one too many (a fifteenth day; the clock set back behind
    /// the others), and so can the one about to be restored.
    static func prune(in backups: URL = folder, keeping: Set<String> = [], days most: Int = Backups.days) {
        let manager = FileManager.default
        var kept = keeping
        if let pending = pending(in: backups) {
            kept.insert(pending.point)
            if let before = pending.before { kept.insert(before) }
        }
        var days: [String] = []
        var byDay: [String: [Point]] = [:]
        for point in list(in: backups) {
            if byDay[point.day] == nil { days.append(point.day) }
            byDay[point.day, default: []].append(point)
        }
        for (at, day) in days.enumerated() {
            let points = byDay[day] ?? []
            // Newest first: the newest nine stay, and the last, the day's first.
            let extra = at >= most ? points[...] : points.count > aDay ? points[(aDay - 1)..<(points.count - 1)] : []
            for point in extra where !kept.contains(point.id) { try? manager.removeItem(at: point.url) }
        }
        sweep(backups)
        sweep(backups.appendingPathComponent("Unclean", isDirectory: true))
    }

    /// Copies left half made in `folder` by a quit in the middle. An hour
    /// old: nothing is still filling one.
    private static func sweep(_ folder: URL) {
        let manager = FileManager.default
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".partial") {
            let url = folder.appendingPathComponent(name)
            let made = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if Date().timeIntervalSince(made) > 3600 { try? manager.removeItem(at: url) }
        }
    }

    // MARK: names

    /// 2026-12-07T141502, in this Mac's own time: a copy's day is the day
    /// its owner saw on the clock.
    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HHmmss"
        return formatter
    }

    static func stamp(_ date: Date) -> String { formatter().string(from: date) }

    /// When a copy was taken, from its folder's name.
    static func date(of name: String) -> Date? {
        guard name.count >= 17, !name.hasPrefix(".") else { return nil }
        return formatter().date(from: String(name.prefix(17)))
    }

    // MARK: while the browser runs

    private static let work = DispatchQueue(label: "opal.backups", qos: .utility)
    private static var timer: DispatchSourceTimer?

    /// At launch, before anything reads the sidebar's files (called from
    /// CrashSessions.start, which knows whether the last quit was clean):
    /// the files kept as found after an unclean one, then a restore asked
    /// for before the relaunch, how it went said once there is a window to
    /// say it on, then a look every hour for a day with no copy yet.
    static func launched(unclean: Bool) {
        guard !Store.unitTests else { return }
        if unclean { keepAsFound() }
        restoreAtLaunch()
        if outcome() != nil { Task { @MainActor in RestoreData.report() } }
        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.schedule(deadline: .now() + 120, repeating: 3600, leeway: .seconds(60))
        timer.setEventHandler { daily() }
        timer.resume()
        self.timer = timer
    }

    /// Once a day at most: a copy if today has none.
    @discardableResult
    static func daily(from data: URL = Store.folder, into backups: URL = folder, now: Date = Date()) -> URL? {
        let today = String(stamp(now).prefix(10))
        guard !list(in: backups).contains(where: { $0.day == today }) else { return nil }
        settle(data)
        return take(.daily, from: data, into: backups, now: now)
    }

    /// As the browser quits: a copy, made off the main thread and waited
    /// for no longer than `within`. One that is not done by then is left
    /// half made and never counted. Not when a restore asked for a moment
    /// ago is about to replace these files: that takes its own.
    static func quitting(within: TimeInterval = 2) {
        guard !Store.unitTests else { return }
        if let asked = pending(in: folder)?.asked, abs(Date().timeIntervalSince1970 - asked) <= patience { return }
        let done = DispatchSemaphore(value: 0)
        work.async {
            quitCopy()
            done.signal()
        }
        _ = done.wait(timeout: .now() + within)
    }

    /// The copy at quit: of the rows and the list as they were asked to be
    /// written, not as a write still on its way had left them.
    @discardableResult
    static func quitCopy(from data: URL = Store.folder, into backups: URL = folder, now: Date = Date()) -> URL? {
        settle(data)
        return take(.quit, from: data, into: backups, now: now)
    }

    /// Everything asked to be written so far, on disk: the rows in their
    /// queue, one the disk refused tried once more (Session.settle), and a
    /// list of spaces still waiting for its retry (SpaceRecovery.flush).
    static func settle(_ data: URL) {
        Session.settle()
        SpaceRecovery.flush(data.appendingPathComponent("spaces.json"))
    }

    /// A space is about to leave the list (SpaceRecovery.save): a copy
    /// while its row and the list that names it are both still on disk,
    /// which is the copy that brings it back. On the thread that asks:
    /// the list is written the moment this returns.
    static func beforeRemoval() {
        guard !Store.unitTests else { return }
        Session.settle()
        take(.removal)
    }

    // MARK: restoring

    enum RestoreError: Error, Equatable {
        /// The copy has no row that reads.
        case unreadable
        /// What is there now could not be saved first: nothing was replaced.
        case notSaved
        /// A file of the copy could not be put beside its place, or the
        /// first of them could not take it: nothing was replaced.
        case notPlaced
        /// Some of the copy's files took their place and then one could
        /// not: those are the copy's, the rest are as they were, and what
        /// was there before any of it is in the copy saved first.
        case partial
    }

    /// A copy's files put back in the place of the ones in use, which are
    /// saved first as a copy of their own: returned, the way back (nil
    /// when there was nothing to save).
    ///
    /// Only for files nothing holds in memory: the browser does it at
    /// launch (`restoreAtLaunch`), a test in a folder of its own.
    @discardableResult
    static func restore(_ point: URL, to data: URL = Store.folder, backups: URL = folder, now: Date = Date()) throws -> URL? {
        guard holds(point) != nil else { throw RestoreError.unreadable }
        let before = try save(data, into: backups, now: now)
        try put(point, in: data)
        prune(in: backups, keeping: Set([point.lastPathComponent, before?.lastPathComponent].compactMap { $0 }))
        return before
    }

    /// What is in use now, saved before a restore replaces it. Throws
    /// when there is something and it could not be saved, or the copy of
    /// it is not there, whole, to go back to. Nothing is pruned for it:
    /// making room for this copy must not cost the one being restored.
    private static func save(_ data: URL, into backups: URL, now: Date) throws -> URL? {
        let present = ((try? FileManager.default.contentsOfDirectory(atPath: data.path)) ?? []).filter(keeps).sorted()
        guard let before = take(.restore, from: data, into: backups, now: now, fresh: true, prunes: false) else {
            if present.isEmpty { return nil }
            throw RestoreError.notSaved
        }
        guard held(by: before) == present else { throw RestoreError.notSaved }
        return before
    }

    /// Every file of the copy put beside its place first, so a failure
    /// there replaces nothing; then each takes its place with one rename,
    /// and the files the copy does not hold (a space made since, the last
    /// good copies of the rows as they were) go, so the sidebar is the
    /// copy's and nothing else's.
    ///
    /// A row damaged in the copy is no tabs to put back: it takes nobody's
    /// place, and the one in use stays with its last good copy. Returned,
    /// the rows the copy did not hold whole, by file.
    ///
    /// A rename that fails stops it there: nothing after it is replaced,
    /// and nothing is taken away, since the files the copy does not hold
    /// are then still part of a sidebar that is half what it was.
    @discardableResult
    private static func put(_ point: URL, in data: URL) throws -> [String] {
        let manager = FileManager.default
        guard let held = held(by: point), holds(point) != nil else { throw RestoreError.unreadable }
        var damaged: [String] = [], lost = Set<String>()
        for name in held where name.hasPrefix("session") {
            let bytes = try? Data(contentsOf: point.appendingPathComponent(name))
            if let bytes, case .good = Session.health(bytes) { continue }
            damaged.append(name)
            if bytes.flatMap(Session.decode) == nil { lost.insert(name) }
        }
        // The profiles' names, the same: those in use stay.
        if held.contains(Profiles.fileName),
           (try? Data(contentsOf: point.appendingPathComponent(Profiles.fileName))).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) == nil {
            damaged.append(Profiles.fileName)
            lost.insert(Profiles.fileName)
        }
        let names = held.filter { !lost.contains($0) }
        let staged = names.map { (from: data.appendingPathComponent(".\($0).restoring"), to: data.appendingPathComponent($0)) }
        do {
            try manager.createDirectory(at: data, withIntermediateDirectories: true)
            for (name, file) in zip(names, staged) {
                try? manager.removeItem(at: file.from)
                try manager.copyItem(at: point.appendingPathComponent(name), to: file.from)
            }
        } catch {
            for file in staged { try? manager.removeItem(at: file.from) }
            throw RestoreError.notPlaced
        }
        for (at, file) in staged.enumerated() where rename(file.from.path, file.to.path) != 0 {
            NSLog("Opal: %@ could not be restored (errno %d)", file.to.lastPathComponent, errno)
            for left in staged[at...] { try? manager.removeItem(at: left.from) }
            throw at == 0 ? RestoreError.notPlaced : RestoreError.partial
        }
        for name in (try? manager.contentsOfDirectory(atPath: data.path)) ?? [] {
            let of = name.hasSuffix(".previous") ? String(name.dropLast(".previous".count)) : name
            guard keeps(of), !lost.contains(of), of != name || !names.contains(name) else { continue }
            try? manager.removeItem(at: data.appendingPathComponent(name))
        }
        return damaged
    }

    /// The spaces these rows are of, as the list now in use names them, in
    /// its order. Nil for none.
    private static func spaces(of rows: [String], in data: URL) -> [String]? {
        guard !rows.isEmpty else { return nil }
        let ids = Set(rows.filter { $0 != Profiles.fileName }.map { name -> UUID in
            // session.json, session-<space>.json, session-window-<window>.json
            // and session-window-<window>-<space>.json (Session.file).
            let stem = name.dropLast(".json".count), window = "session-window-"
            let space = stem.hasPrefix(window) ? stem.dropFirst(window.count + 37) : stem.dropFirst("session-".count)
            return UUID(uuidString: String(space)) ?? Space.firstID
        })
        let list = (try? Data(contentsOf: data.appendingPathComponent("spaces.json")))
            .flatMap { try? JSONDecoder().decode([Space].self, from: $0) } ?? []
        var names = list.filter { ids.contains($0.id) }.map(\.name)
        if ids.contains(Space.pinsID) { names.insert("the pins in every space", at: 0) }
        if names.isEmpty, !ids.isEmpty { names = ["one of your spaces"] }
        if rows.contains(Profiles.fileName) { names.append("the profiles\u{2019} names") }
        return names
    }

    /// A restore asked for, waiting for the next launch.
    struct Pending: Codable, Equatable {
        /// The copy's folder name.
        var point: String
        /// Set once what was there has been saved: a launch cut short in
        /// the middle of a restore does it again without saving another
        /// copy, which would be of files half replaced.
        var saved: Bool? = nil
        /// When it was asked for, in seconds since 1970 (`patience`).
        var asked: Double? = nil
        /// The copy of what was there, its folder's name, once saved.
        var before: String? = nil
    }

    static func marker(in backups: URL) -> URL { backups.appendingPathComponent("restore.json") }

    static func pending(in backups: URL = folder) -> Pending? {
        (try? Data(contentsOf: marker(in: backups))).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
    }

    /// Ask for a copy to be restored at the next launch. A window that is
    /// open holds its rows in memory and writes them as it closes, over
    /// anything put on disk under it; at launch nothing does.
    @discardableResult
    static func ask(_ point: Point, backups: URL = folder, now: Date = Date()) -> Bool {
        guard let data = try? JSONEncoder().encode(Pending(point: point.id, asked: now.timeIntervalSince1970)) else { return false }
        return (try? data.write(to: marker(in: backups), options: .atomic)) != nil
    }

    /// The asking taken back: the browser did not restart for it, and a
    /// launch some other day must not find it. True when there was one.
    @discardableResult
    static func withdraw(in backups: URL = folder) -> Bool {
        (try? FileManager.default.removeItem(at: marker(in: backups))) != nil
    }

    /// How a restore asked for went, kept until the launch has said so
    /// (RestoreData.report): one that changes nothing would otherwise look
    /// like one that worked until somebody counted their tabs.
    struct Outcome: Codable, Equatable {
        enum Why: String, Codable {
            /// Asked for longer ago than `patience`.
            case late
            /// The copy is gone, or has no row that reads.
            case unreadable
            /// As RestoreError's.
            case notSaved, notPlaced, partial
        }
        /// The copy's folder name.
        var point: String
        var restored: Bool
        var why: Why? = nil
        /// The copy of what was there before, when one was saved.
        var before: String? = nil
        /// Sync was on: what was opened since the copy stayed (SyncRestore).
        var synced: Bool? = nil
        /// The spaces whose file in the copy was damaged, by name.
        var missed: [String]? = nil
    }

    static func result(in backups: URL) -> URL { backups.appendingPathComponent("restore-result.json") }

    /// How the last restore asked for went, if nothing has said so yet.
    static func outcome(in backups: URL = folder) -> Outcome? {
        (try? Data(contentsOf: result(in: backups))).flatMap { try? JSONDecoder().decode(Outcome.self, from: $0) }
    }

    /// It has been said.
    static func told(in backups: URL = folder) {
        try? FileManager.default.removeItem(at: result(in: backups))
    }

    private static func tell(_ outcome: Outcome, in backups: URL) {
        let file = result(in: backups)
        guard let data = try? JSONEncoder().encode(outcome), (try? data.write(to: file, options: .atomic)) != nil else {
            return NSLog("Opal: how the restore of %@ went could not be kept", outcome.point)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// At launch: the restore asked for, done. The spaces it brings back
    /// are taken off the lists of spaces still to be erased, so a space
    /// deleted a minute before the restore is not erased again after it.
    /// Returns the copy restored, nil when none was asked for or it was
    /// not done; either way how it went is kept for the launch to say
    /// (`outcome`), and the asking is over.
    ///
    /// One asked for longer ago than `patience` is not done. One a launch
    /// had begun (`saved`) is finished whenever it is found: its files may
    /// be half the copy's already, and the rest of the copy is the only
    /// thing that goes with them.
    @discardableResult
    static func restoreAtLaunch(to data: URL = Store.folder, backups: URL = folder,
                                settings: UserDefaults = Store.settings, now: Date = Date(),
                                sync: [Journal]? = nil) -> URL? {
        let manager = FileManager.default
        let marker = marker(in: backups)
        guard let bytes = try? Data(contentsOf: marker) else { return nil }
        defer { try? manager.removeItem(at: marker) }
        guard var pending = try? JSONDecoder().decode(Pending.self, from: bytes),
              !pending.point.contains("/"), !pending.point.hasPrefix(".") else {
            tell(Outcome(point: "", restored: false, why: .unreadable), in: backups)
            return nil
        }
        let point = backups.appendingPathComponent(pending.point, isDirectory: true)
        let journals = sync ?? SyncRestore.journals(in: data)
        var missed: [String]?
        do {
            if pending.saved != true {
                guard let asked = pending.asked, abs(now.timeIntervalSince1970 - asked) <= patience else {
                    tell(Outcome(point: pending.point, restored: false, why: .late), in: backups)
                    return nil
                }
                // Before anything is saved for it: a copy that cannot be
                // restored leaves no copy of a restore that did not happen.
                guard holds(point) != nil else { throw RestoreError.unreadable }
                pending.before = try save(data, into: backups, now: now)?.lastPathComponent
                pending.saved = true
                do { try JSONEncoder().encode(pending).write(to: marker, options: .atomic) }
                catch { throw RestoreError.notSaved }
            }
            missed = spaces(of: try put(point, in: data), in: data)
            // With sync on: before the asking is over, so a launch cut
            // short here does it again from the copy (SyncRestore).
            SyncRestore.take(in: data, was: pending.before.map { backups.appendingPathComponent($0, isDirectory: true) }, journals: journals)
        } catch {
            NSLog("Opal: the backup %@ was not restored: %@", pending.point, String(describing: error))
            let why: Outcome.Why = switch error as? RestoreError {
            case .notSaved: .notSaved
            case .notPlaced: .notPlaced
            case .partial: .partial
            case .unreadable, nil: .unreadable
            }
            tell(Outcome(point: pending.point, restored: false, why: why, before: why == .partial ? pending.before : nil), in: backups)
            return nil
        }
        spare(spacesIn: data, settings: settings)
        // Only now, the copy back in place: the copies too many, and never
        // the one restored or the way back from it.
        prune(in: backups, keeping: Set([pending.point, pending.before].compactMap { $0 }))
        tell(Outcome(point: pending.point, restored: true, before: pending.before, synced: journals.isEmpty ? nil : true, missed: missed), in: backups)
        return point
    }

    /// The spaces now listed, off the lists of spaces whose rows and
    /// sign-ins are still to be erased (Spaces.eraseSoon, Spaces.eraseLater,
    /// Spaces.erase).
    private static func spare(spacesIn data: URL, settings: UserDefaults) {
        guard let spaces = (try? Data(contentsOf: data.appendingPathComponent("spaces.json")))
            .flatMap({ try? JSONDecoder().decode([Space].self, from: $0) }) else { return }
        let back = Set(spaces.flatMap { [$0.id.uuidString] + ($0.signInWith.map { [$0.uuidString] } ?? []) })
        for key in ["spaces.erasing-soon", "spaces.erasing"] {
            guard let list = settings.stringArray(forKey: key) else { continue }
            let left = list.filter { entry in !back.contains { entry.hasPrefix($0) } }
            if left.count != list.count { settings.set(left, forKey: key) }
        }
        // A store kept for its day (Spaces.signInsKept): its space is back,
        // signed in.
        if var kept = settings.dictionary(forKey: "spaces.erasing-later") {
            let before = kept.count
            for id in back { kept[id] = nil }
            if kept.count != before {
                if kept.isEmpty { settings.removeObject(forKey: "spaces.erasing-later") } else { settings.set(kept, forKey: "spaces.erasing-later") }
            }
        }
    }
}
