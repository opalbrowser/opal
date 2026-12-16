import Foundation
import Testing
import WebKit
@testable import Opal

/// When a space with sign-ins of its own, deleted and brought back by
/// Restore Data, comes back signed in, and when signed out
/// (docs/opal-roadmap.md, B1).
///
/// A copy keeps the space's id and the space it signs in with, and the id
/// is the identifier of its WebKit store, so a restored space asks WebKit
/// for the store it had (Spaces.store(for:)). While that store is still on
/// disk, the restored space is signed in: a restore within ⌘Z's minute, or
/// within the day a deleted space's store is kept (Spaces.signInsKept),
/// takes the space off the lists of stores to erase
/// (Backups.restoreAtLaunch). After that day the store is emptied and
/// removed (Spaces.erase), as the question that deletes a space says, a
/// restore finds an empty store by the same name, and Restore Data's
/// question names the space before it restores (RestoreData.signedOut).
///
/// Every cookie here is made up, in stores of this test's own, and every
/// copy is in a folder of its own.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct RestoredSpaceSignInsTests {
    private let initial = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)

    // MARK: the world

    /// A folder of sidebar files of its own, with its own copies, for the
    /// backup and the restore: the space listed with a row of one tab.
    private struct Copies {
        let data: URL
        let backups: URL

        func list(_ spaces: [Space]) throws {
            try JSONEncoder().encode(spaces).write(to: data.appendingPathComponent("spaces.json"))
        }

        func row(_ space: Space) throws {
            let name = space.id == Space.firstID ? "session.json" : "session-\(space.id.uuidString).json"
            let entries = [Session.Entry(url: "https://restore-signin.test/\(space.name.lowercased())", title: space.name)]
            try JSONEncoder().encode(Session.Shape(tabs: entries, active: 0)).write(to: data.appendingPathComponent(name))
        }

        func spaces() -> [Space]? { SpaceRecovery.read(at: data.appendingPathComponent("spaces.json")) }
    }

    private func copies(_ body: (Copies) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("restored-signins-\(UUID())")
        let copies = Copies(data: root.appendingPathComponent("data"), backups: root.appendingPathComponent("data/Backups"))
        try FileManager.default.createDirectory(at: copies.data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(copies)
    }

    /// A window with Personal and `work` in the test world, as
    /// ProfileDeletionTests has one; the list, the settings it touches and
    /// the window's files as they were after, and `work`'s store removed.
    private func window(_ work: Space, _ check: (Browser) async throws -> Void) async throws {
        try #require(Store.testing)
        Session.settle()
        let saved = Spaces.read(), sharing = Spaces.sharing, current = Spaces.current
        let settings = Store.settings
        let keys = ["spaces", "space.current", "spaces.erasing-soon", "spaces.erasing", "spaces.erasing-later"]
        let kept = keys.map { ($0, settings.object(forKey: $0)) }
        Spaces.write([initial, work])
        let browser = Browser(windowID: UUID())
        browser.prefs.usesSpaces = true
        browser.spaces = [initial, work]
        browser.spaceID = initial.id
        Spaces.sharing = [initial.id]
        browser.lay([])
        var failed: Error?
        do { try await check(browser) } catch { failed = error }
        browser.letGo()
        Spaces.write(saved); Spaces.sharing = sharing; Spaces.current = current
        for (key, value) in kept { settings.set(value, forKey: key) }
        Session.settle()
        for id in [initial.id, work.id] {
            let suffix = id == Space.firstID ? "" : "-\(id.uuidString)"
            try? FileManager.default.removeItem(at: Store.file("session-window-\(browser.windowID!.uuidString)\(suffix).json"))
        }
        Session.erase(space: work.id)
        settings.removeObject(forKey: "window.\(browser.windowID!.uuidString).space")
        await removeStore(work.id)
        if let failed { throw failed }
    }

    /// WebKit lets go of a store a moment after the last view of it does.
    private func removeStore(_ id: UUID) async {
        for _ in 0..<20 {
            if (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil { return }
            if !(await WKWebsiteDataStore.allDataStoreIdentifiers).contains(id) { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// A made-up sign-in that lasts a day, as a site's would: on disk, not
    /// only in memory.
    private func signIn() throws -> HTTPCookie {
        try #require(HTTPCookie(properties: [
            .name: "restore-signin", .value: "fixture-only", .domain: "restore-signin.test", .path: "/",
            .expires: Date().addingTimeInterval(86_400),
        ]))
    }

    /// Whether the store WebKit keeps under `id` holds that sign-in: a store
    /// asked for afresh by its identifier, as one for a space restored at
    /// launch is.
    private func signedIn(_ id: UUID) async -> Bool {
        await WKWebsiteDataStore(forIdentifier: id).httpCookieStore.allCookies()
            .contains { $0.name == "restore-signin" && $0.value == "fixture-only" }
    }

    /// The same, asked again until it says `want` or five seconds pass:
    /// WebKit empties a store a moment after it is asked to.
    private func signedIn(_ id: UUID, becomes want: Bool) async -> Bool {
        for _ in 0..<50 {
            if await signedIn(id) == want { return want }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await signedIn(id)
    }

    private func point(_ url: URL, in copies: Copies) throws -> Backups.Point {
        try #require(Backups.list(in: copies.backups).first { $0.url == url })
    }

    // MARK: the store a restored space asks for

    @Test func aRestoredSpaceSignsInWithTheStoreItHad() async throws {
        try await copies { copies in
            let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)
            // A second space of one profile of another browser, on Work's store.
            let joined = Space(id: UUID(), name: "Work Too", icon: "🧪", ownSignIns: true, signInWith: work.id)
            try copies.list([initial, work, joined])
            try copies.row(initial)
            try copies.row(work)
            let copy = try #require(Backups.take(.removal, from: copies.data, into: copies.backups))
            try copies.list([initial])
            _ = try Backups.restore(copy, to: copies.data, backups: copies.backups)

            let back = try #require(copies.spaces())
            #expect(back == [initial, work, joined])
            // Each signs in where it did: Work with its own store, by its own
            // id, and Work Too with Work's.
            #expect(Spaces.routing(back) == [joined.id: work.id])
            #expect(back.filter(\.ownSignIns).map { Spaces.routing(back)[$0.id] ?? $0.id } == [work.id, work.id])
        }
    }

    // MARK: what is in that store by then

    /// The space listed with Personal, its sign-in set, and the copy taken
    /// as it leaves the list (Backups.beforeRemoval).
    private func signedInCopy(_ work: Space, in copies: Copies) async throws -> URL {
        await Spaces.store(for: work.id).httpCookieStore.setCookie(try signIn())
        #expect(await signedIn(work.id), "a store asked for by its identifier is the jar the space had")
        try copies.list([initial, work])
        try copies.row(initial)
        try copies.row(work)
        return try #require(Backups.take(.removal, from: copies.data, into: copies.backups))
    }

    /// Restore Data's asking, and the launch that puts the copy back.
    private func restore(_ copy: URL, of space: Space, in copies: Copies) throws -> Space {
        try copies.list([initial])
        let asked = try point(copy, in: copies)
        #expect(Backups.ask(asked, backups: copies.backups))
        #expect(Backups.restoreAtLaunch(to: copies.data, backups: copies.backups, settings: Store.settings) == copy)
        return try #require(copies.spaces()?.first { $0.id == space.id })
    }

    @Test func aSpaceRestoredWithinTheDayKeepsItsSignIns() async throws {
        let work = Space(id: UUID(), name: "Restore Day", icon: "💼", ownSignIns: true)
        try await copies { copies in
            try await window(work) { browser in
                let copy = try await signedInCopy(work, in: copies)

                // As an agent, the bench or sync deletes it, and as ⌘Z's minute
                // ends for one deleted by hand: its row goes, its store is kept
                // for a day.
                browser.deleteSpace(work.id)
                #expect(!browser.spaces.contains { $0.id == work.id })
                let due = try #require(Spaces.keptSignIns[work.id.uuidString])
                #expect(abs(due - Date().addingTimeInterval(Spaces.signInsKept).timeIntervalSince1970) < 60)
                #expect(!(Store.settings.stringArray(forKey: "spaces.erasing") ?? []).contains(work.id.uuidString))
                #expect(await signedIn(work.id), "kept for its day")
                #expect(await RestoreData.signedOut(restoring: copy).isEmpty, "the question names no space")

                // Restore Data within the day brings it back signed in, and
                // nothing is left to erase its store later.
                let back = try restore(copy, of: work, in: copies)
                #expect(back.id == work.id)
                #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
                #expect(await signedIn(work.id), "its store, by the same id, still has the sign-in")
            }
        }
    }

    @Test func aSpaceRestoredAfterItsDayComesBackSignedOutAndIsNamed() async throws {
        let work = Space(id: UUID(), name: "Restore Work", icon: "💼", ownSignIns: true)
        try await copies { copies in
            try await window(work) { browser in
                let copy = try await signedInCopy(work, in: copies)
                browser.deleteSpace(work.id)
                #expect(Spaces.keptSignIns[work.id.uuidString] != nil)

                // A day and a moment on: its store emptied and removed.
                Spaces.eraseKeptWhenDue(now: Date().addingTimeInterval(Spaces.signInsKept + 1))
                #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
                #expect((Store.settings.stringArray(forKey: "spaces.erasing") ?? []).contains(work.id.uuidString))
                #expect(await signedIn(work.id, becomes: false) == false, "the sign-in is erased a day after the space")

                // Restore Data's question names it before anything is restored...
                #expect(await RestoreData.signedOut(restoring: copy) == ["Restore Work"])
                // ...and it comes back by the same id, its store empty: signed out.
                let back = try restore(copy, of: work, in: copies)
                #expect(back.ownSignIns && back.signInWith == nil)
                #expect(await signedIn(Spaces.routing([back])[back.id] ?? back.id) == false)
            }
        }
    }

    @Test func signingOutEverywhereErasesTheKeptOnesNow() async throws {
        let work = Space(id: UUID(), name: "Restore Now", icon: "🧹", ownSignIns: true)
        try await copies { copies in
            try await window(work) { browser in
                _ = try await signedInCopy(work, in: copies)
                browser.deleteSpace(work.id)
                #expect(Spaces.keptSignIns[work.id.uuidString] != nil)
                Spaces.eraseKeptNow()
                #expect(Spaces.keptSignIns.isEmpty)
                #expect(await signedIn(work.id, becomes: false) == false, "Signed out everywhere means these too")
            }
        }
    }

    @Test func aStoreASpaceSignsInWithAgainIsNotErasedWhenItsDayIsOut() async throws {
        let work = Space(id: UUID(), name: "Restore Back", icon: "🔁", ownSignIns: true)
        try await copies { copies in
            try await window(work) { browser in
                _ = try await signedInCopy(work, in: copies)
                browser.deleteSpace(work.id)
                // Listed again without the launch that spares it: the clock
                // leaves a store in use alone.
                Spaces.write([initial, work])
                Spaces.eraseKeptWhenDue(now: Date().addingTimeInterval(Spaces.signInsKept + 1))
                #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
                #expect(!(Store.settings.stringArray(forKey: "spaces.erasing") ?? []).contains(work.id.uuidString))
                #expect(await signedIn(work.id))
            }
        }
    }

    // MARK: what Restore Data's question says

    @Test func theQuestionNamesOnlySpacesWhoseStoreIsGone() {
        let personal = initial
        let kept = Space(id: UUID(), name: "Kept", icon: "1", ownSignIns: true)
        let gone = Space(id: UUID(), name: "Gone", icon: "2", ownSignIns: true)
        let emptied = Space(id: UUID(), name: "Emptied", icon: "3", ownSignIns: true)
        let listed = Space(id: UUID(), name: "Listed", icon: "4", ownSignIns: true)
        let shared = Space(id: UUID(), name: "Shared", icon: "5", ownSignIns: false)
        let joined = Space(id: UUID(), name: "Joined", icon: "6", ownSignIns: true, signInWith: listed.id)
        let named = RestoreData.signedOut([personal, kept, gone, emptied, listed, shared, joined],
                                          listed: [personal, listed],
                                          kept: [kept.id.uuidString], erasing: [emptied.id.uuidString],
                                          onDisk: [kept.id, emptied.id, listed.id])
        #expect(named == ["Gone", "Emptied"])
    }

    @Test func theQuestionSaysWhoComesBackSignedOut() {
        let row = RestoreData.Row(point: .init(url: URL(fileURLWithPath: "/tmp/x"), date: Date(), reason: .removal),
                                  holds: .init(spaces: 2, pinned: 0, tabs: 1))
        #expect(!RestoreData.warning(restoring: row, over: nil).contains("signed out"))
        #expect(RestoreData.signedOutWords(["Work"]) == "\u{201C}Work\u{201D} comes back signed out: its sign-ins are no longer on this Mac.")
        #expect(RestoreData.signedOutWords(["Work", "Home"]) == "\u{201C}Work\u{201D} and \u{201C}Home\u{201D} come back signed out: their sign-ins are no longer on this Mac.")
        #expect(RestoreData.signedOutWords(["A", "B", "C"]).hasPrefix("\u{201C}A\u{201D}, \u{201C}B\u{201D} and \u{201C}C\u{201D} come back"))
        #expect(RestoreData.warning(restoring: row, over: nil, signedOut: ["Work"]).hasSuffix(RestoreData.signedOutWords(["Work"])))
    }

    @Test func aSpaceRestoredWithinItsMinuteKeepsItsSignIns() async throws {
        let work = Space(id: UUID(), name: "Restore Soon", icon: "🌱", ownSignIns: true)
        try await copies { copies in
            try await window(work) { browser in
                let cookie = try signIn()
                await Spaces.store(for: work.id).httpCookieStore.setCookie(cookie)
                try copies.list([initial, work])
                try copies.row(initial)
                try copies.row(work)
                let copy = try #require(Backups.take(.removal, from: copies.data, into: copies.backups))

                // Deleted by hand: listed to be erased, its store untouched for ⌘Z's minute.
                browser.deleteSpace(work.id, undoable: true)
                #expect((Store.settings.stringArray(forKey: "spaces.erasing-soon") ?? []).contains(work.id.uuidString + ":own"))
                #expect(await signedIn(work.id))

                // Restore Data in that minute: Opal quits and the next launch
                // restores before it erases anything (Spaces.finishErasing).
                try copies.list([initial])
                let asked = try point(copy, in: copies)
                #expect(Backups.ask(asked, backups: copies.backups))
                #expect(Backups.restoreAtLaunch(to: copies.data, backups: copies.backups, settings: Store.settings) == copy)
                #expect(!(Store.settings.stringArray(forKey: "spaces.erasing-soon") ?? []).contains { $0.hasPrefix(work.id.uuidString) },
                        "nothing is left to erase the restored space's store at launch")
                #expect(copies.spaces()?.contains { $0.id == work.id } == true)
                #expect(await signedIn(work.id), "its store, by the same id, still has the sign-in")

                // The minute's erasing called off, then the store let go of for good.
                #expect(browser.undoWindow())
                browser.deleteSpace(work.id)
            }
        }
    }
}
