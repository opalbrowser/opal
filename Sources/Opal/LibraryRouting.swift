import AppKit
import SwiftUI

// The Library's Routing: the link rules, one to a row, "When the link is on
// linear.app, open it in Work", and under them where a link from another
// app goes when no rule takes it. A rule is added, changed and removed
// here; the closest match wins, so there is no order to put them in.
//
// One view over one store. The rules are LinkRoutes' (LinkRoutes.swift),
// the ones Settings › Spaces lists under Air Traffic Control and the Arc
// import writes (ArcImportRoutes.swift): nothing is kept here, so a rule
// made in either place is in the other at once. Add rule and a row clicked
// open Settings' own card (LinkRouteSettings.swift, LinkRouteEditing), in
// this window, over the section.
//
// This file is the section as drawn and the window's side of it. What a
// row says is LibraryRoutingModel.swift.
//
// The section follows the earlier Opal's
// (search-browser/Sources/Opal/LibraryRouting.swift: a rule to a row, how it matches on a
// tag, where it goes on a chip with the space's dot, the card over the
// list; (c) 2026 Office Commun, MIT), redrawn to this browser's design.
// The earlier Opal's rules are tried in order and dragged into it; these are not.

extension Browser {
    /// What Routing lists: every rule, as kept.
    var libraryRoutes: [LibraryRoutingModel.Line] {
        LibraryRoutingModel.lines(LinkRoutes.shared.routes)
    }

    /// Each space by the name it has now.
    var librarySpaceNames: [UUID: String] {
        Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Where a link from another app goes when no rule takes it.
    var libraryRouteFallback: LibraryRoutingModel.Place {
        LibraryRoutingModel.fallback(LinkRoutes.shared.defaultSpace, names: librarySpaceNames)
    }

    /// Add rule: Settings' card for a new one, its space the one on screen.
    func newRouteRule() {
        LinkRouteEditing.shared.open(spaces: spaces, space: spaceID)
    }

    /// A row clicked: the same card with the rule in it, to change or remove.
    func editRouteRule(_ site: String) {
        guard let route = LinkRoutes.shared.route(site: site) else { return }
        LinkRouteEditing.shared.open(spaces: spaces, space: route.space, site: route.site)
    }

    /// A row's chip: the same rule, its links to another space.
    func sendRouteRule(_ site: String, to space: UUID) {
        guard LinkRoutes.shared.route(site: site) != nil else { return }
        LinkRoutes.shared.set(site, to: space)
    }

    /// Remove: the rule out of the store, with ⌘Z or the corner's Undo to
    /// put it back as it was, its window choice too.
    func removeRouteRule(_ site: String) {
        guard let gone = LinkRoutes.shared.route(site: site) else { return }
        LinkRoutes.shared.remove(site)
        undoable("Removed rule", mark: "trash") {
            // Made again since, it is that one's now.
            guard LinkRoutes.shared.route(site: gone.site) == nil else { return }
            LinkRoutes.shared.bringBack([gone], kept: [])
        }
    }

    /// The foot row's chip: the default space, nil for none.
    func setRouteFallback(_ space: UUID?) {
        LinkRoutes.shared.setDefaultSpace(space)
    }

    /// Whether a rule's card is up over the Library, here and not over
    /// Settings: with Settings on screen the card stands there, as ever.
    var libraryCardUp: Bool {
        library.section == .routing && LinkRouteEditing.shared.draft != nil && !SettingsCards.shared.showing
    }

    /// Escape with a card of the Library's up: the card goes and the
    /// Library stays (Browser.escapeLibrary). False with none up.
    func closeLibraryCard() -> Bool {
        guard libraryCardUp else { return false }
        LinkRouteEditing.shared.close()
        return true
    }

    /// The dot beside a space's name: its color, or the window's own for
    /// the space on screen, saved or not yet. None for a destination that
    /// is not a space.
    func libraryRouteDot(_ place: LibraryRoutingModel.Place, space id: UUID?, dark: Bool) -> Color? {
        guard place.kind == .space, let id else { return nil }
        if id == spaceID { return LibraryInk.dot(of: SpacePaint(prefs).color(dark: false), dark: dark) }
        return LibraryInk.dot(of: spaces.first { $0.id == id }?.paint?.color(dark: false), dark: dark)
    }
}

/// The Routing section: its header and Add rule, the rules, and the row
/// for links no rule takes; with nothing kept, what it says and the same
/// button.
struct LibraryRoutingView: View {
    let browser: Browser
    let state: LibraryState
    @ObservedObject private var routes = LinkRoutes.shared
    @ObservedObject private var editing = LinkRouteEditing.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let section = LibrarySection.routing
        let lines = LibraryRoutingModel.lines(routes.routes)
        let barren = LibraryRoutingModel.barren(routes: routes.routes, fallback: routes.defaultSpace)
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader(title: section.title, subtitle: section.subtitle) {
                Button(LibraryRoutingModel.empty.action) { browser.newRouteRule() }
                    .buttonStyle(.opal(.primary, .small))
            }
            .padding(.bottom, 12)
            if barren {
                let words = LibraryRoutingModel.empty
                LibraryOffer(symbol: section.symbol, title: words.title, detail: words.detail, action: words.action) {
                    browser.newRouteRule()
                }
            } else {
                list(lines)
            }
        }
        .overlay { card }
        // The card belongs to the section: it goes when the section does.
        .onDisappear { if !SettingsCards.shared.showing { editing.close() } }
    }

    private func list(_ lines: [LibraryRoutingModel.Line]) -> some View {
        let dark = scheme == .dark
        let names = browser.librarySpaceNames
        let spaces = LinkRouteEditing.choices(browser.spaces)
        let fallback = LibraryRoutingModel.fallback(routes.defaultSpace, names: names)
        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    let place = LibraryRoutingModel.destination(line.space, names: names)
                    RouteLine(line: line, place: place, dot: browser.libraryRouteDot(place, space: line.space, dark: dark),
                              spaces: spaces,
                              edit: { browser.editRouteRule(line.site) },
                              remove: { browser.removeRouteRule(line.site) },
                              send: { browser.sendRouteRule(line.site, to: $0) })
                }
                HStack(spacing: 10) {
                    Text("Links from other apps, when no rule matches")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    RouteChip(title: "Default space", place: fallback,
                              dot: browser.libraryRouteDot(fallback, space: routes.defaultSpace, dark: dark),
                              options: [(title: LibraryRoutingModel.fallback(nil, names: names).title, value: UUID?.none)]
                                  + spaces.map { (title: $0.title, value: Optional($0.value)) },
                              chosen: routes.defaultSpace) { browser.setRouteFallback($0) }
                }
                .frame(height: RouteLine.height)
                .padding(.horizontal, 10)
                .background {
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(Palette.ink.opacity(0.05))
                }
                .padding(.top, lines.isEmpty ? 0 : 14)
            }
            .padding(.bottom, 16)
        }
    }

    /// Settings' card for a rule, over the section, the section dimmed
    /// under it; a click beside the card takes it down. With Settings on
    /// screen the card is there, not here.
    @ViewBuilder private var card: some View {
        if editing.draft != nil, !SettingsCards.shared.showing {
            ZStack {
                Color.black.opacity(0.12)
                    // Over the section's margins too, to the panel's edges.
                    .padding(.horizontal, -LibraryMetrics.inset)
                    .padding(.top, -LibraryMetrics.top)
                    .contentShape(Rectangle())
                    .onTapGesture { editing.close() }
                    .accessibilityHidden(true)
                LinkRouteCardLayer()
                    .padding(.bottom, 80) // design: a little above the middle, where an empty section's words stand
            }
            .transition(.opacity)
        }
    }
}

/// One rule: "When the link", how it is taken on a tag, the site or the
/// word, "open it in", and the space on a chip that changes it. A click on
/// the words opens the rule's card; under the pointer a cross at the row's
/// end removes it, as its menu does.
struct RouteLine: View {
    let line: LibraryRoutingModel.Line
    let place: LibraryRoutingModel.Place
    let dot: Color?
    let spaces: [(title: String, value: UUID)]
    let edit: () -> Void
    let remove: () -> Void
    let send: (UUID) -> Void
    @State private var hovering: Bool

    static let height: CGFloat = 46

    /// `hot`: drawn as under the pointer from the start, for a picture of it.
    init(line: LibraryRoutingModel.Line, place: LibraryRoutingModel.Place, dot: Color?, spaces: [(title: String, value: UUID)],
         hot: Bool = false, edit: @escaping () -> Void, remove: @escaping () -> Void, send: @escaping (UUID) -> Void) {
        self.line = line
        self.place = place
        self.dot = dot
        self.spaces = spaces
        self.edit = edit
        self.remove = remove
        self.send = send
        _hovering = State(initialValue: hot)
    }

    var body: some View {
        HStack(spacing: 10) {
            // The words are the button; the chip and the cross stand
            // beside it, not in it: a button in a button hears nothing.
            Button(action: edit) {
                HStack(spacing: 10) {
                    Text("When the link")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .fixedSize()
                    Text(line.how.said)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background {
                            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                                .fill(Palette.ink.opacity(0.07))
                        }
                    Text(line.what)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("open it in")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(height: Self.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LibraryRoutingModel.sentence(line, destination: place.title))
            .accessibilityHint("Edits the rule")
            .accessibilityAction(named: "Remove", remove)
            RouteChip(title: "Opens in", place: place, dot: dot,
                      // A space that has gone is not one to pick; it is said on the chip until another is.
                      options: spaces.map { (title: $0.title, value: Optional($0.value)) },
                      chosen: line.space) { if let space = $0 { send(space) } }
            Button(action: remove) {
                Symbol("xmark", size: 10)
                    .foregroundStyle(Palette.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
            .keyTip("Remove rule")
            .accessibilityLabel("Remove rule")
            .accessibilityHidden(!hovering)
        }
        .frame(height: Self.height)
        .libraryRow(lit: hovering)
        // The line between two rules, the design's.
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 10)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Edit…", action: edit)
            Divider()
            Button("Remove", action: remove)
        }
    }
}

/// Where links go, on a chip: the space's dot and its name, and on a press
/// the list of the others to pick from, the one Settings' menus open
/// (DropMenu), hung from the chip's right edge.
struct RouteChip: View {
    let title: String
    let place: LibraryRoutingModel.Place
    let dot: Color?
    let options: [(title: String, value: UUID?)]
    let chosen: UUID?
    let pick: (UUID?) -> Void

    @State private var hovering = false
    @State private var shown = false
    @State private var anchor = DropAnchor.Place()

    /// From the chip's edge to its words, and to the list's under them.
    private static let inset: CGFloat = 10

    var body: some View {
        HStack(spacing: 6) {
            if let dot {
                Circle().fill(dot).frame(width: 8, height: 8)
            }
            Text(place.title)
                .font(.system(size: 12))
                .foregroundStyle(place.kind == .gone ? Palette.muted : Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Symbol("chevron.down", size: 8, weight: .semibold) // design: the size of DropMenu's ⌄, the list it opens
                .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, Self.inset)
        .frame(height: 26)
        .frame(maxWidth: 200, alignment: .trailing)
        .fixedSize()
        .background {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(Palette.ink.opacity(shown ? 0.15 : hovering ? 0.11 : 0.07))
        }
        .overlay(DropAnchor(place: anchor, title: title, value: place.title, press: open, hover: { hovering = $0 }))
        .animation(Motion.quick, value: hovering)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(place.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }

    private func open() {
        guard let view = anchor.view, view.window != nil else { return }
        let list = DropList(options: options.map { DropList.Line(title: $0.title, picture: nil, note: nil) },
                            chosen: options.firstIndex { $0.value == chosen } ?? 0,
                            divideBefore: nil, inset: Self.inset)
        let values = options.map(\.value)
        shown = true
        DropPopup.show(list, under: view, trailing: true) { index in
            shown = false
            if let index, values.indices.contains(index), values[index] != chosen { pick(values[index]) }
        }
    }
}

/// A section with nothing in it yet that can be given something from
/// here: its icon, a line, what would put something here, and the button
/// that does. LibraryEmpty's, with a button under it, as the design has
/// Routing with no rules and Media before it is turned on.
struct LibraryOffer: View {
    let symbol: String
    let title: String
    var detail: String = ""
    let action: String
    let act: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Symbol(symbol, size: 30, weight: .light)
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.ink)
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            Button(action, action: act)
                .buttonStyle(.opal(.primary, .regular))
                .padding(.top, 8)
        }
        // A little above the middle, as the design has it.
        .padding(.bottom, 80) // design: the design's own lift, an empty section's words above the middle
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - the bench

extension Bench {
    /// What Routing lists, as its section draws it, for `bench library state`.
    @MainActor static func libraryRouting(_ browser: Browser) -> [String: Any] {
        let routes = LinkRoutes.shared
        let names = browser.librarySpaceNames
        return [
            "subtitle": LibrarySection.routing.subtitle,
            "barren": LibraryRoutingModel.barren(routes: routes.routes, fallback: routes.defaultSpace),
            "fallback": browser.libraryRouteFallback.title,
            "card": LinkRouteEditing.shared.draft != nil,
            "cardSite": LinkRouteEditing.shared.draft?.site ?? "",
            "rows": browser.libraryRoutes.map { line in
                ["site": line.site, "how": line.how.said, "what": line.what, "main": line.main,
                 "space": LibraryRoutingModel.destination(line.space, names: names).title] as [String: Any]
            },
        ]
    }

    /// `bench library do routing.…`: what the section's buttons, rows and
    /// chips do. A rule is its place in `state`'s rows; a space is its name,
    /// or "recent". Answers an error's words, or nil when it was done.
    @MainActor static func libraryRoutingDo(_ browser: Browser, _ what: String, _ value: String) -> String? {
        let routes = LinkRoutes.shared
        let spaces = browser.spaces.map { (id: $0.id, name: $0.name) }
        let parts = value.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        let first = parts.first ?? "", rest = parts.count > 1 ? parts[1] : ""
        func rule(_ text: String) -> LibraryRoutingModel.Line? {
            let lines = browser.libraryRoutes
            return Int(text).flatMap { lines.indices.contains($0) ? lines[$0] : nil }
        }
        func space(_ name: String) -> UUID? { LibraryRoutingModel.space(named: name, in: spaces) }
        switch what {
        // The header's button, and a row clicked.
        case "routing.new": browser.newRouteRule()
        case "routing.edit":
            guard let line = rule(first) else { return "no such rule: \(value)" }
            browser.editRouteRule(line.site)
        // The card's Save and its Cancel, with what would be typed in it.
        case "routing.save":
            guard let draft = LinkRouteEditing.shared.draft else { return "no card is up: routing.new or routing.edit N first" }
            guard let site = LinkRoutes.site(from: first) else { return "not a site, an address or a word: \(first)" }
            guard let to = rest.isEmpty ? draft.space : space(rest) else { return "no such space: \(rest)" }
            LinkRouteEditing.shared.save(site: site, to: to, opensInMain: draft.opensInMain)
            LinkRouteEditing.shared.close()
        case "routing.cancel": LinkRouteEditing.shared.close()
        // A rule made in one go, as the card's Add makes it.
        case "routing.add":
            guard let site = LinkRoutes.site(from: first) else { return "not a site, an address or a word: \(first)" }
            guard let to = space(rest) else { return "no such space: \(rest)" }
            routes.set(site, to: to)
        case "routing.remove":
            guard let line = rule(first) else { return "no such rule: \(value)" }
            browser.removeRouteRule(line.site)
        // The chips: a rule's space, and the default.
        case "routing.space":
            guard let line = rule(first) else { return "no such rule: \(first)" }
            guard let to = space(rest) else { return "no such space: \(rest)" }
            browser.sendRouteRule(line.site, to: to)
        case "routing.default":
            if first.lowercased() == "none" {
                browser.setRouteFallback(nil)
            } else {
                guard let to = space(value) else { return "no such space: \(value)" }
                browser.setRouteFallback(to)
            }
        default:
            return "library do routing.new, routing.edit N, routing.save SITE [SPACE], routing.cancel, routing.add SITE SPACE, "
                + "routing.remove N, routing.space N SPACE, routing.default SPACE|none; a space by its name, or recent"
        }
        return nil
    }
}
