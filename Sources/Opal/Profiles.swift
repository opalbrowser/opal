import Foundation
import SyncKit

// Profiles: a name for each set of sign-ins.
//
// A profile is what it always was underneath, the website store some
// spaces share (Space.profileID). This file gives it a name and a record,
// kept beside the spaces as an overlay: a profile with no record is named
// for its space, as History names it, so a Mac that has never renamed
// anything writes nothing, and its guesses never travel to another Mac in
// place of a name somebody typed.
//
// The shape follows the earlier Opal's Profiles.swift (MIT, © Office
// Commun: a list in one file, an unreadable copy set aside, rename that
// refuses an empty name) and Vane's ProfileManager (MIT, © Nuh Naci
// Kusculu: create, rename, delete, the list saved before anything is
// erased). Notices in THIRD_PARTY_NOTICES.md.

/// What is written down about one profile.
struct BrowsingProfile: Codable, Identifiable, Equatable, Sendable {
    /// The website store's id: Space.profileID of every space in it.
    var id: UUID
    var name: String
    /// When it was last made, renamed or deleted, in seconds since 1970.
    /// Of two Macs' records of one profile, the newer is the one kept.
    var edited: Double
    /// Deleted by hand. The record stays so the other Mac hears of it.
    var gone: Bool = false

    init(id: UUID, name: String, edited: Double, gone: Bool = false) {
        self.id = id
        self.name = name
        self.edited = edited
        self.gone = gone
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        name = try box.decode(String.self, forKey: .name)
        edited = try box.decodeIfPresent(Double.self, forKey: .edited) ?? 0
        gone = try box.decodeIfPresent(Bool.self, forKey: .gone) ?? false
    }
}

enum Profiles {
    static let fileName = "space-profiles.json"
    /// The records changed on this Mac, by hand or from another Mac.
    static let changed = Notification.Name("opal.profiles.changed")

    /// A profile as Settings lists it: its name and the spaces in it.
    struct Listed: Identifiable, Equatable {
        let id: UUID
        let name: String
        let spaces: [Space]
        /// The one spaces without sign-ins of their own share.
        var isFirst: Bool { id == Space.firstID }
    }

    /// What becomes of a profile when its last space is deleted by hand:
    /// kept, signed in, for another space, or deleted with it.
    enum Fate { case kept, deleted }

    // MARK: - the file

    /// The records on disk. None for no file. A file that cannot be read
    /// as a list is moved aside under a name of its own and counts as
    /// none: every profile a space uses is still listed, by its space's
    /// name, and nothing is erased for a record that could not be read.
    static func saved(in folder: URL = Store.folder) -> [BrowsingProfile] {
        let file = folder.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: file) else { return [] }
        if let list = try? JSONDecoder().decode([BrowsingProfile].self, from: data) { return list }
        let aside = folder.appendingPathComponent("space-profiles.unreadable-\(UUID().uuidString).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        return []
    }

    /// Writes the records, whole. False when they could not be written:
    /// nothing that depends on them, a deletion above all, goes ahead.
    @discardableResult
    static func save(_ list: [BrowsingProfile], in folder: URL = Store.folder) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // In one order, by id, whichever Mac wrote them: two Macs that
        // hold the same records hold the same file, and neither sends it.
        guard let data = try? encoder.encode(list.sorted { $0.id.uuidString < $1.id.uuidString }) else { return false }
        do { try data.write(to: folder.appendingPathComponent(fileName), options: .atomic) }
        catch { return false }
        NotificationCenter.default.post(name: changed, object: nil)
        return true
    }

    // MARK: - who is listed

    /// The spaces a profile can hold: the shared pins are nobody's.
    private static func members(_ spaces: [Space]) -> [Space] {
        spaces.filter { $0.id != Space.retiredMailID && $0.id != Space.pinsID }
    }

    /// The profiles, as Settings lists them: the first, always; then each
    /// one a space uses, in the spaces' order; then those kept with no
    /// space, by name. A deleted one that a space still uses is listed all the
    /// same: its sign-ins are in use until that space has left.
    static func listed(_ spaces: [Space], saved: [BrowsingProfile]) -> [Listed] {
        var order: [UUID] = [Space.firstID]
        var held: [UUID: [Space]] = [Space.firstID: []]
        for space in members(spaces) {
            let profile = space.profileID
            if held[profile] == nil { order.append(profile) }
            held[profile, default: []].append(space)
        }
        let empty = saved.filter { !$0.gone && held[$0.id] == nil }
            .sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
        for record in empty where held[record.id] == nil {
            order.append(record.id)
            held[record.id] = []
        }
        return order.map { Listed(id: $0, name: name(of: $0, among: spaces, saved: saved), spaces: held[$0] ?? []) }
    }

    /// What a profile is called: what its record says; with none, the
    /// name of the space whose sign-ins these first were, or of the first
    /// space in it, as History's picker has always named it.
    static func name(of id: UUID, among spaces: [Space], saved: [BrowsingProfile]) -> String {
        if let typed = saved.first(where: { $0.id == id })?.name.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
            return typed
        }
        let those = members(spaces).filter { $0.profileID == id }
        if let named = those.first(where: { $0.id == id }) ?? those.first { return named.name }
        return id == Space.firstID ? "Personal" : "New Profile"
    }

    /// A name nobody has yet: "Work", then "Work 2", "Work 3". After
    /// lilo's first unused color (MIT, ProfileManager.createProfile).
    static func freeName(_ wanted: String, taken: [String]) -> String {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "New Profile" : trimmed
        let used = Set(taken.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        guard used.contains(base.lowercased()) else { return base }
        var number = 2
        while used.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    /// "1 space", "3 spaces", as Vane counts them (MIT, ProfilesPane).
    static func count(_ spaces: Int) -> String {
        switch spaces {
        case 0: "No spaces"
        case 1: "1 space"
        default: "\(spaces) spaces"
        }
    }

    // MARK: - keeping and removing

    /// The profile is somebody's to keep: it has a record, not deleted.
    /// Its sign-ins stay on this Mac with no space in it.
    static func keeps(_ id: UUID, saved: [BrowsingProfile]) -> Bool {
        saved.contains { $0.id == id && !$0.gone }
    }

    /// The records with this profile written down under this name, and
    /// back among the living if it was deleted.
    static func kept(_ saved: [BrowsingProfile], _ id: UUID, name: String, at now: Double) -> [BrowsingProfile] {
        placed(BrowsingProfile(id: id, name: name, edited: now), in: saved)
    }

    /// The profiles written down and not deleted, the first aside: each
    /// has a store and a history of its own, with or without a space in
    /// it, for what clears every profile's (Clear Site Data, Clear History).
    static func standing(_ saved: [BrowsingProfile]) -> [UUID] {
        saved.filter { !$0.gone && $0.id != Space.firstID && $0.id != Space.retiredMailID && $0.id != Space.pinsID }.map(\.id)
    }

    /// The records with this profile written down under the name it goes
    /// by, if it had no record: a guess, not an edit, stamped so that a
    /// name typed or a deletion made on any Mac at any time wins over it.
    /// One already written down, deleted or not, is left as it is.
    static func pinned(_ saved: [BrowsingProfile], _ id: UUID, name: String) -> [BrowsingProfile] {
        saved.contains { $0.id == id } ? saved : saved + [BrowsingProfile(id: id, name: name, edited: 0)]
    }

    /// The records with this profile deleted. One never written down is
    /// written down deleted, so the other Mac hears of it.
    static func removed(_ saved: [BrowsingProfile], _ id: UUID, name: String, at now: Double) -> [BrowsingProfile] {
        placed(BrowsingProfile(id: id, name: name, edited: now, gone: true), in: saved)
    }

    /// An edit is the later of the two whatever this Mac's clock says: one
    /// made here to a record another Mac stamped ahead still wins.
    private static func placed(_ record: BrowsingProfile, in saved: [BrowsingProfile]) -> [BrowsingProfile] {
        var list = saved, record = record
        if let at = list.firstIndex(where: { $0.id == record.id }) {
            record.edited = max(record.edited, list[at].edited + 1)
            list[at] = record
        } else {
            list.append(record)
        }
        return list
    }
}

// MARK: - between Macs

// Each record travels as a sync record of its own kind, told and taken
// with the spaces (SyncShapes.spaceProfile), since iCloud carries no files
// (ICloudKinds). They are merged profile by profile, by when each was
// edited: a rename on one Mac and a new profile on the other both survive.
// No record is ever removed from the journal: a Mac with no file has
// nothing to say, and a deletion is a record that says so. Which spaces
// are in which profile travels with the spaces themselves.
extension Profiles {
    /// Two Macs' records as one list, by id: of two records of one
    /// profile the one edited later; at a tie a deletion, then the name
    /// that sorts first, so both Macs choose alike.
    static func merged(_ mine: [BrowsingProfile], _ theirs: [BrowsingProfile]) -> [BrowsingProfile] {
        var by: [UUID: BrowsingProfile] = [:]
        for record in mine + theirs {
            guard let held = by[record.id] else { by[record.id] = record; continue }
            if wins(record, over: held) { by[record.id] = record }
        }
        return by.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private static func wins(_ a: BrowsingProfile, over b: BrowsingProfile) -> Bool {
        if a.edited != b.edited { return a.edited > b.edited }
        if a.gone != b.gone { return a.gone }
        return a.name < b.name
    }

    /// Another Mac's records merged into this Mac's file. True when the
    /// file changed.
    @discardableResult
    static func take(_ theirs: [BrowsingProfile], in folder: URL = Store.folder) -> Bool {
        let mine = saved(in: folder)
        let both = merged(mine, theirs)
        guard both != merged(mine, []) else { return false }
        return save(both, in: folder)
    }

    /// The records as sync tells them, by the profile's id.
    static func records(_ list: [BrowsingProfile]) -> [String: [String: Value]] {
        Dictionary(list.map { ($0.id.uuidString, ["name": .string($0.name), "edited": .number($0.edited), "gone": .bool($0.gone)]) },
                   uniquingKeysWith: { a, _ in a })
    }

    /// What sync's records say, in the file's order. One that is no
    /// profile, or was removed by something that should not have, is
    /// left out.
    static func profiles(from records: [SyncKit.Record]) -> [BrowsingProfile] {
        records.compactMap { record -> BrowsingProfile? in
            guard record.alive(), let id = UUID(uuidString: record.id), let name = record["name"]?.string,
                  let edited = record["edited"]?.number else { return nil }
            return BrowsingProfile(id: id, name: name, edited: edited, gone: record["gone"]?.bool ?? false)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The profiles deleted, here or on another Mac, whose sign-ins can
    /// go from this Mac: no space uses them any more, and they have not
    /// been put on the list already. Never the first profile's.
    static func erasable(_ saved: [BrowsingProfile], spaces: [Space], done: Set<UUID>) -> [UUID] {
        let used = Set(members(spaces).map(\.profileID))
        return saved.filter { $0.gone && !used.contains($0.id) && !done.contains($0.id) }.map(\.id)
            .filter { $0 != Space.firstID && $0 != Space.retiredMailID && $0 != Space.pinsID }
    }

    private static let sweptKey = "profiles.swept"

    /// Each profile deleted and out of use put on the list of stores to
    /// erase in a day (Spaces.eraseLater), once: at launch, when the
    /// spaces change, and when another Mac's records arrive. A deletion
    /// from another Mac waits here until that Mac's moves of its spaces
    /// have arrived too.
    @MainActor
    static func sweep() {
        let saved = saved()
        let deleted = Set(saved.filter(\.gone).map(\.id))
        let before = Set((Store.settings.stringArray(forKey: sweptKey) ?? []).compactMap(UUID.init(uuidString:)))
        // One kept again since is forgotten: deleted again, it goes again.
        var done = before.intersection(deleted)
        for id in erasable(saved, spaces: Spaces.read(), done: done) {
            Spaces.eraseLater(id)
            done.insert(id)
        }
        guard done != before else { return }
        if done.isEmpty { Store.settings.removeObject(forKey: sweptKey) }
        else { Store.settings.set(done.map(\.uuidString).sorted(), forKey: sweptKey) }
    }

    @MainActor private static var watching = false

    /// From launch on, the spaces changing is a reason to look again.
    @MainActor
    static func watch() {
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: Spaces.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { sweep() }
        }
        sweep()
    }
}

