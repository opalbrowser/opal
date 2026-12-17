import Foundation

/// The complete Tidy input allowlist: what each level (TidyPrivacy) may say
/// of a tab. No level includes cookies, form fields, credentials, queries or
/// fragments; the address's path and a page's own description and headings go
/// only at the levels that say so.
/// The title is sent as the row shows it, a search's included: what was
/// searched for is what a search tab is about (the owner, 2026-12-08).
enum TidyMetadata {
    nonisolated static func line(title: String, url: URL?, level: TidyPrivacy = .sites, details: TidyPageDetails? = nil) -> String {
        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let web = ["http", "https"].contains(components?.scheme?.lowercased() ?? "")
        let host = web ? components?.host?.lowercased() ?? "" : ""
        var safeTitle = !web ? "Local page"
            : (components?.user != nil || components?.password != nil) ? "Web page" : String(title.prefix(2048))
        safeTitle = clean(safeTitle, echoing: components, limit: 160) ?? "Web page"
        var fields: [String: Any] = ["title": safeTitle.isEmpty ? "Web page" : safeTitle, "host": String(host.prefix(253))]
        let open = web && components?.user == nil && components?.password == nil
        if level >= .addresses, open, let components, let path = path(components) { fields["path"] = path }
        if level >= .details, open, let details {
            if let said = details.description.flatMap({ clean($0, echoing: components, limit: 240) }), !said.isEmpty { fields["description"] = said }
            let headings = details.headings.prefix(3).compactMap { clean($0, echoing: components, limit: 100) }.filter { !$0.isEmpty }
            if !headings.isEmpty { fields["headings"] = headings }
        }
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// A page's words as they may be told, or nil when they repeat something
    /// from its address, a token or a code. What was searched for may stand,
    /// as may short values (hl=en) that only happen to match.
    nonisolated private static func clean(_ words: String, echoing components: URLComponents?, limit: Int) -> String? {
        let items = components?.queryItems ?? []
        let searched = Set(items.filter { Self.searchKeys.contains($0.name.lowercased()) }.compactMap { Self.plain($0.value) })
        let kept = String(words.prefix(2048))
        if items.contains(where: { item in
            guard let value = Self.plain(item.value), value.count >= 6, !searched.contains(value) else { return false }
            return kept.localizedCaseInsensitiveContains(value)
        }) { return nil }
        // A full address in the words stays out, as the address itself does.
        let unlinked = kept.replacingOccurrences(of: #"(?i)(?:[a-z][a-z0-9+.-]*://|www\.)\S+"#, with: "[link]", options: .regularExpression)
        return String(unlinked.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined().prefix(limit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The address after the site and before any ? or #, or nil when there is
    /// none or any part of it looks like it holds a code, an account or a
    /// person's address: then the whole of it stays out.
    nonisolated static func path(_ components: URLComponents) -> String? {
        let raw = components.percentEncodedPath
        guard raw.count > 1, raw.count <= 2048, !["%2f", "%5c", "%25", "%00"].contains(where: raw.lowercased().contains),
              let path = raw.removingPercentEncoding,
              !path.contains(where: { "@;\\".contains($0) }),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let segments = path.split(separator: "/").map(String.init)
        guard !segments.contains(where: { holdsCode($0) }) else { return nil }
        return String(path.prefix(256))
    }

    /// The pages whose address is itself a key: a reset, an invitation.
    nonisolated private static let keyed: Set<String> = [
        "reset", "invite", "invites", "invitation", "invitations", "token", "verify", "verification", "confirm", "confirmation", "activate",
        "activation", "unsubscribe", "magic", "oauth", "oauth2", "callback", "session", "sessions", "password", "passwords", "recover", "recovery",
    ]

    nonisolated private static func holdsCode(_ segment: String) -> Bool {
        let runs = segment.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        if runs.contains(where: { keyed.contains($0.lowercased()) }) || UUID(uuidString: segment) != nil { return true }
        return runs.contains { run in
            let digits = run.contains(where: \.isNumber), letters = run.contains(where: \.isLetter)
            if digits, letters { return run.count >= 10 }
            if digits { return run.count >= 12 }
            // Letters only: words are one case after the first, a key is not.
            return run.count >= 20 && run.dropFirst().contains(where: \.isUppercase) && run.contains(where: \.isLowercase)
        }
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
