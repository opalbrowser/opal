import Foundation

/// Every answer a site was given and Opal kept: the camera, the microphone,
/// where you are, notifications, what a Chromium page asks beyond those,
/// windows, automatic downloads and the local network. One walk of the
/// settings reads them all, for Settings' list, a site to a line, and for
/// what Chromium is told (ChromiumPermissions.wanted). Site Controls' This
/// Site rows show one site's, in the same words.
///
/// Only what was saved: a no kept until Opal quits (LocalNetwork, a site's
/// first unasked file) and a yes for the visit are no settings, and are
/// neither listed nor forgotten here.
@MainActor
enum SiteAnswers {
    /// What an answer is for.
    enum Kind: Hashable {
        case capture(PageCapture), location, notifications, permission(SitePermission)
        case localNetwork(LocalNetwork.Kind), windows, downloads

        /// What Site Controls and Settings call it.
        var title: String {
            switch self {
            case .capture(.camera): return "Camera"
            case .capture(.microphone): return "Microphone"
            case .capture(.cameraAndMicrophone): return "Camera and microphone"
            case .location: return "Location"
            case .notifications: return "Notifications"
            case .permission(let kind): return kind.title
            case .localNetwork(.loopback): return "Apps on this Mac"
            case .localNetwork(.local): return "Devices on your network"
            case .windows: return "Windows"
            case .downloads: return "Automatic downloads"
            }
        }

        /// Where it stands among a site's answers, as Site Controls lists them.
        fileprivate var place: Int {
            switch self {
            case .capture(let type): return type.rawValue
            case .location: return 3
            case .notifications: return 4
            case .permission(let kind): return 5 + (SitePermission.allCases.firstIndex(of: kind) ?? 0)
            case .localNetwork(.loopback): return 100
            case .localNetwork(.local): return 101
            case .windows: return 102
            case .downloads: return 103
            }
        }
    }

    /// One answer as the settings hold it.
    struct Saved: Equatable {
        /// The key it is under; the list's, for windows and the local network.
        let key: String
        /// The site as that key or list spells it: an origin, a bare host
        /// from before the scheme and the port counted, or a site's name.
        let name: String
        /// The site by Browser.origin's spelling: a bare host and a site's
        /// name read as https's on its usual port.
        let origin: String
        let kind: Kind
        let yes: Bool
    }

    /// True for a key one of these families keeps a site's answer under,
    /// whether or not it reads as one. "capture.style" is the screenshot's
    /// look, and nobody's answer.
    nonisolated static func keeps(_ key: String) -> Bool {
        // "open." with a site and a scheme: links always opened in their
        // app, ticked on the app's card (Asks.swift). Not listed, and reset.
        if key.hasPrefix("capture.") || key.hasPrefix("open.") { return key.contains("|") }
        return ["location.", "notifications.", "permission.", SiteDownloads.manyPrefix].contains { key.hasPrefix($0) }
    }

    /// Every answer in `settings`, in no order.
    static func saved(_ settings: [String: Any]) -> [Saved] {
        var out: [Saved] = []
        // Said before the scheme and the port counted: https's.
        let origin = { (name: String) in name.contains("://") ? name : Browser.origin(scheme: "https", host: name, port: 443) }
        for (key, value) in settings {
            guard let yes = value as? Bool else {
                if key == WindowGate.key, let sites = value as? [String] {
                    for site in sites { out.append(Saved(key: key, name: site, origin: origin(site), kind: .windows, yes: true)) }
                }
                if key == LocalNetwork.settingsKey, let rows = value as? [String] {
                    for row in rows {
                        let parts = row.split(separator: "|", maxSplits: 1).map(String.init)
                        guard parts.count == 2 else { continue }
                        out.append(Saved(key: key, name: parts[0], origin: parts[0],
                                         kind: .localNetwork(parts[1] == "loopback" ? .loopback : .local), yes: true))
                    }
                }
                continue
            }
            if key.hasPrefix("notifications.") {
                let name = String(key.dropFirst("notifications.".count))
                guard let site = SiteNotices.origin(webKit: name) else { continue }
                out.append(Saved(key: key, name: name, origin: site, kind: .notifications, yes: yes))
            } else if key.hasPrefix("capture.") {
                let rest = String(key.dropFirst("capture.".count))
                let parts = rest.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, let raw = Int(parts[1]), let type = PageCapture(rawValue: raw) else { continue }
                out.append(Saved(key: key, name: parts[0], origin: origin(parts[0]), kind: .capture(type), yes: yes))
            } else if key.hasPrefix("location.") {
                let name = String(key.dropFirst("location.".count))
                out.append(Saved(key: key, name: name, origin: origin(name), kind: .location, yes: yes))
            } else if key.hasPrefix("permission.") {
                for kind in SitePermission.allCases where kind.remembered && key.hasPrefix("permission.\(kind.rawValue).") {
                    let name = String(key.dropFirst("permission.\(kind.rawValue).".count))
                    out.append(Saved(key: key, name: name, origin: name, kind: .permission(kind), yes: yes))
                }
            } else if key.hasPrefix(SiteDownloads.manyPrefix) {
                // Said for the site, whatever origin of it asked.
                let site = String(key.dropFirst(SiteDownloads.manyPrefix.count))
                out.append(Saved(key: key, name: site, origin: origin(site), kind: .downloads, yes: yes))
            }
        }
        return out
    }

    // MARK: - listed

    struct Answer: Equatable {
        /// As shown: "Camera", "Location", "Windows".
        let kind: String
        let allowed: Bool
    }

    struct Site: Identifiable, Equatable {
        let id: String
        /// By Browser.origin's spelling: scheme, host and port.
        let origin: String
        let answers: [Answer]

        /// The site as a row names it: its host when it is https on the
        /// usual port, as nearly every site is, else its origin as WebKit
        /// writes one, so two servers on one name are told apart.
        var shown: String {
            guard origin.hasPrefix("https://"), origin.hasSuffix(":443"), let host = URL(string: origin)?.host() else {
                return SiteNotices.webKitOrigin(origin)
            }
            return IDN.shown(host)
        }

        /// "Camera: Allowed · Location: Blocked".
        var line: String {
            answers.map { "\($0.kind): \($0.allowed ? "Allowed" : "Blocked")" }.joined(separator: " · ")
        }
    }

    /// Every site with a saved answer, by origin, each one's answers in
    /// Site Controls' order.
    static func sites(in settings: UserDefaults = Store.settings) -> [Site] {
        var found: [String: [Kind: Saved]] = [:]
        for answer in saved(settings.dictionaryRepresentation()) {
            // Said under the bare host and under its origin both: the
            // origin's is the one read (Browser.remembered).
            guard answer.name == answer.origin || found[answer.origin]?[answer.kind] == nil else { continue }
            found[answer.origin, default: [:]][answer.kind] = answer
        }
        return found.map { origin, answers in
            Site(id: origin, origin: origin,
                 answers: answers.values.sorted { $0.kind.place < $1.kind.place }.map { Answer(kind: $0.kind.title, allowed: $0.yes) })
        }.sorted { $0.origin < $1.origin }
    }

    // MARK: - forgotten

    /// Everything the site was told, let go: it asks again. A camera or a
    /// microphone it is using on a saved yes stops, in every window.
    static func forget(_ site: Site, browser: Browser) {
        forget(saved(Store.settings.dictionaryRepresentation()).filter { $0.origin == site.origin }, browser: browser)
    }

    /// Every site's, and any key of these families that reads as nobody's
    /// answer, spelled some older way or brought by sync: nothing is left
    /// to come back from another Mac.
    static func forgetAll(browser: Browser) {
        forget(saved(Store.settings.dictionaryRepresentation()), browser: browser)
        for key in Store.settings.dictionaryRepresentation().keys where keeps(key) {
            Store.settings.removeObject(forKey: key)
        }
        // What was said only until Opal quits: every site asks again now.
        LocalNetwork.forgetRefused()
        SiteDownloads.forgetSaid()
    }

    /// Each by its own key or its list's own entry, never by how a key
    /// begins: example.com's are not example.com.evil.test's.
    private static func forget(_ answers: [Saved], browser: Browser) {
        var live = Set<String>()
        for answer in answers {
            switch answer.kind {
            case .capture:
                Store.settings.removeObject(forKey: answer.key)
                live.insert(answer.origin)
            case .location, .permission: Store.settings.removeObject(forKey: answer.key)
            // Told to WebKit too, and its push let go.
            case .notifications: SiteNotices.forget(answer.name)
            case .localNetwork(let kind): LocalNetwork.forget(answer.name, kind)
            case .windows: WindowGate.forget(answer.name)
            case .downloads: SiteDownloads.forgetMany(answer.name)
            }
        }
        guard !live.isEmpty else { return }
        // A stream in use doesn't hear a setting change.
        let windows = BrowserWindows.shared.browsers
        for window in windows.contains(where: { $0 === browser }) ? windows : windows + [browser] {
            for tab in window.everyTab + window.outside where Browser.origin(of: tab.address).map(live.contains) == true {
                tab.forgetCapture()
            }
        }
    }
}
