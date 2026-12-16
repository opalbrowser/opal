import Foundation
import Testing
import WebKit
@testable import Opal

/// A private tab neither uses what a site was told in a normal tab nor
/// leaves anything said (docs/site-permissions.md, "Private windows"). The
/// answers are settings named by the site, and four kinds of them sync, so
/// one kept from a private tab wrote where you had been into iCloud.
@MainActor
@Suite(.serialized)
struct PrivateTabAsksTests {
    @MainActor private final class World {
        let browser = Browser(windowID: UUID())
        let host = "private-\(UUID().uuidString.prefix(8).lowercased()).example"
        private(set) var tabs: [Tab] = []
        private let previous = ProcessInfo.processInfo.environment["OPAL_MAC_SAYS_YES"]

        init() { setenv("OPAL_MAC_SAYS_YES", "1", 1) }

        var origin: PageOrigin { PageOrigin(scheme: "https", host: host, port: 443) }
        var site: String { Browser.origin(scheme: "https", host: host, port: 443) }

        func tab(shy: Bool) -> Tab {
            let tab = Tab(shy: shy, bench: true, engine: .webKit, factory: .webKitOnly)
            tab.restore(url: URL(string: "https://\(host)/page")!, title: "Page")
            browser.outside.append(tab)
            tabs.append(tab)
            return tab
        }

        /// Every setting that names this test's site.
        var kept: [String] {
            Store.settings.dictionaryRepresentation().filter { key, value in
                key.contains(host) || String(describing: value).contains(host)
            }.map(\.key).sorted()
        }

        func close() {
            for tab in tabs { browser.dropAsks(tab); tab.close() }
            for key in Store.settings.dictionaryRepresentation().keys where key.contains(host) { Store.settings.removeObject(forKey: key) }
            SiteDownloads.forgetMany(host)
            for kind in [LocalNetwork.Kind.local, .loopback] { LocalNetwork.forget(site, kind) }
            if let previous { setenv("OPAL_MAC_SAYS_YES", previous, 1) } else { unsetenv("OPAL_MAC_SAYS_YES") }
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
        }
    }

    private static func until(_ holds: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if holds() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return holds()
    }

    /// A yes holds while the tab stays on the site: gone and back, it asks.
    @Test func aLocationYesEndsWhenTheTabLeaves() {
        let world = World(); defer { world.close() }
        let hidden = world.tab(shy: true)
        Browser.allowLocationThisVisit(hidden, world.site)
        #expect(Browser.allowedLocationThisVisit(hidden, world.site))
        hidden.restore(url: URL(string: "https://elsewhere.example/")!, title: "Elsewhere")
        hidden.restore(url: URL(string: "https://\(world.host)/page")!, title: "Page")
        #expect(!Browser.allowedLocationThisVisit(hidden, world.site))
    }

    /// Site Controls lists no answer a private tab doesn't go by.
    @Test func siteControlsShowsAPrivateTabNoSavedAnswers() {
        let world = World(); defer { world.close() }
        Store.settings.set(true, forKey: Browser.locationKey(world.site))
        #expect(SiteFacts(tab: world.tab(shy: false)).allowed.count == 1)
        #expect(SiteFacts(tab: world.tab(shy: true)).allowed.isEmpty)
    }

    // MARK: - the camera and the microphone

    @Test func aYesInAPrivateTabIsKeptNowhereAndHoldsForThatTab() {
        let world = World()
        defer { world.close() }
        let hidden = world.tab(shy: true)
        var replies: [PagePermission] = []
        world.browser.askCapture(hidden.page, world.origin, .camera) { replies.append($0) }
        world.browser.answer(hidden, .yes(nil))
        #expect(replies == [.grant])
        #expect(world.kept.isEmpty)
        // The call that asks again at the next join is not asked again.
        world.browser.askCapture(hidden.page, world.origin, .camera) { replies.append($0) }
        #expect(replies == [.grant, .grant] && hidden.asks.isEmpty)
        // A normal tab, and another private one, are asked for themselves.
        for shy in [false, true] {
            let other = world.tab(shy: shy)
            world.browser.askCapture(other.page, world.origin, .camera) { replies.append($0) }
            #expect(other.asks.count == 1, "private: \(shy)")
        }
        #expect(replies.count == 2)
    }

    @Test func aPrivateTabAsksDespiteWhatANormalOneWasTold() {
        for said in [true, false] {
            let world = World()
            defer { world.close() }
            Store.settings.set(said, forKey: Browser.captureKey(world.site, .microphone))
            let hidden = world.tab(shy: true)
            var replies: [PagePermission] = []
            world.browser.askCapture(hidden.page, world.origin, .microphone) { replies.append($0) }
            #expect(hidden.asks.count == 1 && replies.isEmpty, "said: \(said)")
        }
    }

    @Test func stoppingTheCameraInAPrivateTabLeavesTheNormalAnswer() {
        let world = World()
        defer { world.close() }
        let key = Browser.captureKey(world.site, .camera)
        Store.settings.set(true, forKey: key)
        let hidden = world.tab(shy: true)
        var replies: [PagePermission] = []
        world.browser.askCapture(hidden.page, world.origin, .camera) { replies.append($0) }
        world.browser.answer(hidden, .yes(nil))
        hidden.forgetCapture()
        #expect(Store.settings.object(forKey: key) as? Bool == true)
        // "Stop, and Ask Next Time": this tab's own yes is over.
        world.browser.askCapture(hidden.page, world.origin, .camera) { replies.append($0) }
        #expect(hidden.asks.count == 1)
    }

    // MARK: - where you are

    @Test func aPrivateTabsLocationAnswerIsItsOwn() async {
        let world = World()
        defer { world.close() }
        Store.settings.set(true, forKey: Browser.locationKey(world.site))
        let hidden = world.tab(shy: true)
        var replies: [PagePermission] = []
        world.browser.askLocation(hidden.page, world.origin) { replies.append($0) }
        #expect(await Self.until { !hidden.asks.isEmpty || !replies.isEmpty })
        #expect(hidden.asks.map(\.kind) == [.location] && replies.isEmpty, "a normal yes answered")
        Store.settings.removeObject(forKey: Browser.locationKey(world.site))

        // Told to remember it, however it was told.
        world.browser.answer(hidden, .yes(nil), remember: true)
        #expect(replies == [.grant])
        #expect(world.kept.isEmpty)
        // For the visit, as a watch after a first fix asks again.
        world.browser.askLocation(hidden.page, world.origin) { replies.append($0) }
        #expect(await Self.until { replies.count == 2 })
        #expect(replies == [.grant, .grant] && hidden.asks.isEmpty)
    }

    @Test func aPrivateNoToLocationIsKeptNowhere() async {
        let world = World()
        defer { world.close() }
        let hidden = world.tab(shy: true)
        var replies: [PagePermission] = []
        world.browser.askLocation(hidden.page, world.origin) { replies.append($0) }
        #expect(await Self.until { !hidden.asks.isEmpty })
        world.browser.answer(hidden, .no, remember: true)
        #expect(replies == [.deny])
        #expect(world.kept.isEmpty)
    }

    // MARK: - notifications

    /// A banner is a trace of its own, in Notification Center after the tab
    /// is gone: a private tab's site hears no, as a Chromium browser's
    /// private window says it, and nobody is asked.
    @Test func aPrivateTabGetsNoNotificationsAndAsksNothing() async {
        for said in [nil, true] as [Bool?] {
            let world = World()
            defer { world.close() }
            if let said { Store.settings.set(said, forKey: SiteNotices.key(world.site)) }
            let before = world.kept
            let hidden = world.tab(shy: true)
            var replies: [Bool] = []
            world.browser.askNotifications(hidden.page, world.origin) { replies.append($0) }
            #expect(await Self.until { !replies.isEmpty })
            #expect(replies == [false] && hidden.asks.isEmpty)
            #expect(world.kept == before)
        }
    }

    /// What the page itself is told: WebKit has one list of who may notify,
    /// and a normal tab's yes is in it.
    @Test func aPrivatePageIsNotToldOfANormalYes() async throws {
        SiteNotices.install()
        try #require(SiteNotices.working)
        let world = World()
        defer { SiteNotices.forget(world.site); world.close() }
        SiteNotices.remember(world.site, true)
        for shy in [false, true] {
            let web = try #require(world.tab(shy: shy).page as? WKWebView)
            web.loadHTMLString("<title>Ready</title>", baseURL: URL(string: "https://\(world.host)/page"))
            #expect(await Self.until { web.title == "Ready" && !web.isLoading })
            let said = try await web.evaluateJavaScript("Notification.permission", in: nil, contentWorld: .page) as? String
            #expect((said == "granted") == !shy, "private: \(shy), told: \(said ?? "nothing")")
        }
    }

    // MARK: - files nobody clicked for

    @Test func aPrivateTabsDownloadAnswersAreItsOwn() {
        let world = World()
        defer { world.close() }
        SiteDownloads.rememberMany(world.host, true)
        let hidden = world.tab(shy: true)
        #expect(world.browser.downloadsSaid(world.host, alone: false, more: true, on: hidden) == nil, "a normal yes answered")
        SiteDownloads.forgetMany(world.host)

        var said: [Bool] = []
        world.browser.askDownloads(world.host, name: "one.zip", many: true, on: hidden) { said.append($0) }
        world.browser.answer(hidden, .yes(nil))
        #expect(said == [true])
        #expect(world.kept.isEmpty)
        #expect(SiteDownloads.many(for: world.host) == nil)
        // The parts still to come in this tab go without a card each.
        #expect(world.browser.downloadsSaid(world.host, alone: false, more: true, on: hidden) == true)
        #expect(world.browser.downloadsSaid(world.host, alone: false, more: true, on: world.tab(shy: false)) == nil)

        // A lone file's answer, kept until quit for a normal tab.
        world.browser.askDownloads(world.host, name: "two.pdf", many: false, on: hidden) { said.append($0) }
        world.browser.answer(hidden, .no)
        #expect(SiteDownloads.answer(for: world.host) == nil)
        #expect(world.browser.downloadsSaid(world.host, alone: true, more: false, on: hidden) == false)
    }

    @Test func aNormalTabsDownloadAnswersStand() {
        let world = World()
        defer { world.close() }
        let plain = world.tab(shy: false)
        #expect(world.browser.downloadsSaid(world.host, alone: true, more: false, on: plain) == nil)
        SiteDownloads.rememberMany(world.host, false)
        // Blocked: the first file still goes, the ones after it don't.
        #expect(world.browser.downloadsSaid(world.host, alone: true, more: false, on: plain) == nil)
        #expect(world.browser.downloadsSaid(world.host, alone: false, more: true, on: plain) == false)
        SiteDownloads.rememberMany(world.host, true)
        #expect(world.browser.downloadsSaid(world.host, alone: true, more: false, on: plain) == true)
    }

    // MARK: - other apps, and the network you are on

    @Test func aPrivateTabNeitherUsesNorKeepsAlwaysOpen() {
        let world = World()
        defer { world.close() }
        let link = URL(string: "zoommtg://join")!
        let hidden = world.tab(shy: true), plain = world.tab(shy: false)
        world.browser.keepOpening(link, from: hidden)
        #expect(world.kept.isEmpty)
        world.browser.keepOpening(link, from: plain)
        #expect(world.browser.opensAlways(link, from: plain))
        #expect(!world.browser.opensAlways(link, from: hidden))
    }

    /// WebKit's list of who may reach the network is one list for every tab,
    /// so a private tab's yes could not be kept to it: it stays blocked.
    @Test func aPrivateTabIsNotAskedAboutTheLocalNetwork() throws {
        let world = World()
        defer { world.close() }
        for shy in [true, false] {
            let tab = world.tab(shy: shy)
            let web = try #require(tab.page as? WKWebView)
            world.browser.localNetworkBlocked(URL(string: "https://192.168.1.20/")!, in: web)
            #expect(tab.asks.isEmpty == shy, "private: \(shy)")
        }
        #expect(LocalNetwork.said(world.site, .local) == nil)
    }

    // MARK: - the card

    /// No box offering to remember what a private tab forgets.
    @Test func aPrivateTabsCardOffersNothingToRemember() {
        let world = World()
        defer { world.close() }
        let app = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        for kind in [PageAsk.Kind.location, .app(URL(string: "zoommtg://join")!, app)] {
            for shy in [true, false] {
                let tab = world.tab(shy: shy)
                world.browser.ask(PageAsk(kind: kind, host: world.host), on: tab) { _, _ in }
                #expect((tab.asks.first?.box == nil) == shy, "private: \(shy)")
            }
        }
    }
}
