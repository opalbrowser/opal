import AppKit
import Foundation
import Testing
import WebKit
@testable import Opal

/// chrome.storage.session lasts for the browser's session in Chrome, and a
/// worker restarted there finds it as it was. A restart Opal makes itself
/// (revive) must not empty it: a password manager keeps its unlocked
/// session there.
@MainActor
@Suite(.serialized)
struct ExtensionSessionKeptTests {
    /// Runs `body` in a blank page of the extension's own, where its
    /// storage is.
    private func run(_ body: String, in context: WKWebExtensionContext, arguments: [String: Any] = [:]) async throws -> Any? {
        let configuration = try #require(context.webViewConfiguration)
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: configuration)
        page.loadHTMLString("<!doctype html>", baseURL: context.baseURL)
        for _ in 0..<200 {
            if !page.isLoading,
               (try? await page.evaluateJavaScript("typeof chrome === 'object' && !!(chrome.storage && chrome.storage.session)")) as? Bool == true { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return try await page.callAsyncJavaScript(body, arguments: arguments, contentWorld: .page)
    }

    @Test func aRestartOpalMakesKeepsSessionStorage() async throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let signIn = UUID()
        let id = String((0..<32).map { _ in "abcdefghijklmnop".randomElement()! })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("opal-session-\(UUID())", isDirectory: true)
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
        // The worker writes down what the session held each time it starts,
        // asked both ways, for a promise and with a callback.
        let worker = """
        chrome.storage.session.get(null).then((held) => {
          chrome.storage.session.get(["unlocked"], (again) => {
            chrome.storage.local.get("starts").then((kept) => {
              const found = Object.keys(held).sort().join(",") + "|" + Object.keys(again || {}).join(",");
              chrome.storage.local.set({ starts: (kept.starts || []).concat([found]) });
            });
          });
        });
        chrome.runtime.onMessage.addListener(() => {});
        """
        try Data(worker.utf8).write(to: staged.appendingPathComponent("worker.js"))
        let manifest: [String: Any] = [
            "manifest_version": 3, "name": "Session kept", "version": "1.0",
            "permissions": ["storage"], "background": ["service_worker": "worker.js"],
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: staged.appendingPathComponent("manifest.json"))
        let found = try await WKWebExtension(resourceBaseURL: staged)
        let loaded = try await owner.admit(staged, as: id, fromStore: false,
                                           finalFolder: Extensions.folder(for: id), confirm: false, quiet: true,
                                           synced: .init(enabled: true, pinned: false, allowed: Extensions.grants(found, in: staged)))
        #expect(loaded)
        let before = try #require(owner.contexts[id])
        #expect(before.isLoaded)

        _ = try await run("await chrome.storage.session.set({ unlocked: 'key-1', nested: { n: 7, list: [1, 'two', null] } })", in: before)
        let written = try await run("return await chrome.storage.session.get(null)", in: before) as? [String: Any]
        #expect(written?["unlocked"] as? String == "key-1")
        // The worker's first start, at the install, is written down by now.
        var startsBefore = 0
        for _ in 0..<40 {
            startsBefore = (try await run("return (await chrome.storage.local.get('starts')).starts || []", in: before) as? [String] ?? []).count
            if startsBefore > 0 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(startsBefore >= 1)

        owner.revive(id, because: "a test")

        // The restart, then what it gives back, within a few seconds.
        var after: WKWebExtensionContext?
        var read: [String: Any] = [:]
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(250))
            guard let now = owner.contexts[id], now !== before, now.isLoaded else { continue }
            after = now
            read = (try? await run("return await chrome.storage.session.get(null)", in: now)) as? [String: Any] ?? [:]
            if !read.isEmpty { break }
        }
        let context = try #require(after, "the extension never came back")
        #expect(read["unlocked"] as? String == "key-1", "session storage after the restart: \(read)")
        let nested = read["nested"] as? [String: Any]
        #expect(nested?["n"] as? Int == 7)
        #expect((nested?["list"] as? [Any])?.count == 3)

        // WebKit starts the worker as the extension loads again: it found
        // the area as it was, not empty with what it held on its way.
        var starts: [String] = []
        for _ in 0..<40 {
            starts = try await run("return (await chrome.storage.local.get('starts')).starts || []", in: context) as? [String] ?? []
            if starts.count > startsBefore { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        print("OPAL_SESSION worker starts saw: \(starts)")
        #expect(starts.count > startsBefore, "the worker never started again")
        #expect(starts.last == "nested,unlocked|unlocked", "the worker's start after the restart found: \(starts)")

        // What the extension has set again meanwhile is not written over.
        _ = try await run("await chrome.storage.session.set({ unlocked: 'key-2' })", in: context)
        #expect(await ExtensionSession.giveBack(["unlocked": "key-1", "other": true], to: context))
        let now = try await run("return await chrome.storage.session.get(null)", in: context) as? [String: Any]
        #expect(now?["unlocked"] as? String == "key-2")
        #expect(now?["other"] as? Bool == true)
        #expect(await ExtensionSession.held(by: context)?["unlocked"] as? String == "key-2")
    }

    /// Turned off and on again is not a restart of Opal's making: the area
    /// starts empty, as it does in Chrome.
    @Test func turnedOffAndOnStartsEmpty() async throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let signIn = UUID()
        let id = String((0..<32).map { _ in "abcdefghijklmnop".randomElement()! })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("opal-session-\(UUID())", isDirectory: true)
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
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Session off", "version": "1.0", "permissions": ["storage"]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: staged.appendingPathComponent("manifest.json"))
        let found = try await WKWebExtension(resourceBaseURL: staged)
        #expect(try await owner.admit(staged, as: id, fromStore: false,
                                      finalFolder: Extensions.folder(for: id), confirm: false, quiet: true,
                                      synced: .init(enabled: true, pinned: false, allowed: Extensions.grants(found, in: staged))))
        let before = try #require(owner.contexts[id])
        _ = try await run("await chrome.storage.session.set({ unlocked: 'key-1' })", in: before)
        owner.setEnabled(id, false)
        #expect(owner.contexts[id] == nil)
        owner.setEnabled(id, true)
        var after: WKWebExtensionContext?
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(250))
            if let now = owner.contexts[id], now.isLoaded { after = now; break }
        }
        let context = try #require(after, "the extension never came back")
        let read = try await run("return await chrome.storage.session.get(null)", in: context) as? [String: Any]
        #expect(read?.isEmpty == true, "session storage after off and on: \(String(describing: read))")
    }
}
