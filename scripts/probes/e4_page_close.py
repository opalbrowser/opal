#!/usr/bin/env python3
"""Real WebKit close/OAuth fixture, with an owned ad hoc bundle and no network.

Actual Browser.pageClosed, WebKitQuestions.closed and Leaving wait/ACK bodies are extracted. The surrounding test tab
container replaces unrelated app state. This complements the full native suite.
"""
import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import uuid

parser = argparse.ArgumentParser()
parser.add_argument('--browser-source', type=Path)
parser.add_argument('--questions-source', type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
source = (args.browser_source or root / 'Sources/Opal/Browser.swift').read_text()
start = source.index('    func pageClosed(')
end = source.index('{', start) + 1
depth = 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
body = source[start:end]

def declaration(text, marker):
    start = text.index(marker); end = text.index('{', start) + 1; depth = 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}'); end += 1
    return text[start:end]

leaving = (root / 'Sources/Opal/LeavePage.swift').read_text()
questions = (args.questions_source or root / 'Sources/Opal/WebKitQuestions.swift').read_text()
helpers = '''
typealias PageView = FixturePage
@MainActor protocol PageEvents: AnyObject { func pageClosed(_ page: any PageHandle) }
@MainActor enum ClientCertificates { static func cancel(in view: WKWebView) {} }
@MainActor final class FixtureDocument { func didClose() {} }
@MainActor enum DocumentPiP { static func owning(page: WKWebView) -> FixtureDocument? { nil } }
@MainActor final class LinkWindow {
    let tab: Tab
    init(_ tab: Tab) { self.tab = tab }
    static func owning(page: WKWebView) -> LinkWindow? { nil }
    func close() {}
}
@MainActor enum Leaving {
''' + declaration(leaving, 'final class Wait {') + '''
    static var waits: [ObjectIdentifier: Wait] = [:]
    static var switchAsked = Set<ObjectIdentifier>()
''' + declaration(leaving, 'static func closed(') + '\n' + declaration(leaving, 'static func finish(') + '\n}'
helpers += '\n@MainActor enum WebKitQuestions {\n' + declaration(questions, 'static func closed(') + '\n}\n'
swift = r'''
import AppKit
import WebKit

protocol PageHandle: AnyObject {}
final class FixturePage: WKWebView, PageHandle {}
@MainActor final class Tab {
    let id = UUID()
    let page: FixturePage
    var opener: UUID?
    var pageMayClose = false
    var bench = false
    var pin: UUID? = UUID()
    init(_ page: FixturePage) { self.page = page }
}
@MainActor final class Browser: PageEvents {
    var tabs: [Tab] = []
    var activeID: UUID?
    var closed = Set<UUID>()
    func tab(owning page: any PageHandle) -> Tab? { tabs.first { $0.page === page } }
    func tab(id: UUID?) -> Tab? { tabs.first { $0.id == id } }
    func closePeekTab(_ tab: Tab) -> Bool { false }
    func select(_ tab: Tab) { activeID = tab.id }
    func close(_ tab: Tab) { closed.insert(tab.id); tabs.removeAll { $0 === tab } }
''' + body + r'''
}
''' + helpers + r'''
@MainActor final class Delegate: NSObject, WKUIDelegate {
    let browser: Browser
    var callbacks = 0
    var child: Tab?
    init(_ browser: Browser) { self.browser = browser }
    func webViewDidClose(_ view: WKWebView) {
        callbacks += 1
        WebKitQuestions.closed(view, listener: browser)
    }
    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let page = FixturePage(frame: .zero, configuration: configuration), tab = Tab(page)
        tab.opener = browser.tabs.first { $0.page === view }?.id
        tab.pageMayClose = true
        page.uiDelegate = self
        browser.tabs.append(tab); browser.activeID = tab.id; child = tab
        return page
    }
}
@MainActor func run() async throws {
    var failures = 0
    func check(_ passed: Bool, _ name: String) {
        print((passed ? "PASS: " : "FAIL: ") + name)
        if !passed { failures += 1 }
    }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
    let page = FixturePage(frame: NSRect(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
    let browser = Browser(), tab = Tab(page), delegate = Delegate(browser)
    browser.tabs = [tab]; browser.activeID = tab.id; page.uiDelegate = delegate
    let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 480), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = page
    defer { page.stopLoading(); page.uiDelegate = nil; delegate.child?.page.stopLoading(); window.close() }
    page.loadHTMLString("<!doctype html><title>Local sign-in fixture</title><script>window.ready = true</script>", baseURL: URL(string: "http://127.0.0.1/fixture"))
    var ready = false
    for _ in 0..<400 where !ready {
        ready = (try? await page.evaluateJavaScript("window.ready === true")) as? Bool == true
        if !ready { try await Task.sleep(for: .milliseconds(25)) }
    }
    guard ready else { throw NSError(domain: "E4 fixture failed to load", code: 1) }
    _ = try await page.evaluateJavaScript("window.close(); true")
    for _ in 0..<40 where delegate.callbacks == 0 { try await Task.sleep(for: .milliseconds(25)) }
    check(delegate.callbacks > 0, "WebKit requests close for an ordinary one-entry page")
    check(!browser.closed.contains(tab.id) && tab.pin != nil, "ordinary user page stays open and keeps its pin")
    // Keep the same document as the opener after the old-code failure, so the
    // second check measures OAuth behavior independently of the first defect.
    browser.tabs = [tab]; browser.activeID = tab.id
    _ = try await page.evaluateJavaScript("window.oauth = window.open('about:blank', 'opal-e4-oauth'); true")
    for _ in 0..<200 where delegate.child == nil { try await Task.sleep(for: .milliseconds(25)) }
    guard let child = delegate.child else { throw NSError(domain: "E4 popup not created", code: 2) }
    _ = try await child.page.evaluateJavaScript("window.opener.opalOAuth = 'complete'; window.close(); true")
    for _ in 0..<200 where !browser.closed.contains(child.id) { try await Task.sleep(for: .milliseconds(25)) }
    check((try await page.evaluateJavaScript("window.opalOAuth")) as? String == "complete", "popup delivers its local OAuth result to opener")
    check(browser.closed.contains(child.id) && browser.activeID == tab.id, "page-opened popup closes and returns to opener")
    let ackView = FixturePage(frame: .zero, configuration: configuration), ackTab = Tab(ackView)
    ackView.uiDelegate = delegate; browser.tabs.append(ackTab)
    ackView.loadHTMLString("<script>window.ready = true</script>", baseURL: nil)
    var ackReady = false
    for _ in 0..<200 where !ackReady {
        ackReady = (try? await ackView.evaluateJavaScript("window.ready === true")) as? Bool == true
        if !ackReady { try await Task.sleep(for: .milliseconds(25)) }
    }
    guard ackReady else { throw NSError(domain: "E4 ACK fixture failed to load", code: 3) }
    var acknowledged: Bool?
    let wait = Leaving.Wait { acknowledged = $0 }
    wait.asking = true // No patience-timer rescue while a beforeunload question is up.
    Leaving.waits[ObjectIdentifier(ackView)] = wait
    _ = try await ackView.evaluateJavaScript("window.close(); true")
    for _ in 0..<40 where acknowledged == nil { try await Task.sleep(for: .milliseconds(25)) }
    check(acknowledged == true && Leaving.waits[ObjectIdentifier(ackView)] == nil,
          "real WebKit close callback acknowledges a pending ordinary-tab unload wait")
    check(!browser.closed.contains(ackTab.id), "unload acknowledgment does not become an unsolicited tab close")
    Leaving.waits[ObjectIdentifier(ackView)] = nil; ackView.stopLoading(); ackView.uiDelegate = nil
    print("\(failures) failed")
    fflush(stdout)
    exit(failures == 0 ? 0 : 1)
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    do { try await run() }
    catch { print("ERROR: \(error)"); fflush(stdout); exit(2) }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='opal-e4-webkit-') as temp:
    temp = Path(temp)
    bundle = temp / 'Opal E4 Fixture.app'
    macos = bundle / 'Contents/MacOS'
    macos.mkdir(parents=True)
    identity = 'app.opal.e4.fixture.' + uuid.uuid4().hex
    (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': identity, 'CFBundleExecutable': 'OpalE4Fixture',
        'CFBundleName': 'Opal E4 Fixture', 'CFBundlePackageType': 'APPL', 'LSUIElement': True,
    }))
    file = temp / 'main.swift'
    file.write_text(swift)
    env = os.environ.copy()
    env['OPAL_PROBE'] = 'OPAL_PROBE_E4_WEBKIT_' + uuid.uuid4().hex
    env['OPAL_SWITCH_ISOLATE_WEBKIT'] = '1'
    subprocess.run(['swiftc', '-module-cache-path', str(temp / 'modules'), str(file), '-o', str(macos / 'OpalE4Fixture')], check=True, env=env)
    subprocess.run(['codesign', '--force', '--sign', '-', str(bundle)], check=True, env=env, stdout=subprocess.DEVNULL)
    print('Owned bundle:', identity, '; WebKit store: nonPersistent', flush=True)
    result = subprocess.run([str(macos / 'OpalE4Fixture')], env=env, timeout=35)
    raise SystemExit(result.returncode)
