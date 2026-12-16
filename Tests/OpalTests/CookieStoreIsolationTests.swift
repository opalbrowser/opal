import Foundation
import Testing
import WebKit
@testable import Opal

@MainActor
@Suite(.serialized, .spacesListAlone)
struct CookieStoreIsolationTests {
    @available(macOS 15.4, *)
    @Test func restoringBeforeTabsOpenStillPreparesTheStoresExtensions() throws {
        try #require(Store.testing)
        let id = UUID()
        let list = Extensions.list(of: id)
        try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: list)
        defer {
            Spaces.erase(id)
            Extensions.sweptWorkers.remove(id)
        }

        let restored = try #require(KeptCookies.store(forSavedKey: id.uuidString))
        #expect(Extensions.sweptWorkers.contains(id))
        #expect(Spaces.store(for: id) === restored)
    }

    @Test func aSavedStoreDoesNotFollowItsSpacesNewSignIns() async throws {
        try #require(Store.testing)
        try #require(ProcessInfo.processInfo.environment["OPAL_SWITCH_ISOLATE_WEBKIT"] == "1")
        let id = UUID()
        let peer = UUID()
        let original = Spaces.store(identified: id)
        let other = Spaces.store(identified: peer)
        let shared = Store.websites
        try #require(shared.identifier == Store.probeStore(1))
        let sharing = Spaces.sharing
        defer {
            _ = Spaces.read()
            Spaces.sharing = sharing
            Spaces.erase(id)
            Spaces.erase(peer)
        }

        let saved = CookieKeeper.Cookie(name: "session", value: "saved", domain: ".store-fixture.test",
                                       path: "/", secure: false, httpOnly: true, sameSite: nil)
        let cookie = try #require(saved.cookie)
        await original.httpCookieStore.setCookie(cookie)
        let snapshot = (await original.httpCookieStore.allCookies()).map(CookieKeeper.Cookie.init)
        await original.httpCookieStore.deleteCookie(cookie)
        try #require(snapshot.map(\.value) == ["saved"])

        Spaces.joining(id, with: peer)
        #expect(Spaces.store(for: id) === other)
        #expect(KeptCookies.store(forSavedKey: id.uuidString) === original)

        Spaces.sharing.insert(id)
        #expect(Spaces.store(for: id).identifier == shared.identifier)
        let restored = try #require(KeptCookies.store(forSavedKey: id.uuidString))
        // Keep the failing fixture from writing outside the original jar.
        try #require(restored === original)
        await withCheckedContinuation { done in
            SessionCookieRestore.restore(snapshot.compactMap(\.cookie), in: restored.httpCookieStore) { done.resume() }
        }
        #expect((await original.httpCookieStore.allCookies()).map(\.value) == ["saved"])
        let otherCookies = await other.httpCookieStore.allCookies()
        let sharedCookies = await shared.httpCookieStore.allCookies()
        #expect(otherCookies.isEmpty)
        #expect(!sharedCookies.contains { $0.domain == cookie.domain })
        #expect(KeptCookies.store(forSavedKey: "first")?.identifier == shared.identifier)
        #expect(KeptCookies.store(forSavedKey: "invalid") == nil)
    }

    // MARK: a deleted space's store

    /// Erased, a store is not opened again at the next launch to be handed
    /// what the last run kept of it: that brought the store back on disk
    /// with the session cookies the erase had removed, and the next save
    /// kept them again, launch after launch.
    @Test func anErasedStoreIsNotMadeAgainForItsSavedCookies() throws {
        try #require(Store.testing)
        let id = UUID()
        _ = Spaces.store(identified: id)
        Spaces.erase(id)
        #expect(Spaces.madeStores[id] == nil)
        #expect(KeptCookies.store(forSavedKey: id.uuidString) == nil)
        #expect(Spaces.madeStores[id] == nil, "not opened again")
    }

    /// Kept for its day, a deleted space's store still gets its session
    /// cookies back, so Restore Data brings the space back signed in
    /// (roadmap B1); with its day out it is as good as erased.
    @Test func aKeptStoreGetsItsCookiesBackUntilItsDayIsOut() throws {
        try #require(Store.testing)
        let id = UUID()
        let kept = Spaces.keptSignIns
        defer {
            Spaces.keptSignIns = kept
            Spaces.erase(id)
        }
        Spaces.keptSignIns[id.uuidString] = Date().addingTimeInterval(3600).timeIntervalSince1970
        #expect(KeptCookies.store(forSavedKey: id.uuidString) != nil, "within its day")
        Spaces.keptSignIns[id.uuidString] = Date().addingTimeInterval(-1).timeIntervalSince1970
        #expect(KeptCookies.store(forSavedKey: id.uuidString) == nil, "its day is out")
    }

    /// A store a listed space signs in with is never taken for erased,
    /// whatever list still names it: a space brought back by Restore Data
    /// keeps its id, and its store's.
    @Test func aStoreASpaceSignsInWithStillGetsItsCookiesBack() throws {
        try #require(Store.testing)
        let listed = Spaces.read()
        let work = Space(id: UUID(), name: "Back Again", icon: "🔁", ownSignIns: true)
        let kept = Spaces.keptSignIns
        defer {
            Spaces.write(listed)
            Spaces.keptSignIns = kept
            Spaces.erase(work.id)
        }
        Spaces.write(listed + [work])
        Spaces.keptSignIns[work.id.uuidString] = Date().addingTimeInterval(-1).timeIntervalSince1970
        #expect(KeptCookies.store(forSavedKey: work.id.uuidString) != nil)
    }
}
