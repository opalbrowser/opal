import CloudKit
import Foundation

// iCloud kept in memory, standing in for CloudKit where it must never be
// reached: the tests, and a test world started with OPAL_ICLOUD=memory
// (Settings › Sync on, with nothing leaving the process). It keeps what
// CKSyncEngine promises: a zone that can be deleted from under a Mac,
// records that change under a save (a conflict, with iCloud's copy), a
// change tag in each record's system fields, an account that can go.
// Lifted from Search's test engine (ICloudSyncTests.FakeEngine, MIT).

/// One Apple Account's private database: the Macs signed in to it share it.
final class MemoryCloud: @unchecked Sendable {
    struct Stored: Equatable { var payload: Data; var tag: Int; var seq: Int }

    /// A test world's iCloud.
    static let shared = MemoryCloud()

    private let lock = NSLock()
    private var stored: [String: Stored] = [:]
    /// The zone, by the number it was made as; nil when there is none.
    private var zoneNumber: Int?
    private var made = 0
    private var seq = 0
    private var currentAccount = ICloudAccount.signedIn
    private var bigOnes = 0

    var account: ICloudAccount {
        get { lock.withLock { currentAccount } }
        set { lock.withLock { currentAccount = newValue } }
    }

    var zone: Int? { lock.withLock { zoneNumber } }
    var names: Set<String> { lock.withLock { Set(stored.keys) } }
    /// Payloads that went over the inline limit: an asset in CloudKit.
    var assets: Int { lock.withLock { bigOnes } }

    func record(_ name: String) -> Stored? { lock.withLock { stored[name] } }

    /// One record gone from iCloud by other means (the tests).
    func forget(_ name: String) { lock.withLock { _ = stored.removeValue(forKey: name) } }

    fileprivate func makeZone() -> Int {
        lock.withLock {
            if let zoneNumber { return zoneNumber }
            made += 1
            zoneNumber = made
            return made
        }
    }

    fileprivate func erase() {
        lock.withLock {
            zoneNumber = nil
            stored = [:]
        }
    }

    fileprivate func changes(since: Int) -> (items: [ICloudItem], top: Int) {
        lock.withLock {
            let items = stored.filter { $0.value.seq > since }.sorted { $0.value.seq < $1.value.seq }
                .map { ICloudItem(name: $0.key, payload: $0.value.payload, fields: MemoryCloud.tag($0.value.tag)) }
            return (items, seq)
        }
    }

    enum Saving { case saved(Data), changed(ICloudItem), unknown }

    /// A save checked against the change tag it was made on, as CloudKit's
    /// `ifServerRecordUnchanged` does.
    fileprivate func save(_ item: ICloudItem) -> Saving {
        lock.withLock {
            let base = item.fields.flatMap(MemoryCloud.tag(of:))
            if let had = stored[item.name] {
                guard base == had.tag else {
                    return .changed(ICloudItem(name: item.name, payload: had.payload, fields: MemoryCloud.tag(had.tag)))
                }
            } else if base != nil {
                // Saved before, gone since.
                return .unknown
            }
            seq += 1
            let tag = (stored[item.name]?.tag ?? 0) + 1
            stored[item.name] = Stored(payload: item.payload, tag: tag, seq: seq)
            if item.payload.count > ICloudPayload.inlineBytes { bigOnes += 1 }
            return .saved(MemoryCloud.tag(tag))
        }
    }

    static func tag(_ number: Int) -> Data { Data("tag:\(number)".utf8) }
    static func tag(of fields: Data) -> Int? {
        let text = String(decoding: fields, as: UTF8.self)
        return text.hasPrefix("tag:") ? Int(text.dropFirst(4)) : nil
    }
}

/// One Mac's engine on a MemoryCloud.
final class MemoryEngine: ICloudEngine, @unchecked Sendable {
    /// Set while a callback runs, the way CloudKit marks one: a Task started
    /// inside inherits it, a detached one doesn't.
    enum Callback { @TaskLocal static var inside = false }

    private struct Saved: Codable { var seen: Int; var zone: Int? }

    private weak var owner: (any ICloudEngineOwner)?
    let cloud: MemoryCloud
    let sendsByItself: Bool
    private let makeZone: Bool
    private let lock = NSLock()
    private var pending: [String] = []
    private var seen = 0
    private var zone: Int?
    private var closed = false
    private var asked: [String] = []
    private var failure: Error?
    private(set) var fetches = 0
    private(set) var sends = 0
    /// The most names one batch asked for.
    private(set) var largestBatch = 0

    init(owner: any ICloudEngineOwner, cloud: MemoryCloud, state: Data?, makeZone: Bool, sendsByItself: Bool = false) {
        self.owner = owner
        self.cloud = cloud
        self.makeZone = makeZone
        self.sendsByItself = sendsByItself
        if let state, let saved = try? JSONDecoder().decode(Saved.self, from: state) {
            seen = saved.seen
            zone = saved.zone
        }
    }

    /// Calls CloudKit would have stopped the app for: awaited from inside
    /// a callback.
    var awaitedInside: [String] { lock.withLock { asked } }

    /// The next fetches fail with this, until set back to nil.
    var failing: Error? {
        get { lock.withLock { failure } }
        set { lock.withLock { failure = newValue } }
    }

    private func check(_ call: String) {
        if Callback.inside { lock.withLock { asked.append(call) } }
    }

    private func inside<T>(_ body: () async -> T) async -> T {
        await Callback.$inside.withValue(true) { await body() }
    }

    private var state: Data { lock.withLock { (try? JSONEncoder().encode(Saved(seen: seen, zone: zone))) ?? Data() } }

    func queue(_ names: [String]) {
        lock.withLock {
            for name in names where !pending.contains(name) { pending.append(name) }
        }
        if sendsByItself { Task.detached { [weak self] in try? await self?.send() } }
    }

    func unqueue(_ names: [String]) {
        lock.withLock { pending.removeAll { names.contains($0) } }
    }

    var queued: Set<String> { lock.withLock { Set(pending) } }

    /// The zone this engine is on: the one it joined, else the one there
    /// is (made, for a Mac turning sync on). Nil once it went.
    private func ensureZone() -> (zone: Int?, gone: Bool) {
        let mine = lock.withLock { zone }
        if let mine { return (mine, cloud.zone != mine) }
        let there = cloud.zone ?? (makeZone ? cloud.makeZone() : nil)
        lock.withLock { zone = there }
        return (there, false)
    }

    func fetch() async throws {
        check("fetch")
        lock.withLock { fetches += 1 }
        if let failing { throw failing }
        guard cloud.account == .signedIn else { throw CKError(.notAuthenticated) }
        guard let owner, !lock.withLock({ closed }) else { return }
        let (zone, gone) = ensureZone()
        if gone {
            await inside { await owner.engineZoneDeleted() }
            return
        }
        guard zone != nil else { return }
        let since = lock.withLock { seen }
        let (items, top) = cloud.changes(since: since)
        lock.withLock { seen = top }
        if !items.isEmpty { await inside { await owner.engine(fetched: items, deleted: []) } }
        let state = self.state
        await inside { await owner.engine(state: state) }
    }

    func send() async throws {
        check("send")
        lock.withLock { sends += 1 }
        guard cloud.account == .signedIn else { throw CKError(.notAuthenticated) }
        // As CKSyncEngine does: batches until nothing is left, a name sent
        // again after a conflict included.
        for _ in 0..<1_000 {
            guard let owner, !lock.withLock({ closed }) else { return }
            let names = lock.withLock { Array(pending.prefix(ICloudTransport.batch)) }
            guard !names.isEmpty else { return }
            lock.withLock { largestBatch = max(largestBatch, names.count) }
            let items = await inside { await owner.engine(outgoing: names) }
            lock.withLock { pending.removeAll { names.contains($0) } }
            guard !items.isEmpty else { continue }
            let (zone, gone) = ensureZone()
            var saved: [ICloudItem] = []
            var failed: [(name: String, failure: ICloudSaveFailure)] = []
            for item in items {
                guard !gone, zone != nil else { failed.append((item.name, .zoneGone)); continue }
                switch cloud.save(item) {
                case .saved(let fields): saved.append(ICloudItem(name: item.name, payload: item.payload, fields: fields))
                case .changed(let theirs): failed.append((item.name, .changed(theirs)))
                case .unknown: failed.append((item.name, .unknownItem))
                }
            }
            await inside { await owner.engine(saved: saved, failed: failed) }
            if gone { return }
        }
    }

    func eraseZone() async throws {
        check("eraseZone")
        guard cloud.account == .signedIn else { throw CKError(.notAuthenticated) }
        cloud.erase()
        lock.withLock { zone = nil; pending = [] }
    }

    func account() async -> ICloudAccount {
        check("account")
        return cloud.account
    }

    func close() {
        lock.withLock { closed = true }
        owner = nil
    }

    /// CKSyncEngine's account change, as its callback.
    func announce(_ change: ICloudAccountChange) async {
        guard let owner else { return }
        await inside { await owner.engine(account: change) }
    }
}
