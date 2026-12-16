import AppKit
import Foundation
import Network
import Testing
import WebKit
@testable import Opal

// Cookie banners answered (Consent.swift): a page whose consent platform is
// OneTrust, with a Sourcepoint message in a frame from another origin, both
// served from this Mac. Opal turns both down while Settings › Privacy has
// it on, and leaves both alone when it is off or paused for the site.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct ConsentTests {
    private static let key = "pages.consent"
    private static let pausedKey = "pages.consent.paused"

    private func browser() -> (Browser, UUID) {
        let id = UUID()
        return (Browser(windowID: id), id)
    }

    private func done(_ browser: Browser, _ id: UUID) {
        for page in browser.tabs { page.close() }
        try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
        Store.settings.removeObject(forKey: Self.key)
        Store.settings.removeObject(forKey: Self.pausedKey)
    }

    /// A tab showing the fixture, armed as a tab going there is.
    private func open(_ browser: Browser, _ url: URL) -> Tab {
        let tab = Tab(factory: .webKitOnly)
        browser.prepare(tab)
        browser.lay([tab])
        browser.activeID = tab.id
        tab.go(to: url)
        return tab
    }

    /// What the page and its frame said they were answered, "" for nothing yet.
    private func answers(_ tab: Tab) async -> (page: String, frame: String, banner: String) {
        let said = (try? await tab.page.fixtureExpression("""
        [document.documentElement.dataset.consent || '', document.documentElement.dataset.frameConsent || '',
         getComputedStyle(document.getElementById('onetrust-banner-sdk')).display].join('|')
        """)) as? String ?? "||"
        let parts = said.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return (parts[0], parts.count > 1 ? parts[1] : "", parts.count > 2 ? parts[2] : "")
    }

    @Test func aBannerIsTurnedDownInThePageAndInItsFrame() async throws {
        let server = try ConsentServer()
        defer { server.stop() }
        let (browser, id) = browser()
        defer { done(browser, id) }
        Store.settings.removeObject(forKey: Self.key)
        let tab = open(browser, server.url("/"))
        var said = await answers(tab)
        for _ in 0..<200 where said.page.isEmpty || said.frame.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            said = await answers(tab)
        }
        #expect(said.page == "reject")
        #expect(said.frame == "reject")
        #expect(said.banner == "none")
    }

    @Test func withTheSettingOffTheBannerStays() async throws {
        let server = try ConsentServer()
        defer { server.stop() }
        let (browser, id) = browser()
        defer { done(browser, id) }
        Store.settings.set(false, forKey: Self.key)
        let tab = open(browser, server.url("/"))
        try await server.served("/index.html")
        // Longer than an answer takes with it on (a second or two).
        try await Task.sleep(for: .seconds(5))
        let said = await answers(tab)
        #expect(said.page == "")
        #expect(said.frame == "")
        #expect(said.banner == "block")
    }

    @Test func pausedForTheSiteTheBannerStays() async throws {
        let server = try ConsentServer()
        defer { server.stop() }
        let (browser, id) = browser()
        defer { done(browser, id) }
        Store.settings.removeObject(forKey: Self.key)
        Store.settings.set(["127.0.0.1"], forKey: Self.pausedKey)
        let tab = open(browser, server.url("/"))
        try await server.served("/index.html")
        try await Task.sleep(for: .seconds(5))
        let said = await answers(tab)
        #expect(said.page == "")
        #expect(said.frame == "")
        #expect(said.banner == "block")
    }

    /// A check autoconsent asks for runs by its id, in the page's world,
    /// from the snippets that came with it: the code sent with an id, and
    /// an id it doesn't have, run nothing.
    @Test func onlyKnownChecksRunInThePage() async throws {
        let server = try ConsentServer()
        defer { server.stop() }
        let (browser, id) = browser()
        defer { done(browser, id) }
        Store.settings.removeObject(forKey: Self.key)
        let tab = open(browser, server.url("/plain"))
        try await server.served("/plain")
        func ask(_ snippet: String) async throws -> String? {
            try await tab.page.fixtureFunction("""
            return await window.webkit.messageHandlers.opalConsent.postMessage(
              { type: 'eval', id: 'check-1', snippetId: snippet, code: 'document.title = "ran"; true' });
            """, arguments: ["snippet": snippet], world: .named("opal-consent")) as? String
        }
        var known: String?
        for _ in 0..<100 where known == nil {
            known = try? await ask("EVAL_COOKIEBOT_1")
            if known == nil { try await Task.sleep(for: .milliseconds(50)) }
        }
        let answer = try #require(known)
        let parsed = try #require(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
        #expect(parsed["type"] as? String == "evalResp")
        #expect(parsed["id"] as? String == "check-1")
        // window.Cookiebot is the page's own, seen only from its world.
        #expect(parsed["result"] as? Bool == true)
        let unknown = try #require(try await ask("EVAL_NOT_ONE_OF_THEM"))
        let refused = try #require(JSONSerialization.jsonObject(with: Data(unknown.utf8)) as? [String: Any])
        #expect(refused["result"] as? Bool == false)
        #expect(try await tab.page.fixtureExpression("document.title") as? String == "Plain")
    }

    /// One script more, in every frame from the document's start, within
    /// what WebKit's boundary lets Opal send a page.
    @Test func theScriptCostsOneSlotOfTheAllowance() throws {
        WebKitIPCBoundary.install()
        let (browser, id) = browser()
        defer { done(browser, id) }
        let tab = browser.open(URL(string: "about:blank#consent")!, foreground: true)
        Store.settings.set(false, forKey: Self.key)
        let without = PageScripts.list(for: tab, .init(host: "news.test", css: ""))
        Store.settings.removeObject(forKey: Self.key)
        let with = PageScripts.list(for: tab, .init(host: "news.test", css: ""))
        #expect(with.count == without.count + 1)
        let added = with.filter { script in !without.contains { $0 === script } }
        let script = try #require(added.first)
        #expect(added.count == 1)
        #expect(script.source.contains("autoconsentSendMessage"))
        #expect(script.injectionTime == .atDocumentStart)
        #expect(!script.isForMainFrameOnly)
        // The same object every time, so arming between sites sends nothing new.
        #expect(PageScripts.list(for: tab, .init(host: "shop.test", css: "")).contains { $0 === script })

        let controller = WKUserContentController()
        PageScripts.fit(controller, without)
        #expect(WebKitIPCBoundary.admits(script, into: controller.userScripts))
        let cost = 64 + script.source.utf16.count * 2
        let rest = controller.userScripts.reduce(0) { $0 + 64 + $1.source.utf16.count * 2 }
        print("consent script: \(cost / 1024) KB of \(WebKitIPCBoundary.byteLimit / 1024) KB; the rest of the list: \(rest / 1024) KB in \(without.count) scripts")
        #expect(cost < 450 * 1024)
        #expect(rest + cost < WebKitIPCBoundary.byteLimit / 2)
    }
}

/// The fixture's pages, from this Mac: the top page at 127.0.0.1, its
/// Sourcepoint message at localhost, another origin.
private final class ConsentServer: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var asked: [String] = []
    let port: UInt16

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in if case .ready = state { ready.signal() } }
        let box = Box()
        listener.newConnectionHandler = { connection in box.server?.serve(connection) }
        listener.start(queue: .global())
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port?.rawValue else { throw URLError(.cannotConnectToHost) }
        self.port = port
        box.server = self
    }

    private final class Box: @unchecked Sendable { weak var server: ConsentServer? }

    func stop() { listener.cancel() }

    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }

    /// Until `path` has been asked for.
    func served(_ path: String) async throws {
        for _ in 0..<200 {
            if seen(path) { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw URLError(.timedOut)
    }

    private func seen(_ path: String) -> Bool {
        lock.withLock { asked.contains { $0.hasPrefix(path) } }
    }

    private func page(_ path: String) -> String {
        if path.hasPrefix("/index.html") {
            // Sourcepoint's message, as its frame shows it.
            return """
            <!doctype html><html><head><meta charset=utf-8><title>Message</title></head><body>
            <div class="message-container"><p>We and our partners use cookies.</p>
            <button class="message-component message-button sp_choice_type_11" title="Accept">Accept</button>
            <button class="message-component message-button sp_choice_type_13" title="Reject">Reject</button></div>
            <script>
              function said(answer) { document.documentElement.dataset.consent = answer; parent.postMessage({ consent: answer }, '*'); }
              document.querySelector('.sp_choice_type_11').onclick = function () { said('accept'); };
              document.querySelector('.sp_choice_type_13').onclick = function () { said('reject'); };
            </script></body></html>
            """
        }
        if path.hasPrefix("/plain") {
            return "<!doctype html><html><head><meta charset=utf-8><title>Plain</title></head><body><p>Nothing to answer.</p>"
                + "<script>window.Cookiebot = { hasResponse: true };</script></body></html>"
        }
        // OneTrust's banner, as its script leaves it in the page.
        return """
        <!doctype html><html><head><meta charset=utf-8><title>Consent fixture</title></head><body>
        <h1>A page with a banner</h1>
        <iframe id="message" src="http://localhost:\(port)/index.html?message_id=1" width="600" height="300"></iframe>
        <div id="onetrust-consent-sdk"><div id="onetrust-banner-sdk" style="display:block;position:fixed;left:0;right:0;bottom:0;padding:20px;background:#fff;border-top:1px solid #000">
          <p>We use cookies to improve your experience.</p>
          <button id="onetrust-accept-btn-handler">Accept All Cookies</button>
          <button id="onetrust-reject-all-handler">Reject All</button>
        </div></div>
        <script>
          function said(answer) {
            document.documentElement.dataset.consent = answer;
            document.getElementById('onetrust-banner-sdk').style.display = 'none';
          }
          document.getElementById('onetrust-accept-btn-handler').onclick = function () { said('accept'); };
          document.getElementById('onetrust-reject-all-handler').onclick = function () { said('reject'); };
          addEventListener('message', function (e) { if (e.data && e.data.consent) document.documentElement.dataset.frameConsent = e.data.consent; });
        </script></body></html>
        """
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            lock.lock(); asked.append(path); lock.unlock()
            let found = path == "/" || path.hasPrefix("/index.html") || path.hasPrefix("/plain")
            let body = Data((found ? page(path) : "").utf8)
            var reply = Data("HTTP/1.1 \(found ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
            reply.append(body)
            connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
