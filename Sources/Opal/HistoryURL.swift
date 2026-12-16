import Foundation

// Credential removal follows Search's History.kept, Copyright (c) 2026
// Office Commun, MIT. See THIRD_PARTY_NOTICES.md.
extension History {
    /// History is no place for a username or password embedded in an address.
    /// Keep every other component, including its percent encoding, unchanged.
    nonisolated static func kept(_ url: URL) -> URL? {
        let absolute = url.absoluteURL
        guard var parts = URLComponents(url: absolute, resolvingAgainstBaseURL: false) else { return nil }
        guard parts.percentEncodedUser != nil || parts.percentEncodedPassword != nil else { return absolute }
        parts.percentEncodedUser = nil
        parts.percentEncodedPassword = nil
        return parts.url
    }

    /// The same for an address kept as text: the text itself, unless it
    /// carries a name or a password.
    nonisolated static func kept(address: String) -> String {
        guard address.contains("@"), let url = URL(string: address), url.user() != nil || url.password() != nil,
              let kept = kept(url) else { return address }
        return kept.absoluteString
    }

    /// The same for a template, "%s" and all, or any text that may be an
    /// address: cut out of the text, the rest of it as it was typed.
    nonisolated static func unsigned(_ text: String) -> String {
        guard text.contains("@"), let scheme = text.range(of: "://"),
              ["http", "https"].contains(text[..<scheme.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else { return text }
        let rest = text[scheme.upperBound...]
        let host = rest[..<(rest.firstIndex { "/?#\\".contains($0) } ?? rest.endIndex)]
        guard let at = host.lastIndex(of: "@") else { return text }
        return String(text[..<scheme.upperBound] + rest[rest.index(after: at)...])
    }

    /// Preserve old keys and visit data. Only a credential-bearing URL changes;
    /// an unrelated malformed legacy row retains its existing load behavior.
    nonisolated static func redacted(_ visit: Visit) -> Visit {
        guard let url = URL(string: visit.url), let kept = kept(url), kept != url else { return visit }
        var safe = visit
        safe.url = kept.absoluteString
        return safe
    }
}
