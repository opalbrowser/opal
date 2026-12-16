import AppKit
import Foundation
import Testing
import WebKit
@testable import Opal

/// What WebKit does with an extension's content scripts on a page's
/// controller, with a real loaded context and a real page: how many copies
/// it makes for the sites granted, how often a script then runs, and what
/// survives the app clearing its own scripts. Synthetic extensions only.
@MainActor
@Suite(.serialized)
struct ExtensionScriptCopiesTests {
    /// A loaded extension and a page that carries its controller.
    @MainActor
    final class World {
        let folder: URL
        let extensions: WKWebExtensionController
        let context: WKWebExtensionContext
        let web: WKWebView
        var controller: WKUserContentController { web.configuration.userContentController }

        /// `scripts`: file name to source. `groups`: the manifest's content_scripts.
        /// `granted`: nil grants every pattern the manifest names, as written.
        init(scripts: [String: String], groups: [[String: Any]], hosts: [String] = [], granted: [String]?) async throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-copies-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var manifest: [String: Any] = ["manifest_version": 3, "name": "Copies", "version": "1.0", "content_scripts": groups]
            if !hosts.isEmpty { manifest["host_permissions"] = hosts }
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
            for (name, source) in scripts { try Data(source.utf8).write(to: folder.appendingPathComponent(name)) }
            let configuration = WKWebExtensionController.Configuration.nonPersistent()
            configuration.defaultWebsiteDataStore = .nonPersistent()
            extensions = WKWebExtensionController(configuration: configuration)
            context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
            context.hasAccessToPrivateData = true
            let patterns = try granted.map { try $0.map { try WKWebExtension.MatchPattern(string: $0) } }
                ?? Array(context.webExtension.allRequestedMatchPatterns)
            for pattern in patterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
            try extensions.load(context)
            let page = WKWebViewConfiguration()
            page.websiteDataStore = configuration.defaultWebsiteDataStore!
            page.webExtensionController = extensions
            web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), configuration: page)
        }

        func close() {
            try? extensions.unload(context)
            try? FileManager.default.removeItem(at: folder)
        }

        /// The controller's scripts once WebKit has added the extension's.
        func injected(atLeast count: Int = 1) async throws -> [WKUserScript] {
            for _ in 0..<200 {
                if controller.userScripts.count >= count { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            return controller.userScripts.map { $0 }
        }

        /// A document at `url`, without the network, and the value of `js` in it once loaded.
        func page(_ url: String, _ js: String) async throws -> Any? {
            web.loadHTMLString("<!doctype html><html><head><title>t</title></head><body><p>page</p></body></html>", baseURL: URL(string: url)!)
            for _ in 0..<400 {
                try await Task.sleep(for: .milliseconds(25))
                if !web.isLoading { break }
            }
            // document_idle scripts run a little after the load.
            try await Task.sleep(for: .milliseconds(300))
            return try await web.evaluateJavaScript(js)
        }
    }

    /// A content script that counts its own runs on the document.
    static func counting(_ name: String) -> String {
        "(function(){var r=document.documentElement;if(!r)return;r.setAttribute('data-\(name)',String(1+Number(r.getAttribute('data-\(name)')||0)));})();"
    }

    static func runs(_ name: String) -> String { "Number(document.documentElement.getAttribute('data-\(name)')||0)" }

    // MARK: - the browser's own scripts beside an extension's

    /// Upstream #1248: content scripts WebKit injects itself, more of them
    /// than the payload budget together, used up the allowance for the
    /// browser's own page scripts (forms, passkeys, floating video).
    @Test func ownScriptsAreAdmittedBesideHeavyExtensionScripts() async throws {
        WebKitIPCBoundary.install()
        let heavy = "/*" + String(repeating: String(repeating: "x", count: 1023) + "\n", count: 1600) + "*/"
        let world = try await World(scripts: ["a.js": Self.counting("a") + heavy, "b.js": Self.counting("b") + heavy, "c.js": Self.counting("c") + heavy],
                                    groups: [["matches": ["<all_urls>"], "js": ["a.js", "b.js", "c.js"], "run_at": "document_start"]],
                                    granted: ["<all_urls>"])
        defer { world.close() }
        let injected = try await world.injected(atLeast: 3)
        try #require(injected.count == 3)
        // Past the inline payload budget on their own, as three real extensions were on YouTube.
        #expect(!WebKitIPCBoundary.fits(injected.map { $0.source }))
        let own = WKUserScript(source: "window.opalOwn = 1", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        world.controller.addUserScript(own)
        #expect(world.controller.userScripts.contains { $0 === own })
        let ran = try await world.page("https://www.example.test/", "[window.opalOwn === 1, \(Self.runs("a")), \(Self.runs("c"))]") as? [Any]
        #expect(ran?.first as? Bool == true)
        #expect(ran?.dropFirst().compactMap { $0 as? Int } == [1, 1])
    }

    /// The same for the count: an extension's many small files leave the
    /// browser's own scripts their own count.
    @Test func ownScriptsAreAdmittedBesideManyExtensionScripts() async throws {
        WebKitIPCBoundary.install()
        let names = (0..<(WebKitIPCBoundary.scriptLimit + 20)).map { "s\($0).js" }
        let world = try await World(scripts: Dictionary(uniqueKeysWithValues: names.map { ($0, "void 0;") }),
                                    groups: [["matches": ["<all_urls>"], "js": names]], granted: ["<all_urls>"])
        defer { world.close() }
        let injected = try await world.injected(atLeast: names.count)
        try #require(injected.count == names.count)
        let own = WKUserScript(source: "window.opalOwn = 1", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        world.controller.addUserScript(own)
        #expect(world.controller.userScripts.contains { $0 === own })
        // The browser's own are still bounded, by their own count.
        for n in 0..<(WebKitIPCBoundary.scriptLimit + 5) {
            world.controller.addUserScript(WKUserScript(source: "void \(n)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        #expect(world.controller.userScripts.count == names.count + WebKitIPCBoundary.scriptLimit)
    }

    // MARK: - WebKit as it is on this Mac, and what Opal grants because of it

    private static let site: [[String: Any]] = [["matches": ["https://www.example.test/*"], "js": ["a.js"], "run_at": "document_start"]]

    private func strings(_ named: [String]) throws -> [String] {
        ExtensionPatterns.grants(try named.map { try WKWebExtension.MatchPattern(string: $0) }).map(\.string)
    }

    /// Lilo's WEBKIT-GAPS 99, seen on macOS 26.6: a wildcard grant beside
    /// the named host it covers makes two copies of a script for that host,
    /// and both run. Granted as Opal grants them, one copy, one run.
    @Test func aScriptRunsOnceUnderAWildcardAndItsNamedHost() async throws {
        let named = ["*://*.example.test/*", "https://www.example.test/*"]
        let raw = try await World(scripts: ["a.js": Self.counting("a")], groups: Self.site, granted: named)
        let rawScripts = try await raw.injected(atLeast: 2)
        let rawRuns = try await raw.page("https://www.example.test/", Self.runs("a")) as? Int
        raw.close()
        print("OPAL_COPIES wildcard-and-host as-named scripts=\(rawScripts.count) runs=\(rawRuns ?? -1)")
        #expect((rawRuns ?? 0) >= 1)

        #expect(try strings(named) == ["*://*.example.test/*"])
        let world = try await World(scripts: ["a.js": Self.counting("a")], groups: Self.site, granted: try strings(named))
        defer { world.close() }
        let scripts = try await world.injected()
        let ran = try await world.page("https://www.example.test/", Self.runs("a")) as? Int
        #expect(scripts.count == 1)
        #expect(ran == 1)
    }

    /// Two granted paths of one host, neither inside the other: on macOS
    /// 26.6 two copies, and both run in every page of the host the script
    /// names, the ones under neither path too. One grant of the host, once.
    @Test func aScriptRunsOnceUnderTwoPathsOfItsHost() async throws {
        let named = ["https://www.example.test/embed/*", "https://www.example.test/shorts/*"]
        let raw = try await World(scripts: ["a.js": Self.counting("a")], groups: Self.site, granted: named)
        let rawScripts = try await raw.injected(atLeast: 2)
        let rawEmbed = try await raw.page("https://www.example.test/embed/1", Self.runs("a")) as? Int
        let rawWatch = try await raw.page("https://www.example.test/watch", Self.runs("a")) as? Int
        raw.close()
        print("OPAL_COPIES two-paths as-named scripts=\(rawScripts.count) runs-embed=\(rawEmbed ?? -1) runs-watch=\(rawWatch ?? -1)")
        #expect((rawEmbed ?? 0) >= 1)

        #expect(try strings(named) == ["https://www.example.test/*"])
        let world = try await World(scripts: ["a.js": Self.counting("a")], groups: Self.site, granted: try strings(named))
        defer { world.close() }
        let scripts = try await world.injected()
        let embed = try await world.page("https://www.example.test/embed/1", Self.runs("a")) as? Int
        let watch = try await world.page("https://www.example.test/watch", Self.runs("a")) as? Int
        #expect(scripts.count == 1)
        #expect(embed == 1)
        #expect(watch == 1)
    }

    /// A site chosen in Settings was given as two patterns, the host and
    /// everything under it: two copies, and both ran in the host's own
    /// pages. "*.host" alone reaches the host too.
    @Test func aScriptRunsOnceOnAChosenSite() async throws {
        let groups: [[String: Any]] = [["matches": ["<all_urls>"], "js": ["a.js"], "run_at": "document_start"]]
        let both = Extensions.patterns(for: "shop.test").map(\.string)
        let raw = try await World(scripts: ["a.js": Self.counting("a")], groups: groups, granted: both)
        let rawScripts = try await raw.injected(atLeast: 2)
        let rawRuns = try await raw.page("https://shop.test/", Self.runs("a")) as? Int
        raw.close()
        print("OPAL_COPIES chosen-site both-patterns scripts=\(rawScripts.count) runs=\(rawRuns ?? -1)")
        #expect((rawRuns ?? 0) >= 1)

        let one = ExtensionPatterns.fewest(Extensions.patterns(for: "shop.test")).map(\.string)
        #expect(one == ["*://*.shop.test/*"])
        let world = try await World(scripts: ["a.js": Self.counting("a")], groups: groups, granted: one)
        defer { world.close() }
        let scripts = try await world.injected()
        #expect(scripts.count == 1)
        #expect(world.context.hasAccess(to: URL(string: "https://shop.test/cart")!))
        #expect(world.context.hasAccess(to: URL(string: "http://www.shop.test/")!))
        #expect(try await world.page("https://shop.test/", Self.runs("a")) as? Int == 1)
        #expect(try await world.page("https://www.shop.test/", Self.runs("a")) as? Int == 1)
        #expect(try await world.page("https://other.test/", Self.runs("a")) as? Int == 0)
    }

    /// What PageScripts.fit and the other callers of `removeAllUserScripts`
    /// rely on: WebKit keeps an extension's content scripts through it, on
    /// the controller and in the next document. Lilo's WEBKIT-GAPS 24 says
    /// an earlier WebKit dropped them for good; macOS 26.6 does not.
    @Test func clearingTheControllerKeepsExtensionScripts() async throws {
        let world = try await World(scripts: ["a.js": Self.counting("a")], groups: Self.site, granted: ["https://www.example.test/*"])
        defer { world.close() }
        let before = try await world.injected()
        try #require(before.count == 1)
        let first = try await world.page("https://www.example.test/one", Self.runs("a")) as? Int
        #expect(first == 1)
        let own = WKUserScript(source: "window.opalOwn = 1", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        for _ in 0..<3 {
            world.controller.removeAllUserScripts()
            let kept = world.controller.userScripts.map { $0 }
            #expect(kept.count == 1)
            #expect(kept.first === before.first)
            world.controller.addUserScript(own)
        }
        let second = try await world.page("https://www.example.test/two", Self.runs("a")) as? Int
        #expect(second == 1)
        #expect(try await world.web.evaluateJavaScript("window.opalOwn === 1") as? Bool == true)
    }
}
