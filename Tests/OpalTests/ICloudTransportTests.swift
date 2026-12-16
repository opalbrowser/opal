import CloudKit
import Foundation
import Testing
import SyncKit
@testable import Opal

/// Sync through iCloud (ICloudTransport.swift): SyncKit's journal carried by
/// a CKSyncEngine stand-in kept in memory (ICloudMemory.swift), two or three
/// Macs to an account. Round trips, conflicts merged and sent again,
/// removals reaching the other side, the account changing and the zone
/// deleted turning sync off, large records as assets, the kinds that never
/// leave, batches, and nothing awaited from inside a callback. CloudKit is
/// never reached. Scenarios ported from Search's ICloudSyncTests (MIT).
@Suite(.serialized)
struct ICloudTransportTests {
    init() { SyncShapes.register() }

    // MARK: Stand-ins

    /// One Mac: its journal, its transport, the engine beneath.
    final class Mac: @unchecked Sendable {
        let journal: Journal
        let transport: ICloudTransport
        private let lock = NSLock()
        private var made: [MemoryEngine] = []
        private var heard: [ICloudTransport.Stop] = []
        private var delivered = 0

        init(_ device: String, cloud: MemoryCloud, journal: Journal? = nil, makeZone: Bool = true,
             excluding: Set<String> = []) throws {
            let journal = try journal ?? Journal(path: nil, device: device)
            self.journal = journal
            var box: Mac?
            transport = ICloudTransport(journal: journal, excluding: excluding, makeZone: makeZone) { owner, state, zone in
                let engine = MemoryEngine(owner: owner, cloud: cloud, state: state, makeZone: zone)
                box?.lock.withLock { box?.made.append(engine) }
                return engine
            }
            box = self
            transport.retryScale = 0.001
            transport.stopped = { [weak self] stop in self?.lock.withLock { self?.heard.append(stop) } }
            transport.deliver = { [weak self] items in
                guard let self else { return }
                self.lock.withLock { self.delivered += items.count }
                _ = try? journal.receive(items)
            }
        }

        var engine: MemoryEngine? { lock.withLock { made.last } }
        var engines: [MemoryEngine] { lock.withLock { made } }
        var stops: [ICloudTransport.Stop] { lock.withLock { heard } }
        var deliveries: Int { lock.withLock { delivered } }
        var state: ICloudTransport.State { transport.queue.sync { transport.state } }

        /// Started, and caught up.
        func live() async throws {
            transport.start()
            try await until { self.state == .live }
        }

        func sync() async throws { try await transport.syncNow() }
    }

    /// Until `condition`, or two seconds.
    static func until(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(condition())
    }
    func until(_ condition: @escaping () -> Bool) async throws { try await Self.until(condition) }

    /// Delete from iCloud, from this Mac, awaited.
    private func erase(_ mac: Mac) async -> Error? {
        await withCheckedContinuation { (done: CheckedContinuation<Error?, Never>) in mac.transport.erase { done.resume(returning: $0) } }
    }

    private func mark(_ id: String) -> SyncKit.Record.Key { .init(collection: SyncCollection.bookmark, id: id) }

    private func page(_ title: String, _ url: String) -> [String: Value] {
        ["title": .string(title), "url": .string(url), "parent": .string(SyncCollection.root), "order": .string("a")]
    }

    // MARK: Round trips

    @Test func aChangeOnOneMacReachesTheOtherAndBack() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        try a.journal.change(mark("one"), page("Example", "https://example.com/"))
        try await a.live()
        try await a.sync()
        #expect(cloud.names == [ICloudPayload.name(mark("one"))])
        #expect(!a.journal.isDirty(mark("one")), "taken by iCloud")
        #expect(a.journal.cloudFields(mark("one")) == MemoryCloud.tag(1), "its system fields kept with the journal")
        #expect(a.journal.cloudState != nil, "and the engine's state")

        try await b.live()
        #expect(b.journal.record(mark("one"))?["title"] == .string("Example"), "the first fetch brings it")

        try b.journal.change(mark("one"), ["title": .string("Renamed")])
        try await b.sync()
        try await a.sync()
        #expect(a.journal.record(mark("one"))?["title"] == .string("Renamed"))
        #expect(a.journal.record(mark("one")) == b.journal.record(mark("one")), "the same record on both")
    }

    @Test func spacesAndBookmarksToldByOneMacReadTheSameOnTheOther() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        let spaces = [Space(id: Space.firstID, name: "Home", icon: "🏠", ownSignIns: false),
                      Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true, origin: "Arc:1")]
        var read = SyncCenter.Flush(collections: [SyncShapes.space, SyncShapes.bookmark])
        read.spaces = spaces
        read.bookmarks = [.site("A", URL(string: "https://a.test")!, added: nil)]
        try SyncCenter.tell(read, into: a.journal)
        try await a.live()
        try await a.sync()
        try await b.live()
        #expect(SyncShapes.spaces(from: b.journal.living(SyncShapes.space)) == spaces, "every profile's spaces")
        #expect(SyncShapes.bookmarks(from: b.journal.all(SyncShapes.bookmark)).map(\.title) == ["A"])
    }

    @Test func aProfilesNameToldByOneMacReadsTheSameOnTheOther() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        let office = BrowsingProfile(id: UUID(), name: "Office", edited: 100)
        let side = BrowsingProfile(id: UUID(), name: "Side", edited: 200, gone: true)
        var read = SyncCenter.Flush(collections: [SyncShapes.space])
        read.profiles = [office, side]
        try SyncCenter.tell(read, into: a.journal)
        try await a.live()
        try await a.sync()
        try await b.live()
        #expect(Profiles.profiles(from: b.journal.all(SyncShapes.spaceProfile)) == Profiles.merged([office, side], []), "a name and a deletion")
    }

    @Test func aRelaunchCarriesOnFromWhereItWas() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        try await b.live()
        #expect(b.deliveries == 1)
        b.transport.stop()
        // The same journal, a new transport: its engine starts from the
        // state the journal kept, so nothing old comes again.
        let again = try Mac("b", cloud: cloud, journal: b.journal, makeZone: false)
        try await again.live()
        try await again.sync()
        #expect(again.deliveries == 0)
        try a.journal.change(mark("two"), page("Two", "https://two.test/"))
        try await a.sync()
        try await again.sync()
        #expect(again.deliveries == 1)
        #expect(again.journal.record(mark("two")) != nil)
    }

    // MARK: Conflicts

    @Test func aSaveRefusedForAnotherMacsIsMergedAndSentAgain() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        try await b.live()

        // Both change it, neither having heard of the other's.
        try a.journal.change(mark("one"), ["title": .string("Title from A")])
        try await a.transport.sendNow()
        try b.journal.change(mark("one"), ["url": .string("https://from-b.test/")])
        try await b.transport.sendNow()

        // B's save met A's: iCloud's copy merged into B's through receive,
        // and the merge went up on top of it.
        let merged = try #require(b.journal.record(mark("one")))
        #expect(merged["title"] == .string("Title from A"))
        #expect(merged["url"] == .string("https://from-b.test/"))
        #expect(!b.journal.isDirty(mark("one")))
        #expect(cloud.record(ICloudPayload.name(mark("one")))?.tag == 3)

        try await a.sync()
        #expect(a.journal.record(mark("one")) == merged, "both Macs hold the same record")
    }

    @Test func aRecordGoneFromICloudGoesAgainAsNew() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        cloud.forget(ICloudPayload.name(mark("one")))
        try a.journal.change(mark("one"), ["title": .string("Again")])
        try await a.transport.sendNow()
        #expect(cloud.record(ICloudPayload.name(mark("one")))?.tag == 1, "made again")
        #expect(!a.journal.isDirty(mark("one")))
    }

    // MARK: Removals

    @Test func aRemovalReachesTheOtherMac() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        let tab = SyncKit.Record.Key(collection: SyncCollection.tab, id: UUID().uuidString)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try a.journal.change(tab, ["url": .string("https://tab.test/"), "parent": .string(Space.firstID.uuidString), "order": .string("a")])
        try await a.live()
        try await a.sync()
        try await b.live()
        #expect(b.journal.record(tab)?.alive() == true)

        try b.journal.remove(tab)
        try b.journal.remove(mark("one"))
        try await b.sync()
        try await a.sync()
        #expect(a.journal.record(tab)?.alive() == false, "the tab closed elsewhere is closed here")
        #expect(a.journal.record(mark("one"))?.alive() == false)
        // A tab closed stays closed, though the other Mac moved it since.
        try a.journal.change(tab, ["order": .string("b")])
        #expect(a.journal.record(tab)?.alive() == false)
    }

    // MARK: The account and the zone

    @Test func signingOutTurnsSyncOffAndForgetsTheAccount() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        let engine = try #require(a.engine)
        await engine.announce(.signedOut)
        try await until { a.stops == [.accountChanged] }
        #expect(a.state == .off)
        #expect(a.journal.cloudState == nil)
        #expect(a.journal.cloudFields(mark("one")) == nil, "nothing of the last account stays")
        #expect(a.journal.record(mark("one")) != nil, "what is on this Mac stays")
    }

    @Test func anotherAccountTurnsSyncOffToo() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        try await a.live()
        await a.engine?.announce(.switched)
        try await until { a.stops == [.accountChanged] }
    }

    @Test func signedOutAtTheStartSaysWhyAndFetchesNothing() async throws {
        let cloud = MemoryCloud()
        cloud.account = .signedOut
        let a = try Mac("a", cloud: cloud)
        a.transport.start()
        try await until { a.state == .waiting("Sign in to iCloud in System Settings") }
        #expect(a.engine?.fetches == 0)
        // Signed in, as CKSyncEngine says it: it carries on.
        cloud.account = .signedIn
        await a.engine?.announce(.signedIn)
        try await until { a.state == .live }
    }

    @Test func iCloudOutOfReachIsTriedAgain() async throws {
        let cloud = MemoryCloud()
        cloud.account = .unreachable
        let a = try Mac("a", cloud: cloud)
        a.transport.start()
        try await until { a.state == .waiting("Couldn’t reach iCloud. Trying again.") }
        cloud.account = .signedIn
        try await until { a.state == .live }
        #expect(ICloudTransport.backoff(0) == 30 && ICloudTransport.backoff(20) == 900)
    }

    @Test func theZoneDeletedFromAnotherMacTurnsSyncOffThereAndIsntMadeAgain() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        try await b.live()

        // Delete from iCloud, on A.
        let erased = await erase(a)
        #expect(erased == nil)
        #expect(cloud.zone == nil)
        #expect(a.state == .off)

        // B, carrying on, finds it gone: off, saying why, and nothing made again.
        try b.journal.change(mark("one"), ["title": .string("Still here")])
        try await b.sync()
        try await until { b.stops == [.zoneDeleted] }
        #expect(cloud.zone == nil, "the zone is not made again")
        #expect(cloud.names.isEmpty)
        #expect(b.journal.record(mark("one"))?["title"] == .string("Still here"), "what is on the Mac stays")
        #expect(b.journal.cloudState == nil)
    }

    @Test func aSaveIntoADeletedZoneTurnsSyncOff() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        try await a.live()
        try await a.sync()
        try await b.live()
        _ = await erase(a)
        try b.journal.change(mark("one"), page("One", "https://one.test/"))
        try await b.transport.sendNow()
        try await until { b.stops == [.zoneDeleted] }
        #expect(cloud.zone == nil && cloud.names.isEmpty)
    }

    @Test func aMacTurningOnAfterADeleteStartsAFreshZone() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        try await a.live()
        _ = await erase(a)
        let c = try Mac("c", cloud: cloud)
        try c.journal.change(mark("one"), page("One", "https://one.test/"))
        try await c.live()
        try await c.sync()
        #expect(cloud.zone != nil)
        #expect(cloud.names.count == 1)
    }

    // MARK: Large records

    @Test func aRecordOver256KiBGoesAsAnAssetAndComesBackWhole() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        let big = SyncKit.Record.Key(collection: SyncCollection.routine, id: "big")
        let words = String(repeating: "a long routine prompt ", count: 16_000)
        try a.journal.change(big, ["prompt": .string(words)])
        try await a.live()
        try await a.sync()
        #expect(cloud.assets == 1)
        try await b.live()
        #expect(b.journal.record(big)?["prompt"] == .string(words))
    }

    @Test func theCloudKitRecordCarriesALargePayloadAsAnAsset() throws {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        let id = CKRecord.ID(recordName: "x", zoneID: CloudKitEngine.zoneID)

        let small = Data(repeating: 1, count: 1_000)
        let inline = CKRecord(recordType: ICloudPayload.recordType, recordID: id)
        try ICloudPayload.fill(inline, with: small, staging: staging)
        #expect(inline["asset"] == nil)
        #expect(inline.encryptedValues["payload"] as? Data == small)
        #expect(try ICloudPayload.payload(of: inline) == small)

        let large = Data(repeating: 2, count: ICloudPayload.inlineBytes + 1)
        let carried = CKRecord(recordType: ICloudPayload.recordType, recordID: id)
        try ICloudPayload.fill(carried, with: large, staging: staging)
        #expect(carried.encryptedValues["payload"] == nil)
        #expect(carried["asset"] is CKAsset)
        #expect(try ICloudPayload.payload(of: carried) == large)

        // A payload that isn't what was sent is refused.
        carried.encryptedValues["digest"] = Data(repeating: 0, count: 32) as CKRecordValue
        #expect(throws: ICloudPayload.Failure.self) { try ICloudPayload.payload(of: carried) }
        #expect(throws: ICloudPayload.Failure.self) {
            try ICloudPayload.fill(carried, with: Data(count: ICloudPayload.largest + 1), staging: staging)
        }
    }

    // MARK: What never leaves

    @Test func onlyTheBrowsersOwnKindsGo() async throws {
        #expect(ICloudKinds.allowed == ["space", "spaceprofile", "tab", "folder", "pair", "bookmark", "setting", "icon", "routine"])
        #expect(ICloudKinds.allowed.isDisjoint(with: ICloudKinds.kept))
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        let never = [SyncCollection.login, SyncCollection.code, SyncCollection.card, SyncCollection.address,
                     SyncCollection.visit, SyncCollection.chat, SyncCollection.chatItem, SyncCollection.memory,
                     SyncCollection.file, SyncCollection.answer, SyncCollection.plugin, SyncCollection.pluginPart,
                     SyncCollection.ext, SyncCollection.send, SyncCollection.project]
        for collection in never {
            try a.journal.change(.init(collection: collection, id: "x"), ["secret": .string("never leaves")])
        }
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        #expect(cloud.names == [ICloudPayload.name(mark("one"))])
        for collection in never { #expect(a.journal.isDirty(.init(collection: collection, id: "x")), "\(collection) stays here") }
    }

    @Test func aKindThatNeverLeavesIsNotTakenInEither() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        try await a.live()
        let login = SyncKit.Record(collection: SyncCollection.login, id: "site", fields: ["password": .string("x")],
                                   stamps: ["password": Stamp(wall: 1, device: "z")])
        let payload = try JSONEncoder().encode(login)
        await a.transport.engine(fetched: [ICloudItem(name: ICloudPayload.name(login.key), payload: payload, fields: nil)], deleted: [])
        #expect(a.journal.record(login.key) == nil)
        // A record under a name that isn't its own is refused.
        let bookmark = SyncKit.Record(collection: SyncCollection.bookmark, id: "b", fields: ["title": .string("B")],
                                      stamps: ["title": Stamp(wall: 1, device: "z")])
        await a.transport.engine(fetched: [ICloudItem(name: "wrong", payload: try JSONEncoder().encode(bookmark), fields: nil)], deleted: [])
        #expect(a.journal.record(bookmark.key) == nil)
        #expect(a.deliveries == 0)
    }

    @Test func aKindTurnedOffStaysAndComesBackWhole() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        let b = try Mac("b", cloud: cloud, excluding: [SyncCollection.bookmark])
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await a.live()
        try await a.sync()
        try b.journal.change(mark("mine"), page("Mine", "https://mine.test/"))
        try await b.live()
        try await b.sync()
        #expect(b.journal.record(mark("one")) == nil, "not taken while off")
        #expect(b.journal.isDirty(mark("mine")) && cloud.names.count == 1, "nor sent")
        b.transport.setExcluded([], refetch: true)
        try await until { b.state == .live && b.journal.record(mark("one")) != nil }
        try await b.sync()
        #expect(cloud.names.count == 2)
    }

    // MARK: Batches and callbacks

    @Test func atMost250GoInOneBatch() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        for n in 0..<600 { try a.journal.change(mark("m\(n)"), page("M\(n)", "https://m\(n).test/")) }
        try await a.live()
        try await a.sync()
        #expect(cloud.names.count == 600)
        #expect(a.engine?.largestBatch == 250)
        #expect(a.journal.dirtyKeys().isEmpty)
    }

    /// CloudKit's crash on a real account ("Cannot await a call into
    /// CKSyncEngine from within a delegate callback"): nothing the
    /// transport does from a callback awaits the engine (Search's test).
    @Test func nothingAwaitsTheEngineFromInsideACallback() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        try await MemoryEngine.Callback.$inside.withValue(true) { try await a.live() }
        try await a.sync()
        try await b.live()
        try a.journal.change(mark("one"), ["title": .string("A")])
        try await a.transport.sendNow()
        try b.journal.change(mark("one"), ["url": .string("https://b.test/")])
        try await b.transport.sendNow()
        cloud.account = .signedIn
        await b.engine?.announce(.signedIn)
        try await b.sync()
        await b.engine?.announce(.signedOut)
        try await until { b.stops == [.accountChanged] }
        for engine in a.engines + b.engines {
            #expect(engine.awaitedInside == [], "awaited from inside a callback: CloudKit would stop the app")
        }
    }

    // MARK: Sync Now

    /// A center whose line is this Mac's transport, caught up: it hears the
    /// state, the time and the problem line as it hears iCloud's own.
    @MainActor private func center(on mac: Mac) async throws -> SyncCenter {
        let center = SyncCenter()
        center.wear(mac.transport)
        try await mac.live()
        try await settled { center.state == .live && center.lastSynced != nil }
        return center
    }

    /// Until `condition` on the main thread, where a center's state is, or two seconds.
    @MainActor private func settled(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(condition())
    }

    @MainActor @Test func syncNowCarriesAChangeToTheOtherMacAndStampsTheTime() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud), b = try Mac("b", cloud: cloud)
        let here = try await center(on: a), there = try await center(on: b)
        try a.journal.change(mark("one"), page("Example", "https://example.com/"))
        let before = Date()
        #expect(here.canSyncNow)
        _ = await here.syncNow()?.value
        #expect(cloud.names == [ICloudPayload.name(mark("one"))], "sent without waiting for the engine's own turn")
        #expect(!here.syncingNow && here.canSyncNow)
        #expect(here.cloudProblem == nil)
        try await settled { (here.lastSynced ?? .distantPast) >= before }

        #expect(b.journal.record(mark("one")) == nil, "the other Mac has not looked yet")
        _ = await there.syncNow()?.value
        #expect(b.journal.record(mark("one"))?["title"] == .string("Example"))
        try await settled { (there.lastSynced ?? .distantPast) >= before }
    }

    @MainActor @Test func aSecondPressWhileOneRunsStartsNothing() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        let here = try await center(on: a)
        let fetches = a.engine?.fetches ?? 0
        let first = here.syncNow()
        #expect(first != nil)
        #expect(here.syncingNow && !here.canSyncNow)
        #expect(here.syncLine() == "Syncing…")
        #expect(here.syncNow() == nil, "a round is running")
        #expect(here.syncNow() == nil)
        _ = await first?.value
        #expect(!here.syncingNow && here.canSyncNow)
        #expect(a.engine?.fetches == fetches + 1, "one round, one fetch")
        #expect(here.syncLine() != "Syncing…")
        // Done, it can be pressed again.
        let again = here.syncNow()
        #expect(again != nil)
        _ = await again?.value
        #expect(a.engine?.fetches == fetches + 2)
    }

    @MainActor @Test func syncNowWithSyncOffDoesNothing() async throws {
        let never = SyncCenter()
        #expect(!never.canSyncNow)
        #expect(never.syncNow() == nil)
        #expect(!never.syncingNow)

        // Not caught up yet is not on either: there is no round to add to.
        let cloud = MemoryCloud()
        let b = try Mac("b", cloud: cloud)
        let waiting = SyncCenter()
        waiting.wear(b.transport)
        #expect(!waiting.canSyncNow && waiting.syncNow() == nil)

        // On, then turned off.
        let a = try Mac("a", cloud: cloud)
        let here = try await center(on: a)
        #expect(here.canSyncNow)
        let fetches = a.engine?.fetches ?? 0
        here.turnOffCloud()
        #expect(!here.canSyncNow)
        #expect(here.syncNow() == nil)
        #expect(!here.syncingNow)
        try await until { a.state == .off }
        #expect(a.engine?.fetches == fetches, "nothing asked of iCloud")
    }

    /// iCloud out of reach and the next try half a minute off: Sync Now is
    /// how to try again now, so it is not grayed, and a press connects
    /// without waiting for that try. No round of its own: there is nothing
    /// to add to until the first fetch is in.
    @MainActor @Test func syncNowWhileWaitingToRetryTriesAgainNow() async throws {
        let cloud = MemoryCloud()
        cloud.account = .unreachable
        let a = try Mac("a", cloud: cloud)
        a.transport.retryScale = 1
        let here = SyncCenter()
        here.wear(a.transport)
        a.transport.start()
        try await settled { here.state == .waiting("Couldn’t reach iCloud. Trying again.") }
        #expect(here.canSyncNow)
        cloud.account = .signedIn
        #expect(here.syncNow() == nil)
        #expect(!here.syncingNow)
        try await settled { here.state == .live }
    }

    @MainActor @Test func aFailedRoundEndsAndSaysSo() async throws {
        let cloud = MemoryCloud()
        let a = try Mac("a", cloud: cloud)
        let here = try await center(on: a)
        try a.journal.change(mark("one"), page("One", "https://one.test/"))
        a.engine?.failing = CKError(.networkUnavailable)
        _ = await here.syncNow()?.value
        #expect(!here.syncingNow, "the round ended")
        #expect(here.cloudProblem == "Offline. Sync carries on when you’re back")
        #expect(here.syncLine() == here.cloudProblem, "said where the page says how sync is")
        #expect(cloud.names.isEmpty)
        #expect(here.canSyncNow, "and it can be tried again")

        // Things go again: the line clears and what waited goes.
        a.engine?.failing = nil
        _ = await here.syncNow()?.value
        #expect(here.cloudProblem == nil)
        #expect(cloud.names == [ICloudPayload.name(mark("one"))])
    }

    @MainActor @Test func syncNowIsInSettingsSearch() throws {
        let item = try #require(SettingsItem.all.first { $0.id == "sync-now" })
        #expect(item.page == .sync)
        #expect(item.title == "Sync Now")
        #expect(item.score("sync now") != nil)
        #expect(item.score("icloud") != nil)
        #expect(NativeActions.classification(item) == "user_only", "the person presses it, never an agent")
        #expect(!NativeSetting.all.contains { $0.id == "sync-now" })
    }

    // MARK: Signed for iCloud

    @Test func onlyABuildSignedForICloudReachesIt() {
        func check(containers: [String]? = [ICloudProvisioning.container], services: [String]? = ["CloudKit"],
                   environment: String? = "Production", application: String? = "TEAM123.app.opal.browser",
                   team: String? = "TEAM123", push: String? = "production", profile: Bool = true) -> Result<ICloudProvisioning, ICloudProvisioning.Unavailable> {
            ICloudProvisioning.validate(containers: containers, services: services, environment: environment, application: application,
                                        team: team, push: push, profilePresent: profile)
        }
        #expect(check() == .success(ICloudProvisioning(environment: "Production")))
        #expect(check(environment: "Development") == .success(ICloudProvisioning(environment: "Development")))
        let no = Result<ICloudProvisioning, ICloudProvisioning.Unavailable>.failure(.init(line: ICloudProvisioning.unsigned))
        #expect(check(profile: false) == no, "an ad hoc build: no profile")
        #expect(check(containers: nil) == no)
        #expect(check(containers: ["iCloud.someone.else"]) == no)
        #expect(check(services: ["CloudDocuments"]) == no)
        #expect(check(environment: nil) == no)
        #expect(check(application: "TEAM123.app.opal.browser.dev") == no, "Opal Dev")
        #expect(check(team: "*") == no)
        #expect(check(push: nil) == no)
    }

    @MainActor @Test func aTestRunNeverReachesCloudKit() {
        if !SyncCenter.cloudInMemory {
            #expect(!SyncCenter.cloudReady)
            #expect(SyncCenter.shared.cloudLine() == "Off in a test run")
        }
        #expect(SyncCenter.shared.cloud == nil)
    }

    @Test func accountAnswersSayWhy() {
        #expect(ICloudAccount.from(.available, signedInToICloud: true) == .signedIn)
        #expect(ICloudAccount.from(.noAccount, signedInToICloud: true) == .offForOpal)
        #expect(ICloudAccount.from(.noAccount, signedInToICloud: false) == .signedOut)
        #expect(ICloudAccount.from(.temporarilyUnavailable, signedInToICloud: true) == .needsAttention)
        #expect(ICloudAccount.from(nil, signedInToICloud: true) == .unreachable)
        #expect(ICloudAccount.signedIn.line == nil)
        #expect(ICloudAccount.offForOpal.line?.contains("iCloud for Opal") == true)
    }
}
