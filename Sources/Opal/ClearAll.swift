import Foundation
import OpalStore

// Clear All (Settings › Privacy › Clear data): history, cookies and the
// cache in one go. Nothing here clears anything of its own: each part is
// one of the three clears the browser already had (Browser.clearHistory,
// clearSites, clearCache) run without its notice, so what "history" or
// "cookies" takes is said in one place and Clear All says one thing when
// all three are done.
enum ClearAll {
    /// In the order they run.
    enum Part: CaseIterable { case history, cookies, cache }

    /// What the other engine keeps as history, cleared with Opal's own.
    @MainActor static let engineHistory: Set<ChromiumSiteData.Kind> = [.history, .downloads, .forms]

    /// Runs the parts in this order: history, cookies, cache. True when each said it finished whole.
    @MainActor static func run(_ parts: Set<Part>, browser: Browser) async -> Bool {
        var gone = true
        if parts.contains(.history) {
            browser.clearHistoryQuietly()
            gone = await browser.historyCleared()
        }
        return await rest(parts, browser: browser) && gone
    }

    /// What takes its time, once Opal's own record of history is gone:
    /// the other engine's record, cookies, the cache. Apart for a launch,
    /// which clears its own record before it brings a row back and the
    /// rest as WebKit answers (OwedClear).
    @MainActor static func rest(_ parts: Set<Part>, browser: Browser) async -> Bool {
        var whole = true
        if parts.contains(.history), !(await ChromiumSiteData.clear(engineHistory)) { whole = false }
        if parts.contains(.cookies), !(await browser.clearSitesQuietly()) { whole = false }
        if parts.contains(.cache), !(await browser.clearCacheQuietly()) { whole = false }
        return whole
    }

    /// The card over Settings: what goes and what stays.
    @MainActor static var question: Question {
        Question(title: "Clear all browsing data?",
                 detail: "Your history and Archive, every site's cookies and sign-ins, and the cache, in every profile. Your spaces, tabs, bookmarks and passwords stay.",
                 glyph: "trash", yes: "Clear All", danger: true, place: .settings)
    }

    /// The one notice for all three.
    static func said(whole: Bool) -> String {
        whole ? "Browsing data cleared" : "Some browsing data could not be cleared"
    }

    /// The card, then all three, then one notice in Settings' corner.
    @MainActor static func ask(browser: Browser) {
        Task { @MainActor in
            guard await Questions.shared.ask(question) else { return }
            await clear(browser: browser, on: SettingsWindow.shared.toaster)
        }
    }

    /// All three and the notice, past the card.
    @MainActor static func clear(browser: Browser, on corner: Toaster? = nil) async {
        let whole = await run(Set(Part.allCases), browser: browser)
        browser.announce(said(whole: whole), mark: "broom", feedback: whole ? .success : nil, on: corner)
    }
}

// MARK: - when Opal quits

/// What goes each time Opal quits (Settings › Privacy › Clear data):
/// nothing unless chosen. This Mac's alone: its key is not in what sync
/// sends (SyncShapes.settingKeys).
enum ClearAtQuit: String, CaseIterable {
    case nothing, history, everything

    var title: String {
        switch self {
        case .nothing: "Nothing"
        case .history: "History"
        case .everything: "History, cookies and cache"
        }
    }

    var parts: Set<ClearAll.Part> {
        switch self {
        case .nothing: []
        case .history: [.history]
        case .everything: Set(ClearAll.Part.allCases)
        }
    }

    /// The choice that clears these parts, to mark them owed.
    init(clearing parts: Set<ClearAll.Part>) {
        self = parts.contains(.cookies) || parts.contains(.cache) ? .everything : parts.contains(.history) ? .history : .nothing
    }

    static let key = "clear.atQuit"
    /// What a quit set out to clear and was not seen to finish: a choice's
    /// name, written before the clear starts and taken away when it comes
    /// back whole. The next launch clears what it names before any page
    /// loads (OwedClear).
    static let owedKey = "clear.owed"

    static func saved(in store: UserDefaults) -> ClearAtQuit {
        store.string(forKey: key).flatMap(ClearAtQuit.init(rawValue:)) ?? .nothing
    }

    static func owed(in store: UserDefaults) -> ClearAtQuit {
        store.string(forKey: owedKey).flatMap(ClearAtQuit.init(rawValue:)) ?? .nothing
    }
}

extension ClearAll {
    /// At quit: marks what is owed, clears with a bound of `wait` seconds, unmarks when whole. Cookies cleared: no snapshot is saved and any kept one is removed, and every page sleeps first.
    ///
    /// `done` runs once: when the clear is back, or when the bound passes,
    /// whichever is first. The bound is a timer on the run loop in every
    /// mode, as KeptCookies' is: the quit waits in a modal loop
    /// (terminateLater). A clear the bound cut short leaves its mark, and
    /// the next launch clears before any page loads. `kept` and `clear`
    /// are a test's; a quit uses the keychain's keeper and `run`.
    @MainActor static func atQuit(_ choice: ClearAtQuit, browser: Browser, wait: TimeInterval = 5,
                                  store: UserDefaults = Store.settings, kept: CookieKeeper? = nil,
                                  clear: @escaping @MainActor (Set<Part>, Browser) async -> Bool = { await ClearAll.run($0, browser: $1) },
                                  done: @escaping @MainActor () -> Void) {
        guard choice != .nothing else { done(); return }
        let parts = owe(choice, in: store, kept: kept)
        if parts.contains(.cookies) { quiet(beside: browser) }
        let quit = Once(done)
        let bound = Timer(timeInterval: wait, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard quit.go() else { return }
                NSLog("Opal: clearing at quit not back after %.0f s; the next launch clears", wait)
            }
        }
        quit.bound = bound
        RunLoop.main.add(bound, forMode: .common)
        Task { @MainActor in
            let whole = await clear(parts, browser)
            // Back after the bound: the quit went on without it, and the
            // mark stays for the next launch to make sure of.
            guard !quit.gone else { return }
            if whole { store.removeObject(forKey: ClearAtQuit.owedKey) }
            quit.go()
        }
    }

    /// The quit's own (Links.quit): from the window there is. With none
    /// there is nothing to clear with, and what the choice clears is left
    /// owed to the next launch.
    @MainActor static func atQuit(_ choice: ClearAtQuit, done: @escaping @MainActor () -> Void) {
        guard let browser = Links.browser else {
            if choice != .nothing { owe(choice, in: Store.settings, kept: nil) }
            done()
            return
        }
        atQuit(choice, browser: browser, done: done)
    }

    /// Marks what this quit clears as owed, with what an earlier quit or
    /// launch still owes: marking less over it would forget the rest. The
    /// session cookies kept for the next launch are cookies too: with
    /// cookies among the parts the item goes, and nothing in what is left
    /// of this run writes it again (the half-minute sweep, a save on the
    /// way out).
    @MainActor @discardableResult
    private static func owe(_ choice: ClearAtQuit, in store: UserDefaults, kept: CookieKeeper?) -> Set<Part> {
        let parts = choice.parts.union(ClearAtQuit.owed(in: store).parts)
        store.set(ClearAtQuit(clearing: parts).rawValue, forKey: ClearAtQuit.owedKey)
        if parts.contains(.cookies) {
            if let kept { kept.forget(closing: true) } else { KeptCookies.forget(closing: true) }
        }
        return parts
    }

    /// Every page put to sleep, in every window, as Erase Everything puts
    /// them down before its clearing (EraseEverything.quiet): a page that
    /// runs on writes a cookie behind the clear, a poll answered or a
    /// timer's own, and the next launch would send it. The rows are on
    /// disk by now (BrowserWindows.prepareToQuit) and a sleeping tab keeps
    /// its address and its place, so the launch brings back what it would
    /// have. `browser` is the one the clear was asked with, a test's own.
    @MainActor private static func quiet(beside browser: Browser) {
        var browsers = BrowserWindows.shared.browsers
        if !browsers.contains(where: { $0 === browser }) { browsers.append(browser) }
        for browser in browsers {
            for tab in browser.everyTab where !tab.asleep { tab.sleep(picture: nil) }
        }
    }

    /// The quit's last word, as the app goes (applicationWillTerminate):
    /// the page in front is admitted as a visit only there
    /// (SettledVisits.flushAtQuit), after the clear above, and a tab can
    /// leave for the Archive in between. With history in the choice Opal's
    /// own record goes once more, and is written.
    @MainActor static func sweepAtQuit(_ choice: ClearAtQuit = .saved(in: Store.settings), browser: Browser? = Links.browser) {
        guard choice.parts.contains(.history), let browser else { return }
        browser.clearHistoryQuietly()
        TabArchive.shared.flush()
        History.flushAllAtQuit()
        Diary.shared.flushAtQuit()
    }

    /// What a launch owes: what the last quit marked and did not finish,
    /// and, after a run that never quit at all (a crash, a kill, the power
    /// gone), what its quit would have cleared.
    static func owed(in store: UserDefaults, unclean: Bool) -> Set<Part> {
        var parts = ClearAtQuit.owed(in: store).parts
        if unclean { parts.formUnion(ClearAtQuit.saved(in: store).parts) }
        return parts
    }

    /// At launch, before any window restores: what a quit owed and did not finish.
    @MainActor static func settleOwed(browser: Browser) async {
        await OwedClear.atLaunch.settle(browser: browser)
    }

    /// `done` once, by whichever comes first.
    @MainActor private final class Once {
        private(set) var gone = false
        var bound: Timer?
        private let done: @MainActor () -> Void
        init(_ done: @escaping @MainActor () -> Void) { self.done = done }

        @discardableResult func go() -> Bool {
            guard !gone else { return false }
            gone = true
            bound?.invalidate()
            bound = nil
            done()
            return true
        }
    }
}

/// What this launch owes of a clear at quit (ClearAll.owed), and the pages
/// that wait for it. Nothing owed, the usual: nothing waits and nothing is
/// cleared.
///
/// Opal's own record of history goes as `start` is called, before the
/// launch brings a row back, so the tabs a launch archives (LaunchPlan) are
/// not taken for history. Cookies and the cache take a reply from WebKit:
/// every page load waits for it at the gate it already waits at for kept
/// sign-ins (LastingSignIns.whenReady), `bound` seconds at most. Past the
/// bound pages go on and the mark stays for the launch after.
@MainActor
final class OwedClear {
    /// This launch's, read once: the mark, and how the last run ended
    /// (CrashSessions.start, before the app is made).
    static let atLaunch = OwedClear(parts: ClearAll.owed(in: Store.settings, unclean: CrashSessions.endedUncleanAtLaunch))

    let parts: Set<ClearAll.Part>
    private let store: UserDefaults
    private let bound: TimeInterval
    private var started = false
    private var settled: Bool
    private var armed = false
    private var waiting: [@MainActor () -> Void] = []
    private var clearing: Task<Void, Never>?

    init(parts: Set<ClearAll.Part>, store: UserDefaults = Store.settings, bound: TimeInterval = 10) {
        self.parts = parts
        self.store = store
        self.bound = bound
        settled = parts.isEmpty
    }

    /// A page about to load: at once when nothing is owed or it is cleared.
    func whenSettled(_ done: @escaping @MainActor () -> Void) {
        guard !settled else { done(); return }
        waiting.append(done)
        arm()
    }

    /// Marks it owed until the clear is back, clears Opal's own record of
    /// history before returning, and the rest in its own time. `clear` is
    /// a test's.
    func start(browser: Browser,
               clear: @escaping @MainActor (Set<ClearAll.Part>, Browser) async -> Bool = { await ClearAll.rest($0, browser: $1) }) {
        guard !parts.isEmpty, !started else { return }
        started = true
        store.set(ClearAtQuit(clearing: parts).rawValue, forKey: ClearAtQuit.owedKey)
        if parts.contains(.history) { browser.clearHistoryQuietly() }
        arm()
        let parts = parts, store = store
        clearing = Task { @MainActor [weak self] in
            let gone = parts.contains(.history) ? await browser.historyCleared() : true
            _ = await clear(parts, browser)
            // Opal's own record still in its files, a full disk's doing: the
            // launch after this reads it back, so it is owed still.
            guard gone else { self?.release(); return }
            // Back within the bound, whole or not: this launch has paid.
            // Opal's own record and WebKit's stores are cleared by now, and
            // what the other engine could not clear it owes for itself
            // (ChromiumClearingDebt). A mark kept for it would clear at
            // every launch from here on, whatever the setting says by
            // then. Back after the bound, pages went on without it, and
            // the mark the bound wrote stays for the launch after.
            if self?.settled != true { store.removeObject(forKey: ClearAtQuit.owedKey) }
            self?.release()
        }
    }

    /// `start`, and back when the clear is.
    func settle(browser: Browser) async {
        start(browser: browser)
        await clearing?.value
    }

    private func arm() {
        guard !armed else { return }
        armed = true
        let late = Timer(timeInterval: bound, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.settled else { return }
                NSLog("Opal: what the last quit was to clear is not cleared after %.0f s; pages go on", self.bound)
                // Owed still, whether or not the clear ever started.
                self.store.set(ClearAtQuit(clearing: self.parts).rawValue, forKey: ClearAtQuit.owedKey)
                self.release()
            }
        }
        RunLoop.main.add(late, forMode: .common)
    }

    private func release() {
        guard !settled else { return }
        settled = true
        let waiting = self.waiting
        self.waiting.removeAll()
        for done in waiting { done() }
    }
}
