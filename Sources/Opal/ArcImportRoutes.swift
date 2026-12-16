import Foundation

// Arc's Air Traffic Control rules, brought as link rules (LinkRoutes.swift).
//
// Arc keeps them in StorableLinkRouting.json, beside StorableSidebar.json:
//
//   {"rules": [{"id": …,
//               "sourceComponents": [{"id": …, "componentType":
//                   {"urlMatch": {"_0": {"contains": {}} | {"matches": {}}, "_1": "meet.google.com"}}}],
//               "destination": {"space": {"_0": {"mostRecent": {}}}}
//                            | {"space": {"_0": {"space": {"_0": "<space id>"}}}}
//                            | {"littleArc": {"_0": …}}}],
//    "defaultDestination": …, "version": 1}
//
// Arc checks its rules in order and the first that matches wins; both the
// address and the rule's text lose their case, scheme and "www." first.
// "Contains" looks anywhere in the rest, query and fragment too; "Is equal
// to" (`matches`) compares host and path only.
//
// Here the closest rule wins and there are two kinds (LinkRoutes.best): a
// site, its hosts and the pages under its path, and a * pattern over the
// whole address. So:
// - "Contains x" comes as the pattern *x*, which matches the same addresses.
// - "Is equal to host/path" comes as the site host/path, which is wider: it
//   also takes the hosts under that host and the pages under that path. The
//   report says so.
// - A rule Opal cannot say is not brought, and is listed with why: text with
//   a * in it (a wildcard here), with a space, or looking past the # (which
//   no rule here sees); any way of matching but those two; more than one
//   condition; a rule that opens Little Arc (a rule here names a space);
//   a space that was not brought; a rule an earlier one always beat in Arc.
// No rule's text is ever made into a regular expression.
//
// Where this came from:
// - Cra, Sources/Cra/Services/Import/Importers.swift (`linkRoute`,
//   `linkDestination`, lines 399-451): the file's shape, and
//   Packages/CraCore/Sources/CraCore/LinkRouting.swift (`normalized`,
//   `page`): how Arc reads a rule's text. Ported from Cra, (c) 2026 Victor
//   Kildahl, MIT. Cra's docs/arc-reverse-engineering.md (Air Traffic
//   Control, Arc 1.170) is where the shape and the matching were observed.

enum ArcLinkRules {
    static let fileName = "StorableLinkRouting.json"
    /// A rules file is a few kilobytes; one past this is not read.
    static let maxBytes = 4 << 20

    struct Rule: Equatable {
        enum Match: Equatable {
            case contains, equals
            /// Any other way Arc may come to match, by the name it wrote.
            case other(String)
        }
        enum Destination: Equatable {
            /// One of Arc's spaces, by its id there.
            case space(String)
            case recent
            case littleArc
            case unknown
        }

        var match: Match
        var text: String
        /// How many conditions the rule has: Arc's editor makes one.
        var conditions = 1
        var destination: Destination
    }

    /// The rules in Arc's order, nil when the file isn't one of Arc's.
    static func read(_ data: Data) -> [Rule]? {
        guard data.count <= maxBytes,
              let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = top["rules"] as? [Any] else { return nil }
        return raw.compactMap { ($0 as? [String: Any]).map(rule) }
    }

    private static func rule(_ raw: [String: Any]) -> Rule {
        let components = raw["sourceComponents"] as? [[String: Any]] ?? []
        let type = components.first?["componentType"] as? [String: Any]
        let urlMatch = type?["urlMatch"] as? [String: Any]
        let style = urlMatch?["_0"] as? [String: Any]
        let match: Rule.Match
        if urlMatch == nil {
            match = .other(type?.keys.sorted().first ?? "nothing")
        } else if style?["contains"] != nil {
            match = .contains
        } else if style?["matches"] != nil {
            match = .equals
        } else {
            match = .other(style?.keys.sorted().first ?? "nothing")
        }
        return Rule(match: match, text: urlMatch?["_1"] as? String ?? "", conditions: components.count,
                    destination: destination(raw["destination"]))
    }

    private static func destination(_ raw: Any?) -> Rule.Destination {
        guard let top = raw as? [String: Any] else { return .unknown }
        if top["littleArc"] != nil { return .littleArc }
        guard let inner = (top["space"] as? [String: Any])?["_0"] as? [String: Any] else { return .unknown }
        if inner["mostRecent"] != nil { return .recent }
        if let id = (inner["space"] as? [String: Any])?["_0"] as? String, !id.isEmpty { return .space(id) }
        return .unknown
    }

    // MARK: - a rule's text

    /// A rule's text as Arc compares it: no case, no scheme, no "www.".
    static func normalized(_ text: String) -> String {
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        if rest.hasPrefix("www.") { rest = rest.dropFirst(4) }
        return String(rest)
    }

    /// Host and path only, as "Is equal to" compares.
    static func page(_ normalized: String) -> String {
        var page = normalized[..<(normalized.firstIndex { $0 == "?" || $0 == "#" } ?? normalized.endIndex)]
        while page.hasSuffix("/") { page = page.dropLast() }
        return String(page)
    }

    enum Said: Equatable {
        /// The rule as LinkRoutes keeps one. `wider`: it takes more
        /// addresses here than it did in Arc.
        case site(String, wider: Bool)
        case refused(String)
    }

    /// What a rule's match is here, whatever its destination.
    static func said(_ rule: Rule) -> Said {
        guard rule.conditions == 1 else {
            return .refused(rule.conditions == 0 ? "It has no condition" : "It has \(rule.conditions) conditions, and a rule here has one")
        }
        let text = normalized(rule.text)
        switch rule.match {
        case .other(let name):
            return .refused("Arc matches it by “\(name.prefix(40))”, which Opal has no rule for")
        case .contains:
            guard !text.isEmpty else { return .refused("It has no text, and matched nothing in Arc") }
            if text.contains("*") { return .refused("Its text has a *, which is a wildcard in Opal") }
            if text.contains(where: \.isWhitespace) { return .refused("Its text has a space in it") }
            if text.contains("#") { return .refused("It looks past the # of an address, which Opal’s rules do not see") }
            guard let site = LinkRoutes.site(from: "*" + text + "*"), site.contains("*") else {
                return .refused("Opal cannot keep its text as a rule")
            }
            return .site(site, wider: false)
        case .equals:
            let address = Self.page(text)
            guard !address.isEmpty else { return .refused("It has no text, and matched nothing in Arc") }
            if address.contains("*") { return .refused("Its text has a *, which is a wildcard in Opal") }
            guard let site = LinkRoutes.site(from: address), !site.contains("*") else {
                return .refused("Its text is not a site’s address")
            }
            return .site(site, wider: true)
        }
    }

    // MARK: - the plan

    struct Refusal: Equatable {
        var text: String
        var reason: String
    }

    struct Plan: Equatable {
        /// The rules to add, in Arc's order.
        var routes: [LinkRoute] = []
        /// Rules whose site has a rule here already, by that site.
        var present: [String] = []
        var refused: [Refusal] = []
        var notes: [String] = []
    }

    /// What bringing the rules would do. `spaces`: Arc's space ids, in
    /// lower case, to the spaces here they came to; `existing`: the sites
    /// that have a rule here already, which is never replaced.
    static func plan(_ rules: [Rule], spaces: [String: UUID], existing: Set<String>) -> Plan {
        var plan = Plan()
        var taken = existing
        /// The rules before this one that Arc would have tried first, as
        /// it compares them: a "Contains" whose text is inside this one's
        /// took every link this one could.
        var earlier: [String] = []
        var wider: [String] = []
        var equalsBefore: [(site: String, page: String)] = []
        for rule in rules {
            let text = normalized(rule.text)
            let shown = rule.text.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { if rule.match == .contains, rule.conditions == 1, !text.isEmpty { earlier.append(text) } }
            func refuse(_ reason: String) { plan.refused.append(Refusal(text: shown, reason: reason)) }

            let site: String
            let isWider: Bool
            switch said(rule) {
            case .refused(let reason):
                refuse(reason)
                continue
            case .site(let made, let more):
                site = made
                isWider = more
            }
            let compared = rule.match == .equals ? Self.page(text) : text
            if let first = earlier.first(where: { compared.contains($0) }) {
                refuse(first == compared ? "An earlier Arc rule has the same text" : "The earlier Arc rule “\(first)” took its links first")
                continue
            }
            let space: UUID
            switch rule.destination {
            case .recent:
                space = LinkRoutes.recentSpaceID
            case .space(let id):
                guard let found = spaces[id.lowercased()] else {
                    refuse("Its space was not brought from Arc")
                    continue
                }
                space = found
            case .littleArc:
                refuse("It opens Little Arc, and a rule here names a space")
                continue
            case .unknown:
                refuse("It opens somewhere Opal does not know")
                continue
            }
            guard taken.insert(site).inserted else {
                plan.present.append(site)
                continue
            }
            // A rule's space in Arc is a tab in the main window, never
            // Little Arc: the same here, whatever Small Window is set to.
            plan.routes.append(LinkRoute(site: site, space: space, opensInMain: true))
            if isWider { wider.append(site) }
            if rule.match == .equals { equalsBefore.append((site, compared)) }
            // Arc took the first rule that matched; here a pattern is
            // tried before a site, whatever their order was.
            if rule.match == .contains, let beaten = equalsBefore.first(where: { $0.page.contains(text) }) {
                plan.notes.append("“\(beaten.site)” came before “\(text)” in Arc. In Opal the wider “\(site)” is tried first, so check where \(beaten.site) opens")
            }
        }
        if !wider.isEmpty {
            let list = wider.map { "“\($0)”" }.joined(separator: ", ")
            plan.notes.append((wider.count == 1 ? "\(list) was “Is equal to” in Arc: here it also takes" : "\(list) were “Is equal to” in Arc: here they also take")
                + " the pages under that address and the hosts under that host")
        }
        return plan
    }

    // MARK: - bringing them

    /// Arc's rules file, beside its sidebar's: nil for any other browser,
    /// and outside an import (Chromium.Source.credentialAccess).
    static func file(of source: Chromium.Source) -> URL? {
        guard source.bundle == TabImport.arc, source.credentialAccess else { return nil }
        return source.root.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    /// The file's bytes, nil when there is none or it is too large to be one.
    static func bytes(_ file: URL, most: Int) -> Data? {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= most else { return nil }
        return try? Data(contentsOf: file)
    }

    /// Arc's space ids, in lower case, to the spaces here that came from
    /// them (Space.origin, "Arc:<id>").
    @MainActor static func spaces(in browser: Browser) -> [String: UUID] {
        var out: [String: UUID] = [:]
        for space in browser.spaces {
            guard let origin = space.origin, origin.hasPrefix("Arc:") else { continue }
            out[String(origin.dropFirst(4)).lowercased()] = space.id
        }
        return out
    }

    /// Arc's rules into LinkRoutes, through its own `set` and
    /// `setMainWindow`, after Arc's spaces have come. Counted in the run.
    @MainActor static func bring(from source: Chromium.Source, into browser: Browser, run: ImportRun, routes: LinkRoutes? = nil) {
        let routes = routes ?? .shared
        guard let file = Self.file(of: source), FileManager.default.fileExists(atPath: file.path) else { return }
        guard let data = bytes(file, most: maxBytes), let rules = read(data) else {
            run.skip(.rules, "Arc’s link rules file could not be read")
            return
        }
        let plan = Self.plan(rules, spaces: spaces(in: browser), existing: Set(routes.routes.map(\.site)))
        for route in plan.routes {
            routes.set(route.site, to: route.space)
            routes.setMainWindow(route.site, enabled: route.opensInMain == true)
            if let kept = routes.route(site: route.site) { run.added(route: kept) }
        }
        run.count(.rules, found: rules.count, added: plan.routes.count, present: plan.present.count)
        for refusal in plan.refused { run.skip(.rules, refusal.reason, what: refusal.text.isEmpty ? "(empty)" : refusal.text) }
        plan.notes.forEach(run.note)
    }
}
