import Foundation
import Observation

// The Library's Archive: every tab that left the sidebar, kept so that
// closing one is never the end of it. Recently Closed (Browser.ghosts) holds
// a dozen closes in memory for one window; this holds a month of them on
// disk for every window, the ones you closed and the ones the tidy-up put
// away (Tidy.swift), each with the space and the row it left.
//
// One store for all windows, one JSON file, archive.json. It is read off the
// main thread at launch; a tab that leaves before that read is done is
// merged with what the file held, never lost to it and never written over
// it. A file that no longer decodes is set aside (Store.quarantine).
//
// The rules (how long, how many, what is listed, where a tab goes back,
// what is never kept) are static functions of plain values, so they are
// tested without a window.
//
// Where this came from:
// - Lilo, Lilo/Tabs/TabArchive.swift: the entry (space, url, title, when,
//   index), thirty days, one coalesced save per main-thread turn written on
//   a serial queue, the wait for the disk at quit, and an unreadable file
//   set aside. Ported from Lilo, (c) 2026 Alexis Rouillard, MIT.
// - The earlier Opal, search-browser/Sources/Opal/TabArchive.swift (itself ported from Lilo) and
//   LibraryArchive.swift: `trimmed`, the rows of one space or every space.
//   (c) 2026 Office Commun, MIT.
// - Search, Sources/Search/Archive.swift: `listed(matching:now:)` where
//   every word must match, `clear(since:)`, and no address with a name or
//   password in it. (c) 2026 Office Commun, MIT.
// - Vane, Sources/Vane/LibraryWindow.swift (`Library.matches`,
//   `restoreTarget`) and Archive.swift (optional fields so an older file
//   still decodes). (c) 2026 Nuh Naci Kusculu, MIT.
// The cap that never cuts into the newest batch is this repo's own rule for
// Recently Closed (Browser.keepGhosts), applied to the file.

/// One tab that left the sidebar, as the archive keeps it.
struct ArchivedTab: Codable, Equatable, Identifiable, Sendable {
    /// Why it left: you closed it, or the tidy-up did after it was left alone.
    enum Reason: String, Codable, Sendable {
        case closed, auto

        /// A reason a later version wrote is read as a plain close, so one
        /// new word does not make the whole file unreadable.
        init(from decoder: Decoder) throws {
            let word = try decoder.singleValueContainer().decode(String.self)
            self = Reason(rawValue: word) ?? .closed
        }
    }

    /// The closed tab's own id (Browser.Ghost.id), so bringing that tab back
    /// with Reopen Closed Tab can take this entry out by it.
    var id: UUID
    var url: URL
    var title: String
    /// When it left.
    var at: Date
    var reason: Reason
    /// The space it was in. Nil for a tab of no space.
    var space: UUID?
    /// That space's name then, to say where it was once the space is gone.
    var spaceName: String?
    /// The row it sat at, where restoring puts it back.
    var index: Int?
    /// Shared by tabs that left together, so they can go back together.
    var batch: UUID?
    /// The folder it was in, by name.
    var folder: String?

    init(id: UUID = UUID(), url: URL, title: String, at: Date = Date(), reason: Reason = .closed,
         space: UUID? = nil, spaceName: String? = nil, index: Int? = nil, batch: UUID? = nil, folder: String? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.at = at
        self.reason = reason
        self.space = space
        self.spaceName = spaceName
        self.index = index
        self.batch = batch
        self.folder = folder
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, title, at, reason, space, spaceName, index, batch, folder
    }

    /// Only the address and the time are required: everything else has been
    /// added since, or may be, and a file written before it still decodes.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        url = try values.decode(URL.self, forKey: .url)
        at = try values.decode(Date.self, forKey: .at)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        reason = try values.decodeIfPresent(Reason.self, forKey: .reason) ?? .closed
        space = try values.decodeIfPresent(UUID.self, forKey: .space)
        spaceName = try values.decodeIfPresent(String.self, forKey: .spaceName)
        index = try values.decodeIfPresent(Int.self, forKey: .index)
        batch = try values.decodeIfPresent(UUID.self, forKey: .batch)
        folder = try values.decodeIfPresent(String.self, forKey: .folder)
    }

    /// The site it was on: the host without its "www.", or "" when the
    /// address has none.
    var host: String {
        let host = (url.host() ?? "").lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// What its row is called: the page's title, or the site until it had one.
    var label: String { title.isEmpty ? (host.isEmpty ? url.absoluteString : host) : title }
}

/// Observed property by property (docs/state-observation.md): the Library's
/// Archive reads `drawn`, and nothing else of the window is drawn again
/// when a tab leaves. The staged port was an `ObservableObject`, as the
/// stores it came from are; new shared state here is `@Observable`.
@MainActor @Observable
final class TabArchive {
    /// Every window's.
    static let shared = TabArchive()

    /// How long one is kept: past a month, History has the page.
    nonisolated static let keeps: TimeInterval = 30 * 86_400
    /// How many are kept, the newest.
    nonisolated static let cap = 1_000

    nonisolated static var file: URL { Store.file("archive.json") }

    /// When the file is read: at launch off the main thread; a test reads
    /// it at once, or holds the read back to add before it lands.
    enum Loading { case background, now, deferred }

    /// What a read of the file found, and whether the file may be written
    /// again: not while an unreadable one could not be moved out of the way.
    struct Read: Sendable {
        var entries: [ArchivedTab]
        var writable = true
    }

    /// Newest first. Before the first read is done, only what left since launch.
    private(set) var entries: [ArchivedTab] = [] {
        didSet { settled &+= 1 }
    }
    /// Written once `entries` holds its new value: a body SwiftUI ran
    /// inside the setter read the old list and is told nothing more
    /// (LibraryState.settled, docs/state-observation.md rule 6).
    private(set) var settled = 0
    /// The entries as a body reads them: see `settled`.
    var drawn: [ArchivedTab] {
        _ = settled
        return entries
    }
    /// The first read is done, and `entries` is everything kept.
    @ObservationIgnored private(set) var loaded = false

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let persists: Bool
    /// Serial, so the writes land in the order they were made.
    @ObservationIgnored private let io = DispatchQueue(label: "opal.archive.save", qos: .utility)
    @ObservationIgnored private var writable = true
    @ObservationIgnored private var savePending = false
    /// What the file holds, as far as this run knows.
    @ObservationIgnored private var saved: [ArchivedTab] = []
    /// Whether the last write failed: `io`'s alone to read and change.
    private final class Disk: @unchecked Sendable { var failed = false }
    @ObservationIgnored private let disk = Disk()

    /// What was taken out or changed before the first read was done: done
    /// again to what the file held, which had not been seen yet.
    private enum Change {
        case remove(Set<UUID>)
        case removeBatch(UUID)
        case clear(since: Date?)
        case retag(batch: UUID, reason: ArchivedTab.Reason)
    }
    @ObservationIgnored private var early: [Change] = []

    init(file: URL = TabArchive.file, persist: Bool = true, loading: Loading = .background) {
        self.file = file
        persists = persist
        guard persist else {
            loaded = true
            return
        }
        switch loading {
        case .now:
            finishLoading(TabArchive.read(file))
        case .deferred:
            break
        case .background:
            io.async { [weak self] in
                let read = TabArchive.read(file)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.finishLoading(read)
                }
            }
        }
    }

    // MARK: - changing it

    /// Tabs that just left, one publish and one save for all of them. One
    /// whose address is never kept (`eligible`) is left out here too, for a
    /// caller that made its entries by hand.
    func add(_ new: [ArchivedTab]) {
        let fit = new.filter { TabArchive.eligible(url: $0.url, private: false) }
        guard !fit.isEmpty else { return }
        entries = TabArchive.pruned(TabArchive.merged(entries, fit), now: Date())
        save()
    }

    func add(_ entry: ArchivedTab) { add([entry]) }

    /// Opened again, or forgotten from their rows. What was taken out.
    @discardableResult
    func remove(ids: Set<UUID>) -> [ArchivedTab] {
        guard !ids.isEmpty else { return [] }
        let gone = entries.filter { ids.contains($0.id) }
        change(.remove(ids))
        return gone
    }

    /// Tabs that left together, back together (a tidy-up undone, a deleted
    /// space brought back).
    @discardableResult
    func remove(batch: UUID) -> [ArchivedTab] {
        let gone = entries.filter { $0.batch == batch }
        change(.removeBatch(batch))
        return gone
    }

    /// Everything that left at or after `since`, or everything when nil:
    /// Clear History's ranges.
    func clear(since: Date? = nil) {
        change(.clear(since: since))
    }

    /// A batch the tidy-up put away says so, once the batch is known: the
    /// tabs are archived as they leave, before their batch is named.
    func retag(batch: UUID, as reason: ArchivedTab.Reason) {
        change(.retag(batch: batch, reason: reason))
    }

    /// The tabs that left together, newest first.
    func together(_ batch: UUID) -> [ArchivedTab] {
        entries.filter { $0.batch == batch }
    }

    private func change(_ change: Change) {
        if !loaded { early.append(change) }
        var list = entries
        TabArchive.apply(change, to: &list)
        guard list != entries else { return }
        entries = list
        save()
    }

    private nonisolated static func apply(_ change: Change, to list: inout [ArchivedTab]) {
        switch change {
        case .remove(let ids):
            list.removeAll { ids.contains($0.id) }
        case .removeBatch(let batch):
            list.removeAll { $0.batch == batch }
        case .clear(let since):
            if let since { list.removeAll { $0.at >= since } } else { list = [] }
        case .retag(let batch, let reason):
            for at in list.indices where list[at].batch == batch { list[at].reason = reason }
        }
    }

    // MARK: - the file

    /// What the file holds. No file is an empty archive. One that cannot be
    /// read or decoded is set aside under another name, and if even that
    /// fails nothing is written this run: it is never overwritten.
    nonisolated static func read(_ file: URL) -> Read {
        guard FileManager.default.fileExists(atPath: file.path) else { return Read(entries: []) }
        if let data = try? Data(contentsOf: file),
           let list = try? JSONDecoder().decode([ArchivedTab].self, from: data) {
            return Read(entries: list)
        }
        Store.quarantine(file)
        return Read(entries: [], writable: !FileManager.default.fileExists(atPath: file.path))
    }

    /// The first read landing: what the file held, with what was done
    /// before it landed done to it too, and what left meanwhile on top.
    func finishLoading(_ read: Read) {
        guard !loaded else { return }
        var disk = read.entries
        for change in early { TabArchive.apply(change, to: &disk) }
        early = []
        writable = read.writable
        saved = read.entries
        loaded = true
        entries = TabArchive.pruned(TabArchive.merged(disk, entries), now: Date())
        if entries != read.entries { save() }
    }

    /// One save per main-thread turn, however many tabs left in it. Nothing
    /// is written before the first read: the file has not been seen yet.
    private func save() {
        guard persists, loaded, writable, !savePending else { return }
        savePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.writeNow()
        }
    }

    private func writeNow(again: Bool = false) {
        guard savePending || again else { return }
        savePending = false
        let snapshot = entries
        guard snapshot != saved || again else { return }
        saved = snapshot
        let file = file, disk = disk
        io.async {
            disk.failed = true
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return }
            disk.failed = false
            // Where you have been is nobody else's on this Mac to read.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    /// Whether what is added now can reach the file, for a caller about to
    /// take tabs out of the only other file that holds them (a launch
    /// that archives, Tidy.swift): the first read is made here if it has
    /// not landed, and false is a file that could not be read or set
    /// aside, which nothing is written over this run. The caller then
    /// adds, calls `flush`, and only then writes its own file.
    func ready() -> Bool {
        guard persists else { return true }
        if !loaded {
            let file = file
            finishLoading(io.sync { TabArchive.read(file) })
        }
        return writable
    }

    /// In tests, under `flushAtQuit`, and before a row's file gives up its
    /// tabs: the pending save made now, and the disk waited for.
    func flush() {
        writeNow()
        io.sync {}
    }

    /// The file as the entries are now, a write that failed tried once
    /// more. False when it is not, for a clear to say so.
    func written() -> Bool {
        guard ready() else { return false }
        guard persists else { return true }
        let disk = disk
        writeNow(again: io.sync { disk.failed })
        return io.sync { !disk.failed }
    }

    /// At quit. A quit in the app's first moments can come before the first
    /// read has landed: it is made here then, so a tab that left since
    /// launch is merged with what the file held and written, not dropped
    /// with the save that was waiting for the read.
    func flushAtQuit() {
        if persists, !loaded {
            let file = file
            finishLoading(io.sync { TabArchive.read(file) })
        }
        flush()
    }

    // MARK: - the rules

    /// What left meanwhile over what was kept: an entry in both is the newer one's.
    nonisolated static func merged(_ kept: [ArchivedTab], _ new: [ArchivedTab]) -> [ArchivedTab] {
        let ids = Set(new.map(\.id))
        return new + kept.filter { !ids.contains($0.id) }
    }

    /// Newest first, a month at most, and no more than the cap: but never by
    /// cutting into the newest batch, so closing more tabs at once than the
    /// cap still keeps all of them, as Recently Closed does (keepGhosts).
    /// Tabs that left at the same instant stay in the order of their rows.
    nonisolated static func pruned(_ entries: [ArchivedTab], now: Date) -> [ArchivedTab] {
        let since = now.addingTimeInterval(-keeps)
        let fresh = entries.enumerated()
            .filter { $0.element.at >= since }
            .sorted { a, b in
                if a.element.at != b.element.at { return a.element.at > b.element.at }
                let rowA = a.element.index ?? .max, rowB = b.element.index ?? .max
                if rowA != rowB { return rowA < rowB }
                return a.offset < b.offset
            }
            .map(\.element)
        guard fresh.count > cap else { return fresh }
        guard let newest = fresh[0].batch else { return Array(fresh.prefix(cap)) }
        return fresh.enumerated().filter { $0.offset < cap || $0.element.batch == newest }.map(\.element)
    }

    /// What the Archive lists: nothing past its month, even before the next
    /// tab leaves; one space's or every space's; and, with words typed, what
    /// has every one of them in its title or its site, whatever the case or
    /// the accents ("cafe" finds "Café").
    nonisolated static func listed(_ entries: [ArchivedTab], matching query: String = "", space: UUID? = nil,
                                   now: Date) -> [ArchivedTab] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return pruned(entries, now: now).filter { entry in
            (space == nil || entry.space == space) && matches(entry, words)
        }
    }

    nonisolated static func matches(_ entry: ArchivedTab, _ words: [String]) -> Bool {
        let fields = [entry.title, entry.host]
        let loosely: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return words.allSatisfy { word in fields.contains { $0.range(of: word, options: loosely) != nil } }
    }

    /// Where restoring puts a tab back: the space it left, if that space is
    /// still there. One from a space deleted since, or from no space, goes
    /// to the space on screen.
    nonisolated static func restoreTarget(_ entry: ArchivedTab, spaces: [UUID], current: UUID) -> UUID {
        guard let space = entry.space, spaces.contains(space) else { return current }
        return space
    }

    /// What is never kept: a private tab, which nothing keeps; anything but
    /// a web page (the browser's own pages are one click away, a file's
    /// path says more than a host does); and an address with a name or a
    /// password in it, which must not be written to a file in the clear.
    nonisolated static func eligible(url: URL, private isPrivate: Bool) -> Bool {
        guard !isPrivate, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return false }
        return (url.user() ?? "").isEmpty && (url.password() ?? "").isEmpty
    }

    /// An entry for a tab that left, or nil when it is never kept.
    nonisolated static func entry(id: UUID = UUID(), url: URL, title: String, reason: ArchivedTab.Reason,
                                  space: UUID?, spaceName: String?, index: Int?, batch: UUID? = nil,
                                  folder: String? = nil, private isPrivate: Bool, at: Date = Date()) -> ArchivedTab? {
        guard eligible(url: url, private: isPrivate) else { return nil }
        return ArchivedTab(id: id, url: url, title: title, at: at, reason: reason, space: space, spaceName: spaceName,
                           index: index, batch: batch, folder: folder)
    }
}
