import WebKit

/// Which of an extension's site patterns to grant, so the same pages are
/// reached with as few grants as it takes.
///
/// WebKit makes a copy of an extension's content scripts for every granted
/// pattern whose host meets a script's, paths aside
/// (WebExtensionContext::addInjectedContent), and hands each copy to every
/// page's process. So a pattern another one already covers costs a second
/// copy of every script, which then runs twice in the pages both reach.
///
/// `covers` and `fewest` are from Search (Sources/Search/Extensions.swift),
/// MIT License, Copyright (c) 2026 Office Commun. Changed here: a "*" scheme
/// and an all-sites pattern cover what WebKit says they do, as Opal's own
/// dedupe had it, where Search kept schemes as written.
///
/// `wholeHost` is after Lilo's `ExtensionAccess.outermost`
/// (Lilo/Extensions/Core/ExtensionAccess.swift, WEBKIT-GAPS 99), MIT License,
/// Copyright (c) 2026 Alexis Rouillard.
enum ExtensionPatterns {
    typealias Pattern = WKWebExtension.MatchPattern

    /// What to grant so `named` is reached: each pattern for its whole host,
    /// then as few of them as it takes. `asWritten` are left with their
    /// paths: the ones a choice is kept for by its exact words, and the
    /// ones whose host has something kept from the extension.
    static func grants(_ named: [Pattern], asWritten: (Pattern) -> Bool = { _ in false }) -> [Pattern] {
        fewest(named.map { asWritten($0) ? $0 : wholeHost($0) })
    }

    /// The pattern for every path of its host, as Chrome's host access
    /// takes it: there a host permission's path is always read as /*.
    /// WebKit copies a content script for each granted pattern of its host
    /// whatever the paths, and runs every copy in every page of that host
    /// the script names: granted /embed/* and /shorts/* of one site, a
    /// script for the site ran twice in each of its pages, the ones under
    /// neither path too (macOS 26.6, ExtensionScriptCopiesTests). One grant
    /// for the host is one copy, and reaches no other site.
    static func wholeHost(_ pattern: Pattern) -> Pattern {
        guard !pattern.matchesAllURLs, let scheme = pattern.scheme, let host = pattern.host, !host.isEmpty,
              let path = pattern.path, path != "/*" else { return pattern }
        return (try? Pattern(scheme: scheme, host: host, path: "/*")) ?? pattern
    }

    /// The same sites in as few patterns as it takes: only a pattern another
    /// one fully covers is left out, so nothing is reached that wasn't. Of
    /// two that cover each other, the first by its string stays.
    static func fewest(_ patterns: [Pattern]) -> [Pattern] {
        var seen = Set<String>()
        let unique = patterns.filter { seen.insert($0.string).inserted }
        return unique.filter { pattern in
            !unique.contains { other in
                other.string != pattern.string && covers(other, pattern)
                    && (!covers(pattern, other) || other.string < pattern.string)
            }
        }
    }

    /// Whether every address `inner` reaches, `outer` reaches too. WebKit's
    /// own `matches` is used for the scheme and the path (a glob where only
    /// * is a wildcard) but not for the host: it compares hosts without
    /// their "*.", so to it https://example.com/* covers
    /// https://*.example.com/news/*, which reaches news.example.com.
    static func covers(_ outer: Pattern, _ inner: Pattern) -> Bool {
        if outer.string == inner.string { return true }
        if outer.matchesAllURLs { return outer.matches(inner) }
        guard !inner.matchesAllURLs,
              let host = outer.host?.lowercased(), let other = inner.host?.lowercased()
        else { return false }
        let hostCovered: Bool
        if host == "*" {
            hostCovered = true
        } else if host.hasPrefix("*.") {
            let base = host.dropFirst(2)
            let under = other.hasPrefix("*.") ? other.dropFirst(2) : Substring(other)
            hostCovered = other != "*" && (under == base || under.hasSuffix("." + base))
        } else {
            hostCovered = other == host
        }
        return hostCovered && outer.matches(inner)
    }
}
