// Adapted from Search, https://github.com/driceroland/Search.
/*
MIT License

Copyright (c) 2026 Office Commun

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

import AppKit
import Carbon.HIToolbox
import WebKit

/// Keeps macOS Secure Event Input from staying stuck on Opal's process after
/// a password field loses focus or its web view is hidden, detached, or left
/// behind in another tab, Space, or off-screen automation room (#1911).
@MainActor
enum SecureInput {
    /// Resigns first responder if `view` (or a descendant) currently holds
    /// focus in its window, so WebKit runs `resignFirstResponder()` and
    /// balances its own Secure Event Input state before the view is hidden or
    /// detached.
    static func resign(_ view: NSView) {
        guard let window = view.window,
              let responder = window.firstResponder as? NSView,
              responder === view || responder.isDescendant(of: view) else { return }
        window.makeFirstResponder(nil)
    }

    /// Whether Opal currently has a visible key window whose first
    /// responder can legitimately hold Secure Event Input: any focused web
    /// view or secure text field/editor in the key window. A nonactivating
    /// link panel can be key and accept a password while Opal is inactive.
    static func mayNeedSecureInput(
        appActive: Bool? = nil,
        keyWindow: NSWindow? = nil
    ) -> Bool {
        let key = keyWindow ?? NSApp.keyWindow
        guard let window = key,
              window.isVisible,
              !window.isMiniaturized,
              let responder = window.firstResponder else { return false }
        if let view = responder as? NSView, let web = enclosingWebView(of: view) {
            // Never drain while any WKWebView is first responder in the key
            // window, regardless of alpha: StageView adds a not-yet-drawn page
            // at alpha 0 right when a tab switch schedules a release, and
            // WebKit won't re-enable Secure Event Input while it thinks it is
            // still enabled. Nor whether Opal is the active app: the
            // floating video window can be key while Opal is in the
            // background, and WebKit balances its own count there.
            return web.window === window
        }
        // Native password prompts in a nonactivating link panel keep
        // their secure input even while another app remains active.
        if responder is NSSecureTextField { return true }
        if let text = responder as? NSTextView {
            return text.delegate is NSSecureTextField || NSStringFromClass(type(of: text)).contains("Secure")
        }
        return false
    }

    private static func enclosingWebView(of view: NSView) -> WKWebView? {
        var current: NSView? = view
        while let node = current {
            if let web = node as? WKWebView { return web }
            current = node.superview
        }
        return nil
    }

    /// Drains any leftover Secure Event Input refcount held by Opal when no
    /// visible key responder can legitimately require it.
    /// `DisableSecureEventInput()` only decrements this process's own count
    /// (returning an error once this process is at zero), so another app's
    /// Secure Event Input is never touched.
    @discardableResult
    static func releaseIfUnfocused(
        appActive: Bool? = nil,
        keyWindow: NSWindow? = nil
    ) -> Int {
        guard !mayNeedSecureInput(appActive: appActive, keyWindow: keyWindow) else { return 0 }
        return drain()
    }

    private static var editingWatchers: [NSObjectProtocol] = []
    private static var releaseScheduled = false

    /// Started once at application initialization. Native field editors
    /// announce focus changes through selection and editing notifications,
    /// including the secure editor resigning to a plain field in the same
    /// key window. These events schedule one check, without polling or
    /// producing more editing notifications themselves.
    static func watchNativeEditing() {
        guard editingWatchers.isEmpty else { return }
        for name in [NSTextView.didChangeSelectionNotification, NSText.didBeginEditingNotification, NSText.didEndEditingNotification] {
            editingWatchers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                AppKitMainThread.sync { scheduleRelease() }
            })
        }
    }

    /// Schedules a check on the next main run-loop turn so AppKit and WebKit
    /// process their normal resign/detach transitions before any leaked count
    /// is drained.
    static func scheduleRelease() {
        guard !releaseScheduled else { return }
        releaseScheduled = true
        DispatchQueue.main.async {
            releaseScheduled = false
            _ = releaseIfUnfocused()
        }
    }

    @discardableResult
    static func drain(limit: Int = 32) -> Int {
        var released = 0
        while released < limit, IsSecureEventInputEnabled(), DisableSecureEventInput() == noErr {
            released += 1
        }
        return released
    }
}
