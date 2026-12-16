import AppKit
import Foundation

// Undo Import: one import run taken back (ImportBatch, ArcImportReport.swift).
//
// Only what that run added goes, and only while it is still recognizably
// the import's. The rule, for each kind:
//
// - A tab or a pin goes when it is still in the space the import put it in,
//   still the page it was brought as (a pin or a kept tab by the address it
//   is pinned at, an open tab by the address it is on), still under the
//   name it came with or under none, still standing as it was laid (a pin,
//   a kept row, an open tab) and still in the same folders, by their names
//   from the top down. One renamed, moved into or out of a folder or to
//   another space, pinned or unpinned since, or, an open tab, browsed on to
//   another page, stays. The tab in front in the window
//   stays, whatever it is: nothing you are looking at is closed under you.
//   One tab goes for each page the import brought, the first that matches.
// - A link rule goes when its site still opens the space, in the window,
//   the import said. One edited since stays.
// - An archived tab goes when it is still in the Archive. One opened again
//   or forgotten since is gone already.
// - A boost goes when it is still there.
// - A space the import made goes last, and only when, after all that, it
//   has no tab or pin left in any window, still has the name and the icon
//   it came with, no link rule and no archived tab of yours point at it,
//   and it is not the only space or on screen in another window. A space
//   that has gained anything since, or still holds a tab of the import's
//   that you changed, stays with what is in it.
// - A space that was here before the import is never removed, only the
//   import's tabs taken out of it.
//
// Passwords, history, sign-ins, bookmarks, cards and extensions are not
// taken back: they are merged into stores that do not say which import a
// row came from.
//
// The scenarios are Kaizu's (Sources/Kaizu/Models/BrowserStore+ArcImportUndo.swift,
// MPL): exactly this import's items, a space only when it is unused and
// unchanged. The code is this repo's own.

/// What Undo Import did, for the line that says so.
struct ImportUndone: Equatable {
    var spaces = 0
    var tabs = 0
    var rules = 0
    var archived = 0
    var boosts = 0
    /// Of the import's tabs and pins, those that stayed.
    var tabsKept = 0
    var rulesKept = 0
    /// The spaces the import made that stayed, by name.
    var spacesKept: [String] = []

    var removed: Int { spaces + tabs + rules + archived + boosts }

    /// "Removed 2 spaces, 23 tabs, 2 link rules and 8 archived tabs. Kept 1
    /// space and 2 tabs you have changed or used."
    var words: String {
        func list(_ parts: [String]) -> String {
            parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        }
        var gone: [String] = []
        if spaces > 0 { gone.append(ImportReport.Kind.spaces.words(spaces)) }
        if tabs > 0 { gone.append(ImportReport.Kind.tabs.words(tabs)) }
        if rules > 0 { gone.append(ImportReport.Kind.rules.words(rules)) }
        if archived > 0 { gone.append(ImportReport.Kind.archived.words(archived)) }
        if boosts > 0 { gone.append(ImportReport.Kind.boosts.words(boosts)) }
        var kept: [String] = []
        if !spacesKept.isEmpty { kept.append(ImportReport.Kind.spaces.words(spacesKept.count)) }
        if tabsKept > 0 { kept.append(ImportReport.Kind.tabs.words(tabsKept)) }
        if rulesKept > 0 { kept.append(ImportReport.Kind.rules.words(rulesKept)) }
        var out = gone.isEmpty ? "Nothing of the import was left to remove" : "Removed " + list(gone)
        if !kept.isEmpty { out += ". Kept " + list(kept) + " you have changed or used" }
        return out
    }
}

/// A tab as Undo Import compares it with what the import laid.
struct ImportedLook: Equatable {
    var key: String?
    var name: String?
    var folder: [String]
    var standing: ImportBatch.Standing

    /// As the import's record of a tab it just laid in a space.
    func added(in space: UUID) -> ImportBatch.AddedTab? {
        key.map { ImportBatch.AddedTab(space: space, key: $0, name: name, folder: folder, standing: standing) }
    }

    /// Still the import's: the same page, name, standing and folders.
    func matches(_ added: ImportBatch.AddedTab) -> Bool {
        key != nil && key == added.key && name == added.name && standing == added.standing && folder == added.folder
    }
}

extension Browser {
    /// A tab of a row as Undo Import compares it. A pin or a kept tab is
    /// the page it is pinned at, wherever it has been browsed to since.
    static func importedLook(_ tab: Tab) -> ImportedLook {
        let standing: ImportBatch.Standing = tab.everywhere != nil ? .sharedPin : tab.pin != nil ? .pin : tab.kept ? .kept : .open
        let page = standing == .open ? tab.pending ?? tab.address : tab.home ?? tab.pending ?? tab.address
        return ImportedLook(key: page.map(TabImport.key), name: tab.name, folder: tab.nest?.chain.map(\.name) ?? [], standing: standing)
    }

    /// The same of a row's line in its file; `shared`: the shared pins' file.
    static func importedLook(_ entry: Session.Entry, shared: Bool = false) -> ImportedLook {
        let standing: ImportBatch.Standing = shared ? .sharedPin : entry.pin != nil ? .pin : entry.kept == true ? .kept : .open
        let address = standing == .open ? entry.url : entry.home ?? entry.url
        var folder: [String] = []
        if entry.folder != nil, let name = entry.folderName { folder = (entry.folderPath ?? []).map(\.name) + [name] }
        return ImportedLook(key: URL(string: address).map(TabImport.key), name: entry.name, folder: folder, standing: standing)
    }

    /// Which of a row are still the import's, one for each thing it added,
    /// the first that matches; `sparing` one, the tab in front.
    static func importedPlaces<Row>(in row: [Row], of added: [ImportBatch.AddedTab], look: (Row) -> ImportedLook,
                                    sparing spared: (Row) -> Bool = { _ in false }) -> Set<Int> {
        var wanted = added
        var out = Set<Int>()
        for (index, one) in row.enumerated() where !wanted.isEmpty {
            let seen = look(one)
            guard let at = wanted.firstIndex(where: seen.matches) else { continue }
            wanted.remove(at: at)
            if !spared(one) { out.insert(index) }
        }
        return out
    }

    /// One import run taken back, by the rule at the head of this file.
    @discardableResult
    func undoImport(_ batch: ImportBatch, archive: TabArchive = .shared, routes: LinkRoutes = .shared) -> ImportUndone {
        var done = ImportUndone()
        var gone: [UUID: Set<String>] = [:]

        // The shared pins, one row for every window.
        let pins = batch.tabs.filter { $0.standing == .sharedPin }
        let removedPins = pins.isEmpty ? 0 : undoSharedPins(pins, gone: &gone)
        done.tabs += removedPins

        // Each space's own row: on screen, put aside, or only in its file.
        let rows = Dictionary(grouping: batch.tabs.filter { $0.standing != .sharedPin }, by: \.space)
        for (space, added) in rows where spaces.contains(where: { $0.id == space }) {
            let keys = undoRow(added, in: space)
            done.tabs += keys.count
            gone[space, default: []].formUnion(keys)
        }
        done.tabsKept = batch.tabs.count - done.tabs

        // A page taken back may come again with the next import.
        for (space, keys) in gone {
            guard let at = spaces.firstIndex(where: { $0.id == space }), let brought = spaces[at].brought else { continue }
            let left = brought.filter { !keys.contains($0) }
            spaces[at].brought = left.isEmpty ? nil : left
        }

        for route in batch.routes {
            if routes.route(site: route.site) == route {
                routes.remove(route.site)
                done.rules += 1
            } else {
                done.rulesKept += 1
            }
        }

        done.archived = archive.remove(ids: Set(batch.archived)).count

        let boosts = Set(Boosts.shared.records.map(\.id))
        let leaving = batch.boosts.filter(boosts.contains)
        done.boosts = leaving.count
        if !leaving.isEmpty {
            Task { for id in leaving { await Boosts.shared.delete(id) } }
        }

        // The spaces the import made, once what it put in them is out.
        let windows = BrowserWindows.shared.normalBrowsers.filter { $0 !== self }
        for made in batch.spaces {
            guard let space = spaces.first(where: { $0.id == made.id }) else { continue }
            let unused = space.name == made.name && space.icon == made.icon
                && pages(in: made.id).isEmpty && windows.allSatisfy { $0.pages(in: made.id).isEmpty }
                && routes.count(to: made.id) == 0
                && !archive.entries.contains { $0.space == made.id }
                && !windows.contains { $0.spaceID == made.id }
            if unused, canDeleteSpace(made.id) { deleteSpace(made.id) }
            if spaces.contains(where: { $0.id == made.id }) { done.spacesKept.append(space.name) } else { done.spaces += 1 }
        }

        Spaces.write(spaces)
        writeSession(now: true)
        return done
    }

    /// The import's tabs taken out of one space's row, wherever that row
    /// is. Hands back the pages that went.
    private func undoRow(_ added: [ImportBatch.AddedTab], in space: UUID) -> [String] {
        if space == spaceID {
            let going = Self.importedPlaces(in: tabs, of: added, look: Self.importedLook, sparing: { [activeID] in $0.id == activeID })
            guard !going.isEmpty else { return [] }
            let leaving = going.sorted().map { tabs[$0] }
            let ids = Set(leaving.map(\.id))
            pairs.removeAll { ids.contains($0.first) || ids.contains($0.second) }
            lay(tabs.enumerated().filter { !going.contains($0.offset) }.map(\.element))
            let keys = leaving.compactMap { Self.importedLook($0).key }
            leaving.forEach { $0.close() }
            writeSession(now: true)
            rowsChanged()
            return keys
        }
        if var row = parked[space] {
            let going = Self.importedPlaces(in: row.tabs, of: added, look: Self.importedLook)
            guard !going.isEmpty else { return [] }
            let leaving = going.sorted().map { row.tabs[$0] }
            let ids = Set(leaving.map(\.id))
            row.tabs = row.tabs.enumerated().filter { !going.contains($0.offset) }.map(\.element)
            if let active = row.active, ids.contains(active) { row.active = nil }
            row.pairs.removeAll { ids.contains($0.first) || ids.contains($0.second) }
            parked[space] = row
            writeRow(row.tabs, active: row.active, space: space, pairs: row.pairs, now: true)
            let keys = leaving.compactMap { Self.importedLook($0).key }
            leaving.forEach { $0.close() }
            rowsChanged()
            return keys
        }
        var shape = Session.read(space: space, window: windowID)
        let going = Self.importedPlaces(in: shape.tabs, of: added, look: { Self.importedLook($0) })
        guard !going.isEmpty else { return [] }
        let keys = going.sorted().compactMap { Self.importedLook(shape.tabs[$0]).key }
        let cut = Self.cutting(going, from: shape)
        shape = cut
        Session.write(now: true, space: space, window: windowID, shape)
        Spaces.pageCounts[space] = nil
        return keys
    }

    /// A row's file without the lines at `going`: the one in front and the
    /// pairs still say the same tabs, a pair that lost a half is no pair,
    /// and a row whose front tab went has none in front.
    static func cutting(_ going: Set<Int>, from shape: Session.Shape) -> Session.Shape {
        var place: [Int: Int] = [:]
        var tabs: [Session.Entry] = []
        for (index, entry) in shape.tabs.enumerated() where !going.contains(index) {
            place[index] = tabs.count
            tabs.append(entry)
        }
        let pairs = (shape.pairs ?? []).compactMap { pair -> Session.Pair? in
            guard let first = place[pair.first], let second = place[pair.second] else { return nil }
            return Session.Pair(first: first, second: second, share: pair.share)
        }
        // Below zero is one of the shared pins, which this row doesn't hold.
        let front = shape.front.flatMap { $0 < 0 ? $0 : place[$0] }
        return Session.Shape(tabs: tabs, front: front, pairs: pairs.isEmpty ? nil : pairs)
    }

    /// The import's shared pins taken out of their one row, and every
    /// window told. Hands back how many went.
    private func undoSharedPins(_ added: [ImportBatch.AddedTab], gone: inout [UUID: Set<String>]) -> Int {
        guard pinsShared else { return 0 }
        writePins(now: true)
        let saved = Session.read(space: Space.pinsID)
        let windows = SharedPins.windows(with: self).filter(\.pinsShared)
        // One in front in a window stays.
        let front = Set(windows.compactMap { $0.active?.everywhere })
        let going = Self.importedPlaces(in: saved.tabs, of: added, look: { Self.importedLook($0, shared: true) },
                                        sparing: { entry in entry.id.flatMap(UUID.init(uuidString:)).map(front.contains) ?? false })
        guard !going.isEmpty else { return 0 }
        let keys = Set(going.compactMap { saved.tabs[$0].id.flatMap(UUID.init(uuidString:)) })
        let pages = going.compactMap { Self.importedLook(saved.tabs[$0], shared: true).key }
        // Which of the import's records went, to forget their pages in the
        // spaces they were brought for.
        var wanted = added
        for page in pages {
            guard let at = wanted.firstIndex(where: { $0.key == page }) else { continue }
            gone[wanted[at].space, default: []].insert(page)
            wanted.remove(at: at)
        }
        let cut = Self.cutting(going, from: Session.Shape(tabs: saved.tabs, active: 0, pairs: saved.pairs))
        Session.write(now: true, space: Space.pinsID, .init(tabs: cut.tabs, active: 0, pairs: cut.pairs))
        for window in windows {
            window.dropShared(keys)
            window.followPins(cut.tabs, pairs: cut.pairs ?? [])
        }
        return going.count
    }

    /// Shared pins closed here with no word kept of them: not Recently
    /// Closed's, nor the Archive's, as an import taken back is no close.
    private func dropShared(_ keys: Set<UUID>) {
        let here = tabs.filter { $0.everywhere.map(keys.contains) ?? false }
        if !here.isEmpty {
            let ids = Set(here.map(\.id))
            pairs.removeAll { ids.contains($0.first) || ids.contains($0.second) }
            lay(tabs.filter { !ids.contains($0.id) })
            here.forEach { $0.close() }
        }
        if var aside = parked[Space.pinsID] {
            let leaving = aside.tabs.filter { $0.everywhere.map(keys.contains) ?? false }
            guard !leaving.isEmpty else { return }
            let ids = Set(leaving.map(\.id))
            aside.tabs.removeAll { ids.contains($0.id) }
            aside.pairs.removeAll { ids.contains($0.first) || ids.contains($0.second) }
            aside.order = aside.order?.filter { !ids.contains($0) }
            parked[Space.pinsID] = aside
            leaving.forEach { $0.close() }
        }
    }

    /// The extensions are told the window's tabs, its other spaces' too.
    private func rowsChanged() {
        if #available(macOS 15.4, *) { Extensions.all.forEach { $0.rowChanged() } }
    }

    // MARK: - asked for

    /// Undo Import pressed, in the corner after an import or on Settings'
    /// Bring In page: asked first, since a space the import made goes with
    /// its sign-ins, then done and said where it was asked. With `named`,
    /// only that batch: nothing is asked while the ledger would take back
    /// another. `first` is run on a yes, before anything is taken back;
    /// `then` hears true only once the batch was taken back.
    func askUndoImport(place: Question.Place = .plain, ledger: ImportLedger? = nil, batch named: UUID? = nil,
                       first: (@MainActor () -> Void)? = nil, then: (@MainActor (Bool) -> Void)? = nil) {
        let ledger = ledger ?? .shared
        guard let batch = ledger.undoable, named.map({ $0 == batch.id }) ?? true else {
            then?(false)
            return
        }
        let corner = place == .settings ? SettingsWindow.shared.toaster : nil
        Task { @MainActor in
            let question = Question(
                title: "Undo the import from \(batch.source)?",
                detail: "What it added and you have not changed since is removed: \(batch.report.summary). Passwords, history, sign-ins, bookmarks and extensions stay.",
                glyph: "arrow.uturn.backward", yes: "Undo Import", place: place)
            guard await Questions.shared.ask(question), ledger.undoable?.id == batch.id else {
                then?(false)
                return
            }
            first?()
            let done = Self.importHome(of: batch, or: self).undoImport(batch)
            ledger.took(back: batch, said: done.words)
            announce(done.words, mark: "arrow.uturn.backward", on: corner)
            then?(true)
        }
    }

    /// The window an import was laid into, while it is open: its rows are
    /// that window's own.
    static func importHome(of batch: ImportBatch, or other: Browser) -> Browser {
        BrowserWindows.shared.normalBrowsers.first { $0.windowID == batch.window } ?? other
    }

    /// An import just made, said in the corner with Undo Import beside it.
    func offerUndoImport(_ batch: ImportBatch, ledger: ImportLedger = .shared) {
        guard !welcoming else { return }
        let summary = batch.report.brief
        let words = "From \(batch.source): " + summary.prefix(1).lowercased() + summary.dropFirst()
        guard batch.undoable else {
            announce(words, mark: "tray.and.arrow.down")
            return
        }
        toaster.pop(words, mark: "tray.and.arrow.down", undo: { [weak self] in self?.askUndoImport(ledger: ledger) },
                    act: "Undo Import", feedback: .success)
    }
}
