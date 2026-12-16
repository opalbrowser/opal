import AppKit
import Foundation
import Testing
import WebKit
@testable import Opal

/// Which of an extension's site patterns are granted: as few as reach the
/// same pages, and never one fewer.
@MainActor
@Suite(.serialized)
struct ExtensionPatternsTests {
    private func pattern(_ string: String) throws -> WKWebExtension.MatchPattern {
        try WKWebExtension.MatchPattern(string: string)
    }

    private func context(hosts: [String]) async throws -> (WKWebExtensionContext, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-patterns-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Patterns", "version": "1.0", "host_permissions": hosts]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        return (WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder)), folder)
    }

    private func granted(_ context: WKWebExtensionContext) -> Set<String> {
        Set(context.grantedPermissionMatchPatterns.keys.map(\.string))
    }

    private let everything = Extensions.AccessPlan(access: .asked, allowed: [], blocked: [], choices: [:])

    /// WebKit's `matches` compares two patterns' hosts without their "*.",
    /// so to it a named host takes in the pattern for its subdomains. Left
    /// out as covered, news.example.com was never reached.
    @Test func aNamedHostDoesNotStandInForItsSubdomains() async throws {
        let (context, folder) = try await context(hosts: ["https://example.com/*", "https://*.example.com/news/*"])
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = Extensions.apply(everything, to: context)
        // The subdomains' pattern for its whole host takes in the named one.
        #expect(granted(context) == ["https://*.example.com/*"])
        #expect(context.hasAccess(to: URL(string: "https://example.com/page")!))
        #expect(context.hasAccess(to: URL(string: "https://news.example.com/news/today")!))

        // Neither inside the other, by scheme one way and by host the other: both stay.
        let (other, second) = try await self.context(hosts: ["*://example.com/*", "https://*.example.com/*"])
        defer { try? FileManager.default.removeItem(at: second) }
        _ = Extensions.apply(everything, to: other)
        #expect(granted(other) == ["*://example.com/*", "https://*.example.com/*"])
        #expect(other.hasAccess(to: URL(string: "http://example.com/page")!))
        #expect(other.hasAccess(to: URL(string: "https://news.example.com/today")!))
    }

    /// Taken from an extension told to wait to be pressed, the whole-host
    /// grant goes with the patterns it stood for.
    @Test func whatWasGivenForAWholeHostIsTakenBack() async throws {
        let (context, folder) = try await context(hosts: ["https://shop.example/a/*", "https://shop.example/b/*"])
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = Extensions.apply(everything, to: context)
        #expect(granted(context) == ["https://shop.example/*"])
        var waiting = everything
        waiting.access = .click
        let taken = Extensions.apply(waiting, to: context)
        #expect(granted(context).isEmpty)
        #expect(!context.hasAccess(to: URL(string: "https://shop.example/a/1")!))
        #expect(Set(taken) == ["https://shop.example/a/*", "https://shop.example/b/*", "https://shop.example/*"])
    }

    /// A site kept from it by choice is not reached by widening its neighbor.
    @Test func aPathIsNotWidenedOverWhatIsKeptFromIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-patterns-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Named by a content script as well, so kept from it is only not
        // given: a refusal would take the host's other grant with it.
        try Data("void 0".utf8).write(to: folder.appendingPathComponent("a.js"))
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Kept", "version": "1.0",
                                       "host_permissions": ["https://shop.example/public/*"],
                                       "optional_host_permissions": ["https://shop.example/account/*"],
                                       "content_scripts": [["matches": ["https://shop.example/account/*"], "js": ["a.js"]]]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
        var plan = everything
        plan.choices = ["https://shop.example/account/*": false]
        _ = Extensions.apply(plan, to: context)
        // WebKit takes the host's other grant with what is kept from it, as
        // it did before whole hosts were given (macOS 26.6): nothing wider
        // may come of it here.
        #expect(!granted(context).contains("https://shop.example/*"))
        #expect(!context.hasAccess(to: URL(string: "https://shop.example/account/1")!))
        // Chosen after all, the host is one grant.
        plan.choices = ["https://shop.example/account/*": true]
        _ = Extensions.apply(plan, to: context)
        #expect(granted(context) == ["https://shop.example/*"])
        #expect(context.hasAccess(to: URL(string: "https://shop.example/account/1")!))
    }

    /// What is covered is still left out: the wildcard's named hosts, a
    /// site's narrower paths, a scheme inside "*".
    @Test func coveredPatternsAreStillLeftOut() async throws {
        let (context, folder) = try await context(hosts: [
            "https://*.example.com/*", "https://www.example.com/*", "https://www.example.com/embed/*",
            "*://video.test/*", "https://video.test/watch*", "http://video.test/*",
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = Extensions.apply(everything, to: context)
        #expect(granted(context) == ["https://*.example.com/*", "*://video.test/*"])
        for page in ["https://www.example.com/embed/1", "https://example.com/", "https://video.test/watch?v=1", "http://video.test/"] {
            #expect(context.hasAccess(to: URL(string: page)!), "\(page)")
        }
    }

    /// Through the real install and load: a site named by many of its paths
    /// (a shop's pages, a forge's views) was granted path by path, WebKit
    /// copied every content script once for each, and past the script
    /// budget the extension did not load at all.
    @Test func anExtensionNamingManyPathsOfOneSiteLoads() async throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let signIn = UUID()
        let id = String((0..<32).map { _ in "abcdefghijklmnop".randomElement()! })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("opal-paths-\(UUID())", isDirectory: true)
        let staged = root.appendingPathComponent("staged", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: Extensions.folder, withIntermediateDirectories: true)
        let owner = Extensions(signIn: signIn)
        defer {
            owner.remove(id)
            owner.shutDown()
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: Extensions.signIns.appendingPathComponent(signIn.uuidString, isDirectory: true))
        }
        let files = (0..<6).map { "s\($0).js" }
        for name in files { try Data("void 0".utf8).write(to: staged.appendingPathComponent(name)) }
        let paths = (0..<50).map { "https://shop.example/section\($0)/*" }
        let manifest: [String: Any] = [
            "manifest_version": 3, "name": "Many paths", "version": "1.0",
            "content_scripts": [["matches": paths, "js": files]],
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: staged.appendingPathComponent("manifest.json"))
        let found = try await WKWebExtension(resourceBaseURL: staged)
        let loaded = try await owner.admit(staged, as: id, fromStore: false,
                                           finalFolder: Extensions.folder(for: id), confirm: false, quiet: true,
                                           synced: .init(enabled: true, pinned: false, allowed: Extensions.grants(found, in: staged)))
        #expect(loaded)
        let context = try #require(owner.contexts[id])
        #expect(context.isLoaded)
        #expect(granted(context) == ["https://shop.example/*"])
        #expect(context.hasAccess(to: URL(string: "https://shop.example/section7/item")!))
        #expect(!context.hasAccess(to: URL(string: "https://other.example/section7/item")!))
        let groups = try WebKitIPCBoundary.catalogGroups(at: Extensions.folder(for: id))
        let copies = WebKitIPCBoundary.injectedScripts(groups, grants: WebKitIPCBoundary.Grants(context))
        #expect(copies <= 2 * (files.count + 2), "\(copies) copies")
    }

    @Test func coversIsAboutTheAddressesReached() throws {
        func covers(_ outer: String, _ inner: String) throws -> Bool {
            ExtensionPatterns.covers(try pattern(outer), try pattern(inner))
        }
        #expect(try covers("https://*.example.com/*", "https://www.example.com/*"))
        #expect(try covers("https://*.example.com/*", "https://example.com/a/*"))
        #expect(try covers("https://*.example.com/*", "https://*.news.example.com/*"))
        #expect(try covers("https://example.com/*", "https://example.com/embed/*"))
        #expect(try covers("*://example.com/*", "https://example.com/*"))
        #expect(try covers("*://*/*", "https://example.com/*"))
        #expect(try covers("<all_urls>", "https://example.com/*"))
        #expect(try covers("https://example.com/*", "https://example.com/*"))
        // The subdomains' pattern reaches hosts the named one does not.
        #expect(try !covers("https://example.com/*", "https://*.example.com/news/*"))
        #expect(try !covers("https://example.com/*", "https://*.example.com/*"))
        #expect(try !covers("https://www.example.com/*", "https://*.example.com/*"))
        #expect(try !covers("https://*.example.com/*", "https://notexample.com/*"))
        #expect(try !covers("https://*.example.com/*", "https://*/*"))
        #expect(try !covers("https://example.com/embed/*", "https://example.com/*"))
        #expect(try !covers("https://example.com/*", "*://example.com/*"))
        #expect(try !covers("https://example.com/*", "http://example.com/*"))
        #expect(try !covers("https://example.com/*", "<all_urls>"))
    }

    @Test func fewestKeepsOneOfTwoAlike() throws {
        let kept = ExtensionPatterns.fewest(try [
            "https://*.example.com/*", "https://www.example.com/*", "https://*.example.com/*",
            "https://example.com/*", "https://other.test/a/*", "https://other.test/b/*",
        ].map(pattern)).map(\.string)
        #expect(kept == ["https://*.example.com/*", "https://other.test/a/*", "https://other.test/b/*"])
    }
}
