import AppKit
import Foundation
import SyncKit
import Testing
import WebKit
@testable import Opal

/// Settings' list of what sites were allowed or refused reads the keys Site
/// Controls and the cards write, and forgetting there is forgetting here.
@MainActor
@Suite(.serialized)
struct SiteAnswersTests {
    /// Records what it is told about the camera and the microphone.
    private final class Page: NSView, PageHandle {
        let engine = PageEngineKind.webKit
        weak var events: (any PageEvents)?
        weak var stateEvents: (any PageStateEvents)?
        var url: URL?
        var committedURL: URL? { historyEntry?.url }
        var historyEntry: PageHistoryEntry?
        var title: String?
        var isLoading = false
        var estimatedProgress = 0.0
        var canGoBack = false
        var canGoForward = false
        var pageZoom: CGFloat = 1
        var magnification: CGFloat = 1
        var themeColor: NSColor?
        var lastInput: TimeInterval?
        var contentProcess: pid_t? { nil }
        var gpuProcess: pid_t? { nil }
        var captureStatus = PageCaptureStatus(camera: .active, microphone: .active, screen: .none)
        var camera: [PageMediaState] = []
        var microphone: [PageMediaState] = []

        init() { super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        func navigate(to request: URLRequest) { }
        func navigate(html: String, base: URL?) { }
        func reload(fromOrigin: Bool) { }
        func stopLoading() { }
        func navigateBack() { }
        func navigateForward() { }
        func retire(call: Bool, pictureInPicture: Bool) {
            stateEvents = nil
            events = nil
            removeFromSuperview()
        }
        func childFrames(_ done: @escaping @MainActor ([PageFrame]) -> Void) { done([]) }
        func snapshot(_ shot: PageShot, done: @escaping @MainActor (NSImage?, Error?) -> Void) { done(nil, PageShotFailed()) }
        func pdf(rect: CGRect?, done: @escaping @MainActor (Result<Data, Error>) -> Void) { done(.failure(PageShotFailed())) }
        func evaluate(_ script: PageCode, in world: PageWorld, frame: PageFrame?, gesture: Bool,
                      done: (@MainActor (Result<Any?, Error>) -> Void)?) { done?(.success(nil)) }
        func evaluate(_ script: PageCode, in world: PageWorld, frame: PageFrame?, gesture: Bool) async throws -> Any? { nil }
        func agentClick(x: Double, y: Double, flags: NSEvent.ModifierFlags) -> Bool { false }
        func agentHover(x: Double, y: Double) -> Bool { false }
        func agentDrag(from: CGPoint, to: CGPoint, done: @escaping @MainActor (Bool) -> Void) { done(false) }
        func insertAgentText(_ text: String) { }
        func sendAgentKeys(_ strokes: [PageKey]) { }
        func setCameraCapture(_ state: PageMediaState) { camera.append(state) }
        func setMicrophoneCapture(_ state: PageMediaState) { microphone.append(state) }
        func stopDisplayCapture() { }
        func killContent() { }
    }

    /// A window with nothing in it, let go when the test is over.
    private func window(_ check: (Browser) throws -> Void) rethrows {
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        defer {
            for tab in browser.outside { tab.close() }
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
        }
        try check(browser)
    }

    /// A tab on `address` whose page is the recording one.
    private func tab(on address: String, in browser: Browser) -> (Tab, Page) {
        let page = Page()
        let sites = SiteEngineSettings(store: UserDefaults(suiteName: "site-answers-engine-" + UUID().uuidString)!)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration, engine: .webKit,
                      factory: PageEngineFactory(kinds: [.webKit], sites: sites) { _, _ in page })
        tab.restore(url: URL(string: address)!, title: "Call")
        browser.outside.append(tab)
        _ = tab.page
        return (tab, page)
    }

    private static func host(_ name: String) -> String { "\(name)-\(UUID().uuidString.lowercased()).invalid" }

    /// One answer of every kind for `origin`, said the way the app says it.
    /// `host` is the origin's own.
    private func sayEverything(_ origin: String, host: String) {
        Store.settings.set(true, forKey: Browser.captureKey(origin, .camera))
        Store.settings.set(false, forKey: Browser.captureKey(origin, .microphone))
        Store.settings.set(false, forKey: Browser.locationKey(origin))
        SiteNotices.remember(origin, true)
        SitePermission.remember(origin, .clipboard, true)
        LocalNetwork.remember(origin, .loopback, true)
        WindowGate.allow(host)
        SiteDownloads.rememberMany(host, false, origin: origin)
    }

    /// Whatever a test said for `origin`, taken back however the test ended.
    private func unsay(_ origin: String, host: String) {
        for type in [PageCapture.camera, .microphone, .cameraAndMicrophone] {
            Store.settings.removeObject(forKey: Browser.captureKey(origin, type))
        }
        Store.settings.removeObject(forKey: Browser.locationKey(origin))
        SiteNotices.forget(origin)
        SitePermission.forget(origin, .clipboard)
        LocalNetwork.forget(origin, .loopback)
        WindowGate.forget(host)
        SiteDownloads.forgetMany(host)
    }

    private static let everything = [
        "Camera: Allowed", "Microphone: Blocked", "Location: Blocked", "Notifications: Allowed", "Clipboard: Allowed",
        "Apps on this Mac: Allowed", "Windows: Allowed", "Automatic downloads: Blocked",
    ]

    private func said(_ site: SiteAnswers.Site?) -> [String] {
        site?.answers.map { "\($0.kind): \($0.allowed ? "Allowed" : "Blocked")" } ?? []
    }

    /// The keys of every family, as this world's settings hold them now.
    private static func kept() -> [String] {
        Store.settings.dictionaryRepresentation().compactMap { key, value -> String? in
            if [WindowGate.key, LocalNetwork.settingsKey].contains(key) { return (value as? [String])?.isEmpty == false ? key : nil }
            return SiteAnswers.keeps(key) ? key : nil
        }
    }

    /// This world's settings are every suite's. Forgetting them all waits
    /// until no other suite has an answer saved, then runs without a pause,
    /// so it takes none of theirs.
    private func alone() async {
        for _ in 0..<400 where !Self.kept().isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
    }

    // MARK: listed

    @Test func eachKindOfAnswerIsListedUnderItsSite() throws {
        let name = "site-answers-" + UUID().uuidString
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        let a = "https://a.example:443"
        settings.set(true, forKey: "capture.\(a)|0")
        settings.set(false, forKey: "capture.\(a)|1")
        settings.set(false, forKey: "location.\(a)")
        settings.set(true, forKey: "notifications.\(a)")
        settings.set(true, forKey: "permission.clipboard.\(a)")
        settings.set(["a.example", "b.example"], forKey: "windows.allowed")
        settings.set(["\(a)|loopback", "http://b.example:8080|local"], forKey: "localNetwork.allowed")
        settings.set(false, forKey: "downloads.many.a.example")
        // Said before the scheme and the port counted: https's.
        settings.set(true, forKey: "capture.c.example|2")
        settings.set(true, forKey: "location.c.example")
        // Nobody's answer: a kind WebKit never wrote, an address that names
        // no site, a value that says neither yes nor no, a kind asked each time.
        settings.set(true, forKey: "capture.\(a)|9")
        settings.set(true, forKey: "notifications.nonsense")
        settings.set("maybe", forKey: "location.https://d.example:443")
        settings.set(true, forKey: "permission.protocol.\(a)")

        let sites = SiteAnswers.sites(in: settings)
        #expect(sites.map(\.origin) == ["http://b.example:8080", a, "https://b.example:443", "https://c.example:443"])
        #expect(sites.map(\.id) == sites.map(\.origin))
        #expect(said(sites.first { $0.origin == a }) == Self.everything)
        #expect(said(sites.first { $0.origin == "http://b.example:8080" }) == ["Devices on your network: Allowed"])
        #expect(said(sites.first { $0.origin == "https://b.example:443" }) == ["Windows: Allowed"])
        #expect(said(sites.first { $0.origin == "https://c.example:443" }) == ["Camera and microphone: Allowed", "Location: Allowed"])
    }

    @Test func oneSitesAnswersReadOnOneLine() throws {
        let name = "site-answers-" + UUID().uuidString
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        settings.set(true, forKey: "capture.https://a.example:443|0")
        settings.set(false, forKey: "location.https://a.example:443")
        #expect(SiteAnswers.sites(in: settings).map(\.line) == ["Camera: Allowed · Location: Blocked"])
        #expect(SiteAnswers.Site(id: "x", origin: "x", answers: []).line.isEmpty)
    }

    @Test func aSiteIsShownByItsNameUnlessItsSchemeOrPortIsUnusual() {
        let shown = { (origin: String) in SiteAnswers.Site(id: origin, origin: origin, answers: []).shown }
        #expect(shown("https://meet.example.com:443") == "meet.example.com")
        #expect(shown("https://xn--mnchen-3ya.de:443") == "münchen.de")
        // Two servers on one name are each their own site, and say which.
        #expect(shown("https://meet.example.com:8443") == "https://meet.example.com:8443")
        #expect(shown("http://meet.example.com:80") == "http://meet.example.com")
        #expect(shown("http://localhost:3000") == "http://localhost:3000")
    }

    // MARK: in Settings

    @Test func thePermissionRowsAreInSettingsSearch() throws {
        let permissions = try #require(SettingsItem.all.first { $0.id == "capture" })
        #expect(permissions.page == .privacy && permissions.title == "Site permissions")
        // What found the Camera and microphone row finds the list that took its place.
        for word in ["permissions", "camera", "microphone", "mic", "webcam", "forget", "allowed", "location", "notifications", "reset"] {
            #expect(permissions.score(word) != nil, "\(word)")
        }
        let certificates = try #require(SettingsItem.all.first { $0.id == "certificate-exceptions" })
        #expect(certificates.page == .privacy && certificates.title == "Certificates you trusted anyway")
        for word in ["certificate", "exceptions", "warning", "forget"] { #expect(certificates.score(word) != nil, "\(word)") }
        #expect(SettingsResult.search("Site permissions").rows.contains(.item(permissions)))
        // Forgetting is the person's own to do.
        for item in [permissions, certificates] { #expect(NativeActions.classification(item) == "user_only") }
    }

    @Test func theAnswersReadAsSiteControlsReadsThem() {
        let host = Self.host("answers-words"), origin = "https://\(host):443"
        defer { unsay(origin, host: host) }
        sayEverything(origin, host: host)
        // Every other kind Site Controls can show a row for.
        for kind in SitePermission.allCases where kind.remembered { SitePermission.remember(origin, kind, kind != .fonts) }
        defer { for kind in SitePermission.allCases { SitePermission.forget(origin, kind) } }
        LocalNetwork.remember(origin, .local, true)
        defer { LocalNetwork.forget(origin, .local) }
        let tab = Tab(bench: true, engine: .webKit, factory: .webKitOnly)
        defer { tab.close() }
        tab.restore(url: URL(string: "https://\(host)/page")!, title: "Page")
        let rows = SiteFacts(tab: tab).allowed.map { "\($0.title): \($0.said ? "Allowed" : "Blocked")" }
        #expect(rows.count == 8 + SitePermission.allCases.filter(\.remembered).count)
        #expect(said(SiteAnswers.sites().first { $0.origin == origin }) == rows)
    }

    // MARK: forgotten

    @Test func forgettingASiteLeavesTheOthers() throws {
        let host = Self.host("answers-one")
        // A name and a port that only begin as the forgotten site's do.
        let longer = "\(host).evil.test"
        let all: [(origin: String, host: String)] = [("https://\(host):443", host), ("https://\(longer):443", longer), ("https://\(host):4430", host)]
        defer { for site in all { unsay(site.origin, host: site.host) } }
        for site in all { sayEverything(site.origin, host: site.host) }
        let mine = { SiteAnswers.sites().filter { $0.origin.contains(host) } }
        let before = mine()
        #expect(before.map(\.origin) == all.map(\.origin).sorted())
        // Windows and downloads are said for a name, whatever its port.
        #expect(said(before.first { $0.origin == all[2].origin }) == Self.everything.filter { !$0.hasPrefix("Windows") && !$0.hasPrefix("Automatic") })

        try window { browser in
            SiteAnswers.forget(try #require(before.first { $0.origin == all[0].origin }), browser: browser)
        }
        #expect(mine() == before.filter { $0.origin != all[0].origin })
        let origin = all[0].origin
        #expect(Store.settings.object(forKey: Browser.captureKey(origin, .camera)) == nil)
        #expect(Store.settings.object(forKey: Browser.captureKey(origin, .microphone)) == nil)
        #expect(Store.settings.object(forKey: Browser.locationKey(origin)) == nil)
        #expect(SiteNotices.said(origin) == nil)
        #expect(SitePermission.said(origin, .clipboard) == nil)
        #expect(LocalNetwork.said(origin, .loopback) == nil)
        #expect(!WindowGate.allows(host))
        #expect(SiteDownloads.many(for: host) == nil)
        // The other sites' keys, each as it was.
        for other in all.dropFirst() {
            #expect(Store.settings.object(forKey: Browser.captureKey(other.origin, .camera)) as? Bool == true)
            #expect(Store.settings.object(forKey: Browser.locationKey(other.origin)) as? Bool == false)
            #expect(SiteNotices.said(other.origin) == true)
            #expect(SitePermission.said(other.origin, .clipboard) == true)
            #expect(LocalNetwork.said(other.origin, .loopback) == true)
        }
        #expect(WindowGate.allows(longer))
        #expect(SiteDownloads.many(for: longer) == false)
    }

    @Test func anAnswerSaidBeforeThePortCountedIsForgottenToo() throws {
        let host = Self.host("answers-old"), origin = "https://\(host):443"
        let old = [Browser.captureKey(host, .cameraAndMicrophone), Browser.locationKey(host)]
        defer { old.forEach(Store.settings.removeObject) }
        old.forEach { Store.settings.set(true, forKey: $0) }
        let site = try #require(SiteAnswers.sites().first { $0.origin == origin })
        #expect(said(site) == ["Camera and microphone: Allowed", "Location: Allowed"])
        window { SiteAnswers.forget(site, browser: $0) }
        #expect(old.allSatisfy { Store.settings.object(forKey: $0) == nil })
        #expect(!SiteAnswers.sites().contains { $0.origin == origin })
    }

    @Test func forgettingASiteStopsItsCapture() throws {
        let host = Self.host("answers-live"), origin = "https://\(host):443", other = "https://\(host):4430"
        let keys = [origin, other].map { Browser.captureKey($0, .camera) }
        defer { keys.forEach(Store.settings.removeObject) }
        keys.forEach { Store.settings.set(true, forKey: $0) }
        try window { browser in
            let (_, live) = tab(on: "https://\(host)/call", in: browser)
            let (_, elsewhere) = tab(on: "https://\(host):4430/call", in: browser)
            #expect(live.camera.isEmpty && elsewhere.camera.isEmpty)
            SiteAnswers.forget(try #require(SiteAnswers.sites().first { $0.origin == origin }), browser: browser)
            #expect(live.camera == [.none] && live.microphone == [.none])
            #expect(elsewhere.camera.isEmpty && elsewhere.microphone.isEmpty)
            #expect(Store.settings.object(forKey: keys[0]) == nil)
            #expect(Store.settings.object(forKey: keys[1]) as? Bool == true)
        }
    }

    @Test func forgettingASiteWithNoCameraAnswerLeavesItsCameraOn() throws {
        let host = Self.host("answers-visit"), origin = "https://\(host):443"
        defer { Store.settings.removeObject(forKey: Browser.locationKey(origin)) }
        Store.settings.set(true, forKey: Browser.locationKey(origin))
        try window { browser in
            // Allowed for this visit only: nothing saved, so nothing to take back.
            let (_, live) = tab(on: "https://\(host)/call", in: browser)
            SiteAnswers.forget(try #require(SiteAnswers.sites().first { $0.origin == origin }), browser: browser)
            #expect(live.camera.isEmpty && live.microphone.isEmpty)
            #expect(Store.settings.object(forKey: Browser.locationKey(origin)) == nil)
        }
    }

    @Test func aSiteNotificationIsAlsoForgottenWithWebKit() throws {
        let host = Self.host("answers-notice"), origin = "https://\(host):443"
        defer { SiteNotices.forget(origin) }
        SiteNotices.remember(origin, false)
        #expect(SiteNotices.policies()[SiteNotices.webKitOrigin(origin)] == false)
        try window { SiteAnswers.forget(try #require(SiteAnswers.sites().first { $0.origin == origin }), browser: $0) }
        #expect(SiteNotices.said(origin) == nil)
        #expect(SiteNotices.policies()[SiteNotices.webKitOrigin(origin)] == nil)
        #expect(!SiteNotices.sites().contains { $0.origin == origin })
    }

    @Test func forgetAllLeavesNoAnswer() async throws {
        let host = Self.host("answers-all"), origin = "https://\(host):443", other = "http://\(host):8080"
        // Spelled as nothing writes them now: not listed, and still gone.
        let stray = ["capture.\(origin)|9", "notifications.nonsense-\(host)", "location.\(host)"]
        // The screenshot's look begins as a camera's answer does, and is not one.
        let look = Store.settings.object(forKey: CaptureStyle.key)
        defer {
            unsay(origin, host: host)
            unsay(other, host: host)
            stray.forEach(Store.settings.removeObject)
            Store.settings.set(look, forKey: CaptureStyle.key)
        }
        await alone()
        sayEverything(origin, host: host)
        Store.settings.set(Data([7]), forKey: CaptureStyle.key)
        Store.settings.set(true, forKey: Browser.locationKey(other))
        Store.settings.set(true, forKey: stray[0])
        Store.settings.set(true, forKey: stray[1])
        Store.settings.set("maybe", forKey: stray[2])
        #expect(SiteAnswers.sites().filter { $0.origin.contains(host) }.count == 2)
        window { browser in
            let (_, live) = tab(on: "https://\(host)/call", in: browser)
            SiteAnswers.forgetAll(browser: browser)
            #expect(live.camera == [.none] && live.microphone == [.none])
        }
        #expect(SiteAnswers.sites().isEmpty)
        #expect(Self.kept().isEmpty)
        #expect(Store.settings.data(forKey: CaptureStyle.key) == Data([7]))
        #expect(SiteNotices.sites().isEmpty)
        #expect(LocalNetwork.said(origin, .loopback) == nil)
        #expect(!WindowGate.allows(host))
        #expect(SiteDownloads.many(for: host) == nil)
    }

    /// "Always open this kind of link in its app", ticked on a site's card,
    /// is a site's answer too: a reset takes it, so the site asks again.
    @Test func aResetAlsoForgetsLinksAlwaysOpenedInTheirApp() async throws {
        let host = Self.host("answers-app"), key = "open.\(Browser.site(host))|zoommtg"
        defer { Store.settings.removeObject(forKey: key) }
        await alone()
        Store.settings.set(true, forKey: key)
        #expect(SiteAnswers.keeps(key))
        #expect(!SiteAnswers.keeps("open.something"), "only a site's answer, never a plain setting named alike")
        window { SiteAnswers.forgetAll(browser: $0) }
        #expect(Store.settings.object(forKey: key) == nil)
    }

    /// What a site was told only until Opal quits, a no to the local
    /// network and an answer about a download nobody clicked for, goes with
    /// a reset too: the card says every site asks again.
    @Test func aResetAlsoForgetsWhatWasSaidUntilQuit() async throws {
        let host = Self.host("answers-quit"), origin = "https://\(host):443"
        defer {
            LocalNetwork.forget(origin, .loopback)
            SiteDownloads.forgetSaid()
        }
        await alone()
        LocalNetwork.remember(origin, .loopback, false)
        SiteDownloads.remember(host, false)
        #expect(LocalNetwork.said(origin, .loopback) == false)
        #expect(SiteDownloads.answer(for: host) == false)
        window { SiteAnswers.forgetAll(browser: $0) }
        #expect(LocalNetwork.said(origin, .loopback) == nil)
        #expect(SiteDownloads.answer(for: host) == nil)
    }

    @Test func aResetIsToldAsRemovals() async throws {
        SyncShapes.register()
        let host = Self.host("answers-sync"), origin = "https://\(host):443"
        // The three kinds that follow you between Macs.
        let keys = [Browser.captureKey(origin, .camera), Browser.captureKey(origin, .microphone),
                    Browser.locationKey(origin), SiteNotices.key(origin)]
        defer { unsay(origin, host: host) }
        await alone()
        sayEverything(origin, host: host)
        #expect(keys.allSatisfy(SyncShapes.syncs))

        let mac = try Journal(path: nil, device: "a"), other = try Journal(path: nil, device: "b")
        let setting = { (key: String) in SyncKit.Record.Key(collection: SyncShapes.setting, id: key) }
        try SyncShapes.reconcileSettings(mac, Store.settings.dictionaryRepresentation(), addons: true)
        let told = mac.pending()
        _ = try other.receive(told.map { ($0.record, 1) })
        try mac.sent(told.map { ($0.record, 1) })
        #expect(keys.allSatisfy { other.record(setting($0))?.alive() == true })

        window { SiteAnswers.forgetAll(browser: $0) }
        let after = Store.settings.dictionaryRepresentation()
        #expect(keys.allSatisfy { after[$0] == nil })
        #expect(SyncShapes.settings(after).keys.allSatisfy { key in !["capture.", "location.", "notifications."].contains { key.hasPrefix($0) } })

        // Told as each key's removal, which the other Mac takes: nothing is
        // left there to come back from.
        try SyncShapes.reconcileSettings(mac, after, addons: true)
        let removals = mac.pending()
        #expect(Set(keys).isSubset(of: Set(removals.map { $0.record.id })))
        #expect(keys.allSatisfy { mac.record(setting($0))?.alive() == false })
        _ = try other.receive(removals.map { ($0.record, 2) })
        #expect(keys.allSatisfy { other.record(setting($0))?.alive() == false })
        #expect(Set(other.living(SyncShapes.setting).map(\.id)).isDisjoint(with: keys))
    }

    @Test func nothingIsForgottenUntilSomeoneForgets() throws {
        let host = Self.host("answers-read"), origin = "https://\(host):443"
        defer { unsay(origin, host: host) }
        sayEverything(origin, host: host)
        let before = Store.settings.dictionaryRepresentation().filter { $0.key.contains(host) }.mapValues { "\($0)" }
        let wanted = ChromiumPermissions.wanted().filter { $0.key.contains(host) }
        #expect(said(SiteAnswers.sites().first { $0.origin == origin }) == Self.everything)
        // Reading the list wrote nothing, and Chromium is told what it was.
        #expect(Store.settings.dictionaryRepresentation().filter { $0.key.contains(host) }.mapValues { "\($0)" } == before)
        #expect(ChromiumPermissions.wanted().filter { $0.key.contains(host) } == wanted)
        #expect(wanted["https://\(host)|camera"] == "allow" && wanted["https://\(host)|microphone"] == "block")
        #expect(wanted["https://\(host)|location"] == "block" && wanted["https://\(host)|notifications"] == "allow")
        #expect(wanted["https://\(host)|clipboard"] == "allow" && wanted["https://\(host)|loopback-network"] == "allow")
        #expect(wanted["https://\(host)|popups"] == "allow" && wanted["https://www.\(host)|popups"] == "allow")
        #expect(wanted["https://\(host)|automatic-downloads"] == "block")
    }
}
