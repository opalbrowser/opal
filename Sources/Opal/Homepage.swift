import Foundation

// A homepage for new windows (Settings › General).
//
// A window that opens with no tab in front starts in the field, asking
// where to go. With a homepage set it opens that page instead: the first
// window at launch, a window a launch brings back, ⌘N's and the Dock's
// New Window. Never a private window, never ⌘T, never a switch of space,
// and never a window made to take a link or a tab dragged out, which
// already has its page (BrowserWindows.homepage).
//
// Only a web address is one: http or https, with a host. Whatever else is
// in the key, typed, synced or written by hand, reads as none.
enum Homepage {
    static let key = "homepage"

    /// What was typed, read as the address field reads it (Address), if
    /// it is a web address: "example.com" is https://example.com.
    nonisolated static func url(_ typed: String) -> URL? {
        guard let url = Address.url(from: typed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// What Settings' line saves of what was typed: the address as it
    /// will open, nothing for an empty line, and nil, no change, for
    /// anything else.
    nonisolated static func kept(_ typed: String) -> String? {
        if typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        return url(typed)?.absoluteString
    }

    nonisolated static func saved(in store: UserDefaults) -> URL? {
        store.string(forKey: key).flatMap(url)
    }

    static var saved: URL? { saved(in: Store.settings) }
}

// Beside a link from another app (0.16.1). A launch a link made opens the
// link alone: the first window starts on the field, where the link lands
// (Browser.beginInFront). The window can also be up, its homepage in
// front, before the link that launched the app reaches it: the link then
// takes the homepage's place, unless somebody has used it (Browser.land).
// Only a link bound for a tab in the window: one that opens in its small
// window leaves the main window its homepage.
extension Homepage {
    /// How a window a launch made stands beside a link from another app.
    struct AtLaunch {
        /// A link is waiting for a tab in this window, so it opens no
        /// homepage. Nil asks Links, for the first window.
        var linkWaiting: Bool?
        /// How long after the window comes up a link can still take its
        /// homepage's place.
        var patience: TimeInterval = Homepage.patience
    }

    /// True when a link from another app is waiting for a tab in the
    /// window, so the first window does not open the homepage. A link
    /// that went to its small window never waits for one.
    nonisolated static func yields(linksWaiting: Int) -> Bool {
        linksWaiting > 0
    }

    /// How long after a window comes up a link can still take its
    /// homepage's place: long enough for the link that launched the app to
    /// reach the window, and no longer. A homepage that has stood a while
    /// is the person's, read or not.
    static let patience: TimeInterval = 3
}

extension Browser {
    /// The tab the homepage opened as a launch brought this window up,
    /// while it is in front and nobody has used it: gone nowhere in it
    /// (launchHomepage is let go by a place gone to by hand; a link
    /// followed in the page leaves a way back), typed nothing in it that
    /// is not yet sent, and not scrolled it.
    var unusedLaunchHomepage: Tab? {
        guard let id = launchHomepage, id == activeID, let tab = tabs.first(where: { $0.id == id }),
              !tab.hasBackHistory, !tab.floating, !tab.draft, tab.lastY == 0 else { return nil }
        return tab
    }

    /// A link from another app lands in this window (Links.take): in a tab
    /// of its own, in front, as ever (arrive). The homepage this window
    /// opened as it came up, if nobody has used it, closes behind it, so a
    /// launch for a link shows the link alone.
    func land(_ url: URL) {
        let spare = unusedLaunchHomepage
        launchHomepage = nil
        arrive(url)
        if let spare, active !== spare, tabs.contains(where: { $0 === spare }) { close(spare) }
    }
}
