import AppKit
import SwiftUI

// The Library's Spaces: every space as a card in its own color, side by
// side in the spaces' order, each with its icon and name over its rows: its
// pins and kept tabs, a folder over its own, then today's tabs. A click on a
// card goes to that space, a click on a tab to that tab in its space, and
// either puts the Library away. A tab of the space on screen is carried to
// another card to move it there. The plus after the last card makes a new
// space as the menu's New Space… does.
//
// This file is the section as drawn and the window's side of it: where a
// card's rows come from, and what a click and a drop do. What the lines are
// made of is LibrarySpacesModel.swift.
//
// A card's rows are read, never made: the space on screen's from the
// window's tabs, a parked one's from its parked row, and one not opened
// since launch from its file (Session.read), once as the section comes up.
// No row is loaded for it, no tab made and no page woken.
//
// The cards and what they list are ported from the earlier Opal
// (search-browser/Sources/Opal/LibrarySpaces.swift), and a tab's line opening that
// tab and being carried to another space's card from Search's panels
// (Sources/Search/SpacesSpread.swift: `openFromSpread`, a line's `onDrag`
// and its panel's drop); both (c) 2026 Office Commun, MIT. Drawn to this
// browser's design: a tinted column per space rather than the earlier Opal's summary
// card, and moved by this browser's own Move to Space (Browser.moveTabs).

/// A space's card: the space, where its rows were read from, and its lines.
struct LibrarySpaceCard: Identifiable {
    /// Where a card's rows come from.
    enum Source: String {
        /// The space on screen: the window's tabs.
        case screen
        /// Opened since launch and left: its parked row.
        case parked
        /// Not opened since launch: its file.
        case saved
    }

    let space: Space
    let source: Source
    let lists: LibrarySpaceLists

    var id: UUID { space.id }
    var onScreen: Bool { source == .screen }
}

extension Browser {
    /// The spaces the section shows, in their order: yours, or with spaces
    /// off the one there is, as the column's foot shows it. Never Mail's,
    /// which is no space of tabs.
    var librarySpaces: [Space] {
        guard windowPurpose == .normal else { return [] }
        if prefs.usesSpaces { return spaces }
        return [spaces.first { $0.id == spaceID } ?? spaces.first(where: \.isFirst) ?? spaces[0]]
    }

    func librarySpaceSource(_ id: UUID) -> LibrarySpaceCard.Source {
        id == spaceID ? .screen : parked[id] != nil ? .parked : .saved
    }

    /// A tab of a row the window holds, as its card lists it, or nil for
    /// what is no page of the space's own, as `pages(in:)` has it: a tab
    /// that has been nowhere, an agent's, a private one, and the pins every
    /// space shares. Read off the tab as it is: nothing is woken.
    private func libraryItem(_ tab: Tab) -> LibrarySpaceItem? {
        guard !tab.bench, !tab.shy, tab.everywhere == nil, let url = tab.pending ?? tab.address,
              Session.writes(url, pinned: tab.pin != nil) else { return nil }
        let pinned = tab.pin != nil
        let kept = tab.kept && !pinned
        // Its folder as its file would have it (sessionEntry).
        let nest = !pinned && (kept || tab.nest?.today == true) ? tab.nest : nil
        return LibrarySpaceItem(id: tab.id.uuidString, title: tab.label, url: url, pinned: pinned, kept: kept,
                                folders: nest.map(Self.libraryPath) ?? [])
    }

    /// A folder's place: the folders it is in, from the top down, itself last.
    private static func libraryPath(_ nest: Nest) -> [LibrarySpaceItem.Folder] {
        nest.chain.map { LibrarySpaceItem.Folder(id: $0.id.uuidString, name: $0.name) }
    }

    /// The rows of a space the window holds: the one on screen, a parked one.
    func libraryLiveItems(of id: UUID) -> [LibrarySpaceItem] {
        (id == spaceID ? tabs : parked[id]?.tabs ?? []).compactMap(libraryItem)
    }

    /// The rows of a space not opened since launch, from its file, as the
    /// row would be made from it (loadRow): every window's kept tabs and
    /// pins joined in a window other than the first, Mail only as a pin.
    /// Reads the disk: asked once as the section comes up, never as it draws.
    func librarySavedItems(of id: UUID) -> [LibrarySpaceItem] {
        guard windowPurpose == .normal else { return [] }
        var saved = Session.read(space: id, window: windowID)
        if let list = sharedKept(for: id) { saved = KeptEverywhere.joined(saved, list: list).shape }
        return saved.tabs.compactMap { entry in
            guard let item = LibrarySpacesModel.item(entry) else { return nil }
            if MailPage.isMail(item.url), !prefs.usesMail || !item.pinned { return nil }
            return item
        }
    }

    /// A space's lines from its rows, its empty folders at the kept's end.
    func libraryLists(of id: UUID, items: [LibrarySpaceItem]) -> LibrarySpaceLists {
        LibrarySpacesModel.lists(items, empties: folderBook.empties(in: id).map(Self.libraryPath))
    }

    /// Every card, read now, a file for each space not opened since launch:
    /// for the bench and the tests. The section itself reads the files once
    /// (LibrarySpacesView).
    func librarySpaceCards() -> [LibrarySpaceCard] {
        librarySpaces.map { space in
            let source = librarySpaceSource(space.id)
            let items = source == .saved ? librarySavedItems(of: space.id) : libraryLiveItems(of: space.id)
            return LibrarySpaceCard(space: space, source: source, lists: libraryLists(of: space.id, items: items))
        }
    }

    /// A click on a card, or on a tab's line in it: that space on screen,
    /// that tab in front, and the Library put away to show it. On the space
    /// already on screen, only the Library away. A line that is no tab, or
    /// one gone since it was listed, goes to the space alone.
    func goFromLibrary(to id: UUID, tab: String? = nil) {
        if id != spaceID { switchSpace(to: id) }
        // The switch can be refused (a Blank Window stays in its space):
        // then nothing of that space is picked here.
        if spaceID == id, let key = tab.flatMap(UUID.init(uuidString:)),
           // A row made from a file goes by its key in every window's list
           // where its id is the window's own (KeptEverywhere).
           let picked = tabs.first(where: { $0.id == key }) ?? tabs.first(where: { $0.keptKey == key }) {
            select(picked)
        }
        closeLibrary()
    }

    /// The plus: New Space…, as the menu's (SpaceTray.open). With spaces
    /// off, Settings › Spaces, where they are turned on. The Library stays
    /// out behind it: the new space's card comes in as it is made.
    func newSpaceFromLibrary() {
        guard windowPurpose == .normal else { return }
        if spacesShown { SpaceTray.open(self) } else { SettingsWindow.shared.show(.spaces, for: self) }
    }

    /// A tab's line carried from `source`'s card and let go on `target`'s:
    /// moved there as Move to Space moves it (moveTabs), with its word in
    /// the corner and its step for ⌘Z, the window and the Library staying
    /// as they are. Only out of the space on screen
    /// (LibrarySpacesModel.moves); false when nothing moved.
    @discardableResult
    func moveFromLibrary(tab: String, from source: UUID, to target: UUID) -> Bool {
        guard LibrarySpacesModel.moves(from: source, to: target, onScreen: spaceID),
              let id = UUID(uuidString: tab), let moving = tabs.first(where: { $0.id == id }),
              spaces.contains(where: { $0.id == target }) else { return false }
        return moveTabs([moving], to: target) != nil
    }
}

/// A card's colors: its ground, a tenth of the space's color, and the ink
/// its name, its icon and its ring are drawn in. A space with no color of
/// its own (the grays, No Color, one from before spaces had a color) is a
/// gray card with its name in the window's ink.
struct LibrarySpaceTint: Equatable {
    let ground: Color
    let ink: Color

    /// Whether a space's color is one: the grays tint nothing.
    static func colored(_ seed: NSColor?) -> Bool {
        guard let color = seed?.usingColorSpace(.sRGB) else { return false }
        return color.saturationComponent > 0.12
    }

    /// `seed`: the color the space wears in a light window.
    static func of(_ seed: NSColor?, dark: Bool) -> LibrarySpaceTint {
        guard let seed, colored(seed) else {
            return LibrarySpaceTint(ground: Palette.ink.opacity(0.05), ink: Palette.ink)
        }
        let ink = LibraryInk.accent(of: seed, dark: dark)
        return LibrarySpaceTint(ground: ink.opacity(dark ? 0.1 : 0.12), ink: ink)
    }
}

/// The Spaces section: its header, and the cards side by side.
struct LibrarySpacesView: View {
    let browser: Browser
    let state: LibraryState
    @Environment(\.colorScheme) private var scheme
    /// The rows of the spaces not opened since launch, read from their
    /// files as the section comes up.
    @State private var saved: [UUID: [LibrarySpaceItem]] = [:]
    /// The tab's line being carried, by its id.
    @State private var carried: String?

    /// The room under the cards, as a list has under its last row.
    static let foot: CGFloat = 16

    var body: some View {
        let section = LibrarySection.spaces
        let spaces = browser.librarySpaces
        let here = browser.spaceID
        let dark = scheme == .dark
        // A tab is carried only where there is another card to take it.
        let carries = browser.spacesShown && spaces.count > 1
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader(title: section.title, subtitle: section.subtitle)
                .padding(.bottom, 12)
            // The cards take the room there is: as wide as the design has
            // them while they fit, as tall as the section, their rows
            // scrolling inside; more cards than fit scroll sideways.
            GeometryReader { room in
                let width = LibrarySpacesModel.cardWidth(spaces.count, in: room.size.width)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: LibrarySpacesModel.gap) {
                        ForEach(spaces) { space in
                            let onScreen = space.id == here
                            LibrarySpaceColumn(space: space, lists: lists(of: space), onScreen: onScreen,
                                               tint: LibrarySpaceTint.of(seed(of: space, onScreen: onScreen), dark: dark),
                                               lifts: carries && onScreen, takes: carries && !onScreen && carried != nil,
                                               go: { browser.goFromLibrary(to: space.id, tab: $0) },
                                               lift: { carried = $0 },
                                               drop: { drop($0, on: space.id) })
                                .frame(width: width)
                        }
                        LibraryNewSpace { browser.newSpaceFromLibrary() }
                    }
                    .frame(height: max(0, room.size.height - LibrarySpacesView.foot), alignment: .top)
                }
            }
        }
        .onAppear { read(spaces) }
        // A space made or deleted while the section is open.
        .onChange(of: spaces.map(\.id)) { _, _ in read(browser.librarySpaces) }
    }

    /// A card's lines: the window's own rows as they are now, a file's as
    /// they were read.
    private func lists(of space: Space) -> LibrarySpaceLists {
        let items = browser.librarySpaceSource(space.id) == .saved ? saved[space.id] ?? [] : browser.libraryLiveItems(of: space.id)
        return browser.libraryLists(of: space.id, items: items)
    }

    /// The files of the spaces the window has no row for.
    private func read(_ spaces: [Space]) {
        var rows: [UUID: [LibrarySpaceItem]] = [:]
        for space in spaces where browser.librarySpaceSource(space.id) == .saved {
            rows[space.id] = browser.librarySavedItems(of: space.id)
        }
        saved = rows
    }

    /// The color a space wears in a light window: the one on screen wears
    /// the window's, saved or not yet.
    private func seed(of space: Space, onScreen: Bool) -> NSColor? {
        onScreen ? browser.prefs.swatch.color(dark: false, custom: browser.prefs.backdropColor) : space.paint?.color(dark: false)
    }

    /// What is let go on a card: the line carried, if one is.
    private func drop(_ dropped: [String], on target: UUID) -> Bool {
        defer { carried = nil }
        guard let id = dropped.compactMap(LibrarySpaceCarry.tab).first else { return false }
        return browser.moveFromLibrary(tab: id, from: browser.spaceID, to: target)
    }
}

/// What a carried line is on the pasteboard: words only this section reads.
enum LibrarySpaceCarry {
    static let mark = "opal-library-tab:"

    static func words(_ tab: String) -> String { mark + tab }

    /// The tab's id out of what was dropped, nil for anything else.
    static func tab(_ words: String) -> String? {
        words.hasPrefix(mark) ? String(words.dropFirst(mark.count)) : nil
    }
}

/// One space's card: its icon and name in its color, and its rows, which
/// scroll inside it when there are more than it has room for.
private struct LibrarySpaceColumn: View {
    let space: Space
    let lists: LibrarySpaceLists
    let onScreen: Bool
    let tint: LibrarySpaceTint
    /// Its tabs' lines can be picked up; it takes one let go on it.
    let lifts: Bool
    let takes: Bool
    /// To the space, or to the tab with this id in it.
    let go: (String?) -> Void
    let lift: (String) -> Void
    let drop: ([String]) -> Bool
    @State private var over = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.floating, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            name
            if lists.isEmpty {
                Text(LibrarySpacesModel.said(0))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 8)
            } else {
                rows
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { shape.fill(tint.ground) }
        // The space on screen wears a ring in its color; so does the card a
        // carried tab is over.
        .overlay { shape.strokeBorder(tint.ink.opacity(onScreen || (over && takes) ? 1 : 0), lineWidth: 2) }
        .contentShape(shape)
        .onTapGesture { go(nil) }
        .dropDestination(for: String.self) { dropped, _ in drop(dropped) } isTargeted: { over = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(space.name + ", " + LibrarySpacesModel.said(lists.count))
        .accessibilityAddTraits(onScreen ? .isSelected : [])
    }

    /// Its icon and its name: a click goes to the space, as one anywhere
    /// on the card does.
    private var name: some View {
        Button { go(nil) } label: {
            HStack(spacing: 8) {
                SpaceMark(icon: space.icon, size: 13)
                    .frame(width: 18, height: 18)
                Text(space.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(tint.ink)
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(onScreen ? space.name : "Go to " + space.name)
    }

    private var rows: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lists.pinned) { row in
                    line(row, stays: true).padding(.bottom, 4)
                }
                if !lists.pinned.isEmpty, !lists.tabs.isEmpty {
                    Rectangle()
                        .fill(Palette.ink.opacity(0.1))
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                ForEach(lists.tabs) { row in
                    line(row, stays: false)
                }
            }
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func line(_ row: LibrarySpaceRow, stays: Bool) -> some View {
        let line = LibrarySpaceLine(row: row, stays: stays) { go(row.kind == .tab ? row.id : nil) }
        if lifts, row.kind == .tab {
            line.onDrag {
                lift(row.id)
                return NSItemProvider(object: LibrarySpaceCarry.words(row.id) as NSString)
            }
        } else {
            line
        }
    }
}

/// One line of a card: a tab with its site's icon, or a folder; a step in
/// for each folder it is in. What stays is on a faint ground, as the design
/// has a space's pins; today's are bare. Lit under the pointer.
struct LibrarySpaceLine: View {
    let row: LibrarySpaceRow
    /// A pin, a kept tab or a folder of them, over the line.
    let stays: Bool
    let open: () -> Void
    @State private var hovering: Bool

    /// A step in, for each folder a line is in.
    static let step: CGFloat = 12

    /// `hot`: drawn as under the pointer from the start, for a picture of it.
    init(row: LibrarySpaceRow, stays: Bool, hot: Bool = false, open: @escaping () -> Void) {
        self.row = row
        self.stays = stays
        self.open = open
        _hovering = State(initialValue: hot)
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                mark
                Text(row.title)
                    .font(.system(size: 13))
                    .foregroundStyle(stays ? Palette.ink : Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(min(row.depth, Nest.deepest)) * Self.step)
            .padding(.horizontal, 8)
            .frame(height: stays ? 34 : 32)
            .background {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(Palette.ink.opacity(stays ? (hovering ? 0.11 : 0.07) : (hovering ? 0.06 : 0)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(row.kind == .folder ? "Folder " + row.title : row.title)
    }

    @ViewBuilder
    private var mark: some View {
        if let url = row.url {
            PlacePageMark(url: url)
        } else {
            Symbol("folder", size: 13, weight: .regular)
                .foregroundStyle(Palette.muted)
                .frame(width: Omnibox.tile, height: Omnibox.tile)
        }
    }
}

/// The plus after the last card: a new space.
private struct LibraryNewSpace: View {
    let make: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.floating, style: .continuous)
        Button(action: make) {
            Symbol("plus", size: 17, weight: .regular)
                .foregroundStyle(Palette.muted)
                .frame(width: LibrarySpacesModel.plus, height: LibrarySpacesModel.plus)
                .background { shape.fill(Palette.ink.opacity(hovering ? 0.06 : 0)) }
                .overlay { shape.strokeBorder(Palette.ink.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .keyTip("New Space")
        .accessibilityLabel("New Space")
        .animation(Motion.quick, value: hovering)
    }
}

// MARK: - the bench

extension Bench {
    /// What Spaces lists, as its section draws it, for `bench library`:
    /// every card with where its rows were read from, its color and its
    /// lines in the card's order.
    @MainActor static func librarySpaces(_ browser: Browser) -> [String: Any] {
        func said(_ rows: [LibrarySpaceRow]) -> [[String: Any]] {
            rows.prefix(60).map { ["title": $0.title, "kind": $0.kind == .folder ? "folder" : "tab", "depth": $0.depth, "id": $0.id] }
        }
        return [
            "on": browser.spacesShown,
            "current": browser.space.name,
            "cards": browser.librarySpaceCards().map { card in
                let seed = card.onScreen ? browser.prefs.swatch.color(dark: false, custom: browser.prefs.backdropColor)
                    : card.space.paint?.color(dark: false)
                return ["name": card.space.name, "icon": card.space.icon, "onScreen": card.onScreen, "source": card.source.rawValue,
                        "color": seed?.hex ?? "", "colored": LibrarySpaceTint.colored(seed), "count": card.lists.count,
                        "pinned": said(card.lists.pinned), "tabs": said(card.lists.tabs)] as [String: Any]
            },
        ]
    }

    /// `bench library do spaces.…`: what a click on a card, on a tab's line
    /// and on the plus do, and a tab let go on another card. A space by its
    /// name; a line by its place among its card's lines, pins first, as
    /// `state` lists them. Answers an error's words, or nil when done.
    @MainActor static func librarySpacesDo(_ browser: Browser, _ what: String, _ value: String) -> String? {
        let cards = browser.librarySpaceCards()
        func card(_ name: String) -> LibrarySpaceCard? {
            cards.first { $0.space.name.lowercased() == name.lowercased() }
        }
        /// "N SPACE": a line's place, and a space's name.
        func placed() -> (at: Int, space: LibrarySpaceCard)? {
            let parts = value.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let at = Int(parts[0]), let space = card(parts[1]) else { return nil }
            return (at, space)
        }
        switch what {
        case "spaces.go":
            guard let card = card(value) else { return "no such space: \(value)" }
            browser.goFromLibrary(to: card.id)
        case "spaces.tab":
            guard let (at, card) = placed(), card.lists.all.indices.contains(at) else { return "spaces.tab N SPACE: no such line: \(value)" }
            let row = card.lists.all[at]
            browser.goFromLibrary(to: card.id, tab: row.kind == .tab ? row.id : nil)
        case "spaces.move":
            guard let (at, target) = placed(), let from = cards.first(where: \.onScreen), from.lists.all.indices.contains(at) else {
                return "spaces.move N SPACE: no such line of the space on screen, or no such space: \(value)"
            }
            let row = from.lists.all[at]
            guard row.kind == .tab, browser.moveFromLibrary(tab: row.id, from: from.id, to: target.id) else {
                return "nothing moved: \(row.title) to \(target.space.name)"
            }
        case "spaces.new": browser.newSpaceFromLibrary()
        default: return "library do spaces.go SPACE, spaces.tab N SPACE, spaces.move N SPACE, spaces.new"
        }
        return nil
    }
}
