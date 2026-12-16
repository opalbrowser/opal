import Foundation

// The Library's Spaces, as values: what a space's card lists. A space's row
// of tabs, whether the window holds it (the space on screen, a parked one)
// or only its file does (one not opened since launch), comes here as plain
// items, and leaves as the card's lines: its pins and kept tabs over the
// line, a folder one line over its own, today's tabs under it. How wide the
// cards stand in the room there is, and which tab let go on another card
// moves, are here too. Nothing in this file knows a window, a Tab or a page:
// LibrarySpaces.swift makes the items and draws the lines.
//
// Where this came from:
// - The earlier Opal, search-browser/Sources/Opal/LibrarySpaces.swift: `SpaceCardSummary`, a space's
//   row told as its pinned and its tabs, and what a count says ("9 tabs").
//   (c) 2026 Office Commun, MIT.
// - Search, Sources/Search/SpacesSpread.swift: every space's column side by
//   side, pins first, each group under its heading, its tabs a step in.
//   (c) 2026 Office Commun, MIT.
// The folders in folders, the two sections and the empty folders are this
// browser's own (Kept.swift).

/// One tab of a space's row, as the card needs it.
struct LibrarySpaceItem: Equatable {
    /// A folder of yours (Nest), by its id and the name it has now.
    struct Folder: Equatable {
        var id: String
        var name: String
    }

    /// The tab's id, the same one its row in the window goes by.
    var id: String
    var title: String
    var url: URL
    /// One of the space's own pins, at the head of its row.
    var pinned = false
    /// Kept above the line (Kept.swift).
    var kept = false
    /// The folders it is in, from the top down, the one it is right in last.
    var folders: [Folder] = []
}

/// One line of a card: a tab, or the folder over the tabs in it.
struct LibrarySpaceRow: Identifiable, Equatable {
    enum Kind: Equatable { case tab, folder }

    /// A tab's id; a folder's, told apart when its run is broken in two.
    let id: String
    let kind: Kind
    let title: String
    /// The page, for a tab's icon and what a drag carries; nil for a folder.
    let url: URL?
    /// How many folders it is in: a step in for each.
    let depth: Int
}

/// A card's lines: what stays (pins, kept tabs and their folders), and
/// today's tabs under the line.
struct LibrarySpaceLists: Equatable {
    var pinned: [LibrarySpaceRow] = []
    var tabs: [LibrarySpaceRow] = []
    /// How many tabs, folders not counted.
    var count = 0

    var isEmpty: Bool { pinned.isEmpty && tabs.isEmpty }
    /// Every line in the card's order.
    var all: [LibrarySpaceRow] { pinned + tabs }
}

enum LibrarySpacesModel {
    // MARK: - the lines

    /// A row as its card lists it. The row is kept in this order already
    /// (pins, kept, today's); one that is not, a file from another build,
    /// still lists so. `empties`: the space's folders with no tab in them,
    /// each as its path from the top down, itself last: they stand at the
    /// kept's end, under the folder they are in when it is listed.
    static func lists(_ items: [LibrarySpaceItem], empties: [[LibrarySpaceItem.Folder]] = []) -> LibrarySpaceLists {
        var walker = Walker()
        for item in items where item.pinned { walker.add(item, folders: []) }
        for item in items where item.kept && !item.pinned { walker.add(item, folders: item.folders) }
        // One listed already, with a tab in it after all, is not listed twice.
        for path in empties {
            if let own = path.last, walker.seen[own.id] == nil { walker.open(path) }
        }
        let pinned = walker.rows
        // Today's start at the top again: a folder of today's is not in a
        // kept one.
        walker = Walker(seen: walker.seen)
        for item in items where !item.kept && !item.pinned { walker.add(item, folders: item.folders) }
        return LibrarySpaceLists(pinned: pinned, tabs: walker.rows, count: items.count)
    }

    /// Goes down a row, a line for each folder as it is entered.
    private struct Walker {
        var rows: [LibrarySpaceRow] = []
        /// The folders the line before was in.
        var path: [String] = []
        /// How many lines each folder has had, to tell a second one apart.
        var seen: [String: Int] = [:]

        mutating func open(_ folders: [LibrarySpaceItem.Folder]) {
            var shared = 0
            while shared < path.count, shared < folders.count, path[shared] == folders[shared].id { shared += 1 }
            for depth in shared..<folders.count {
                let folder = folders[depth]
                let times = seen[folder.id, default: 0]
                seen[folder.id] = times + 1
                rows.append(LibrarySpaceRow(id: times == 0 ? folder.id : "\(folder.id)#\(times + 1)", kind: .folder,
                                            title: folder.name, url: nil, depth: depth))
            }
            path = folders.map(\.id)
        }

        mutating func add(_ item: LibrarySpaceItem, folders: [LibrarySpaceItem.Folder]) {
            open(folders)
            rows.append(LibrarySpaceRow(id: item.id, kind: .tab, title: item.title, url: item.url, depth: folders.count))
        }
    }

    /// "9 tabs", "1 tab", "No tabs".
    static func said(_ count: Int) -> String {
        switch count {
        case 0: return "No tabs"
        case 1: return "1 tab"
        default: return "\(count) tabs"
        }
    }

    // MARK: - a row as its file has it

    /// A tab as a space's file wrote it (Browser.sessionEntry), for a space
    /// not opened since launch: read as the row would be made from it
    /// (Browser.loadRow), with nothing made. The name you gave it stands for
    /// its title; with neither, its address. A folder is the tab's only
    /// while it is kept or the folder is one of today's; a pin is in none.
    static func item(_ entry: Session.Entry) -> LibrarySpaceItem? {
        guard let url = URL(string: entry.url), url.scheme != nil else { return nil }
        let pinned = entry.pin != nil
        let kept = entry.kept == true && !pinned
        var folders: [LibrarySpaceItem.Folder] = []
        if !pinned, kept || entry.folderToday == true, let folder = entry.folder {
            folders = (entry.folderPath ?? []).map { LibrarySpaceItem.Folder(id: $0.id, name: $0.name) }
            folders.append(LibrarySpaceItem.Folder(id: folder, name: entry.folderName ?? "Folder"))
        }
        let named = entry.name.flatMap { $0.isEmpty ? nil : $0 }
        return LibrarySpaceItem(id: entry.id ?? UUID().uuidString,
                                title: named ?? (entry.title.isEmpty ? Address.shown(url) : entry.title),
                                url: url, pinned: pinned, kept: kept, folders: folders)
    }

    // MARK: - the cards' room

    /// A card's width in the design, and the narrowest it gets before the
    /// row of cards scrolls sideways instead.
    static let widest: CGFloat = 300
    static let narrowest: CGFloat = 220
    /// Between two cards, and before the plus.
    static let gap: CGFloat = 12
    /// The plus after the last card: a square.
    static let plus: CGFloat = 56

    /// How wide each of `count` cards is in a section `room` wide: the
    /// design's while they and the plus fit side by side, narrower to keep
    /// one more in sight, never narrower than `narrowest`.
    static func cardWidth(_ count: Int, in room: CGFloat) -> CGFloat {
        guard count > 0 else { return widest }
        let each = ((room - plus - gap * CGFloat(count)) / CGFloat(count)).rounded(.down)
        return min(widest, max(narrowest, each))
    }

    // MARK: - a tab let go on another card

    /// Whether a tab of `source`'s card let go on `target`'s moves there.
    /// Only out of the space on screen: the window moves what is in its own
    /// row (Browser.moveTabs), and a parked row's tab, or one only its file
    /// has, is not there to move. Never onto its own card.
    static func moves(from source: UUID, to target: UUID, onScreen: UUID) -> Bool {
        source == onScreen && target != source
    }
}
