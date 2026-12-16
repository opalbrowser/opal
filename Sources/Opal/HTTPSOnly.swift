import Foundation

// HTTPS only (Settings › Privacy, off unless turned on): a page asked for
// over http is opened over https instead, and when the site has none Opal
// stops and asks before opening it in the clear. Pages only: a frame, a
// download and what a page loads are left as they are.
//
// The rules for what is sent, what is left alone and when to stop are
// Vane's (HTTPSOnly.swift, MIT, Copyright (c) 2026 Nuh Naci Kusculu;
// THIRD_PARTY_NOTICES.md): `upgrade`, `decide` and `downgradeOffer`, taken
// as rules and restated as tests (HTTPSOnlyTests). Not its page, its
// sentinel scheme or its download rules: Opal stops on a cover of its own,
// drawn in the page's place as the Untrusted page is (HTTPSOnlyLoad.swift).
//
// This file is the rules and what is remembered. It opens no connection and
// touches no page.
enum HTTPSOnly {
    /// The switch, one for every window and profile; synced as a setting
    /// (SyncShapes.settingKeys, Preferences.httpsOnly).
    static let key = "https.only"
    /// The sites opened anyway, a list for each profile, by its id. This
    /// Mac's own: in no list of what syncs.
    static let allowedKey = "https.only.allowed"

    /// Read where it is kept, so every window's pages agree and a change
    /// from another Mac holds at once.
    static var on: Bool { Store.settings.bool(forKey: key) }

    enum Decision: Equatable {
        /// The page loads as it was asked for.
        case allow
        /// The request is dropped and this address loaded in its place.
        case upgrade(URL)
        /// The request is dropped and the cover stands for this address:
        /// the site was sent to https and came back on http.
        case stop(URL)
    }

    // MARK: - the rules

    /// http to https, or nil: not http, no host, a local host
    /// (Address.isLocal), or a host in `allowed`. An explicit :80 is
    /// dropped: carried over, it points https at the port that speaks
    /// plain http.
    nonisolated static func upgrade(_ url: URL, allowed: Set<String>) -> URL? {
        guard url.scheme?.lowercased() == "http", let host = name(url),
              !local(host, port: url.port), !allowed.contains(host),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "https"
        if parts.port == 80 { parts.port = nil }
        return parts.url
    }

    /// Main frame only. A host sent to https within `horizon` and back on
    /// http stops: a site that answers https by sending the tab to http
    /// would otherwise be sent again for ever. `sent` is when each host was
    /// last sent, by `name`.
    nonisolated static func decide(url: URL?, mainFrame: Bool, on: Bool, allowed: Set<String>, sent: [String: Date],
                                   now: Date, horizon: TimeInterval = 30) -> Decision {
        guard on, mainFrame, let url, let secure = upgrade(url, allowed: allowed), let host = name(url) else { return .allow }
        if let at = sent[host], now.timeIntervalSince(at) < horizon { return .stop(url) }
        return .upgrade(secure)
    }

    /// After an upgrade Opal made failed: the http address to ask about,
    /// for a timeout, cannot connect, secure connection failed or connection
    /// lost only. A certificate that can't be trusted is the Untrusted
    /// page's question, and a name nobody knows would fail over http too.
    nonisolated static func offer(after code: Int, url: URL, sent: [String: Date], allowed: Set<String>,
                                  now: Date, horizon: TimeInterval = 30) -> URL? {
        guard noAnswer.contains(code), url.scheme?.lowercased() == "https", let host = name(url),
              let at = sent[host], now.timeIntervalSince(at) < horizon, !allowed.contains(host),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "http"
        if parts.port == 443 { parts.port = nil }
        return parts.url
    }

    /// The failures that mean nothing took https there.
    private static let noAnswer: Set<Int> = [
        NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed, NSURLErrorNetworkConnectionLost,
    ]

    /// A site as it is remembered and matched: its host in lower case,
    /// an IPv6 address without its brackets, no dot after the last label.
    /// The exact host: an exception for example.com is not one for a site
    /// under it.
    nonisolated static func name(_ url: URL) -> String? {
        guard let host = url.host, !host.isEmpty else { return nil }
        return name(host)
    }

    nonisolated static func name(_ host: String) -> String {
        var name = host.lowercased()
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        if name.hasSuffix("."), name.count > 1 { name.removeLast() }
        return name
    }

    /// This Mac and its network, where https is not to be expected
    /// (Address.isLocal), unless a test world stands a loopback server in
    /// for a site (`standIn`).
    nonisolated private static func local(_ host: String, port: Int?) -> Bool {
        guard Address.isLocal(host.contains(":") ? "[\(host)]" : host) else { return false }
        return !standsIn(host, port: port)
    }

    // MARK: - a test world's sites

    /// Loopback servers that stand in for sites, "127.0.0.1:8123": a test
    /// world's only (Store.testing), where no real site may be loaded and
    /// every server is local. A person's Opal has none, so nothing on this
    /// Mac or its network is ever upgraded.
    private static let standInLock = NSLock()
    nonisolated(unsafe) private static var standIns: Set<String> = []

    nonisolated static func standIn(_ authority: String, _ stands: Bool = true) {
        guard Store.testing else { return }
        standInLock.lock()
        defer { standInLock.unlock() }
        if stands { standIns.insert(authority.lowercased()) } else { standIns.remove(authority.lowercased()) }
    }

    nonisolated private static func standsIn(_ host: String, port: Int?) -> Bool {
        guard let port else { return false }
        standInLock.lock()
        defer { standInLock.unlock() }
        return standIns.contains("\(host):\(port)")
    }

    // MARK: - the sites opened anyway

    /// A private window's, by the id its store was given
    /// (HTTPSOnlyLoad.profile): in memory, gone with the window.
    @MainActor private static var memory: [UUID: Set<String>] = [:]

    @MainActor private static var kept: [String: [String]] {
        get { Store.settings.dictionary(forKey: allowedKey) as? [String: [String]] ?? [:] }
        set {
            let held = newValue.filter { !$0.value.isEmpty }
            if held.isEmpty { Store.settings.removeObject(forKey: allowedKey) } else { Store.settings.set(held, forKey: allowedKey) }
        }
    }

    /// The sites opened anyway, one list per profile; a private window's
    /// are kept in memory.
    @MainActor static func allowed(in profile: UUID, persistent: Bool) -> Set<String> {
        persistent ? Set(kept[profile.uuidString] ?? []) : memory[profile] ?? []
    }

    /// Only "Open Anyway" on the cover calls this: nothing but a person
    /// saying so opens a site in the clear.
    @MainActor static func allow(_ host: String, in profile: UUID, persistent: Bool) {
        let host = name(host)
        guard !host.isEmpty else { return }
        guard persistent else { memory[profile, default: []].insert(host); return }
        var all = kept
        guard all[profile.uuidString]?.contains(host) != true else { return }
        all[profile.uuidString, default: []].append(host)
        kept = all
    }

    /// One site in one profile asks again.
    @MainActor static func forget(_ host: String, in profile: UUID) {
        let host = name(host)
        memory[profile]?.remove(host)
        var all = kept
        guard let list = all[profile.uuidString], list.contains(host) else { return }
        all[profile.uuidString] = list.filter { $0 != host }
        kept = all
    }

    /// Every site asks again, in every profile and every private window.
    @MainActor static func forgetAll() {
        memory = [:]
        kept = [:]
    }

    /// What is kept, for Settings: each profile's sites by name, the
    /// profiles in a steady order. A private window's are not listed.
    @MainActor static func sites() -> [(profile: UUID, host: String)] {
        kept.sorted { $0.key < $1.key }.flatMap { entry -> [(profile: UUID, host: String)] in
            guard let profile = UUID(uuidString: entry.key) else { return [] }
            return entry.value.sorted().map { (profile: profile, host: $0) }
        }
    }

    /// A private window gone: what it opened anyway goes with it
    /// (HTTPSOnly.profile(of:) says which are still open).
    @MainActor static func keepPrivate(only live: Set<UUID>) {
        memory = memory.filter { live.contains($0.key) }
    }

    /// A profile erased: its exceptions go.
    @MainActor static func forget(profile: UUID) {
        memory[profile] = nil
        var all = kept
        guard all.removeValue(forKey: profile.uuidString) != nil else { return }
        kept = all
    }
}
