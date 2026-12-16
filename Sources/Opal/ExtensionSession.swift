import WebKit

/// chrome.storage.session through a restart Opal makes itself.
///
/// The area lasts for the browser's session in Chrome, and Chrome never
/// empties it when it restarts a worker. WebKit keeps it with the loaded
/// context and empties it at unload, so a restart Opal made (revive: a
/// worker that would not start) emptied it in the middle of a day, and a
/// password manager, which keeps its unlocked session there, was locked
/// again. What the area held is read first, from a blank page of the
/// extension's own (its pages and worker share the area), kept in memory
/// only, and given back once the extension is loaded again.
///
/// A switch turned off, an update, a removal and a quit still empty it, as
/// they do in Chrome.
///
/// From Search (Sources/Search/Extensions.swift: sessionStorage(of:),
/// restoreSessionStorage and HiddenPage), MIT License, Copyright (c) 2026
/// Office Commun. Added here: the read and the write are given up after a
/// few seconds as the page's load is, so a page that never answers can't
/// hold up the restart; and the worker's first word to the area waits for
/// what is given back (below).
@MainActor
enum ExtensionSession {
    /// What an extension holds there, or nil when it can't be read within
    /// a few seconds. Never written anywhere.
    static func held(by context: WKWebExtensionContext) async -> [String: Any]? {
        guard context.isLoaded, let configuration = context.webViewConfiguration else { return nil }
        let page = Page(configuration)
        guard await page.loadBlank(at: context.baseURL, within: 3) else { return nil }
        // As text: what JSON holds is what the area holds, and nothing is
        // changed on its way through Swift.
        let text = await page.run(
            "return typeof chrome !== 'undefined' && chrome.storage && chrome.storage.session ? JSON.stringify(await chrome.storage.session.get(null)) : null",
            as: String.self, within: 3)
        guard let text, let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return nil }
        return value as? [String: Any]
    }

    /// Given back after a restart: a key the extension has set again
    /// meanwhile keeps what it was set to. Whether it was written.
    @discardableResult
    static func giveBack(_ kept: [String: Any], to context: WKWebExtensionContext) async -> Bool {
        guard !kept.isEmpty, context.isLoaded, let configuration = context.webViewConfiguration,
              let data = try? JSONSerialization.data(withJSONObject: kept), let text = String(data: data, encoding: .utf8)
        else { return false }
        let page = Page(configuration)
        guard await page.loadBlank(at: context.baseURL, within: 3) else { return false }
        return await page.run(
            """
            const kept = JSON.parse(text);
            const now = await chrome.storage.session.get(null);
            const back = {};
            for (const key of Object.keys(kept)) if (!(key in now)) back[key] = kept[key];
            await chrome.storage.session.set(back);
            return true;
            """,
            arguments: ["text": text], as: Bool.self, within: 3) == true
    }

    // MARK: the worker waits its turn

    // WebKit starts the worker as the extension loads, the same moment the
    // giving back begins, and the worker was first every time in the app:
    // it read an empty area at its start and what it held arrived after.
    // So a restart that has something to give back says so before it
    // loads the extension, and the shim holds the background's first word
    // to chrome.storage.session until it is done ("session.given" in
    // extension-shims.js, which gives up after four seconds on its own).

    private struct Turn: Hashable {
        let owner: ObjectIdentifier
        let id: String
    }
    /// Restarts with something to give back, and who waits for each.
    private static var turns: [Turn: [CheckedContinuation<Void, Never>]] = [:]

    /// Before the extension is loaded again.
    static func expect(_ owner: Extensions, _ id: String) {
        let turn = Turn(owner: ObjectIdentifier(owner), id: id)
        if turns[turn] == nil { turns[turn] = [] }
    }

    /// Given back, or not to be: whoever waited goes on.
    static func settle(_ owner: Extensions, _ id: String) {
        for waiting in turns.removeValue(forKey: Turn(owner: ObjectIdentifier(owner), id: id)) ?? [] { waiting.resume() }
    }

    /// Returns at once unless a restart is giving something back.
    static func given(_ owner: Extensions, _ id: String) async {
        let turn = Turn(owner: ObjectIdentifier(owner), id: id)
        guard turns[turn] != nil else { return }
        await withCheckedContinuation { turns[turn]?.append($0) }
    }

    /// A page no one sees, of the extension's own: its APIs are there.
    @MainActor
    private final class Page: NSObject, WKNavigationDelegate {
        let web: WKWebView
        private var loaded: CheckedContinuation<Bool, Never>?

        init(_ configuration: WKWebViewConfiguration) {
            web = WKWebView(frame: .zero, configuration: configuration)
            super.init()
            web.navigationDelegate = self
        }

        /// Whether an empty page at `base` loaded within `limit` seconds.
        func loadBlank(at base: URL, within limit: TimeInterval) async -> Bool {
            await withCheckedContinuation { done in
                loaded = done
                web.loadHTMLString("<!doctype html>", baseURL: base)
                DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
                    MainActor.assumeIsolated { self?.finish(false) }
                }
            }
        }

        /// What `body` returned there, or nil when it threw, returned
        /// something else or took longer than `limit` seconds.
        func run<T: Sendable>(_ body: String, arguments: [String: Any] = [:], as: T.Type, within limit: TimeInterval) async -> T? {
            let once = Once()
            return await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
                web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
                    guard !once.done else { return }
                    once.done = true
                    done.resume(returning: (try? result.get()) as? T)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + limit) {
                    MainActor.assumeIsolated {
                        guard !once.done else { return }
                        once.done = true
                        done.resume(returning: nil)
                    }
                }
            }
        }

        private func finish(_ ok: Bool) {
            loaded?.resume(returning: ok)
            loaded = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    }

    @MainActor private final class Once { var done = false }
}
