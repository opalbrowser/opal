import CryptoKit
import Foundation

// Arc's archive, brought into the Library's Archive (TabArchive.swift).
//
// Arc keeps the tabs it archived in StorableArchiveItems.json, beside
// StorableSidebar.json:
//
//   {"items": [{"sidebarItem": {"id": …, "title": <a name given in Arc, or null>,
//                               "data": {"tab": {"savedURL": …, "savedTitle": …}}},
//               "archivedAt": <seconds since 2001>,
//               "reason": "auto" | "manual",
//               "source": {"space": {"_0": "<space id>"}} | {"littleArc": …} | …}]}
//
// Each comes as an ArchivedTab with the time it left Arc's sidebar, its
// title, its address and the space here that its space there came to
// (Space.origin), "auto" for one Arc's own timer archived and "closed" for
// one closed by hand; a reason Arc does not say is "auto".
//
// The Archive's own rules decide what is kept (TabArchive.eligible, keeps,
// cap): web pages only, no address with a name or password in it, a month
// at most and the newest thousand. What they leave out is counted in the
// report, each under its reason. One of Arc's tabs comes once: each is kept
// under an id made from Arc's own, and the ids brought are remembered
// (ImportLedger.arcArchived), so one opened again or forgotten here since
// does not come back with the next import.
//
// Where this came from:
// - Cra, Sources/Cra/Services/Import/Importers.swift (the "Archive" part of
//   `ArcImporter.plan`, lines 359-385) and its made-up profile,
//   Tests/Fixtures/Arc/StorableArchiveItems.json: the file's shape. Ported
//   from Cra, (c) 2026 Victor Kildahl, MIT.
// - The earlier Opal, search-browser/Sources/Opal/ImportArc.swift: a file past a size is not read.
//   (c) 2026 Office Commun, MIT.

enum ArcArchive {
    static let fileName = "StorableArchiveItems.json"
    /// Years of archived tabs are a few megabytes; a file past this is not read.
    static let maxBytes = 64 << 20

    struct Item: Equatable {
        /// Arc's id of the tab, or, for one without, its address and time.
        var id: String
        var address: String
        var title: String
        /// When it left Arc's sidebar, nil when Arc doesn't say.
        var at: Date?
        /// Arc's timer archived it; false for one closed by hand.
        var auto: Bool
        /// Arc's id of the space it was in.
        var space: String?
    }

    /// The archived tabs in the file's order, nil when the file isn't one
    /// of Arc's. An entry that is no tab (a folder, a split) is left out.
    static func read(_ data: Data) -> [Item]? {
        guard data.count <= maxBytes,
              let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = top["items"] as? [Any] else { return nil }
        var out: [Item] = []
        // Arc writes some lists as an id and its object in turn: only the
        // objects are entries.
        for case let entry as [String: Any] in raw {
            guard let item = entry["sidebarItem"] as? [String: Any],
                  let tab = (item["data"] as? [String: Any])?["tab"] as? [String: Any],
                  let address = tab["savedURL"] as? String, !address.isEmpty else { continue }
            let at = date(entry["archivedAt"])
            let named = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let saved = (tab["savedTitle"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? address + "\u{1F}" + String(at?.timeIntervalSinceReferenceDate ?? 0)
            let space = ((entry["source"] as? [String: Any])?["space"] as? [String: Any])?["_0"] as? String
            out.append(Item(id: id, address: address, title: named ?? saved ?? "", at: at,
                            auto: (entry["reason"] as? String) != "manual", space: space))
        }
        return out
    }

    /// Seconds since 2001, as Arc writes its times; a date written out in
    /// words (ISO 8601) is read too.
    private static func date(_ raw: Any?) -> Date? {
        if let number = raw as? NSNumber, number.doubleValue.isFinite { return Date(timeIntervalSinceReferenceDate: number.doubleValue) }
        if let text = raw as? String { return ISO8601DateFormatter().date(from: text) }
        return nil
    }

    /// The Archive's id for one of Arc's tabs: the same every time it is
    /// read, and never a tab's own id here. Its seed is the one the first
    /// import used, under the app's former name, so an import made then is
    /// found again.
    static let entrySeed = "gem.arc.archive:" // brand: keep

    static func entryID(_ arcID: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data((entrySeed + arcID).utf8)).prefix(16))
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                           digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
    }

    // MARK: - the plan

    enum Reason {
        static let notWeb = "Not a web page"
        static let credentials = "A name or password in its address"
        static let undated = "Arc does not say when it was archived"
        static let old = "Older than 30 days"
        static let past = "Past the 1,000 the Archive keeps"
    }

    struct Plan: Equatable {
        /// What to add, newest first.
        var entries: [ArchivedTab] = []
        /// Arc's id of each entry, by the entry's.
        var arc: [UUID: String] = [:]
        var found = 0
        var present = 0
        var skipped: [ImportReport.Skip] = []
    }

    /// What bringing the items would add. `spaces`: Arc's space ids, in
    /// lower case, to the spaces here they came to, with their names;
    /// `names`: Arc's own names for its spaces, for one not brought;
    /// `have`: the ids in the Archive now; `brought`: Arc's ids brought
    /// before.
    static func plan(_ items: [Item], spaces: [String: (id: UUID, name: String)], names: [String: String] = [:],
                     have: Set<UUID>, brought: Set<String>, now: Date) -> Plan {
        var plan = Plan()
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        let since = now.addingTimeInterval(-TabArchive.keeps)
        for item in items where seen.insert(item.id).inserted {
            plan.found += 1
            let id = entryID(item.id)
            if brought.contains(item.id) || have.contains(id) {
                plan.present += 1
                continue
            }
            guard let url = URL(string: item.address), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", url.host()?.isEmpty == false else {
                counts[Reason.notWeb, default: 0] += 1
                continue
            }
            guard TabArchive.eligible(url: url, private: false) else {
                counts[Reason.credentials, default: 0] += 1
                continue
            }
            guard let at = item.at else {
                counts[Reason.undated, default: 0] += 1
                continue
            }
            guard at >= since else {
                counts[Reason.old, default: 0] += 1
                continue
            }
            let home = item.space.flatMap { spaces[$0.lowercased()] }
            let name = home?.name ?? item.space.flatMap { names[$0.lowercased()] }
            plan.entries.append(ArchivedTab(id: id, url: url, title: item.title, at: at, reason: item.auto ? .auto : .closed,
                                            space: home?.id, spaceName: name))
            plan.arc[id] = item.id
        }
        plan.entries.sort { $0.at > $1.at }
        plan.skipped = [Reason.notWeb, Reason.credentials, Reason.undated, Reason.old].compactMap { reason in
            counts[reason].map { ImportReport.Skip(what: nil, reason: reason, count: $0) }
        }
        return plan
    }

    // MARK: - bringing them

    /// Arc's archive file, beside its sidebar's: nil for any other
    /// browser, and outside an import.
    static func file(of source: Chromium.Source) -> URL? {
        guard source.bundle == TabImport.arc, source.credentialAccess else { return nil }
        return source.root.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    /// Arc's names for its spaces, by their ids in lower case, from its
    /// sidebar file: for an archived tab whose space did not come.
    static func spaceNames(in sidebar: Data) -> [String: String] {
        guard sidebar.count <= maxBytes,
              let top = try? JSONSerialization.jsonObject(with: sidebar) as? [String: Any],
              let containers = (top["sidebar"] as? [String: Any])?["containers"] as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for container in containers {
            for case let space as [String: Any] in container["spaces"] as? [Any] ?? [] {
                guard let id = space["id"] as? String, let title = space["title"] as? String, !title.isEmpty else { continue }
                out[id.lowercased()] = title
            }
        }
        return out
    }

    /// Arc's archive into the Archive, through its own `add`, after Arc's
    /// spaces have come. Counted in the run.
    @MainActor static func bring(from source: Chromium.Source, into browser: Browser, run: ImportRun,
                                 archive: TabArchive? = nil, ledger: ImportLedger? = nil, now: Date = Date()) {
        let archive = archive ?? .shared, ledger = ledger ?? .shared
        guard let file = Self.file(of: source), FileManager.default.fileExists(atPath: file.path) else { return }
        guard let data = ArcLinkRules.bytes(file, most: maxBytes), let items = read(data) else {
            run.skip(.archived, "Arc’s archive file could not be read")
            return
        }
        var spaces: [String: (id: UUID, name: String)] = [:]
        for space in browser.spaces {
            guard let origin = space.origin, origin.hasPrefix("Arc:") else { continue }
            spaces[String(origin.dropFirst(4)).lowercased()] = (space.id, space.name)
        }
        let sidebar = file.deletingLastPathComponent().appendingPathComponent("StorableSidebar.json")
        let names = ArcLinkRules.bytes(sidebar, most: maxBytes).map(spaceNames) ?? [:]
        let plan = Self.plan(items, spaces: spaces, names: names, have: Set(archive.entries.map(\.id)),
                             brought: ledger.arcArchived, now: now)
        archive.add(plan.entries)
        // What the Archive kept of them: past its thousand, the oldest go.
        let kept = Set(archive.entries.map(\.id))
        var added = 0
        for entry in plan.entries where kept.contains(entry.id) {
            added += 1
            if let arc = plan.arc[entry.id] { run.added(archived: entry.id, arc: arc) }
        }
        run.count(.archived, found: plan.found, added: added, present: plan.present)
        for skip in plan.skipped { run.skip(.archived, skip.reason, count: skip.count) }
        run.skip(.archived, Reason.past, count: plan.entries.count - added)
    }
}
