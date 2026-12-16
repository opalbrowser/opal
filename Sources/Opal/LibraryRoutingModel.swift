import Foundation

// The Library's Routing, as values: what a link rule's row says of how the
// rule takes a link ("is on linear.app", "contains megatron") and of where
// it sends it, what the row for links no rule takes says, and when the
// section has nothing to list. Nothing here keeps a rule: the rules are
// LinkRoutes' (LinkRoutes.swift), the same ones Settings › Spaces edits and
// the Arc import writes, and this only reads one into the words of a row.
//
// There is no order to the rules, so none is drawn: the closest match wins
// (LinkRoutes.best), a word or a pattern over a site, a path over a host,
// a longer host over a shorter one. The rows stand in the order the rules
// are kept in, as Settings lists them.

enum LibraryRoutingModel {
    /// How a rule takes a link, in the row's own words.
    enum How: String, CaseIterable, Sendable {
        /// A host: the site and every host under it, any page.
        case site
        /// A host and a path: only the pages under it.
        case under
        /// A word found anywhere in the address, kept as *word*.
        case contains
        /// Any other pattern, its stars standing for anything.
        case matches

        var said: String {
            switch self {
            case .site: return "is on"
            case .under: return "is under"
            case .contains: return "contains"
            case .matches: return "matches"
            }
        }
    }

    /// One rule as its row draws it.
    struct Line: Equatable, Identifiable, Sendable {
        /// The rule as LinkRoutes keeps it, and its name there.
        let site: String
        let how: How
        /// What the row prints after `how`: the site, or the word alone.
        let what: String
        /// A space's id, or LinkRoutes.recentSpaceID.
        let space: UUID
        /// Its links from other apps skip the small window.
        let main: Bool

        var id: String { site }
    }

    static func line(_ route: LinkRoute) -> Line {
        let how: How
        var what = route.site
        if route.pattern {
            let inner = route.site.dropFirst().dropLast()
            if route.site.count > 2, route.site.hasPrefix("*"), route.site.hasSuffix("*"), !inner.contains("*") {
                how = .contains
                what = String(inner)
            } else {
                how = .matches
            }
        } else {
            how = route.path.isEmpty ? .site : .under
        }
        return Line(site: route.site, how: how, what: what, space: route.space, main: route.opensInMain == true)
    }

    /// Every rule, in the order they are kept in.
    static func lines(_ routes: [LinkRoute]) -> [Line] { routes.map(line) }

    // MARK: - where a link goes

    /// A destination as a chip says it.
    struct Place: Equatable, Sendable {
        enum Kind: Sendable {
            /// A space that is there.
            case space
            /// Whichever space was on screen when the link came.
            case recent
            /// No default: the space on screen.
            case current
            /// A space deleted since.
            case gone
        }

        var title: String
        var kind: Kind
    }

    /// Where a rule sends its links: a space by the name it has now, the
    /// recent one, or a space that has gone.
    static func destination(_ space: UUID, names: [UUID: String]) -> Place {
        if space == LinkRoutes.recentSpaceID { return Place(title: "Recent space", kind: .recent) }
        if let name = names[space] { return Place(title: name, kind: .space) }
        return Place(title: "Deleted space", kind: .gone)
    }

    /// Where a link from another app goes when no rule takes it
    /// (LinkRoutes.defaultSpace): nowhere of its own, so the space on
    /// screen, or the default picked.
    static func fallback(_ space: UUID?, names: [UUID: String]) -> Place {
        guard let space else { return Place(title: "Current space", kind: .current) }
        return destination(space, names: names)
    }

    /// The row read out whole, for VoiceOver.
    static func sentence(_ line: Line, destination: String) -> String {
        "When the link \(line.how.said) \(line.what), open it in \(destination)"
    }

    // MARK: - nothing to list

    /// Nothing to list: no rule, and no default space picked either. A
    /// default alone is still listed, as the one row there is.
    static func barren(routes: [LinkRoute], fallback: UUID?) -> Bool {
        routes.isEmpty && fallback == nil
    }

    /// What the section says then, and the button under it.
    static let empty = (title: "No rules yet", detail: "Links open in the space you are in.", action: "Add rule")

    // MARK: - by name

    /// A space as the bench names one: its name in any case, its id, or
    /// "recent" for the recent one.
    static func space(named name: String, in spaces: [(id: UUID, name: String)]) -> UUID? {
        let asked = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if asked.lowercased() == "recent" { return LinkRoutes.recentSpaceID }
        if let id = UUID(uuidString: asked), spaces.contains(where: { $0.id == id }) { return id }
        return spaces.first { $0.name.compare(asked, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.id
    }
}
