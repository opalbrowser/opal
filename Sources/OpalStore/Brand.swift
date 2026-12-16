import Foundation

/// Opal's own name, where code needs it as a value rather than as words in
/// a sentence. Opal is a fork (FORK.md) renamed by script; this is the one
/// place the names that script can't derive are written down.
public enum Brand {
    /// The app as people see it: the window, the menu bar, About.
    public static let name = "Opal"
    /// One word, where a sentence wants one.
    public static let short = "Opal"
    /// What the app keeps its folder and keychain items under (Store.name).
    public static let dataName = "Opal"
    /// The bundle id every build carries (build.sh). Never one ending in
    /// ".dev": Store.development would take that as leave to open the
    /// control socket to any caller.
    public static let bundleID = "app.opal.browser"
    /// Upstream's own places on the web and the things that need its servers:
    /// the manual, the changelog, the community chat, invitations, Wrapped,
    /// mail to its makers. They are not Opal's to send people to, so their
    /// menu items, commands and settings rows are left out.
    public static let upstreamLinks = false
    /// Upstream's own servers, which this fork has none of: Sync's, the
    /// AI Assistants host, the Web Push relay, the Store and shared Boosts,
    /// mail read receipts. What would reach them is hidden or stays off, so
    /// nothing dials a host that isn't there, at launch or after a wake
    /// (roadmap E5). iCloud sync comes back as Sync's own (F10).
    public static let upstreamServices = false
}
