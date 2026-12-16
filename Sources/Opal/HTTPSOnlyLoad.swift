import AppKit
import SwiftUI
import WebKit

// HTTPS only at work: where a tab's page load meets the rules
// (HTTPSOnly.swift), and the cover drawn in the page's place when a site
// has no secure connection.
//
// A main-frame request Opal's own policy allowed is asked about once more
// (WebKitPageEvents.decidePolicyFor, beside Shield's skip). Sent to https,
// the request is dropped and the https address loaded in its place, while
// one quiet look asks whether TLS is spoken there at all (LocalHTTPS.look,
// five seconds). A load still waiting when the look heard no, or heard
// nothing and found the site's http port open, is stopped and the cover
// stands. A site sent to https that comes back on http, and an upgraded
// load nothing took, stand under the cover too. Nothing here opens a page
// over http: only Open Anyway does, for that site in that profile.

extension HTTPSOnly {
    /// A page stopped before it opened in the clear: the site, and the
    /// http address asked for.
    struct Insecure: Equatable {
        let host: String
        let url: URL
    }

    /// One page's upgrades: when each host was last sent to https, and the
    /// upgrade under way.
    struct Trail {
        var sent: [String: Date] = [:]
        /// The hosts of those that showed a certificate when looked at:
        /// TLS is spoken there, whatever becomes of the page.
        var spoken: Set<String> = []
        /// The https address loading in an http one's place, and that one.
        var secure: URL?
        var asked: URL?
        /// Which upgrade this is, counted: the look of one that was
        /// stopped never answers for the next to the same address.
        var turn = 0

        mutating func settle() {
            secure = nil
            asked = nil
        }
    }

    /// How long the look for TLS waits before the site is taken to have none.
    static let patience: TimeInterval = 5

    /// Whose list a page's exceptions are in: its sign-in's, the first
    /// profile's for the store every space without its own shares, and one
    /// of its own for a private window's store, which is never written down.
    @MainActor static func profile(of store: WKWebsiteDataStore) -> (id: UUID, persistent: Bool) {
        guard store.isPersistent else {
            if let known = privateIDs.object(forKey: store) { return (known as UUID, false) }
            // A private window that has gone takes what it opened anyway with it.
            keepPrivate(only: privateProfiles)
            let made = UUID()
            privateIDs.setObject(made as NSUUID, forKey: store)
            return (made, false)
        }
        guard let id = store.identifier, id != Store.websites.identifier else { return (Space.firstID, true) }
        return (id, true)
    }

    /// Private stores by the id their exceptions are kept under, held
    /// weakly: the id goes with the store.
    @MainActor private static let privateIDs = NSMapTable<WKWebsiteDataStore, NSUUID>.weakToStrongObjects()

    /// The private stores still open, for dropping what the closed ones
    /// opened anyway.
    @MainActor static var privateProfiles: Set<UUID> {
        Set((privateIDs.objectEnumerator()?.allObjects ?? []).compactMap { $0 as? UUID })
    }

    /// A site's data cleared (Site Controls, Forget This Site): the site
    /// and every host under it ask again in that profile, as a site's data
    /// is named ("example.com" holds its subdomains).
    @MainActor static func forget(site: String, in store: WKWebsiteDataStore) {
        let profile = profile(of: store)
        let site = name(site)
        for host in allowed(in: profile.id, persistent: profile.persistent) where host == site || host.hasSuffix("." + site) {
            forget(host, in: profile.id)
        }
    }

    /// "Open Anyway": the site remembered for the tab's profile (a private
    /// window's until it closes), and the http address loaded as asked.
    /// Nothing else opens a site in the clear.
    @MainActor static func openAnyway(_ insecure: Insecure, in tab: Tab) {
        let profile = profile(of: tab.pageStore)
        allow(insecure.host, in: profile.id, persistent: profile.persistent)
        tab.insecure = nil
        tab.go(to: insecure.url)
    }

    /// The bench's `https-only` (a test world's only): the switch, a
    /// loopback server taken for a site, the cover in a tab and its two
    /// buttons, and the sites opened anyway.
    @MainActor static func bench(_ request: [String: Any], tab: Tab?, browser: Browser) -> [String: Any] {
        if let on = request["on"] as? Bool { browser.prefs.httpsOnly = on }
        if let authority = request["stand"] as? String { standIn(authority) }
        if let host = request["forget"] as? String, let profile = (request["profile"] as? String).flatMap(UUID.init(uuidString:)) {
            forget(host, in: profile)
        }
        if request["forgetAll"] as? Bool == true { forgetAll() }
        // Settings' list opened as Show opens it, and Forget All… asked as
        // its button asks.
        if let shows = request["list"] as? Bool { NotificationCenter.default.post(name: HTTPSOnlySettings.benchShows, object: shows) }
        if request["askForgetAll"] as? Bool == true { HTTPSOnlySettings.askForgetAll() }
        if let tab, let shown = tab.insecure {
            switch request["act"] as? String {
            case "back": tab.backFromInsecure()
            case "anyway": browser.openAnyway(shown, in: tab)
            default: break
            }
        }
        // What stands after the press.
        let shown = tab?.insecure
        return ["on": on, "insecure": shown?.host ?? "", "url": shown?.url.absoluteString ?? "",
                "sites": sites().map { ["profile": $0.profile.uuidString, "host": $0.host] }]
    }
}

extension Tab {
    /// Opal's own load of an http address (typed, a bookmark, a link from
    /// another app, Open Anyway) is asked afresh: the site having been sent
    /// to https a moment ago says nothing about this ask. WebKit's action
    /// can't tell such a load from a page's script, so `go(to:)` says it.
    func asksAfresh(_ url: URL) {
        guard url.scheme?.lowercased() == "http", let host = HTTPSOnly.name(url) else { return }
        builtPage?.webKit?.navigationEvents.secured.sent[host] = nil
    }

    /// "Go Back" on the cover. The site never loaded, so the page you were
    /// on is still the one shown: the cover goes and that page stays, its
    /// address and title again. A tab that shows no page but has pages
    /// behind it goes back to them (as UntrustedPage.back): a tab with
    /// history is never closed by Go Back. One that never showed a page
    /// (opened for this address) has nothing to go back to and closes, to
    /// the tab it came from when a link opened it (as backFromFlagged).
    func backFromInsecure() {
        guard insecure != nil else { return }
        insecure = nil
        if settleOnShown() { return }
        if hasBackHistory || builtPage?.canGoBack == true { back(); return }
        if onBackAtStart?(self) == true { return }
        onCloseUnshown?(self)
    }
}

extension WebKitPageEvents {
    /// A main-frame request that was allowed: nil to let it load as asked,
    /// or what to do in its place once it has been dropped.
    func secure(_ action: WKNavigationAction, in page: PageView) -> (() -> Void)? {
        // Off, nothing is read, kept or changed.
        guard HTTPSOnly.on else { return nil }
        guard let url = action.request.url else { return nil }
        // A step through the tab's own history is left alone, as Opal's
        // other rules that drop a request and load another leave it
        // (Browser.page(_:decide:), `action.kind != .backForward`). The person
        // already opened that page over http in this tab, and a load in its
        // place would be a new entry: the pages behind it out of Back's
        // reach. A tab given its history back (woken from sleep, the last
        // session's) loads its page as such a step too.
        if action.navigationType == .backForward {
            if url != secured.secure { secured.settle() }
            return nil
        }
        let profile = HTTPSOnly.profile(of: page.configuration.websiteDataStore)
        let allowed = HTTPSOnly.allowed(in: profile.id, persistent: profile.persistent)
        // A person's own step asks afresh, as Opal's own load does: a click,
        // and Reload, which is never the site coming back on http.
        if Self.byPerson(action) || action.navigationType == .reload, let host = HTTPSOnly.name(url) { secured.sent[host] = nil }
        let now = Date()
        switch HTTPSOnly.decide(url: url, mainFrame: true, on: true, allowed: allowed, sent: secured.sent, now: now) {
        case .allow:
            // The tab went somewhere else: the upgrade under way is over.
            if url != secured.secure { secured.settle() }
            return nil
        case .stop(let asked):
            return { [weak self, weak page] in
                guard let self, let page else { return }
                self.stand(page, at: asked)
            }
        case .upgrade(let secure):
            // What a form sends can't be sent again over https from here,
            // and is never sent in the clear unasked.
            guard (action.request.httpMethod ?? "GET").uppercased() == "GET", let host = HTTPSOnly.name(url) else {
                return { [weak self, weak page] in
                    guard let self, let page else { return }
                    self.stand(page, at: url)
                }
            }
            secured.sent[host] = now
            secured.spoken.remove(host)
            secured.secure = secure
            secured.asked = url
            secured.turn &+= 1
            return { [weak self, weak page] in
                guard let self, let page else { return }
                page.load(URLRequest(url: secure))
                // An extension's proxy (a VPN's) carries every address its
                // pages ask for (ExtensionProxy). The look is a connection
                // of Opal's own and would go straight to the site, around
                // it: so there is none, and the page's own load, through
                // the proxy, decides (Browser.standAfterFailure).
                guard ExtensionProxy.applied.isEmpty else { return }
                let began = Date(), turn = self.secured.turn
                Task { @MainActor [weak self, weak page] in
                    let found = await LocalHTTPS.look(secure, within: HTTPSOnly.patience)
                    if found == .tls {
                        self?.secured.spoken.insert(host)
                        return
                    }
                    // Nothing spoke TLS there. A refusal ends the page's
                    // own load too, and its failure decides (Browser
                    // .standAfterFailure): only a load still waiting when
                    // the look's time is up is stopped here.
                    let left = HTTPSOnly.patience - Date().timeIntervalSince(began)
                    if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                    guard let self, let page, self.waits(page, for: secure, turn: turn) else { return }
                    // A look that only ran out of time has not heard that
                    // there is no TLS: a host that is down or filtered is
                    // as silent. One knock on the http port asked for
                    // tells them apart, nothing sent: open, the site is
                    // there and has no secure connection. Shut or silent,
                    // nothing is known of it, and the page's own load
                    // says what became of it.
                    if found == .silent {
                        guard ExtensionProxy.applied.isEmpty, let name = url.host,
                              await LocalHTTPS.listens(name, port: url.port ?? 80),
                              self.waits(page, for: secure, turn: turn) else { return }
                    }
                    self.stand(page, at: url)
                }
            }
        }
    }

    /// That upgrade's own load, still on its way, in a tab asking nothing
    /// else. A page that came is the answer whatever the look said; a load
    /// the person stopped is over; and a certificate this Mac doesn't
    /// trust is the Untrusted page's question, which the cover never
    /// stands over.
    private func waits(_ page: PageView, for secure: URL, turn: Int) -> Bool {
        guard secured.turn == turn, secured.secure == secure, page.isLoading,
              page.backForwardList.currentItem?.url != secure else { return false }
        return (listener as? Browser)?.tab(owning: page)?.untrusted == nil
    }

    /// The load stopped where it is and the cover in its place.
    private func stand(_ page: PageView, at asked: URL) {
        secured.settle()
        page.stopLoading()
        guard let host = HTTPSOnly.name(asked) else { return }
        (listener as? Browser)?.stand(page, at: HTTPSOnly.Insecure(host: host, url: asked))
    }
}

extension Browser {
    /// The cover over a tab's page: the site has no secure connection.
    func stand(_ page: any PageHandle, at insecure: HTTPSOnly.Insecure) {
        guard let tab = tab(owning: page) else { return }
        show(insecure, in: tab)
    }

    /// The tab says the address asked for, as it does under the flagged
    /// page: the load that was stopped took the page's own address back.
    private func show(_ insecure: HTTPSOnly.Insecure, in tab: Tab) {
        tab.releaseNavigation()
        tab.insecure = insecure
        tab.setAddressOptimistically(insecure.url)
    }

    /// An upgrade Opal made that nothing took: the cover, where the
    /// failure's page would have said the site can't be reached. A
    /// certificate this Mac can't trust is never one of these
    /// (HTTPSOnly.offer): the Untrusted page asks about that.
    func standAfterFailure(_ tab: Tab, on page: any PageHandle, _ error: NSError) -> Bool {
        guard HTTPSOnly.on, error.domain == NSURLErrorDomain, let events = page.webKit?.navigationEvents,
              let failed = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL else { return false }
        // The upgrade's own load is over, whatever ended it.
        let asked = events.secured.secure == failed ? events.secured.asked : nil
        if events.secured.secure == failed { events.secured.settle() }
        let profile = HTTPSOnly.profile(of: tab.pageStore)
        guard let http = HTTPSOnly.offer(after: error.code, url: failed, sent: events.secured.sent,
                                         allowed: HTTPSOnly.allowed(in: profile.id, persistent: profile.persistent),
                                         now: Date()),
              let host = HTTPSOnly.name(http),
              // A site that showed a certificate speaks TLS: its page not
              // coming is a failure like any other, never a reason for http.
              !events.secured.spoken.contains(host) else { return false }
        show(HTTPSOnly.Insecure(host: host, url: asked ?? http), in: tab)
        return true
    }

    /// "Open Anyway" on the cover: the site remembered for this tab's
    /// profile (a private window's until it closes), and the http address
    /// loaded as it was asked for.
    func openAnyway(_ insecure: HTTPSOnly.Insecure, in tab: Tab) {
        HTTPSOnly.openAnyway(insecure, in: tab)
    }
}

/// A site with no secure connection, in place of the site (frame D of the
/// 0.19.0 picture): what it means in words, Go Back as the one dark
/// button, and Open Anyway beside it.
struct InsecurePage: View {
    @ObservedObject var tab: Tab
    let insecure: HTTPSOnly.Insecure

    var body: some View {
        VStack(spacing: 10) {
            Symbol("lock.open", size: 30)
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text("\(insecure.host) has no secure connection")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("It can only be opened over HTTP. Others on your network can read and change what you see and send there.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: 380)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Go Back") { tab.backFromInsecure() }
                    .buttonStyle(.opal(.primary, .regular))
                Button("Open Anyway") { HTTPSOnly.openAnyway(insecure, in: tab) }
                    .buttonStyle(.opal(.secondary, .regular))
            }
            .padding(.top, 8)
            // A private window's are forgotten with it, so it says nothing.
            if !tab.shy {
                Text("Open Anyway remembers the site for this profile.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
    }
}
