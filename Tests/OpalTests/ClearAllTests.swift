import Foundation
import Testing
import WebKit
@testable import Opal

/// Clear All (ClearAll.swift): history, cookies and the cache in one go,
/// from Settings › Privacy. Each test asserts on what is left afterwards: a
/// visit, an Archive entry and a cookie in this run's own test world.
@MainActor @Suite(.serialized, .spacesListAlone)
struct ClearAllTests {
    /// These tests clear every site's data and all history. They run only
    /// in a world named for this run (OPAL_PROBE) whose WebKit store was
    /// made for it (OPAL_SWITCH_ISOLATE_WEBKIT), so nothing they clear is
    /// anybody else's.
    static func ownWorld() throws {
        let asked = ProcessInfo.processInfo.environment["OPAL_PROBE"] ?? ""
        try #require(!asked.isEmpty && Store.world != nil && Store.world != "test",
                     "Set a fresh OPAL_PROBE: this suite clears its whole test world")
        try #require(Store.websites.identifier == Store.probeStore(1),
                     "Set OPAL_SWITCH_ISOLATE_WEBKIT=1: this suite clears its world's WebKit store")
    }

    static func world() -> (Browser, () -> Void) {
        let window = UUID(), browser = Browser(windowID: window)
        return (browser, {
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            for tab in browser.tabs { tab.close() }
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
        })
    }

    static func until(_ seconds: TimeInterval = 10, _ holds: @MainActor () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !(await holds()) {
            if Date() > end { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    // MARK: - what a clear is measured by

    static let visit = URL(string: "https://clear-all.test/visit")!

    /// A visit, an Archive entry and a cookie that outlives the browser, in
    /// the test world.
    static func leave(_ browser: Browser) async throws {
        browser.history.record(visit, title: "A visit")
        History.shared.record(visit, title: "A visit")
        try #require(History.shared.remembers(History.key(for: visit)))
        _ = TabArchive.shared.ready()
        TabArchive.shared.add(ArchivedTab(url: URL(string: "https://clear-all.test/closed")!, title: "A closed tab"))
        try #require(archived())
        let cookie = try #require(HTTPCookie(properties: [
            .name: "sid", .value: "signed-in", .domain: "clear-all.test", .path: "/",
            .expires: Date().addingTimeInterval(3600),
        ]))
        await Store.websites.httpCookieStore.setCookie(cookie)
        try #require(await signedIn())
    }

    static func visited() -> Bool { History.shared.remembers(History.key(for: visit)) }
    static func archived() -> Bool { TabArchive.shared.drawn.contains { $0.url.host() == "clear-all.test" } }
    static func signedIn() async -> Bool {
        await Store.websites.httpCookieStore.allCookies().contains { $0.domain == "clear-all.test" && $0.name == "sid" }
    }

    // MARK: - Clear All

    @Test func clearAllRunsHistoryThenCookiesThenCache() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        // The order is the declared one: what is cleared first is what a
        // person would least want left if the rest did not finish.
        #expect(ClearAll.Part.allCases == [.history, .cookies, .cache])

        // The cache alone leaves the record and the sign-in.
        try await Self.leave(browser)
        #expect(await ClearAll.run([.cache], browser: browser))
        #expect(Self.visited() && Self.archived())
        #expect(await Self.signedIn())

        // History alone takes the visit and the Archive, and leaves the sign-in.
        #expect(await ClearAll.run([.history], browser: browser))
        #expect(!Self.visited() && !Self.archived())
        #expect(await Self.signedIn())

        // All three: nothing of the three is left.
        try await Self.leave(browser)
        #expect(await ClearAll.run(Set(ClearAll.Part.allCases), browser: browser))
        #expect(!Self.visited(), "the visit is gone")
        #expect(!Self.archived(), "the Archive is empty")
        #expect(!(await Self.signedIn()), "the cookie is gone")
    }

    @Test func aPartThatFailsIsSaid() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        #expect(ClearAll.said(whole: true) == "Browsing data cleared")
        #expect(ClearAll.said(whole: false) == "Some browsing data could not be cleared")

        // The one failure a test can make happen: the other engine's part
        // of a clear (ChromiumSiteData.failsForTesting), which needs a
        // profile folder of that engine's to fail on.
        let profile = ChromiumPersistentProfiles.profile(store: Store.websites, placement: Space.firstID)
        let folder = Store.file("Chromium").appendingPathComponent("space-" + profile)
        let root = Store.file("Chromium")
        let hadRoot = FileManager.default.fileExists(atPath: root.path)
        try #require(!FileManager.default.fileExists(atPath: folder.path), "a fresh test world has no such folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let owed = ChromiumClearingDebt.owed
        ChromiumSiteData.failsForTesting = true
        defer {
            ChromiumSiteData.failsForTesting = false
            ChromiumClearingDebt.owed = owed
            try? FileManager.default.removeItem(at: folder)
            if !hadRoot { try? FileManager.default.removeItem(at: root) }
        }

        #expect(await ClearAll.run([.cache], browser: browser) == false)
        // One notice for all three, and it says so.
        await ClearAll.clear(browser: browser)
        #expect(browser.toaster.words == "Some browsing data could not be cleared")

        // Nothing of that engine's to clear, as on a Mac that never used it.
        ChromiumSiteData.failsForTesting = false
        try FileManager.default.removeItem(at: folder)
        await ClearAll.clear(browser: browser)
        #expect(browser.toaster.words == "Browsing data cleared")
    }

    /// The folder takes no writes, as with a full disk: the visits are gone
    /// from memory and still in the files, which the next launch reads.
    @Test func historyStillOnDiskIsNotCalledCleared() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let record = Store.file("history.json"), archive = Store.file("archive.json")
        func holds(_ file: URL) -> Bool { (try? String(contentsOf: file, encoding: .utf8))?.contains("clear-all.test") == true }
        try await Self.leave(browser)
        await History.shared.flush()
        TabArchive.shared.flush()
        try #require(holds(record) && holds(archive))

        chmod(Store.folder.path, 0o555)
        let whole = await ClearAll.run([.history], browser: browser)
        await ClearAll.clear(browser: browser)
        let said = browser.toaster.words
        let left = holds(record) && holds(archive)
        chmod(Store.folder.path, 0o700)
        try #require(left, "the clear reached the files after all")
        #expect(!whole)
        // The same at a launch that owed it: still owed to the next one.
        let (store, drop) = Self.settings()
        defer { drop() }
        chmod(Store.folder.path, 0o555)
        let launch = OwedClear(parts: [.history], store: store)
        launch.start(browser: browser) { _, _ in true }
        await launch.settle(browser: browser)
        chmod(Store.folder.path, 0o700)
        #expect(ClearAll.owed(in: store, unclean: false) == [.history])
        #expect(said == "Some browsing data could not be cleared")

        // Writable again: asked once more, it is gone, and said so.
        #expect(await ClearAll.run([.history], browser: browser))
        #expect(!holds(record) && !holds(archive))
    }

    /// A profile deleted keeps its history's file, to be brought back with:
    /// cleared with the rest, in this run or one after it.
    @Test func aDeletedProfilesHistoryGoesToo() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let was = Profiles.saved(), here = UUID(), before = UUID()
        func file(_ id: UUID) -> URL { Store.file("history-\(id.uuidString).json") }
        func holds(_ id: UUID) -> Bool { (try? String(contentsOf: file(id), encoding: .utf8))?.contains("clear-all.test") == true }
        defer {
            _ = Profiles.save(was)
            for id in [here, before] { try? FileManager.default.removeItem(at: file(id)) }
        }
        History.profile(here).record(Self.visit, title: "A visit")
        await History.profile(here).flush()
        // The other was deleted in a run before: only its file is there.
        try FileManager.default.copyItem(at: file(here), to: file(before))
        try #require(holds(here) && holds(before))
        var list = was
        for id in [here, before] { list = Profiles.removed(list, id, name: "Old", at: 1) }
        try #require(Profiles.save(list))
        #expect(await ClearAll.run([.history], browser: browser))
        #expect(!holds(here) && !holds(before))
        History.flushAllAtQuit()
        #expect(!holds(here) && !holds(before))
    }

    /// The copy an update kept of the page history (`.pre-grdb`) is history
    /// too, all of it up to that day.
    /// Opal's folder couldn't be listed, so the history of a profile not
    /// opened in this run wasn't found: it isn't called cleared, and is
    /// cleared the next time.
    @Test func historyThatCouldNotBeLookedForIsNotCalledCleared() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        let was = History.listing
        defer { History.listing = was; done() }
        let file = Store.file("history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let kept = History(file: file)
        kept.record(Self.visit, title: "A visit")
        try #require(await kept.flush())
        func holds() -> Bool { (try? String(contentsOf: file, encoding: .utf8))?.contains("clear-all.test") == true }
        try #require(holds())

        History.listing = { nil }
        browser.clearHistoryQuietly()
        // Readable again by the time it is checked: still not cleared.
        History.listing = was
        #expect(!(await browser.historyCleared()))
        #expect(await ClearAll.run([.history], browser: browser))
        #expect(!holds())
    }

    @Test func theCopyAnUpdateMadeGoesToo() async throws {
        try Self.ownWorld()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clear-copy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("diary.sqlite"), copy = URL(fileURLWithPath: file.path + ".pre-grdb")
        let diary = Diary.scratch(file)
        diary.flushAtQuit()
        try Data("old visits".utf8).write(to: copy)
        diary.forgetEverything()
        #expect(await diary.forgotten())
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test func theSeparateClearsStillAnnounceAsBefore() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }

        // The quiet forms clear and say nothing: Clear All says it once.
        try await Self.leave(browser)
        browser.announce("Untouched")
        browser.clearHistoryQuietly()
        #expect(!Self.visited() && !Self.archived())
        #expect(await browser.clearCacheQuietly())
        #expect(await Self.signedIn())
        #expect(await browser.clearSitesQuietly())
        #expect(!(await Self.signedIn()))
        #expect(browser.toaster.words == "Untouched")

        // The three rows that were there before say what they always said.
        try await Self.leave(browser)
        browser.clearCache()
        #expect(await Self.until { browser.toaster.words == "Cache cleared" })
        #expect(Self.visited())
        #expect(await Self.signedIn())

        browser.clearSites()
        #expect(await Self.until { browser.toaster.words == "Signed out everywhere" })
        #expect(!(await Self.signedIn()))
        #expect(Self.visited())

        browser.clearHistory()
        #expect(!Self.visited() && !Self.archived(), "history goes before clearHistory returns, as it did")
        #expect(await Self.until { browser.toaster.words == "History cleared" })
    }

    @Test func theCardSaysWhatGoesAndWhatStays() {
        let card = ClearAll.question
        #expect(card.title == "Clear all browsing data?")
        #expect(card.detail == "Your history and Archive, every site's cookies and sign-ins, and the cache, in every profile. Your spaces, tabs, bookmarks and passwords stay.")
        #expect(card.yes == "Clear All" && card.no == "Cancel")
        #expect(card.danger && card.place == .settings)
    }

    @Test func clearAllIsInSettingsSearchAndIsThePersons() throws {
        let row = try #require(SettingsItem.all.first { $0.id == "clear-all" })
        #expect(row.title == "Browsing data" && row.page == .privacy)
        #expect(SettingsItem.all.filter { $0.id == row.id }.count == 1)
        // Found by its name, by its button and by what it clears.
        for query in ["Browsing data", "clear all", "clear browsing data", "history cookies cache", "clear everything"] {
            #expect(row.score(query) != nil, "\(query)")
            #expect(SettingsResult.search(query).rows.contains(.item(row)), "\(query)")
        }
        // The person's alone: no agent and no automation presses it.
        #expect(NativeActions.controlled.contains(row.id))
        #expect(NativeActions.classification(row) == "user_only")
        #expect(!NativeSetting.all.contains { $0.id == row.id })
    }

    // MARK: - when Opal quits

    /// A settings suite of the test's own, for the choice and the mark.
    static func settings() -> (UserDefaults, () -> Void) {
        let name = "clear-at-quit-" + UUID().uuidString
        let store = UserDefaults(suiteName: name)!
        return (store, { store.removePersistentDomain(forName: name) })
    }

    /// The keychain item KeptCookies keeps, as a test's own.
    final class Item: @unchecked Sendable {
        var data: Data?
        var wrote = 0, removed = 0
        private(set) lazy var keeper = CookieKeeper(write: { [unowned self] in self.data = $0; self.wrote += 1 },
                                                    remove: { [unowned self] in self.data = nil; self.removed += 1 })

        /// With a session cookie kept, as a run that has been signed in somewhere.
        static func kept() throws -> Item {
            let item = Item()
            item.keeper.keepNow(["first": [ClearAllTests.session()]], at: Date())
            try #require(item.data != nil)
            return item
        }
    }

    /// A cookie that lasts as long as the browser does: the kind KeptCookies keeps.
    nonisolated static func session(_ name: String = "session") -> HTTPCookie {
        HTTPCookie(properties: [.name: name, .value: "signed-in", .domain: "clear-all.test", .path: "/"])!
    }

    @MainActor final class Count { var n = 0 }

    /// A clear that does not come back until it is let go.
    @MainActor final class Stuck {
        private var held: [CheckedContinuation<Void, Never>] = []
        private var free = false
        func wait() async {
            guard !free else { return }
            await withCheckedContinuation { held.append($0) }
        }
        func release() {
            free = true
            held.forEach { $0.resume() }
            held = []
        }
    }

    @Test func nothingIsTheUsualAndClearsNothing() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        #expect(ClearAtQuit.saved(in: store) == .nothing, "nothing until chosen")
        store.set("no such choice", forKey: ClearAtQuit.key)
        #expect(ClearAtQuit.saved(in: store) == .nothing)
        store.removeObject(forKey: ClearAtQuit.key)
        #expect(ClearAtQuit.allCases.map(\.title) == ["Nothing", "History", "History, cookies and cache"])
        #expect(ClearAtQuit.nothing.parts.isEmpty)

        try await Self.leave(browser)
        let item = try Item.kept()
        let cleared = Count(), went = Count()
        ClearAll.atQuit(.nothing, browser: browser, store: store, kept: item.keeper,
                        clear: { _, _ in cleared.n += 1; return true }) { went.n += 1 }
        #expect(went.n == 1, "the quit goes on at once")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(cleared.n == 0 && went.n == 1)
        #expect(store.object(forKey: ClearAtQuit.owedKey) == nil)
        #expect(Self.visited() && Self.archived())
        #expect(await Self.signedIn())
        #expect(item.data != nil && item.removed == 0, "the kept sign-ins are kept")
        // And the next launch owes nothing, however this run ended.
        #expect(ClearAll.owed(in: store, unclean: false).isEmpty)
        #expect(ClearAll.owed(in: store, unclean: true).isEmpty)

        // The preference is Nothing until chosen, and is kept.
        let was = Store.settings.object(forKey: ClearAtQuit.key)
        defer { Store.settings.set(was, forKey: ClearAtQuit.key) }
        Store.settings.removeObject(forKey: ClearAtQuit.key)
        let prefs = Preferences()
        #expect(prefs.clearAtQuit == .nothing)
        prefs.clearAtQuit = .everything
        #expect(Store.settings.string(forKey: ClearAtQuit.key) == "everything")
        #expect(Preferences().clearAtQuit == .everything)
    }

    @Test func historyClearsHistoryAndLeavesSignIns() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        #expect(ClearAtQuit.history.parts == [.history])

        try await Self.leave(browser)
        let item = try Item.kept()
        let went = Count()
        ClearAll.atQuit(.history, browser: browser, store: store, kept: item.keeper) { went.n += 1 }
        #expect(store.string(forKey: ClearAtQuit.owedKey) == "history", "owed from before the clear starts")
        #expect(await Self.until { went.n == 1 })
        #expect(!Self.visited() && !Self.archived(), "the visit and the Archive are gone")
        #expect(await Self.signedIn(), "the cookie stays")
        #expect(item.data != nil && item.removed == 0, "and so do the sign-ins kept for the next launch")
        #expect(store.object(forKey: ClearAtQuit.owedKey) == nil, "nothing is owed once it is back whole")
        // The save on the way out still writes them.
        item.keeper.keepNow(["first": [Self.session(), Self.session("other")]], at: Date())
        #expect(item.wrote == 2)

        // The last word as the app goes: a visit admitted after the clear,
        // and a tab that left for the Archive, go too.
        try await Self.leave(browser)
        ClearAll.sweepAtQuit(.nothing, browser: browser)
        #expect(Self.visited() && Self.archived())
        ClearAll.sweepAtQuit(.history, browser: browser)
        #expect(!Self.visited() && !Self.archived())
        #expect(await Self.signedIn())
    }

    @Test func noCookieSnapshotIsLeftWhenCookiesAreCleared() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        #expect(ClearAtQuit.everything.parts == Set(ClearAll.Part.allCases))

        try await Self.leave(browser)
        let item = try Item.kept()
        let went = Count()
        ClearAll.atQuit(.everything, browser: browser, store: store, kept: item.keeper) { went.n += 1 }
        #expect(item.data == nil && item.removed == 1, "the kept snapshot goes before the clear starts")
        #expect(await Self.until { went.n == 1 })
        #expect(!Self.visited() && !Self.archived())
        #expect(!(await Self.signedIn()), "the cookie is gone")
        #expect(store.object(forKey: ClearAtQuit.owedKey) == nil)
        // Nothing writes one again in what is left of the run: a sweep in
        // flight when the quit began, or a save on the way out.
        item.keeper.keepLater(["first": [Self.session("late")]], at: Date())
        item.keeper.keepNow(["first": [Self.session("later")]], at: Date())
        item.keeper.settle()
        #expect(item.data == nil && item.wrote == 1)
        // So the next launch has nothing to put back.
        #expect(Item().keeper.restore(item.data, lifetime: 3600) == nil)

        // A run that was killed leaves the snapshot it wrote as it went. The
        // launch that owes cookies removes it instead of putting it back,
        // and keeps the new run's from then on.
        let crashed = Item()
        crashed.data = try JSONEncoder().encode(CookieKeeper.Kept(saved: Date(), stores: ["first": [CookieKeeper.Cookie(Self.session())]]))
        crashed.keeper.forget(closing: false)
        #expect(crashed.data == nil && crashed.removed == 1)
        crashed.keeper.keepNow(["first": [Self.session("new")]], at: Date())
        #expect(crashed.data != nil)
    }

    @Test func theQuitGoesOnWhenClearingDoesNotFinish() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        let item = try Item.kept()
        let stuck = Stuck(), went = Count()
        defer { stuck.release() }

        let began = Date()
        ClearAll.atQuit(.everything, browser: browser, wait: 0.3, store: store, kept: item.keeper,
                        clear: { _, _ in await stuck.wait(); return true }) { went.n += 1 }
        #expect(went.n == 0)
        #expect(await Self.until(5) { went.n == 1 }, "the quit goes on without the clear")
        let took = Date().timeIntervalSince(began)
        #expect(took >= 0.25 && took < 3, "after the bound, \(took) s")
        #expect(store.string(forKey: ClearAtQuit.owedKey) == "everything", "what was owed stays marked")
        #expect(item.data == nil, "and no snapshot was left to put back")

        // The clear coming back late changes nothing: the quit went on
        // once, and the mark is the next launch's to settle.
        stuck.release()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(went.n == 1)
        #expect(store.string(forKey: ClearAtQuit.owedKey) == "everything")
        #expect(ClearAll.owed(in: store, unclean: false) == Set(ClearAll.Part.allCases), "owed after a clean quit too")

        // A clear that comes back saying it left something behind stays owed as well.
        store.removeObject(forKey: ClearAtQuit.owedKey)
        ClearAll.atQuit(.history, browser: browser, store: store, kept: item.keeper, clear: { _, _ in false }) { went.n += 1 }
        #expect(await Self.until { went.n == 2 })
        #expect(store.string(forKey: ClearAtQuit.owedKey) == "history")
        // And a quit that clears less than is still owed does not forget the rest.
        store.set(ClearAtQuit.everything.rawValue, forKey: ClearAtQuit.owedKey)
        let asked = Count()
        ClearAll.atQuit(.history, browser: browser, store: store, kept: item.keeper,
                        clear: { parts, _ in asked.n = parts.count; return true }) { went.n += 1 }
        #expect(await Self.until { went.n == 3 })
        #expect(asked.n == ClearAll.Part.allCases.count)
        #expect(store.object(forKey: ClearAtQuit.owedKey) == nil)
    }

    @Test func aCrashWithTheSettingOnClearsAtTheNextLaunch() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        let all = Set(ClearAll.Part.allCases)

        // What a launch owes: the mark, and after a run that never quit,
        // what its quit would have cleared.
        #expect(ClearAll.owed(in: store, unclean: true).isEmpty, "nothing with the setting off")
        store.set(ClearAtQuit.history.rawValue, forKey: ClearAtQuit.key)
        #expect(ClearAll.owed(in: store, unclean: false).isEmpty, "a clean quit cleared for itself")
        #expect(ClearAll.owed(in: store, unclean: true) == [.history])
        store.set(ClearAtQuit.everything.rawValue, forKey: ClearAtQuit.owedKey)
        #expect(ClearAll.owed(in: store, unclean: false) == all)
        store.removeObject(forKey: ClearAtQuit.owedKey)
        store.set(ClearAtQuit.everything.rawValue, forKey: ClearAtQuit.key)
        #expect(ClearAll.owed(in: store, unclean: true) == all)

        // The launch after a kill, with History, cookies and cache chosen.
        try await Self.leave(browser)
        let launch = OwedClear(parts: ClearAll.owed(in: store, unclean: true), store: store)
        var order: [String] = []
        launch.whenSettled { order.append("page") }
        #expect(order.isEmpty, "a page waits")
        launch.start(browser: browser) { parts, browser in
            let whole = await ClearAll.rest(parts, browser: browser)
            order.append(await Self.signedIn() ? "still signed in" : "cleared")
            return whole
        }
        // Opal's own record goes before the launch brings a row back, and
        // it is owed until the rest is back.
        #expect(!Self.visited() && !Self.archived())
        #expect(store.string(forKey: ClearAtQuit.owedKey) == "everything")
        #expect(order.isEmpty, "and still waits")
        // What the launch archives after that is not history.
        TabArchive.shared.add(ArchivedTab(url: URL(string: "https://clear-all.test/archived-at-launch")!, title: "Archived at launch"))
        await launch.settle(browser: browser)
        #expect(order == ["cleared", "page"], "no page loads before the cookies are gone")
        #expect(!(await Self.signedIn()))
        #expect(Self.archived(), "the launch's own archive stays")
        #expect(store.object(forKey: ClearAtQuit.owedKey) == nil)
        launch.whenSettled { order.append("next page") }
        #expect(order.last == "next page", "pages after it load at once")

        // The usual launch owes nothing: nothing waits, nothing is cleared.
        try await Self.leave(browser)
        let usual = OwedClear(parts: ClearAll.owed(in: store, unclean: false), store: store)
        usual.whenSettled { order.append("usual page") }
        #expect(order.last == "usual page")
        await usual.settle(browser: browser)
        await ClearAll.settleOwed(browser: browser)
        #expect(Self.visited() && Self.archived())
        #expect(await Self.signedIn())

        // A clear that does not come back: pages go on after the bound, and
        // it stays owed for the launch after.
        let stuck = Stuck()
        defer { stuck.release() }
        let slow = OwedClear(parts: all, store: store, bound: 0.3)
        slow.whenSettled { order.append("late page") }
        slow.start(browser: browser) { _, _ in await stuck.wait(); return true }
        #expect(order.last != "late page")
        #expect(await Self.until(5) { order.last == "late page" })
        #expect(store.string(forKey: ClearAtQuit.owedKey) == "everything")
    }

    /// Two pages up in a browser of this test's own, the first in front.
    static func awake(_ browser: Browser) throws -> [Tab] {
        let tabs = [Tab(), Tab()]
        for (index, tab) in tabs.enumerated() {
            tab.restore(url: URL(string: "about:blank#clear-at-quit-\(index)")!, title: "Tab \(index)")
            browser.prepare(tab)
        }
        browser.lay(tabs)
        browser.activeID = tabs[0].id
        for tab in tabs { _ = tab.wake() }
        try #require(tabs.allSatisfy { !$0.asleep && $0.builtPage != nil })
        return tabs
    }

    /// A page that runs on writes cookies behind the clearing, and the
    /// next launch would send them: with cookies among what a quit clears,
    /// every page is put down first, as Erase Everything does. The rows
    /// stay as they were, for the next launch to bring back.
    @Test func pagesSleepBeforeCookiesAreClearedAtQuit() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        let item = try Item.kept()
        let tabs = try Self.awake(browser)
        let front = browser.activeID, places = tabs.map(\.address)
        let went = Count()
        var atClear: [Bool] = []

        ClearAll.atQuit(.everything, browser: browser, store: store, kept: item.keeper,
                        clear: { _, browser in atClear = browser.everyTab.map(\.asleep); return true }) { went.n += 1 }
        #expect(tabs.allSatisfy { $0.asleep && $0.builtPage == nil }, "down before the clear's first step")
        #expect(await Self.until { went.n == 1 })
        #expect(atClear == [true, true], "the clear found no page running")
        #expect(browser.tabs.map(\.id) == tabs.map(\.id) && browser.activeID == front, "the same rows, the same one in front")
        #expect(tabs.map(\.address) == places)
    }

    @Test func aHistoryOnlyQuitLeavesPagesAlone() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }
        let item = try Item.kept()
        let tabs = try Self.awake(browser)
        let went = Count()
        var atClear: [Bool] = []

        ClearAll.atQuit(.history, browser: browser, store: store, kept: item.keeper,
                        clear: { _, browser in atClear = browser.everyTab.map(\.asleep); return true }) { went.n += 1 }
        #expect(await Self.until { went.n == 1 })
        #expect(atClear == [false, false])
        #expect(tabs.allSatisfy { !$0.asleep && $0.builtPage != nil }, "sign-ins stay, and so do the pages using them")
    }

    /// A mark that never came off would clear at every launch from then
    /// on, whatever the setting says by then. The part that can come back
    /// short is the other engine's, which keeps its own debt.
    @Test func aClearThatCameBackShortIsNotOwedAgain() async throws {
        try Self.ownWorld()
        let (browser, done) = Self.world()
        defer { done() }
        let (store, drop) = Self.settings()
        defer { drop() }

        store.set(ClearAtQuit.everything.rawValue, forKey: ClearAtQuit.owedKey)
        store.set(ClearAtQuit.nothing.rawValue, forKey: ClearAtQuit.key)
        let launch = OwedClear(parts: ClearAll.owed(in: store, unclean: false), store: store)
        #expect(launch.parts == Set(ClearAll.Part.allCases))
        launch.start(browser: browser) { _, _ in false }
        await launch.settle(browser: browser)
        #expect(ClearAll.owed(in: store, unclean: false).isEmpty, "the launch tried once; the next one owes nothing")
        #expect(store.object(forKey: ClearAtQuit.owedKey) == nil)

        // Only a clear the bound cut short stays owed, and its coming back
        // afterwards, pages already loading, does not take the mark off.
        let stuck = Stuck()
        defer { stuck.release() }
        var paged = false
        let slow = OwedClear(parts: [.cookies, .cache], store: store, bound: 0.2)
        slow.whenSettled { paged = true }
        slow.start(browser: browser) { _, _ in await stuck.wait(); return true }
        #expect(await Self.until(5) { paged })
        stuck.release()
        await slow.settle(browser: browser)
        #expect(ClearAll.owed(in: store, unclean: false) == Set(ClearAll.Part.allCases))
    }

    @Test func theChoiceStaysOnThisMac() {
        #expect(ClearAtQuit.key == "clear.atQuit" && ClearAtQuit.owedKey == "clear.owed")
        #expect(!SyncShapes.syncs(ClearAtQuit.key))
        #expect(!SyncShapes.syncs(ClearAtQuit.owedKey))
        // Beside a setting that does go, neither is in what is sent.
        let sent = SyncShapes.settings([ClearAtQuit.key: "everything", ClearAtQuit.owedKey: "everything", "quit.warn": false])
        #expect(sent["quit.warn"] != nil)
        #expect(sent[ClearAtQuit.key] == nil && sent[ClearAtQuit.owedKey] == nil)
    }

    @Test func theQuitChoiceIsInSettingsSearchAndIsThePersons() throws {
        let row = try #require(SettingsItem.all.first { $0.id == "clear-at-quit" })
        #expect(row.title == "When Opal quits, clear" && row.page == .privacy)
        #expect(SettingsItem.all.filter { $0.id == row.id }.count == 1)
        for query in ["When Opal quits, clear", "clear when quit", "clear history on quit", "clear cookies on exit", "sign out when Opal quits"] {
            #expect(row.score(query) != nil, "\(query)")
            #expect(SettingsResult.search(query).rows.contains(.item(row)), "\(query)")
        }
        // The person's alone: no agent sets what a quit clears.
        #expect(NativeActions.controlled.contains(row.id))
        #expect(NativeActions.classification(row) == "user_only")
        #expect(!NativeSetting.all.contains { $0.id == row.id })
    }
}
