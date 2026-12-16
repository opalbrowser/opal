import Foundation
import OpalStore

// What one import brought, counted, and what it added, remembered so that
// one import can be taken back.
//
// Every run of an import, from Settings › Bring In or the welcome, makes an
// ImportRun. The importer tells it what it found and what it did with each
// thing; when the run is over it is an ImportBatch: the report (per kind,
// how many were found, added, here already and skipped, each skip with its
// reason) and the list of what the run added, which is what Undo Import
// takes out again (ArcImportUndo.swift).
//
// The batches live in one file of their own, imports.json, beside the
// session files: nothing another part of Opal reads, so no other file's
// format changes.
//
// Where this came from:
// - Cra, Packages/CraCore/Sources/CraCore/ImportReport.swift: a report per
//   kind of item, with the skipped ones listed beside their reason, and a
//   reason as a fixed sentence. Ported from Cra, (c) 2026 Victor Kildahl, MIT.
// The found, added, already here and skipped columns, the batch and its
// stack are this repo's own.

/// One import's counts, a line a kind.
struct ImportReport: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case spaces, pins, folders, tabs, rules, archived, passwords, history, extensions, boosts, bookmarks, signIns

        var title: String {
            switch self {
            case .spaces: return "Spaces"
            case .pins: return "Pinned tabs"
            case .folders: return "Folders"
            case .tabs: return "Tabs"
            case .rules: return "Link rules"
            case .archived: return "Archived tabs"
            case .passwords: return "Passwords"
            case .history: return "History"
            case .extensions: return "Extensions"
            case .boosts: return "Boosts"
            case .bookmarks: return "Bookmarks"
            case .signIns: return "Sign-ins"
            }
        }

        /// "2 spaces", "1 link rule", for the one line that says what came.
        func words(_ count: Int) -> String {
            let one: String, many: String
            switch self {
            case .spaces: (one, many) = ("space", "spaces")
            case .pins: (one, many) = ("pin", "pins")
            case .folders: (one, many) = ("folder", "folders")
            case .tabs: (one, many) = ("tab", "tabs")
            case .rules: (one, many) = ("link rule", "link rules")
            case .archived: (one, many) = ("archived tab", "archived tabs")
            case .passwords: (one, many) = ("password", "passwords")
            case .history: (one, many) = ("page of history", "pages of history")
            case .extensions: (one, many) = ("extension", "extensions")
            case .boosts: (one, many) = ("boost", "boosts")
            case .bookmarks: (one, many) = ("bookmark", "bookmarks")
            case .signIns: (one, many) = ("sign-in", "sign-ins")
            }
            return "\(count) \(count == 1 ? one : many)"
        }
    }

    /// Things left out for one reason: how many, and which, when one is
    /// worth naming (a link rule's text).
    struct Skip: Codable, Equatable, Sendable {
        var what: String?
        var reason: String
        var count: Int

        /// "3: older than 30 days", "“^https://.*”: Arc matches it by …".
        var words: String {
            if let what, !what.isEmpty { return "“\(what)”: \(reason)" }
            return "\(count): \(reason)"
        }
    }

    struct Line: Codable, Equatable, Sendable, Identifiable {
        var kind: Kind
        var found = 0
        var added = 0
        var present = 0
        var skipped: [Skip] = []
        /// The importer can't tell what was new from what was here, or
        /// what it found comes later: only how many it read is said, and
        /// what became of them in a word (history, sign-ins, extensions).
        var how: String?

        var id: String { kind.rawValue }
        var merged: Bool { how != nil }
        var skippedCount: Int { skipped.reduce(0) { $0 + $1.count } }
        var isEmpty: Bool { found == 0 && added == 0 && present == 0 && skipped.isEmpty }

        /// "12 found · 9 added · 2 already here · 1 skipped".
        var counts: String {
            if let how { return "\(found) found, \(how)" }
            // Only what was new is known of some (bookmarks).
            var parts = found == 0 && added > 0 ? ["\(added) added"] : ["\(found) found", "\(added) added"]
            if present > 0 { parts.append("\(present) already here") }
            if skippedCount > 0 { parts.append("\(skippedCount) skipped") }
            return parts.joined(separator: " · ")
        }
    }

    private(set) var lines: [Line] = []
    /// Things to know that are no count: a rule brought wider than it was.
    var notes: [String] = []

    subscript(kind: Kind) -> Line {
        get { lines.first { $0.kind == kind } ?? Line(kind: kind) }
        set {
            if let at = lines.firstIndex(where: { $0.kind == kind }) { lines[at] = newValue } else { lines.append(newValue) }
        }
    }

    /// One more reason things were left out, added to the same reason's
    /// count when it names nothing.
    mutating func skip(_ kind: Kind, _ reason: String, what: String? = nil, count: Int = 1) {
        guard count > 0 else { return }
        var line = self[kind]
        if what == nil, let at = line.skipped.firstIndex(where: { $0.what == nil && $0.reason == reason }) {
            line.skipped[at].count += count
        } else {
            line.skipped.append(Skip(what: what, reason: reason, count: count))
        }
        self[kind] = line
    }

    mutating func note(_ words: String) {
        if !notes.contains(words) { notes.append(words) }
    }

    /// The lines with anything in them, in the kinds' own order.
    var shown: [Line] {
        Kind.allCases.compactMap { kind in lines.first { $0.kind == kind && !$0.isEmpty } }
    }

    var isEmpty: Bool { shown.isEmpty }

    /// How many things the run added, of every kind it can count.
    var addedCount: Int { lines.filter { !$0.merged }.reduce(0) { $0 + $1.added } }

    /// "2 spaces, 9 pins, 14 tabs, 2 link rules": what was added, in a line;
    /// "Nothing new" when all of it was here already.
    var summary: String {
        let parts = shown.filter { !$0.merged && $0.added > 0 }.map { $0.kind.words($0.added) }
        return parts.isEmpty ? "Nothing new" : parts.joined(separator: ", ")
    }

    /// The summary cut to what a toast has room for: the first two kinds
    /// added, and "and more" for the rest. The whole of it is on the import
    /// page.
    var brief: String {
        let parts = shown.filter { !$0.merged && $0.added > 0 }.map { $0.kind.words($0.added) }
        guard parts.count > 2 else { return summary }
        return parts.prefix(2).joined(separator: ", ") + " and more"
    }

    /// The whole of it as text, a line a kind and a line a skip: for a log,
    /// the pasteboard, a probe.
    var plain: String {
        var out: [String] = []
        for line in shown {
            out.append("\(line.kind.title): \(line.counts)")
            for skip in line.skipped { out.append("  \(skip.words)") }
        }
        out += notes.map { "Note: \($0)" }
        return out.joined(separator: "\n")
    }
}

/// One import run: its report, and what it added, each thing with enough
/// of how it was added to tell later whether it is still the import's.
struct ImportBatch: Codable, Equatable, Identifiable, Sendable {
    struct MadeSpace: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var icon: String
    }

    /// Where a tab stood as the import laid it.
    enum Standing: String, Codable, Sendable {
        case pin, sharedPin, kept, open
    }

    struct AddedTab: Codable, Equatable, Sendable {
        var space: UUID
        /// The page, as TabImport.key says an address.
        var key: String
        /// The name it was given in the other browser, nil for none.
        var name: String?
        /// The folders it was put in, from the top down, empty for none.
        var folder: [String] = []
        var standing: Standing
    }

    var id = UUID()
    /// The browser it came from, by name: "Arc".
    var source: String
    var at = Date()
    /// The window it was laid into, nil for the first.
    var window: UUID?
    var report = ImportReport()
    var spaces: [MadeSpace] = []
    var tabs: [AddedTab] = []
    var routes: [LinkRoute] = []
    /// The Archive's entries it added, by their ids.
    var archived: [UUID] = []
    /// Arc's own ids of those, so taking them back lets them come again.
    var arcArchive: [String] = []
    var boosts: [String] = []

    /// Anything Undo Import could take out.
    var undoable: Bool {
        !(spaces.isEmpty && tabs.isEmpty && routes.isEmpty && archived.isEmpty && boosts.isEmpty)
    }
}

/// What became of the things one row was asked to take, counted as they
/// are laid (Browser.lay) and told to the run at the end.
struct ImportTally {
    /// The pages brought here before and taken out since (Space.brought).
    var taken: Set<String>
    var pinsHere = 0
    var pinsTaken = 0
    var tabsHere = 0
    var tabsTaken = 0
    var foundFolders: Set<String> = []
    var hereFolders: Set<String> = []
    var madeFolders: Set<String> = []

    static let closedSince = "Brought before and closed here since"
    static let pastNine = "Past nine pins in a space, brought as tabs that stay"
    static let emptyFolder = "Nothing new to put in it"

    init(taken: Set<String>) { self.taken = taken }

    /// A page not laid: here already, or taken out since it was brought.
    mutating func missed(_ key: String, pin: Bool) {
        switch (pin, taken.contains(key)) {
        case (true, true): pinsTaken += 1
        case (true, false): pinsHere += 1
        case (false, true): tabsTaken += 1
        case (false, false): tabsHere += 1
        }
    }

    /// The folders the kept tabs coming are in, each path of names one
    /// folder, and which of them the row has already.
    mutating func folders(of kept: [TabImport.Entry], here: Set<String>) {
        for entry in kept {
            guard let name = entry.folder else { continue }
            let names = Array((entry.path ?? [name]).prefix(Nest.deepest))
            for depth in names.indices { foundFolders.insert(names[...depth].joined(separator: Browser.folderStep)) }
        }
        hereFolders = foundFolders.intersection(here)
    }

    /// `over`: pins past the nine a space takes, laid as tabs that stay.
    /// `tabs` nil: only pins were laid here, the rest by another call.
    @MainActor
    func tell(_ run: ImportRun?, pins: Int, pinned: Int, over: Int, tabs: Int? = nil, laid: Int = 0) {
        guard let run else { return }
        run.count(.pins, found: pins, added: pinned, present: pinsHere)
        run.skip(.pins, Self.closedSince, count: pinsTaken)
        run.skip(.pins, Self.pastNine, count: over)
        guard let tabs else { return }
        run.count(.tabs, found: tabs + over, added: laid + over, present: tabsHere)
        run.skip(.tabs, Self.closedSince, count: tabsTaken)
        let made = madeFolders.intersection(foundFolders).count
        run.count(.folders, found: foundFolders.count, added: made, present: hereFolders.count)
        run.skip(.folders, Self.emptyFolder, count: foundFolders.count - made - hereFolders.count)
    }
}

/// An import as it runs: what the importer tells it becomes the batch.
@MainActor
final class ImportRun {
    private(set) var batch: ImportBatch

    init(from source: String, window: UUID? = nil) {
        batch = ImportBatch(source: source, window: window)
    }

    var id: UUID { batch.id }
    var report: ImportReport {
        get { batch.report }
        set { batch.report = newValue }
    }

    func count(_ kind: ImportReport.Kind, found: Int = 0, added: Int = 0, present: Int = 0) {
        var line = batch.report[kind]
        line.found += found
        line.added += added
        line.present += present
        batch.report[kind] = line
    }

    /// A kind the importer can only say how many it read of.
    func merged(_ kind: ImportReport.Kind, found: Int, how: String = "merged with what was here") {
        var line = batch.report[kind]
        line.found += found
        line.how = how
        batch.report[kind] = line
    }

    func skip(_ kind: ImportReport.Kind, _ reason: String, what: String? = nil, count: Int = 1) {
        batch.report.skip(kind, reason, what: what, count: count)
    }

    func note(_ words: String) { batch.report.note(words) }

    func made(_ space: Space) {
        guard !batch.spaces.contains(where: { $0.id == space.id }) else { return }
        batch.spaces.append(.init(id: space.id, name: space.name, icon: space.icon))
    }

    func added(_ tab: ImportBatch.AddedTab) { batch.tabs.append(tab) }
    func added(route: LinkRoute) { batch.routes.append(route) }
    func added(boost id: String) { batch.boosts.append(id) }
    func added(archived id: UUID, arc: String) {
        batch.archived.append(id)
        batch.arcArchive.append(arc)
    }
}

/// The imports made, newest last, and what Undo Import said of the last one
/// taken back. One for the app.
@MainActor
final class ImportLedger: ObservableObject {
    static let shared = ImportLedger()

    nonisolated static var file: URL { Store.file("imports.json") }
    /// How many batches are kept for Undo: a handful of repeat imports.
    nonisolated static let most = 8

    private struct Kept: Codable {
        var batches: [ImportBatch] = []
        var last: ImportBatch?
        var arcArchived: [String] = []
        var undone: String?
    }

    /// The runs that added something, oldest first: what Undo Import takes
    /// back, the newest first.
    @Published private(set) var batches: [ImportBatch] = []
    /// The run made last, whether or not it added anything: its report is
    /// the one shown.
    @Published private(set) var last: ImportBatch?
    /// What the last Undo Import did, said until the next import.
    @Published private(set) var undone: String?
    /// Arc's ids of the archived tabs brought so far: one of them is never
    /// brought twice, even once it was opened again or forgotten here.
    private(set) var arcArchived: Set<String> = []

    private let file: URL
    private let persists: Bool

    init(file: URL = ImportLedger.file, persist: Bool = true) {
        self.file = file
        persists = persist
        guard persist, let data = try? Data(contentsOf: file),
              let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return }
        batches = kept.batches
        last = kept.last
        undone = kept.undone
        arcArchived = Set(kept.arcArchived)
    }

    /// The batch Undo Import would take back now.
    var undoable: ImportBatch? { batches.last }

    /// A run over: shown as the last one, and kept for Undo when it added
    /// anything. One that added nothing leaves the earlier ones to undo.
    func keep(_ batch: ImportBatch) {
        last = batch
        undone = nil
        arcArchived.formUnion(batch.arcArchive)
        if batch.undoable {
            batches.append(batch)
            if batches.count > Self.most { batches.removeFirst(batches.count - Self.most) }
        }
        save()
    }

    /// A batch taken back: its archived tabs may come again.
    func took(back batch: ImportBatch, said words: String) {
        batches.removeAll { $0.id == batch.id }
        arcArchived.subtract(batch.arcArchive)
        // The report shown is of a run that can still be taken back, or none.
        last = batches.last
        undone = words
        save()
    }

    /// A test's world, or a probe's, starts with nothing kept.
    func forget() {
        batches = []
        last = nil
        undone = nil
        arcArchived = []
        save()
    }

    private func save() {
        guard persists else { return }
        let kept = Kept(batches: batches, last: last, arcArchived: arcArchived.sorted(), undone: undone)
        guard let data = try? JSONEncoder().encode(kept) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        // The addresses brought in are nobody else's on this Mac to read.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
