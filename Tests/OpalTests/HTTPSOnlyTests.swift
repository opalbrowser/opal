import AppKit
import Foundation
import SwiftUI
import Testing
import WebKit
@testable import Opal

/// HTTPS only (Settings › Privacy): what is sent to https, what is left on
/// http, and when Opal stops and asks. The rules are Vane's
/// (HTTPSOnly.swift, MIT, Copyright (c) 2026 Nuh Naci Kusculu), the cases
/// of its check() restated; the cover, the look and the list are Opal's.
@MainActor private final class HistoryWatch: NSObject, WKNavigationDelegate {
    var kinds: [WKNavigationType] = []

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.targetFrame?.isMainFrame == true { kinds.append(action.navigationType) }
        return .allow
    }
}

/// A port on this Mac that takes no connection and refuses none, as a host
/// that is down or filtered: its one place in line is kept taken, and macOS
/// drops every knock after it unanswered.
private final class Silence {
    let port: Int
    private let listener: Int32
    private let holder: Int32

    init() throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0), holder = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) }
        }
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &size) }
        }
        self.listener = listener
        self.holder = holder
        port = Int(UInt16(bigEndian: address.sin_port))
        guard listener >= 0, holder >= 0, bound == 0, named == 0, listen(listener, 1) == 0 else { throw URLError(.cannotConnectToHost) }
        let held = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(holder, $0, size) }
        }
        guard held == 0 else { throw URLError(.cannotConnectToHost) }
    }

    func stop() {
        close(holder)
        close(listener)
    }
}

@Suite(.serialized, .spacesListAlone) @MainActor
struct HTTPSOnlyTests {
    private static let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func u(_ text: String) -> URL { URL(string: text)! }

    private func up(_ text: String, allowed: Set<String> = []) -> String? {
        HTTPSOnly.upgrade(u(text), allowed: allowed)?.absoluteString
    }

    private func decide(_ text: String, mainFrame: Bool = true, on: Bool = true, allowed: Set<String> = [],
                        sent: [String: Date] = [:], after seconds: TimeInterval = 0) -> HTTPSOnly.Decision {
        HTTPSOnly.decide(url: u(text), mainFrame: mainFrame, on: on, allowed: allowed, sent: sent,
                         now: Self.t0.addingTimeInterval(seconds))
    }

    private func offer(_ code: Int, _ text: String = "https://dead.example/x", allowed: Set<String> = [],
                       sent: [String: Date]? = nil, after seconds: TimeInterval = 1) -> String? {
        HTTPSOnly.offer(after: code, url: u(text), sent: sent ?? ["dead.example": Self.t0], allowed: allowed,
                        now: Self.t0.addingTimeInterval(seconds))?.absoluteString
    }

    // MARK: - the rules

    @Test func httpIsSentToHTTPS() {
        #expect(up("http://example.com/a?b=1#c") == "https://example.com/a?b=1#c")
        #expect(up("http://example.com") == "https://example.com")
        // A port that is not http's own is kept.
        #expect(up("http://example.com:8080/x") == "https://example.com:8080/x")
        // The name, the password and the query survive the rewrite.
        #expect(up("http://a:b@example.com/p?q=1%20a") == "https://a:b@example.com/p?q=1%20a")
        #expect(up("HTTP://Example.com") == "https://Example.com")
        // A public address written as numbers, and names that only look local.
        #expect(up("http://93.184.216.34/") == "https://93.184.216.34/")
        #expect(up("http://mylocal.com") == "https://mylocal.com")
        #expect(up("http://172.15.0.1") == "https://172.15.0.1")
        #expect(up("http://172.32.0.1") == "https://172.32.0.1")
        #expect(decide("http://example.com/") == .upgrade(u("https://example.com/")))
    }

    @Test func anExplicitPort80IsDropped() {
        // Carried over, :80 would point https at the port that speaks plain http.
        #expect(up("http://example.com:80/x") == "https://example.com/x")
        #expect(decide("http://example.com:80/x") == .upgrade(u("https://example.com/x")))
    }

    @Test func localAddressesAreLeftOnHTTP() {
        let local = [
            "http://localhost/", "http://localhost:3000/x", "http://api.localhost/x", "http://localhost./",
            "http://127.0.0.1/", "http://127.0.0.1:8080", "http://127.13.0.9",
            "http://10.0.0.5", "http://172.16.4.1", "http://172.31.255.254", "http://192.168.1.1/", "http://169.254.1.1",
            "http://[::1]:8080/x", "http://[fd00::1]/x", "http://[fe80::1]/",
            "http://printer.local/setup", "http://PRINTER.local/",
            // Address.isLocal's own: a machine's bare name, a Tailscale name, a shared address.
            "http://nas:5000/", "http://mac.tail1234.ts.net/", "http://100.64.0.7/",
        ]
        for address in local {
            #expect(up(address) == nil, "\(address) is on this Mac or its network")
            #expect(decide(address) == .allow, "\(address) is on this Mac or its network")
            // Even one Opal just sent to https is never stopped: it was never sent.
            #expect(decide(address, sent: [u(address).host!.lowercased(): Self.t0], after: 1) == .allow)
        }
    }

    @Test func anAllowedSiteIsLeftAlone() {
        let allowed: Set<String> = ["old.example"]
        #expect(up("http://old.example/x", allowed: allowed) == nil)
        #expect(up("http://OLD.example/x", allowed: allowed) == nil)
        // The site itself, never one under it or one that ends the same way.
        #expect(up("http://evil.old.example", allowed: allowed) == "https://evil.old.example")
        #expect(up("http://notold.example", allowed: allowed) == "https://notold.example")
        // Allowed twice running, and never stopped, whatever was sent before.
        #expect(decide("http://old.example/", allowed: allowed) == .allow)
        #expect(decide("http://old.example/", allowed: allowed, sent: ["old.example": Self.t0], after: 0.1) == .allow)
    }

    @Test func framesAndOtherSchemesAreLeftAlone() {
        #expect(decide("http://ads.example/", mainFrame: false) == .allow)
        #expect(decide("https://example.com/") == .allow)
        for address in ["https://example.com", "about:blank", "file:///tmp/x.html", "mailto:ada@example.com",
                        "data:text/html,hi", "http:///nohost", "opal://settings"] {
            #expect(up(address) == nil, "\(address)")
            #expect(decide(address) == .allow, "\(address)")
        }
        #expect(HTTPSOnly.decide(url: nil, mainFrame: true, on: true, allowed: [], sent: [:], now: Self.t0) == .allow)
    }

    @Test func offItDecidesNothing() {
        #expect(decide("http://example.com/", on: false) == .allow)
        // Not even a stop: a site that bounced while it was on loads as it always did.
        #expect(decide("http://loop.example/", on: false, sent: ["loop.example": Self.t0], after: 0.4) == .allow)
        // What would be sent is still answered: the switch is decide's question.
        #expect(up("http://example.com") == "https://example.com")
    }

    /// Review Focus 5: a site that answers https by sending the tab back to
    /// http. Sent again it would bounce for ever.
    @Test func aHostSentToHTTPSAndBackOnHTTPStops() {
        let sent = ["loop.example": Self.t0]
        #expect(decide("http://loop.example/") == .upgrade(u("https://loop.example/")))
        #expect(decide("http://loop.example/", sent: sent, after: 0.4) == .stop(u("http://loop.example/")))
        // Whatever page of it the site sends the tab back to, and however the name is written.
        #expect(decide("http://loop.example/landing", sent: sent, after: 0.6) == .stop(u("http://loop.example/landing")))
        #expect(decide("http://LOOP.example/", sent: sent, after: 0.6) == .stop(u("http://LOOP.example/")))
        // Another site in the same moment is sent as usual.
        #expect(decide("http://fine.example/", sent: sent, after: 0.5) == .upgrade(u("https://fine.example/")))
        // On https the host is where it was sent: nothing to decide.
        #expect(decide("https://loop.example/", sent: sent, after: 0.2) == .allow)
        // Past the horizon the site gets another try.
        #expect(decide("http://loop.example/", sent: sent, after: 31) == .upgrade(u("https://loop.example/")))
        #expect(HTTPSOnly.decide(url: u("http://loop.example/"), mainFrame: true, on: true, allowed: [], sent: sent,
                                 now: Self.t0.addingTimeInterval(11), horizon: 10) == .upgrade(u("https://loop.example/")))
        // A hop through another https host is no loop: only the host that came back on http stops.
        let hop = ["a.example": Self.t0]
        #expect(decide("https://b.example/", sent: hop, after: 0.2) == .allow)
        #expect(decide("http://b.example/", sent: hop, after: 0.3) == .upgrade(u("https://b.example/")))
        #expect(decide("http://b.example/", sent: hop.merging(["b.example": Self.t0.addingTimeInterval(0.3)]) { $1 }, after: 0.4)
                == .stop(u("http://b.example/")))
    }

    @Test func onlyAConnectionFailureOffersHTTP() {
        // Nothing took https there: the address Opal was asked for is the one to ask about.
        #expect(offer(NSURLErrorTimedOut) == "http://dead.example/x")
        #expect(offer(NSURLErrorCannotConnectToHost) == "http://dead.example/x")
        #expect(offer(NSURLErrorSecureConnectionFailed) == "http://dead.example/x")
        #expect(offer(NSURLErrorNetworkConnectionLost) == "http://dead.example/x")
        #expect(offer(NSURLErrorTimedOut, "https://DEAD.example:8443/x?y=1") == "http://DEAD.example:8443/x?y=1")
        // A certificate that can't be trusted is the Untrusted page's question, never plain http.
        for code in [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                     NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
                     NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired] {
            #expect(offer(code) == nil, "certificate failure \(code)")
        }
        // A name nobody knows would not be found over http either.
        #expect(offer(NSURLErrorCannotFindHost) == nil)
        #expect(offer(NSURLErrorDNSLookupFailed) == nil)
        #expect(offer(NSURLErrorNotConnectedToInternet) == nil)
        #expect(offer(NSURLErrorCancelled) == nil)
        // Only for an upgrade Opal made, a moment ago, of a site not opened anyway already.
        #expect(offer(NSURLErrorTimedOut, "https://other.example/") == nil)
        #expect(offer(NSURLErrorTimedOut, sent: [:]) == nil)
        #expect(offer(NSURLErrorTimedOut, "http://dead.example/x") == nil)
        #expect(offer(NSURLErrorTimedOut, after: 31) == nil)
        #expect(offer(NSURLErrorTimedOut, allowed: ["dead.example"]) == nil)
    }

    // MARK: - the sites opened anyway

    /// Review Focus 6: an exception in Work does not open the site in Personal.
    @Test func anExceptionIsOneProfilesOwn() {
        let store = Store.settings
        let was = store.object(forKey: HTTPSOnly.allowedKey)
        defer { HTTPSOnly.forgetAll(); store.set(was, forKey: HTTPSOnly.allowedKey) }
        HTTPSOnly.forgetAll()
        let work = UUID(), personal = UUID(), shy = UUID()
        #expect(HTTPSOnly.allowed(in: work, persistent: true).isEmpty)

        HTTPSOnly.allow("Old.Example", in: work, persistent: true)
        #expect(HTTPSOnly.allowed(in: work, persistent: true) == ["old.example"])
        #expect(HTTPSOnly.allowed(in: personal, persistent: true).isEmpty)
        let atWork = HTTPSOnly.allowed(in: work, persistent: true)
        let atHome = HTTPSOnly.allowed(in: personal, persistent: true)
        #expect(up("http://old.example/x", allowed: atWork) == nil)
        #expect(up("http://old.example/x", allowed: atHome) == "https://old.example/x")
        #expect(decide("http://old.example/", allowed: atHome) == .upgrade(u("https://old.example/")))
        // Kept once, however often it is opened anyway.
        HTTPSOnly.allow("old.example", in: work, persistent: true)
        let mine = HTTPSOnly.sites().filter { $0.profile == work }.map { $0.host }
        #expect(mine == ["old.example"])
        // Kept across a launch: it is in Opal's settings, under its profile.
        let kept = store.dictionary(forKey: HTTPSOnly.allowedKey) as? [String: [String]]
        #expect(kept?[work.uuidString] == ["old.example"])

        // A private window's: in memory, never in the settings or the list.
        HTTPSOnly.allow("private.example", in: shy, persistent: false)
        #expect(HTTPSOnly.allowed(in: shy, persistent: false) == ["private.example"])
        #expect(HTTPSOnly.allowed(in: shy, persistent: true).isEmpty)
        let written = "\(store.dictionary(forKey: HTTPSOnly.allowedKey) ?? [:])"
        #expect(!written.contains("private.example"))
        let listed = HTTPSOnly.sites().map { $0.host }
        #expect(!listed.contains("private.example"))

        // Forgetting one leaves the other profile's alone.
        HTTPSOnly.allow("other.example", in: personal, persistent: true)
        HTTPSOnly.forget("OLD.example", in: work)
        #expect(HTTPSOnly.allowed(in: work, persistent: true).isEmpty)
        #expect(HTTPSOnly.allowed(in: personal, persistent: true) == ["other.example"])
        let left = HTTPSOnly.sites().map { $0.host }
        #expect(left == ["other.example"])

        HTTPSOnly.forgetAll()
        #expect(HTTPSOnly.sites().isEmpty)
        #expect(HTTPSOnly.allowed(in: personal, persistent: true).isEmpty)
        #expect(HTTPSOnly.allowed(in: shy, persistent: false).isEmpty)
        #expect(store.object(forKey: HTTPSOnly.allowedKey) == nil)
    }

    // MARK: - the switch

    @Test func theSwitchFollowsTheOwnerBetweenMacs() {
        #expect(SyncShapes.syncs(HTTPSOnly.key))
        // The sites opened anyway stay on this Mac.
        #expect(!SyncShapes.syncs(HTTPSOnly.allowedKey))
        let store = Store.settings
        let was = store.object(forKey: HTTPSOnly.key)
        defer { store.set(was, forKey: HTTPSOnly.key) }
        store.removeObject(forKey: HTTPSOnly.key)
        let live = Preferences()
        #expect(!live.httpsOnly && !HTTPSOnly.on, "off until turned on")
        // As SyncCenter takes settings in: the store first, then a fresh read.
        store.set(true, forKey: HTTPSOnly.key)
        live.adopt(Preferences())
        #expect(live.httpsOnly && HTTPSOnly.on)
        // Turned off in Settings, it is off for every window's pages.
        live.httpsOnly = false
        #expect(store.object(forKey: HTTPSOnly.key) as? Bool == false && !HTTPSOnly.on)
    }

    // MARK: - the load and the cover
    //
    // Loopback servers stand in for sites (HTTPSOnly.standIn, a test
    // world's only): no real site is loaded. An upgrade keeps the port, so
    // the https address is the same server asked in TLS: the plain one
    // never answers it, the TLS one shows a certificate of its own.

    @MainActor private final class Pages {
        let browser: Browser
        let window: NSWindow
        private let content: NSView
        private var stands: [String] = []
        private var sites: [LocalNetworkFixture] = []
        private var secure: [TLSSiteFixture] = []
        private let wasOn = Store.settings.object(forKey: HTTPSOnly.key)
        private let wasAllowed = Store.settings.object(forKey: HTTPSOnly.allowedKey)

        init(on: Bool = true) {
            _ = NSApplication.shared
            Store.settings.set(on, forKey: HTTPSOnly.key)
            HTTPSOnly.forgetAll()
            browser = Browser(windowID: UUID())
            window = NSWindow(contentRect: NSRect(x: -30000, y: 0, width: 700, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            content = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
            window.contentView = content
            window.orderFront(nil)
        }

        /// A plain http server on this Mac, taken for a site.
        func site(_ paths: String...) throws -> LocalNetworkFixture {
            let site = try LocalNetworkFixture()
            for path in paths { site.route(path, .init("<!doctype html><title>\(path)</title><body>Owned \(path)</body>")) }
            sites.append(site)
            stand(Int(site.port))
            return site
        }

        /// A plain http server on this Mac, left as what it is: local.
        func local(_ pages: [String: String]) throws -> LocalNetworkFixture {
            let site = try LocalNetworkFixture()
            for (path, html) in pages { site.route(path, .init(html)) }
            sites.append(site)
            return site
        }

        /// A server on this Mac that speaks only TLS, with a certificate of
        /// its own, taken for a site. `bounce`: every page sends the tab
        /// back to http on the same host.
        func secureSite(bounce: Bool = false) throws -> TLSSiteFixture {
            let site = try TLSSiteFixture(bounce: bounce)
            secure.append(site)
            stand(site.port)
            return site
        }

        /// A port on this Mac where nothing listens, taken for a site.
        func deadSite() throws -> Int {
            let taken = try LocalNetworkFixture()
            let port = Int(taken.port)
            taken.stop()
            stand(port)
            return port
        }

        func stand(_ port: Int) {
            let authority = "127.0.0.1:\(port)"
            HTTPSOnly.standIn(authority)
            stands.append(authority)
        }

        func open(_ url: URL, shy: Bool = false) -> Opal.Tab {
            let tab = browser.open(url, foreground: true, shy: shy)
            tab.page.frame = NSRect(x: 0, y: 60, width: 700, height: 440)
            tab.page.webKit?.seenOffscreen = true
            content.addSubview(tab.page)
            return tab
        }

        func until(_ seconds: Double = 15, _ ready: () async -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if await ready() { return true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return await ready()
        }

        /// The page at `url` is the one shown, loaded, and says `title`.
        func shows(_ tab: Opal.Tab, _ url: URL, title: String) async -> Bool {
            await until {
                guard tab.page.url == url, !tab.page.isLoading else { return false }
                return (try? await tab.page.run("document.title")) as? String == title
            }
        }

        func trail(_ tab: Opal.Tab) -> HTTPSOnly.Trail? { tab.page.webKit?.navigationEvents.secured }

        func end() {
            for tab in browser.tabs + browser.outside { tab.builtPage?.stopLoading() }
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            window.close(); window.contentView = nil
            sites.forEach { $0.stop() }
            secure.forEach { $0.stop() }
            stands.forEach { HTTPSOnly.standIn($0, false) }
            HTTPSOnly.forgetAll()
            Store.settings.set(wasOn, forKey: HTTPSOnly.key)
            Store.settings.set(wasAllowed, forKey: HTTPSOnly.allowedKey)
            if let id = browser.windowID {
                for space in browser.spaces {
                    let suffix = space.id == Space.firstID ? "" : "-\(space.id.uuidString)"
                    try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString)\(suffix).json"))
                }
            }
        }
    }

    @Test func anHTTPOnlySiteStopsOnTheCover() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page")
        let asked = u(site.root + "/page")
        let began = Date()
        let tab = pages.open(asked)
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        let took = Date().timeIntervalSince(began)
        #expect(tab.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: asked))
        // About five seconds: the look for TLS, no longer (LocalHTTPS.answers).
        #expect(took < 12, "the cover took \(took) s")
        print("HTTPS_ONLY_COVER_SECONDS \(String(format: "%.2f", took))")
        // Nothing was asked for in the clear, and nothing is remembered by stopping.
        #expect(site.requests.isEmpty, "\(site.requests.map(\.path))")
        #expect(site.tcpConnections > 0, "https was never tried")
        #expect(tab.failure == nil && tab.untrusted == nil)
        #expect(tab.address == asked)
        #expect(await pages.until(3) { !tab.page.isLoading })
        #expect(HTTPSOnly.sites().isEmpty)
        // The cover stands until answered.
        try await Task.sleep(for: .milliseconds(400))
        #expect(tab.insecure != nil && site.requests.isEmpty)
    }

    @Test func openAnywayLoadsItAndRemembers() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page", "/next")
        let asked = u(site.root + "/page")
        let tab = pages.open(asked)
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        let insecure = try #require(tab.insecure)
        pages.browser.openAnyway(insecure, in: tab)
        #expect(tab.insecure == nil)
        #expect(await pages.shows(tab, asked, title: "/page"))
        #expect(site.requests.filter { $0.path == "/page" }.count == 1)
        #expect(tab.insecure == nil && tab.failure == nil)
        // Remembered for this tab's profile, on this Mac.
        let profile = HTTPSOnly.profile(of: tab.pageStore)
        #expect(profile.persistent)
        #expect(HTTPSOnly.allowed(in: profile.id, persistent: true) == ["127.0.0.1"])
        let listed = HTTPSOnly.sites().map { "\($0.profile) \($0.host)" }
        #expect(listed == ["\(profile.id) 127.0.0.1"])
        // And another page of the site opens without a word.
        tab.go(to: u(site.root + "/next"))
        #expect(await pages.shows(tab, u(site.root + "/next"), title: "/next"))
        #expect(tab.insecure == nil)
    }

    @Test func aRememberedSiteLoadsWithoutAsking() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page")
        let asked = u(site.root + "/page")
        let store = Spaces.store(for: Spaces.current)
        HTTPSOnly.allow("127.0.0.1", in: HTTPSOnly.profile(of: store).id, persistent: true)
        let tab = pages.open(asked)
        #expect(HTTPSOnly.profile(of: tab.pageStore).id == HTTPSOnly.profile(of: store).id)
        #expect(await pages.shows(tab, asked, title: "/page"))
        #expect(tab.insecure == nil)
        #expect(site.requests.filter { $0.path == "/page" }.count == 1)
        // Never sent to https at all.
        #expect(pages.trail(tab)?.sent.isEmpty == true)
    }

    @Test func aSiteWithHTTPSLoadsUpgradedAndShowsNoCover() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.secureSite()
        let asked = u("http://127.0.0.1:\(site.port)/page"), secure = u("https://127.0.0.1:\(site.port)/page")
        let tab = pages.open(asked, shy: true)
        // The fixture's own certificate, excused for this private tab so the page comes.
        let web = try #require(tab.page.webKit)
        CertificateExceptions.allow(try #require(CertificateException(host: "127.0.0.1", port: site.port, trust: site.trust)), in: web)
        #expect(await pages.shows(tab, secure, title: "TLS fixture"))
        #expect(tab.insecure == nil && tab.untrusted == nil && tab.failure == nil)
        #expect(tab.address == secure)
        // Asked for again a moment later, it is sent again: Opal's own ask is
        // never taken for the site coming back on http.
        let again = u("http://127.0.0.1:\(site.port)/again")
        tab.go(to: again)
        #expect(await pages.shows(tab, u("https://127.0.0.1:\(site.port)/again"), title: "TLS fixture"))
        #expect(tab.insecure == nil)
        // The look for TLS had its answer long since: no cover comes late.
        try await Task.sleep(for: .seconds(HTTPSOnly.patience + 0.6))
        #expect(tab.insecure == nil && tab.page.url == u("https://127.0.0.1:\(site.port)/again"))
    }

    /// Review Focus 5: https answers by sending the tab back to http. Sent
    /// again it would go round for ever; it stops on the cover instead.
    @Test func aSiteThatSendsHTTPSBackToHTTPStopsAndDoesNotLoop() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.secureSite(bounce: true)
        let tab = pages.open(u("http://127.0.0.1:\(site.port)/in"), shy: true)
        let web = try #require(tab.page.webKit)
        CertificateExceptions.allow(try #require(CertificateException(host: "127.0.0.1", port: site.port, trust: site.trust)), in: web)
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        // The first answer's own address: the site was asked over https once.
        #expect(tab.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: u("http://127.0.0.1:\(site.port)/back?n=1")))
        try await Task.sleep(for: .seconds(1))
        #expect(tab.insecure?.url == u("http://127.0.0.1:\(site.port)/back?n=1"), "it went round again")
        #expect(!tab.page.isLoading)
        #expect(tab.untrusted == nil)
    }

    @Test func aCertificateErrorStillShowsTheUntrustedPage() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.secureSite()
        let began = Date()
        let tab = pages.open(u("http://127.0.0.1:\(site.port)/page"), shy: true)
        #expect(await pages.until { tab.untrusted != nil }, "the Untrusted page never came")
        #expect(tab.untrusted?.host == "127.0.0.1")
        #expect(tab.untrusted?.url.scheme == "https")
        #expect(tab.insecure == nil)
        // Past the look for TLS, and it is still the Untrusted page alone.
        let left = HTTPSOnly.patience + 1 - Date().timeIntervalSince(began)
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
        #expect(tab.untrusted != nil && tab.insecure == nil)
        #expect(HTTPSOnly.sites().isEmpty)
    }

    /// An upgrade that nothing took at all (refused) is asked about at
    /// once, where the failure's page would have been.
    @Test func anUpgradeNothingTookStopsOnTheCover() async throws {
        let pages = Pages()
        defer { pages.end() }
        let port = try pages.deadSite()
        let asked = u("http://127.0.0.1:\(port)/page")
        let tab = pages.open(asked)
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        #expect(tab.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: asked))
        #expect(tab.failure == nil && tab.untrusted == nil)
    }

    /// What a form sends can't be sent again over https from here, and is
    /// never sent in the clear unasked: the cover, and nothing sent.
    @Test func aFormSentToAnHTTPSiteStopsOnTheCoverUnsent() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/take")
        let form = "<!doctype html><title>form</title><form method=post action='\(site.root)/take'><input name=secret value=hunter2></form>"
        let home = try pages.local(["/form": form])
        let start = u(home.root + "/form")
        let tab = pages.open(start)
        #expect(await pages.shows(tab, start, title: "form"))
        _ = try? await tab.page.run("document.forms[0].submit()")
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        #expect(tab.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: u(site.root + "/take")))
        try await Task.sleep(for: .milliseconds(300))
        #expect(site.requests.isEmpty, "\(site.requests.map { $0.method + " " + $0.path })")
        // Go Back: the form's page is still the one shown.
        tab.backFromInsecure()
        #expect(tab.insecure == nil && tab.address == start)
    }

    /// A link from another app opens in a small window, and a peek holds
    /// its page the same way (PageHolder): no stage draws over either, so
    /// the holder puts the cover over the page itself, and takes it away.
    @Test func aSmallWindowsPageIsCoveredToo() throws {
        _ = NSApplication.shared
        let tab = Tab(shy: true)
        defer { tab.close() }
        let holder = PageHolder(tab: tab, size: NSSize(width: 640, height: 480))
        func covers() -> [NSView] { holder.subviews.filter { $0 is NSHostingView<InsecurePage> } }
        #expect(covers().isEmpty)

        tab.insecure = HTTPSOnly.Insecure(host: "oldforum.example.org", url: u("http://oldforum.example.org/"))
        let cover = try #require(covers().first)
        #expect(covers().count == 1)
        // Over the page and its swipes, all of the page's room.
        #expect(holder.subviews.last === cover && cover.frame == holder.pageFrame)
        holder.setFrameSize(NSSize(width: 800, height: 500))
        #expect(cover.frame == holder.pageFrame && cover.frame.width == 800)

        // Another site's cover takes its place; a page that came takes it away.
        tab.insecure = HTTPSOnly.Insecure(host: "intranet.example.net", url: u("http://intranet.example.net/"))
        #expect(covers().count == 1 && covers().first !== cover)
        tab.insecure = nil
        #expect(covers().isEmpty)
    }

    /// Review Focus 7: what a private window opened anyway is its own, is
    /// never written down, and goes with it.
    @Test func aPrivateWindowsExceptionIsForgottenWithIt() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page")
        let asked = u(site.root + "/page")
        let tab = pages.open(asked, shy: true)
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        let profile = HTTPSOnly.profile(of: tab.pageStore)
        #expect(!profile.persistent)
        pages.browser.openAnyway(try #require(tab.insecure), in: tab)
        #expect(await pages.shows(tab, asked, title: "/page"))
        #expect(HTTPSOnly.allowed(in: profile.id, persistent: false) == ["127.0.0.1"])
        // Not in the settings, not in the list, not any other profile's.
        #expect(Store.settings.object(forKey: HTTPSOnly.allowedKey) == nil)
        #expect(HTTPSOnly.sites().isEmpty)
        #expect(HTTPSOnly.allowed(in: HTTPSOnly.profile(of: Spaces.store(for: Spaces.current)).id, persistent: true).isEmpty)
        // Another private tab is another window's: it is asked again.
        pages.browser.close(tab)
        let next = pages.open(asked, shy: true)
        #expect(HTTPSOnly.profile(of: next.pageStore).id != profile.id)
        #expect(await pages.until { next.insecure != nil }, "a new private tab was not asked")
        #expect(site.requests.filter { $0.path == "/page" }.count == 1)
    }

    @Test func forgettingASiteForgetsItsException() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page", "/next")
        let asked = u(site.root + "/page")
        let store = Spaces.store(for: Spaces.current)
        let profile = HTTPSOnly.profile(of: store)
        HTTPSOnly.allow("127.0.0.1", in: profile.id, persistent: true)
        let tab = pages.open(asked)
        #expect(await pages.shows(tab, asked, title: "/page"))
        // Site Controls' "Forget This Site": everything it kept, the exception too.
        await pages.browser.forgetSite("127.0.0.1", tab: tab)
        #expect(HTTPSOnly.allowed(in: profile.id, persistent: true).isEmpty)
        #expect(HTTPSOnly.sites().isEmpty)
        tab.go(to: u(site.root + "/next"))
        #expect(await pages.until { tab.insecure != nil }, "the site was not asked about again")
        #expect(site.requests.filter { $0.path == "/next" }.isEmpty)
        // Go Back: the page before is still the one shown, and the tab stays.
        tab.backFromInsecure()
        #expect(tab.insecure == nil)
        #expect(tab.address == asked)
        #expect(pages.browser.tabs.contains { $0 === tab })
    }

    /// Go Back in a tab opened for the address: nowhere to go back to, so
    /// the tab closes.
    @Test func goBackClosesATabWithNowhereToGoBackTo() async throws {
        let pages = Pages()
        defer { pages.end() }
        let port = try pages.deadSite()
        let tab = pages.open(u("http://127.0.0.1:\(port)/page"))
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        tab.backFromInsecure()
        #expect(tab.insecure == nil)
        #expect(!pages.browser.tabs.contains { $0 === tab })
    }

    /// The switch off, as it is unless turned on: a page load is exactly
    /// what it was. The same servers, taken for sites, load over http
    /// unasked, fail as they failed, and nothing is kept of them.
    @Test func offEveryLoadIsAsItWas() async throws {
        let pages = Pages(on: false)
        defer { pages.end() }
        #expect(!HTTPSOnly.on)
        let site = try pages.site("/page")
        let asked = u(site.root + "/page")
        let tab = pages.open(asked)
        #expect(await pages.shows(tab, asked, title: "/page"))
        #expect(tab.insecure == nil && tab.failure == nil)
        #expect(site.requests.filter { $0.path == "/page" }.count == 1)
        #expect(pages.trail(tab)?.sent.isEmpty == true && pages.trail(tab)?.secure == nil)
        // A site that doesn't answer fails with the words it always had.
        let port = try pages.deadSite()
        let dead = pages.open(u("http://127.0.0.1:\(port)/page"))
        #expect(await pages.until { dead.failure != nil }, "the failure never came")
        #expect(dead.failure == PageLoadFailure.message(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost))
        #expect(dead.insecure == nil)
        #expect(pages.trail(dead)?.sent.isEmpty == true)
        #expect(HTTPSOnly.sites().isEmpty && Store.settings.object(forKey: HTTPSOnly.allowedKey) == nil)
    }

    // MARK: - an extension's proxy

    /// An extension's proxy (a VPN's) carries every address its pages ask
    /// for. The look for TLS is a connection of Opal's own and would go
    /// straight to the site, around it: with a proxy applied there is no
    /// look, and the page's own load decides. (Network leaves loopback
    /// off every proxy, so here the page's own load still reaches the
    /// stand-ins directly; what is held to is that the look never runs.)
    @Test func noLookGoesAroundAnExtensionsProxy() async throws {
        let pages = Pages()
        defer { pages.end() }
        let proxy = try pages.local([:])
        let id = "https-only-proxy-\(UUID().uuidString.lowercased())"
        let controller = Store.settings.string(forKey: "extensions.proxy.controller")
        Extensions.setSettings([ExtensionProxy.settingName: ["mode": "fixed_servers", "rules": [
            "singleProxy": ["scheme": "http", "host": "127.0.0.1", "port": Int(proxy.port)]]]], for: id)
        ExtensionProxy.refresh([Installed(id: id, name: "Proxy", version: "1", enabled: true, fromStore: false, permissions: ["proxy"])])
        defer {
            Extensions.setSettings([:], for: id)
            ExtensionProxy.refresh([])
            Store.settings.set(controller, forKey: "extensions.proxy.controller")
        }
        #expect(!ExtensionProxy.applied.isEmpty)
        // A site that speaks TLS: a look would meet its certificate and
        // say so (Trail.spoken). No look, nothing said, and the page's own
        // load meets the certificate as it always did.
        let secure = try pages.secureSite()
        let first = pages.open(u("http://127.0.0.1:\(secure.port)/page"), shy: true)
        #expect(await pages.until { first.untrusted != nil }, "the Untrusted page never came")
        let looked = await pages.until(4) { pages.trail(first)?.spoken.isEmpty == false }
        #expect(!looked, "a look went to the site around the proxy")
        // A site whose TLS hello nobody answers: the look's time coming up
        // stands nothing, and the page's own load is still the one deciding.
        let site = try pages.site("/page")
        let began = Date()
        let tab = pages.open(u(site.root + "/page"))
        let left = HTTPSOnly.patience + 1.5 - Date().timeIntervalSince(began)
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
        #expect(tab.insecure == nil, "the cover came from a look")
        #expect(tab.page.isLoading && site.requests.isEmpty)
        // Where https is dead, the page's own failure brings the cover.
        let port = try pages.deadSite()
        let asked = u("http://127.0.0.1:\(port)/page")
        let dead = pages.open(asked)
        #expect(await pages.until { dead.insecure != nil }, "no cover from the page's own failure")
        #expect(dead.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: asked))
        print("HTTPS_ONLY_PROXY asked of the proxy: \(proxy.requests.map { $0.method + " " + $0.path })")
    }

    // MARK: - the tab's own history

    /// Back to a page this tab already opened over http is a step through
    /// its history, left alone: no upgrade loaded in its place (which
    /// would be a new entry, and the pages behind it out of Back's reach)
    /// and no cover.
    @Test func backToAnHTTPEntryIsLeftAlone() async throws {
        let pages = Pages()
        defer { pages.end() }
        let home = try pages.local(["/a": "<!doctype html><title>a</title>A", "/c": "<!doctype html><title>c</title>C"])
        let site = try pages.site("/b")
        let a = u(home.root + "/a"), b = u(site.root + "/b"), c = u(home.root + "/c")
        let profile = HTTPSOnly.profile(of: Spaces.store(for: Spaces.current))
        HTTPSOnly.allow("127.0.0.1", in: profile.id, persistent: true)
        let tab = pages.open(a)
        #expect(HTTPSOnly.profile(of: tab.pageStore).id == profile.id)
        #expect(await pages.shows(tab, a, title: "a"))
        tab.go(to: b)
        #expect(await pages.shows(tab, b, title: "/b"))
        tab.go(to: c)
        #expect(await pages.shows(tab, c, title: "c"))
        // The site forgotten: asked for anew, it would be sent to https.
        HTTPSOnly.forget("127.0.0.1", in: profile.id)
        let web = try #require(tab.page.webKit)
        func entries() -> [String] {
            (web.backForwardList.backList + [web.backForwardList.currentItem].compactMap { $0 } + web.backForwardList.forwardList)
                .map(\.url.absoluteString)
        }
        #expect(entries() == [a, b, c].map(\.absoluteString))
        tab.back()
        #expect(await pages.shows(tab, b, title: "/b"), "Back never reached the http page: \(tab.page.url?.absoluteString ?? "nothing")")
        #expect(tab.insecure == nil && tab.failure == nil)
        #expect(entries() == [a, b, c].map(\.absoluteString), "\(entries())")
        tab.back()
        #expect(await pages.shows(tab, a, title: "a"), "Back never got past the http page")
        #expect(tab.insecure == nil)
        #expect(HTTPSOnly.sites().isEmpty)
    }

    /// Reload is the person's own ask, as a click is: the site having been
    /// sent to https a moment ago in this tab never makes it the site
    /// "coming back on http". Https is tried again.
    @Test func aReloadAsksAfresh() async throws {
        // Opened before the switch was on.
        let pages = Pages(on: false)
        defer { pages.end() }
        let site = try pages.site("/page")
        let asked = u(site.root + "/page")
        let tab = pages.open(asked)
        #expect(await pages.shows(tab, asked, title: "/page"))
        Store.settings.set(true, forKey: HTTPSOnly.key)
        // The site was sent to https in this tab ten seconds ago.
        let before = Date().addingTimeInterval(-10)
        tab.page.webKit?.navigationEvents.secured.sent["127.0.0.1"] = before
        let knocks = site.tcpConnections
        tab.reload()
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        #expect(tab.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: asked))
        // Sent to https again, where the stop for a site come back on http
        // tries nothing and stands at once.
        #expect(site.tcpConnections > knocks, "https was never tried: stopped as sent back")
        #expect((pages.trail(tab)?.sent["127.0.0.1"] ?? before) > before)
        #expect(site.requests.filter { $0.path == "/page" }.count == 1)
    }

    /// The page still shown is the one that came, never one on its way: a
    /// load just stopped is WebKit's address for a moment longer, and Go Back
    /// pressed in it put the address that never loaded in the field.
    @Test func thePageShownIsNeverOneStillOnItsWay() async throws {
        let pages = Pages()
        defer { pages.end() }
        let home = try pages.local(["/a": "<!doctype html><title>a</title>A"])
        let a = u(home.root + "/a")
        let tab = pages.open(a)
        #expect(await pages.shows(tab, a, title: "a"))
        let web = try #require(tab.page.webKit)
        web.load(URLRequest(url: u("https://127.0.0.1:9/next")))
        try #require(web.url != a, "WebKit no longer names the page on its way: this test has nothing to show")
        #expect(tab.settleOnShown())
        #expect(tab.address == a)
        #expect(tab.title == "a")
        web.stopLoading()
    }

    /// Go Back on the cover in a tab that shows no page but has pages
    /// behind it goes back to them. A tab with history is never closed by
    /// Go Back.
    @Test func goBackNeverClosesATabWithHistory() async throws {
        let pages = Pages()
        defer { pages.end() }
        let home = try pages.local(["/a": "<!doctype html><title>a</title>A"])
        let a = u(home.root + "/a")
        let tab = pages.open(a)
        #expect(await pages.shows(tab, a, title: "a"))
        // A blank page: nothing shown for the cover's Go Back to settle on.
        _ = try? await tab.page.run("location.href = 'about:blank'")
        #expect(await pages.until { tab.page.url?.absoluteString == "about:blank" && !tab.page.isLoading })
        #expect(await pages.until(3) { tab.canGoBack })
        let port = try pages.deadSite()
        tab.go(to: u("http://127.0.0.1:\(port)/page"))
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        #expect(!tab.settleOnShown())
        tab.backFromInsecure()
        #expect(tab.insecure == nil)
        #expect(pages.browser.tabs.contains { $0 === tab }, "Go Back closed a tab with history")
        #expect(await pages.shows(tab, a, title: "a"))
    }

    /// What WebKit itself calls the first load of a page given its history
    /// back (interactionState: a tab woken from sleep or brought back from
    /// the last session, Tab.loadAndVerify). Printed, and held to what it
    /// was found to be: a step through history, so a restored http entry
    /// is left alone as Back to it is.
    @Test func aPageGivenItsHistoryBackLoadsAsAHistoryStep() async throws {
        let pages = Pages(on: false)
        defer { pages.end() }
        let home = try pages.local(["/a": "<!doctype html><title>a</title>A", "/b": "<!doctype html><title>b</title>B"])
        let a = u(home.root + "/a"), b = u(home.root + "/b")
        func view() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return WKWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 200), configuration: configuration)
        }
        let first = view()
        first.load(URLRequest(url: a))
        #expect(await pages.until { first.url == a && !first.isLoading })
        first.load(URLRequest(url: b))
        #expect(await pages.until { first.url == b && !first.isLoading })
        let state = try #require(first.interactionState)
        let second = view()
        let watch = HistoryWatch()
        second.navigationDelegate = watch
        second.interactionState = state
        #expect(await pages.until { second.url == b && !second.isLoading }, "the history's page never loaded")
        print("HTTPS_ONLY_RESTORED_FIRST_LOAD kinds=\(watch.kinds.map(\.rawValue)) (backForward is \(WKNavigationType.backForward.rawValue), other is \(WKNavigationType.other.rawValue))")
        #expect(watch.kinds.first == .backForward)
        #expect(second.backForwardList.backList.map(\.url) == [a])
    }

    // MARK: - when the look's time is up

    /// Stop pressed while the upgraded load waits: the look's time coming
    /// up afterward stands nothing over the page the person stayed on.
    @Test func aStoppedLoadGetsNoCover() async throws {
        let pages = Pages()
        defer { pages.end() }
        let home = try pages.local(["/home": "<!doctype html><title>home</title>Home"])
        let site = try pages.site("/page")
        let start = u(home.root + "/home")
        let tab = pages.open(start)
        #expect(await pages.shows(tab, start, title: "home"))
        let began = Date()
        tab.go(to: u(site.root + "/page"))
        #expect(await pages.until(3) { pages.trail(tab)?.secure != nil }, "never sent to https")
        try await Task.sleep(for: .seconds(1))
        tab.stop()
        #expect(await pages.until(3) { !tab.page.isLoading })
        // Past the look's five seconds and the two a knock on the http port may take.
        let left = HTTPSOnly.patience + 3 - Date().timeIntervalSince(began)
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
        #expect(tab.insecure == nil, "the cover came after Stop")
        #expect(site.requests.isEmpty)
    }

    /// The page's own load met a certificate this Mac doesn't trust while
    /// the look, slower, met nothing: the Untrusted page is the one asking,
    /// and the cover never stands over it.
    @Test func theCoverNeverStandsOverAnUntrustedPage() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page")
        let asked = u(site.root + "/page"), secure = u("https://127.0.0.1:\(site.port)/page")
        let began = Date()
        let tab = pages.open(asked)
        #expect(await pages.until(3) { pages.trail(tab)?.secure == secure }, "never sent to https")
        tab.untrusted = Untrusted(host: "127.0.0.1", url: secure, exception: nil, why: "", names: "")
        let left = HTTPSOnly.patience + 3 - Date().timeIntervalSince(began)
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
        #expect(tab.untrusted != nil)
        #expect(tab.insecure == nil, "the cover stood over the Untrusted page")
    }

    /// The look only ran out of time (a TLS hello nobody answered), which
    /// by itself says nothing: one knock on the site's http port, nothing
    /// sent, finds it open, and so the site is one with no secure
    /// connection.
    @Test func aSiteThatAnswersOnlyOnHTTPIsCoveredAfterTheLook() async throws {
        let pages = Pages()
        defer { pages.end() }
        let site = try pages.site("/page")
        let asked = u(site.root + "/page")
        let began = Date()
        let tab = pages.open(asked)
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        let took = Date().timeIntervalSince(began)
        #expect(tab.insecure == HTTPSOnly.Insecure(host: "127.0.0.1", url: asked))
        // The look's five seconds, and at most two for the knock.
        #expect(took > HTTPSOnly.patience - 0.5 && took < 10, "the cover took \(took) s")
        print("HTTPS_ONLY_HTTP_ONLY_SECONDS \(String(format: "%.2f", took))")
        // Not a byte of http, on the page's connection, the look's or the knock's.
        #expect(site.tcpConnections > 0)
        #expect(site.requests.isEmpty, "\(site.requests.map(\.path))")
    }

    /// A host that answers nothing at all (down, or filtered): the look
    /// ran out of time and so did the knock on its http port. Nothing says
    /// it has no secure connection, so no cover: the page's own load, still
    /// waiting, will say what became of it.
    @Test func aHostThatAnswersNothingGetsNoCoverFromTheLook() async throws {
        let pages = Pages()
        defer { pages.end() }
        let hole = try Silence()
        defer { hole.stop() }
        pages.stand(hole.port)
        let asked = u("http://127.0.0.1:\(hole.port)/page")
        let began = Date()
        let tab = pages.open(asked)
        #expect(await pages.until(3) { pages.trail(tab)?.secure != nil }, "never sent to https")
        let left = HTTPSOnly.patience + 3.5 - Date().timeIntervalSince(began)
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
        #expect(tab.insecure == nil, "a host that answers nothing was said to have no secure connection")
        #expect(tab.failure == nil && tab.page.isLoading)
    }

    // MARK: - a new address

    /// A new address typed over the cover: the cover is for the address
    /// before it and goes at once, not when the new page comes.
    @Test func aNewAddressTakesTheCoverDown() async throws {
        let pages = Pages()
        defer { pages.end() }
        let port = try pages.deadSite()
        let home = try pages.local(["/b": "<!doctype html><title>b</title>B"])
        let tab = pages.open(u("http://127.0.0.1:\(port)/page"))
        #expect(await pages.until { tab.insecure != nil }, "the cover never came")
        let next = u(home.root + "/b")
        tab.go(to: next)
        #expect(tab.insecure == nil, "the old cover stayed over the new address")
        #expect(await pages.shows(tab, next, title: "b"))
        #expect(tab.insecure == nil && tab.failure == nil)
    }

    // MARK: - in Settings

    @Test func theRowsAreInSettingsSearchAndAreThePersons() throws {
        let row = try #require(SettingsItem.all.first { $0.id == "https-only" })
        #expect(row.page == .privacy && row.title == "HTTPS only")
        for word in ["https", "http", "secure", "connection", "encrypted", "insecure", "upgrade"] {
            #expect(row.score(word) != nil, "\(word)")
        }
        let list = try #require(SettingsItem.all.first { $0.id == "https-only-sites" })
        #expect(list.page == .privacy && list.title == "Sites you opened anyway")
        for word in ["sites", "opened", "anyway", "forget", "exceptions", "http"] {
            #expect(list.score(word) != nil, "\(word)")
        }
        #expect(SettingsResult.search("HTTPS only").rows.contains(.item(row)))
        #expect(SettingsResult.search("Sites you opened anyway").rows.contains(.item(list)))
        // The switch and forgetting are the person's own: no agent turns
        // HTTPS only off or drops a site's question.
        for item in [row, list] { #expect(NativeActions.classification(item) == "user_only") }
        #expect(!NativeSetting.all.contains { $0.id == "https-only" })
    }

    @Test func theListNamesEachSiteOnceWithItsProfile() {
        let store = Store.settings
        let was = store.object(forKey: HTTPSOnly.allowedKey)
        defer { HTTPSOnly.forgetAll(); store.set(was, forKey: HTTPSOnly.allowedKey) }
        HTTPSOnly.forgetAll()
        let work = UUID(), shy = UUID()
        let spaces = [Space(id: Space.firstID, name: "Home", icon: "", ownSignIns: false),
                      Space(id: work, name: "Office", icon: "", ownSignIns: true)]
        let saved = [BrowsingProfile(id: work, name: "Work", edited: 1)]
        #expect(HTTPSOnlySettings.rows(among: spaces, saved: saved).isEmpty)

        HTTPSOnly.allow("oldforum.example.org", in: Space.firstID, persistent: true)
        HTTPSOnly.allow("OldForum.example.org", in: Space.firstID, persistent: true)
        HTTPSOnly.allow("intranet.example.net", in: work, persistent: true)
        HTTPSOnly.allow("oldforum.example.org", in: work, persistent: true)
        HTTPSOnly.allow("private.example", in: shy, persistent: false)
        let rows = HTTPSOnlySettings.rows(among: spaces, saved: saved)
        // By name; a site opened anyway in two profiles is a line in each,
        // and a private window's is no line at all.
        #expect(rows.map { "\($0.host) | \($0.line)" } == [
            "intranet.example.net | Work",
            "oldforum.example.org | Home",
            "oldforum.example.org | Work",
        ])
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(rows.map(\.profile) == [work, Space.firstID, work])
        #expect(HTTPSOnlySettings.count(1) == "Saved for 1 site")
        #expect(HTTPSOnlySettings.count(3) == "Saved for 3 sites")

        // Forget on one line forgets that site in that profile alone.
        HTTPSOnly.forget(rows[2].host, in: rows[2].profile)
        #expect(HTTPSOnlySettings.rows(among: spaces, saved: saved).map { "\($0.host) | \($0.line)" } == [
            "intranet.example.net | Work",
            "oldforum.example.org | Home",
        ])
    }

    @Test func forgetAllLeavesNone() {
        let store = Store.settings
        let was = store.object(forKey: HTTPSOnly.allowedKey)
        defer { HTTPSOnly.forgetAll(); store.set(was, forKey: HTTPSOnly.allowedKey) }
        HTTPSOnly.forgetAll()
        let work = UUID(), shy = UUID()
        let spaces = [Space(id: Space.firstID, name: "Home", icon: "", ownSignIns: false)]
        HTTPSOnly.allow("oldforum.example.org", in: Space.firstID, persistent: true)
        HTTPSOnly.allow("intranet.example.net", in: work, persistent: true)
        HTTPSOnly.allow("private.example", in: shy, persistent: false)
        #expect(HTTPSOnlySettings.rows(among: spaces, saved: []).count == 2)

        HTTPSOnly.forgetAll()
        #expect(HTTPSOnlySettings.rows(among: spaces, saved: []).isEmpty)
        #expect(HTTPSOnly.sites().isEmpty)
        #expect(store.object(forKey: HTTPSOnly.allowedKey) == nil)
        // Every one is asked about again, a private window's too.
        #expect(HTTPSOnly.allowed(in: Space.firstID, persistent: true).isEmpty)
        #expect(HTTPSOnly.allowed(in: work, persistent: true).isEmpty)
        #expect(HTTPSOnly.allowed(in: shy, persistent: false).isEmpty)
        #expect(decide("http://oldforum.example.org/", allowed: HTTPSOnly.allowed(in: Space.firstID, persistent: true))
                == .upgrade(u("https://oldforum.example.org/")))
    }
}
