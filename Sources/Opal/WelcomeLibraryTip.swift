import AppKit

// After a first run that went through `library`, with tabs at the side:
// once the welcome has handed the window over, the column's Library button
// says what waits behind it, on the tooltip's own plate (KeyTip) over the
// door. It goes on the first click or key anywhere (KeyTip's own monitor),
// or after `stays`, and is never shown again. With no door laid out,
// nothing is shown and it stays due.

@MainActor
enum WelcomeLibraryTip {
    static let words = "Closed tabs wait here for 30 days"
    /// How long it stands when nothing puts it away.
    static let stays: TimeInterval = 8
    /// Shown once: the stored flag, not a setting.
    static let shownKey = "welcome.library.tip"
    /// After the hand-over: Finish's crossfade (`WelcomeStage.close`,
    /// 0.12) and the moment the spec gives (0.8).
    static let after: TimeInterval = 0.12 + 0.8

    /// The tip's owner in KeyTip: no view, only this.
    private static let owner = NSObject()

    /// Due: a first run, through `library`, with tabs at the side, and
    /// not shown before.
    static func due(coming: WelcomeStage.Coming, history: [WelcomeStage.Beat], sidebar: Bool, shown: Bool) -> Bool {
        coming != .replay && history.contains(.library) && sidebar && !shown
    }

    /// Called as Finish hands the window over, before `close()`. When due,
    /// `show` is asked to put it up, and it is marked shown only when
    /// `show` says it is up: on its way is not shown, and stays due.
    static func offer(_ stage: WelcomeStage, in browser: Browser, settings: UserDefaults = Store.settings,
                      show: @MainActor (Browser, @escaping @MainActor () -> Void) -> Void = { WelcomeLibraryTip.show($0, shown: $1) }) {
        guard due(coming: stage.coming, history: stage.history, sidebar: stage.held.sidebar,
                  shown: settings.bool(forKey: shownKey)) else { return }
        show(browser) { settings.set(true, forKey: shownKey) }
    }

    /// The door is laid out: the tip over it `after` from now, when Opal
    /// is in front then and the door still stands, and `shown` heard only
    /// as it is put up. No door now, nothing is waited for. The door, the
    /// clock, Opal in front and the plate are the app's own unless a test
    /// gives its own.
    static func show(_ browser: Browser, shown: @escaping @MainActor () -> Void,
                     door: @escaping @MainActor (Browser) -> NSRect? = { WelcomeLibraryTip.door(of: $0) },
                     active: @escaping @MainActor () -> Bool = { NSApp.isActive },
                     wait: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, block in
                         DispatchQueue.main.asyncAfter(deadline: .now() + delay) { block() }
                     },
                     put: @escaping @MainActor (NSRect) -> Void = { WelcomeLibraryTip.put(at: $0) }) {
        guard door(browser) != nil else { return }
        wait(after) { [weak browser] in
            guard let browser, active(), let at = door(browser) else { return }
            put(at)
            shown()
        }
    }

    /// The tip on KeyTip's plate over the door, put away after `stays`.
    private static func put(at rect: NSRect) {
        KeyTip.shared.hover(owner, title: words, shortcut: nil, at: rect, side: .above, wait: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + stays) { KeyTip.shared.leave(owner) }
    }

    /// The door in the window's content, from where it last said it
    /// stands (`Hoard.home`, SwiftUI's window space), turned as the
    /// Library's own stack turns it. Nowhere with the sidebar shut, the
    /// place it last said being a column no longer on screen, and nowhere
    /// when that place is not inside the window's content.
    static func door(home: CGRect?, shut: Bool, content: CGSize) -> CGRect? {
        guard let home, !shut else { return nil }
        let door = CGRect(x: home.minX, y: content.height - home.maxY, width: home.width, height: home.height)
        return CGRect(origin: .zero, size: content).contains(door) ? door : nil
    }

    /// The Library button's rect on screen, or nil with no door to stand
    /// over.
    static func door(of browser: Browser) -> NSRect? {
        guard let window = BrowserWindows.shared.window(for: browser) else { return nil }
        let content = window.contentView?.bounds.size ?? window.frame.size
        let shut = browser.prefs.sidebar && browser.prefs.sideShut
        return door(home: browser.hoard.home, shut: shut, content: content).map { window.convertToScreen($0) }
    }
}
