// Adapted test cases from Search (MIT, Copyright (c) 2026 Office Commun).
// Full notice: Sources/Opal/SecureInput.swift.
import AppKit
import Carbon.HIToolbox
import Testing
import WebKit
@testable import Opal

@MainActor @Suite(.serialized)
struct SecureInputTests {
    private func withWindow(_ body: (NSWindow) throws -> Void) rethrows {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.makeFirstResponder(nil); window.close() }
        try body(window)
    }

    @Test func visibleSecureEditorIsProtectedEvenWhileInactive() throws {
        try withWindow { window in
            let field = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
            window.contentView?.addSubview(field)
            #expect(window.makeFirstResponder(field))
            let editor = try #require(window.firstResponder as? NSTextView)
            #expect(editor.delegate === field)
            #expect(SecureInput.mayNeedSecureInput(appActive: true, keyWindow: window))
            #expect(SecureInput.mayNeedSecureInput(appActive: false, keyWindow: window))
            window.orderOut(nil)
            #expect(!SecureInput.mayNeedSecureInput(appActive: true, keyWindow: window))
        }
    }

    private final class NonactivatingPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    @Test func inactiveNonactivatingPanelKeepsItsSecureEditorAndOwnedReference() async throws {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let panel = NonactivatingPanel(contentRect: NSRect(x: -30000, y: -30000, width: 300, height: 100),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        defer { panel.makeFirstResponder(nil); panel.close(); _ = SecureInput.drain() }
        let field = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 250, height: 24))
        panel.contentView?.addSubview(field)
        panel.makeKeyAndOrderFront(nil)
        for _ in 0..<100 where !panel.isKeyWindow {
            panel.makeKey()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(panel.isVisible && panel.isKeyWindow)
        #expect(windowHasSecureEditor(panel, field))
        #expect(EnableSecureEventInput() == noErr)
        #expect(SecureInput.releaseIfUnfocused(appActive: false, keyWindow: panel) == 0)
        #expect(DisableSecureEventInput() == noErr)
    }

    private func windowHasSecureEditor(_ window: NSWindow, _ field: NSSecureTextField) -> Bool {
        guard window.makeFirstResponder(field), let editor = window.firstResponder as? NSTextView else { return false }
        return editor.delegate === field
    }

    @Test func alphaZeroWebResponderRemainsProtectedWhileAppIsInactive() {
        withWindow { window in
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: NSRect(x: 0, y: 50, width: 350, height: 200), configuration: config)
            window.contentView?.addSubview(web)
            #expect(window.makeFirstResponder(web))
            web.alphaValue = 0
            #expect(SecureInput.mayNeedSecureInput(appActive: true, keyWindow: window))
            #expect(SecureInput.mayNeedSecureInput(appActive: false, keyWindow: window))
            #expect(SecureInput.releaseIfUnfocused(appActive: false, keyWindow: window) == 0)
            SecureInput.resign(web)
            #expect(window.firstResponder !== web)
            #expect(!SecureInput.mayNeedSecureInput(appActive: true, keyWindow: window))
        }
    }

    @Test func resignReleasesDescendantButKeepsSiblingEditor() {
        withWindow { window in
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            let inner = NSTextView(frame: container.bounds)
            let sibling = NSTextView(frame: NSRect(x: 0, y: 110, width: 200, height: 100))
            container.addSubview(inner)
            window.contentView?.addSubview(container)
            window.contentView?.addSubview(sibling)
            #expect(window.makeFirstResponder(inner))
            SecureInput.resign(container)
            #expect(window.firstResponder === window)
            #expect(window.makeFirstResponder(sibling))
            SecureInput.resign(container)
            #expect(window.firstResponder === sibling)
        }
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Error>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            done?.resume(throwing: error); done = nil
        }
    }

    private func afterFocusTransition() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }

    @Test func passwordDOMToPlainNativeEditorReleasesWithoutCallingCleanup() async throws {
        _ = NSApplication.shared
        let panel = NonactivatingPanel(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 300),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.makeFirstResponder(nil); panel.close(); _ = SecureInput.drain() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = QuietWebView(frame: NSRect(x: 0, y: 40, width: 400, height: 260), configuration: configuration)
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 350, height: 24))
        panel.contentView?.addSubview(web)
        panel.contentView?.addSubview(field)
        panel.makeKeyAndOrderFront(nil)
        let loaded = Loaded()
        web.navigationDelegate = loaded
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            loaded.done = done
            web.loadHTMLString("<input id='password' type='password' value='synthetic'>", baseURL: nil)
        }
        #expect(panel.makeFirstResponder(web))
        _ = try await web.evaluateJavaScript("document.querySelector('input').focus()")
        #expect(try await web.evaluateJavaScript("document.activeElement.type") as? String == "password")
        #expect(panel.firstResponder === web)
        #expect(EnableSecureEventInput() == noErr)
        #expect(EnableSecureEventInput() == noErr)
        #expect(panel.makeFirstResponder(field))
        #expect(panel.firstResponder is NSTextView)
        await afterFocusTransition()
        #expect(DisableSecureEventInput() != noErr)
        withExtendedLifetime(loaded) {}
    }

    @Test func nativePasswordToPlainEditorReleasesWithoutCallingCleanup() async {
        _ = NSApplication.shared
        // The same one-time registration as OpalApp's initializer.
        SecureInput.watchNativeEditing()
        let panel = NonactivatingPanel(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 100),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.makeFirstResponder(nil); panel.close(); _ = SecureInput.drain() }
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 350, height: 24))
        let plain = NSTextField(frame: NSRect(x: 10, y: 45, width: 350, height: 24))
        panel.contentView?.addSubview(secure)
        panel.contentView?.addSubview(plain)
        panel.makeKeyAndOrderFront(nil)
        #expect(windowHasSecureEditor(panel, secure))
        #expect(EnableSecureEventInput() == noErr)
        #expect(EnableSecureEventInput() == noErr)
        #expect(panel.makeFirstResponder(plain))
        await afterFocusTransition()
        #expect(DisableSecureEventInput() != noErr)
    }

    @Test func leakedOwnReferencesAreDrainedAfterLeavingSyntheticPasswordField() {
        withWindow { window in
            let field = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
            window.contentView?.addSubview(field)
            #expect(window.makeFirstResponder(field))
            #expect(EnableSecureEventInput() == noErr)
            #expect(EnableSecureEventInput() == noErr)
            defer { _ = SecureInput.drain() }
            #expect(SecureInput.releaseIfUnfocused(appActive: true, keyWindow: window) == 0)
            #expect(window.makeFirstResponder(nil))
            #expect(SecureInput.releaseIfUnfocused(appActive: false, keyWindow: window) >= 2)
            // Carbon reports this process owns no further refs, regardless
            // of another app's global Secure Event Input state.
            #expect(DisableSecureEventInput() != noErr)
        }
    }
}
