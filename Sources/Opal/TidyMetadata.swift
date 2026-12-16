import Foundation

/// The complete Tidy input allowlist. Collection never opens a page, reads
/// its DOM, or includes cookies, form fields, paths, credentials, queries or fragments.
/// The title is sent as the row shows it, a search's included: what was
/// searched for is what a search tab is about (the owner, 2026-12-08).
enum TidyMetadata {
    nonisolated static func line(title: String, url: URL?) -> String {
        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let web = ["http", "https"].contains(components?.scheme?.lowercased() ?? "")
        let host = web ? components?.host?.lowercased() ?? "" : ""
        var safeTitle = !web ? "Local page"
            : (components?.user != nil || components?.password != nil) ? "Web page" : String(title.prefix(2048))
        // A page may echo something else from its address in its title, a
        // token or a code: that title stays out. What was searched for may
        // stand, as may short values (hl=en) that only happen to match.
        let items = components?.queryItems ?? []
        let searched = Set(items.filter { Self.searchKeys.contains($0.name.lowercased()) }.compactMap { Self.plain($0.value) })
        if items.contains(where: { item in
            guard let value = Self.plain(item.value), value.count >= 6, !searched.contains(value) else { return false }
            return safeTitle.localizedCaseInsensitiveContains(value)
        }) { safeTitle = "Web page" }
        // A full address in the title stays out, as the address itself does.
        safeTitle = safeTitle.replacingOccurrences(of: #"(?i)(?:[a-z][a-z0-9+.-]*://|www\.)\S+"#,
                                                  with: "[link]", options: .regularExpression)
        safeTitle = String(safeTitle.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined().prefix(160))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = ["title": safeTitle.isEmpty ? "Web page" : safeTitle, "host": String(host.prefix(253))]
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// The query keys search engines and shops put what was searched for in.
    nonisolated static let searchKeys: Set<String> = [
        "q", "oq", "k", "p", "query", "search", "search_query", "keyword", "keywords", "term", "searchterm", "text", "wd", "_nkw",
    ]

    nonisolated private static func plain(_ value: String?) -> String? {
        guard let value else { return nil }
        let plain = value.replacingOccurrences(of: "+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return plain.isEmpty ? nil : plain
    }
}
