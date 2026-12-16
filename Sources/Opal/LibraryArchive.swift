import AppKit
import SwiftUI

// The Library's Archive: the tabs that left the sidebar, the ones you closed
// and the ones put away for being left alone (Tidy.swift), kept a month
// (TabArchive.swift). Every space's or the one on screen; searched by title
// or site; each opened again in the space it left, or forgotten.
//
// This file is the section as drawn, what its rows are made from, and the
// window's side of it: what goes into the archive as a tab leaves the row
// (Browser.keepGhosts) and how one comes back.
//
// Ported from the earlier Opal
// (search-browser/Sources/Opal/LibraryArchive.swift: the rows from what is kept, Open Again
// and Forget, the list under its days, a row lit under the pointer;
// (c) 2026 Office Commun, MIT), redrawn to this browser's design: one line
// a row, the space and why it left beside the site, two chips, and a
// folder that left whole as one row.

/// One line of the Archive: a tab, or a folder that left with all its tabs.
struct ArchiveRow: Identifiable, Equatable {
    /// The tab, or the folder's tabs in the order of their rows.
    let tabs: [ArchivedTab]
    /// The folder's name, when the line is a folder's.
    let folder: String?

    var id: UUID { tabs[0].id }
    /// When it left: for a folder, when the last of it did.
    var at: Date { tabs.map(\.at).max() ?? tabs[0].at }
    var space: UUID? { tabs[0].space }
    var spaceName: String? { tabs[0].spaceName }

    var title: String {
        folder.map { "\($0), \(tabs.count) tabs" } ?? tabs[0].label
    }

    /// What stands where a tab's site does.
    var site: String { folder == nil ? tabs[0].host : "Folder" }

    /// "Auto" for what the tidy-up put away, "Closed" for what you closed.
    var tag: String { tabs.allSatisfy { $0.reason == .auto } ? "Auto" : "Closed" }
}

/// What the Archive lists, from what is kept.
enum LibraryArchive {
    /// The lines for `entries`, in their order. Tabs that left together,
    /// two or more, every one of them in the same folder, are one line, as
    /// Recently Closed lists a closed folder (Browser.recentlyClosed).
    /// `folding` false, while searching: a line a tab, so what is counted
    /// is what matched.
    static func rows(_ entries: [ArchivedTab], folding: Bool = true) -> [ArchiveRow] {
        guard folding else { return entries.map { ArchiveRow(tabs: [$0], folder: nil) } }
        var batches: [UUID: [ArchivedTab]] = [:]
        for entry in entries {
            if let batch = entry.batch { batches[batch, default: []].append(entry) }
        }
        var listed = Set<UUID>()
        var rows: [ArchiveRow] = []
        for entry in entries {
            if let batch = entry.batch, let group = batches[batch], let name = folder(of: group) {
                if listed.insert(batch).inserted {
                    rows.append(ArchiveRow(tabs: group.sorted { ($0.index ?? .max) < ($1.index ?? .max) }, folder: name))
                }
            } else {
                rows.append(ArchiveRow(tabs: [entry], folder: nil))
            }
        }
        return rows
    }

    /// The folder a batch was, all of it: two or more tabs, all in the one
    /// folder, from the one space.
    static func folder(of group: [ArchivedTab]) -> String? {
        guard group.count >= 2, let name = group[0].folder, !name.isEmpty,
              group.allSatisfy({ $0.folder == name && $0.space == group[0].space }) else { return nil }
        return name
    }

    /// The line under the search: how many matched.
    static func count(_ results: Int) -> String {
        results == 1 ? "1 result" : "\(results) results"
    }

    /// When a line left, as its row says it: the time, under a day's
    /// heading; the day, under a month's.
    static func time(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if LibraryBuckets.daysBack(date, now: now, calendar: calendar) < 7 {
            return date.englishFormatted(date: .omitted, time: .shortened)
        }
        return date.formatted(AppDates.dateTime.month(.abbreviated).day())
    }
}

extension Browser {
    /// Tabs that just left this window's row, into the Archive, each under
    /// its ghost's id so bringing that tab back takes the entry out again
    /// (reopen, bringBack). Under the space it left: the one on screen, or
    /// the one its ghost names (a parked row's, a deleted space's). A
    /// private window's are never kept, nor a script's or an agent's own
    /// page, nor anything `TabArchive.eligible` leaves out.
    func archiveClosed(_ gone: [Ghost]) {
        guard windowPurpose != .privateOnly else { return }
        let entries = gone.compactMap { ghost -> ArchivedTab? in
            guard !ghost.unlisted else { return nil }
            let space = ghost.space ?? spaceID
            return TabArchive.entry(id: ghost.id, url: ghost.url, title: ghost.title, reason: .closed, space: space,
                                    spaceName: spaces.first { $0.id == space }?.name, index: ghost.index, batch: ghost.batch,
                                    folder: ghost.nest?.name, private: false, at: ghost.at)
        }
        TabArchive.shared.add(entries)
    }

    /// Open Again: back in the space it left, in front, and the Library
    /// put away to show it.
    func restoreArchived(_ entry: ArchivedTab) {
        restoreArchived([entry])
    }

    /// A line of the Archive back, a folder's tabs together. Each to the
    /// space it left, if that space is still there, otherwise here. One
    /// this window still has in Recently Closed comes back as ⇧⌘T brings
    /// it, to its row, its folder and with Back still going back; one from
    /// another window or an earlier launch opens at the end of the row.
    func restoreArchived(_ group: [ArchivedTab]) {
        guard let first = group.first, windowPurpose != .privateOnly else { return }
        let target = TabArchive.restoreTarget(first, spaces: spaces.map(\.id), current: spaceID)
        // The switch can be refused (spaces turned off, a Blank Window):
        // read again, the tab then comes back where the window is.
        if target != spaceID { switchSpace(to: target) }
        let there = spaceID == target
        let ids = Set(group.map(\.id))
        let held = there ? ghosts.filter { ids.contains($0.id) } : []
        if group.count > 1, held.count == group.count, let batch = held[0].batch,
           held.allSatisfy({ $0.batch == batch }), ghosts.filter({ $0.batch == batch }).count == held.count {
            // The whole of what left together: back together, into its folder.
            reopen(from: held[0])
        } else {
            for (at, entry) in group.enumerated() {
                if let ghost = held.first(where: { $0.id == entry.id }) {
                    reopen(ghost)
                } else {
                    _ = open(entry.url, foreground: at == group.count - 1, atEnd: true)
                }
            }
        }
        TabArchive.shared.remove(ids: ids)
        closeLibrary()
    }

    /// Forget: gone from the Archive, nothing opened.
    func forgetArchived(_ group: [ArchivedTab]) {
        TabArchive.shared.remove(ids: Set(group.map(\.id)))
    }

    /// The Archive's lines as the panel lists them now, and whether they
    /// are a search's.
    var libraryArchiveRows: (rows: [ArchiveRow], searching: Bool) {
        let query = library.search(in: .archive).trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = TabArchive.listed(TabArchive.shared.drawn, matching: query,
                                       space: library.archiveHere ? spaceID : nil, now: Date())
        return (LibraryArchive.rows(listed, folding: query.isEmpty), !query.isEmpty)
    }
}

/// The Archive section: its header and search, the chips, and the lines
/// under their days.
struct LibraryArchiveView: View {
    let browser: Browser
    let state: LibraryState
    @Environment(\.colorScheme) private var scheme
    /// How wide the section is, for what a row has room to say.
    @State private var width: CGFloat = 0

    var body: some View {
        let section = LibrarySection.archive
        let (rows, searching) = browser.libraryArchiveRows
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader(title: section.title, subtitle: section.subtitle) {
                LibrarySearch(text: Binding(get: { state.search(in: section) }, set: { state.queries[section] = $0 }),
                              prompt: "Search " + section.title.lowercased())
            }
            .padding(.bottom, 12)
            if searching {
                // Nothing found says so in the middle of the section, once.
                if !rows.isEmpty {
                    Text(LibraryArchive.count(rows.reduce(0) { $0 + $1.tabs.count }))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.muted)
                }
            } else {
                HStack(spacing: 6) {
                    LibraryChip("All spaces", on: !state.drawnArchiveHere) { state.archiveHere = false }
                    LibraryChip("This space", on: state.drawnArchiveHere) { state.archiveHere = true }
                }
            }
            if rows.isEmpty {
                let words = LibrarySectionView.empty(section, searching: searching)
                LibraryEmpty(symbol: section.symbol, title: words.title, detail: words.detail)
            } else {
                list(rows)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func list(_ rows: [ArchiveRow]) -> some View {
        let now = Date()
        // The headings in the app's own dates: English, in the Mac's order
        // of day and month (AppDates).
        let days = LibraryBuckets.grouped(rows, by: \.at, now: now, locale: AppDates.locale)
        let dark = scheme == .dark
        // What a row keeps as the section narrows: the site goes first,
        // then the space.
        let sited = width == 0 || width >= 600
        let spaced = width == 0 || width >= 460
        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.title) { _, day in
                    LibraryLabel(day.title)
                        .padding(.horizontal, 10)
                        .padding(.top, 16)
                        .padding(.bottom, 6)
                    ForEach(day.items) { row in
                        ArchiveLine(row: row, time: LibraryArchive.time(row.at, now: now),
                                    space: spaced ? spaceMark(row, dark: dark) : nil, sited: sited,
                                    again: { browser.restoreArchived(row.tabs) },
                                    forget: { browser.forgetArchived(row.tabs) })
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    /// The space a line left, as its row names it: the name it has now and
    /// its color, or for a space deleted since, the name it had, in gray.
    private func spaceMark(_ row: ArchiveRow, dark: Bool) -> ArchiveLine.SpaceMark? {
        guard let id = row.space else { return nil }
        if id == browser.spaceID, let here = browser.spaces.first(where: { $0.id == id }) {
            // The one on screen wears the window's colors, saved or not yet.
            return .init(name: here.name, color: LibraryInk.dot(of: SpacePaint(browser.prefs).color(dark: false), dark: dark))
        }
        if let space = browser.spaces.first(where: { $0.id == id }) {
            return .init(name: space.name, color: LibraryInk.dot(of: space.paint?.color(dark: false), dark: dark))
        }
        guard let name = row.spaceName, !name.isEmpty else { return nil }
        return .init(name: name, color: Palette.faint)
    }
}

/// One line: the site's icon, the title, the site, the space, why it left
/// and when; under the pointer, Open Again and Forget where the time was.
/// A click anywhere else on it opens it again.
///
/// The line is a button, and the two under the pointer stand over it, not
/// in it: a button in a button hears nothing.
struct ArchiveLine: View {
    struct SpaceMark: Equatable {
        let name: String
        let color: Color
    }

    let row: ArchiveRow
    let time: String
    let space: SpaceMark?
    /// Whether there is room for the site.
    let sited: Bool
    let again: () -> Void
    let forget: () -> Void
    @State private var hovering: Bool

    static let height: CGFloat = 38

    /// `hot`: drawn as under the pointer from the start, for a picture of it.
    init(row: ArchiveRow, time: String, space: SpaceMark?, sited: Bool, hot: Bool = false,
         again: @escaping () -> Void, forget: @escaping () -> Void) {
        self.row = row
        self.time = time
        self.space = space
        self.sited = sited
        self.again = again
        self.forget = forget
        _hovering = State(initialValue: hot)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: again) {
                HStack(spacing: 12) {
                    icon
                    Text(row.title)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if sited {
                        Text(row.site)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 150, alignment: .leading)
                    }
                    if let space {
                        HStack(spacing: 6) {
                            Circle().fill(space.color).frame(width: 8, height: 8)
                            Text(space.name)
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                        .frame(width: 96, alignment: .leading)
                    }
                    Text(row.tag)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 52, height: 20)
                        .background {
                            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                                .fill(Palette.ink.opacity(0.08))
                        }
                    if hovering {
                        // Their room, kept in the line: they stand over it.
                        actions.hidden()
                    } else {
                        Text(time)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(width: 64, alignment: .trailing)
                    }
                }
                .frame(height: Self.height)
                .libraryRow(lit: hovering)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAction(named: "Forget", forget)
            if hovering {
                actions.padding(.horizontal, 10)
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open Again", action: again)
            Button("Forget", action: forget)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button("Open Again", action: again)
                .buttonStyle(.opal(.primary, .small))
            Button("Forget", action: forget)
                .buttonStyle(.opal(.secondary, .small))
        }
        .fixedSize()
    }

    @ViewBuilder
    private var icon: some View {
        if row.folder != nil {
            // A folder's: how many tabs, on the tile a site's letter has.
            Mark(icon: nil, letter: "\(row.tabs.count)", size: Omnibox.tile - 4)
                .frame(width: Omnibox.tile, height: Omnibox.tile)
        } else {
            PlacePageMark(url: row.tabs[0].url)
        }
    }

    private var label: String {
        [row.title, row.site, space?.name ?? "", row.tag, time].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
