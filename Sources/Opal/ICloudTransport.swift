import AppKit
import CloudKit
import CryptoKit
import Foundation
import Security
import SyncKit

// Sync through the person's own iCloud (docs/ICLOUD-PROVISIONING.md): the
// line SyncCenter's journal travels on, in place of upstream's server
// (SyncClient). SyncKit still decides everything about a record, its
// stamps, its removal and how two copies merge; this file only carries
// records. One zone in the private database, one CloudKit record for each
// SyncKit record, its JSON encrypted (`encryptedValues`), or as an asset
// when it is over 256 KiB. Nothing here exists in a build that isn't
// signed for iCloud, and a test run never reaches CloudKit: the engine
// beneath is swappable, and the tests use one kept in memory.
//
// Lifted from Search's ICloudSync.swift (the engine glue, its account and
// zone rules; MIT) and Vane's ICloudTransport.swift (the run-time
// entitlement check and the asset boundary; MIT). THIRD_PARTY_NOTICES.md.

// MARK: - What goes

/// The kinds of record that go to iCloud, for every profile. Nothing else
/// ever leaves this Mac or comes in through iCloud, whatever SyncCenter's
/// journal holds: passwords, two-factor codes, cards, addresses, history,
/// chats, memory, files and plugins stay where they are.
enum ICloudKinds {
    static let allowed: Set<String> = [
        SyncCollection.space, SyncCollection.tab, SyncCollection.folder, SyncCollection.pair,
        SyncCollection.bookmark, SyncCollection.setting, SyncCollection.icon, SyncCollection.routine,
        // A browsing profile's name and whether it was deleted, with the
        // spaces: never its sign-ins, cookies or history (Profiles).
        SyncCollection.spaceProfile,
    ]

    static func may(_ collection: String) -> Bool { allowed.contains(collection) }

    /// Every other collection SyncKit names, for SyncCenter's exclusions:
    /// a flush never reads them and a delivery never writes them.
    static let kept: Set<String> = [
        SyncCollection.file, SyncCollection.memory, SyncCollection.visit, SyncCollection.answer,
        SyncCollection.chat, SyncCollection.chatItem, SyncCollection.send, SyncCollection.presence, SyncCollection.sendPart,
        SyncCollection.login, SyncCollection.code, SyncCollection.card, SyncCollection.address,
        SyncCollection.ext, SyncCollection.plugin, SyncCollection.pluginPart,
        SyncCollection.now, SyncCollection.project, SyncCollection.moved,
    ]
}

// MARK: - Signed for iCloud

/// What the running app's signature allows, read before any CloudKit
/// container is made, even to ask about the account (Vane's
/// ICloudProvisioning). A build without the profile, or ad hoc, has none
/// of it: sync is unavailable there, and the app runs as it always did.
struct ICloudProvisioning: Equatable, Sendable {
    static let container = "iCloud.app.opal.browser"
    static let bundle = "app.opal.browser"
    /// Development or Production, as the signature says.
    let environment: String

    struct Unavailable: Error, Equatable { let line: String }

    static func current() -> Result<ICloudProvisioning, Unavailable> {
        guard let task = SecTaskCreateFromSelf(nil) else { return .failure(Unavailable(line: unsigned)) }
        func value(_ key: String) -> Any? { SecTaskCopyValueForEntitlement(task, key as CFString, nil) }
        return validate(containers: value("com.apple.developer.icloud-container-identifiers") as? [String],
                        services: value("com.apple.developer.icloud-services") as? [String],
                        environment: value("com.apple.developer.icloud-container-environment") as? String,
                        application: value("com.apple.application-identifier") as? String,
                        team: value("com.apple.developer.team-identifier") as? String,
                        push: (value("com.apple.developer.aps-environment") ?? value("aps-environment")) as? String,
                        profilePresent: FileManager.default.fileExists(atPath: Bundle.main.bundleURL
                            .appendingPathComponent("Contents/embedded.provisionprofile").path))
    }

    static let unsigned = "Needs a build of Opal signed for iCloud"

    static func validate(containers: [String]?, services: [String]?, environment: String?, application: String?,
                         team: String?, push: String?, profilePresent: Bool) -> Result<ICloudProvisioning, Unavailable> {
        guard profilePresent, let containers, containers.contains(container),
              services?.contains("CloudKit") == true,
              let environment, ["Development", "Production"].contains(environment),
              let team, !team.isEmpty, !team.contains("*"),
              application == team + "." + bundle,
              let push, ["development", "production"].contains(push) else {
            return .failure(Unavailable(line: unsigned))
        }
        return .success(ICloudProvisioning(environment: environment))
    }
}

// MARK: - A record, as iCloud keeps it

/// One SyncKit record as it crosses: its name in iCloud, its JSON, and the
/// CloudKit record that carries it. Usable without a container (tests).
enum ICloudPayload {
    static let zoneName = "Opal"
    static let recordType = "OpalRecord"
    /// Above this the JSON goes as an asset (Vane's ICloudLimits.inlineBytes):
    /// a CloudKit record holds about 1 MB in all.
    static let inlineBytes = 256 * 1024
    /// The most one record may be, asset or not.
    static let largest = 16 * 1024 * 1024
    static let schema = 1

    enum Failure: Error, Equatable { case tooLarge, unreadable, wrongName, notAllowed }

    /// A record's name in iCloud: a digest of its kind and id, so nothing
    /// about it (a setting's name, an address) shows outside the
    /// encrypted part.
    static func name(_ key: SyncKit.Record.Key) -> String {
        SHA256.hash(data: Data("\(key.collection)/\(key.id)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static func encode(_ record: SyncKit.Record) throws -> Data {
        let data = try encoder.encode(record)
        guard data.count <= largest else { throw Failure.tooLarge }
        return data
    }

    /// The record a payload holds, checked against the name it came under
    /// and the kinds that may come in.
    static func decode(_ payload: Data, name: String) throws -> SyncKit.Record {
        guard payload.count <= largest else { throw Failure.tooLarge }
        guard let record = try? JSONDecoder().decode(SyncKit.Record.self, from: payload) else { throw Failure.unreadable }
        guard self.name(record.key) == name else { throw Failure.wrongName }
        guard ICloudKinds.may(record.collection) else { throw Failure.notAllowed }
        return record
    }

    /// Puts a payload in a CloudKit record: encrypted inline, or as an
    /// asset written to `staging` when it is large. A digest of it goes
    /// with it either way, checked when it is read back.
    static func fill(_ record: CKRecord, with payload: Data, staging: URL) throws {
        guard payload.count <= largest else { throw Failure.tooLarge }
        let digest = Data(SHA256.hash(data: payload))
        record["schema"] = schema as CKRecordValue
        record.encryptedValues["digest"] = digest as CKRecordValue
        if payload.count > inlineBytes {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = staging.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
            if (try? Data(contentsOf: url)) != payload { try payload.write(to: url, options: .atomic) }
            record.encryptedValues["payload"] = nil
            record["asset"] = CKAsset(fileURL: url)
        } else {
            record["asset"] = nil
            record.encryptedValues["payload"] = payload as CKRecordValue
        }
    }

    /// The payload a CloudKit record carries, whole and as it was sent.
    static func payload(of record: CKRecord) throws -> Data {
        let data: Data
        if let inline = record.encryptedValues["payload"] as? Data {
            guard inline.count <= inlineBytes else { throw Failure.tooLarge }
            data = inline
        } else if let asset = record["asset"] as? CKAsset, let url = asset.fileURL {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size <= largest else { throw Failure.tooLarge }
            data = try Data(contentsOf: url)
        } else {
            throw Failure.unreadable
        }
        guard record.encryptedValues["digest"] as? Data == Data(SHA256.hash(data: data)) else { throw Failure.unreadable }
        return data
    }
}

// MARK: - The engine beneath

/// A record as iCloud holds it, without CloudKit's types: its name, its
/// JSON, and its system fields (the change tag a save is checked against).
struct ICloudItem: Equatable, Sendable {
    var name: String
    var payload: Data
    var fields: Data?
}

/// What iCloud says of the account (Search's ICloudSync.Account).
enum ICloudAccount: Equatable, Sendable {
    case unknown, signedIn, signedOut, restricted
    /// Signed in to iCloud, with iCloud turned off for Opal.
    case offForOpal
    /// The Apple Account wants something (terms, a password) first.
    case needsAttention
    /// Couldn't ask: tried again later.
    case unreachable

    static func from(_ status: CKAccountStatus?, signedInToICloud: Bool) -> ICloudAccount {
        guard let status else { return .unreachable }
        switch status {
        case .available: return .signedIn
        case .noAccount: return signedInToICloud ? .offForOpal : .signedOut
        case .restricted: return .restricted
        case .temporarilyUnavailable: return .needsAttention
        case .couldNotDetermine: return .unreachable
        @unknown default: return .unreachable
        }
    }

    /// Why it isn't syncing, under the switch. None while signed in.
    var line: String? {
        switch self {
        case .signedIn, .unknown: return nil
        case .signedOut: return "Sign in to iCloud in System Settings"
        case .offForOpal: return "Turn on iCloud for Opal in System Settings › Apple Account › iCloud"
        case .restricted: return "iCloud is restricted on this Mac"
        case .needsAttention: return "Your Apple Account needs attention in System Settings"
        case .unreachable: return "Couldn’t reach iCloud. Trying again."
        }
    }
}

enum ICloudAccountChange: Equatable, Sendable { case signedIn, signedOut, switched }

/// Why a save didn't take.
enum ICloudSaveFailure: Equatable, Sendable {
    /// Another Mac saved it first: iCloud's copy, to merge and send again.
    case changed(ICloudItem)
    /// The zone is gone: deleted from another Mac.
    case zoneGone
    /// iCloud has no such record any more: sent again as new.
    case unknownItem
    /// The engine tries again by itself (offline, busy).
    case retried
    /// Anything else, said under the switch.
    case other(String)
}

/// CloudKit's CKSyncEngine, or a stand-in in the tests (ICloudMemory.swift).
/// Every call that awaits it is made from a detached task, never from
/// inside one of its callbacks: CloudKit stops the app for that
/// (Search's ICloudSync, "never from inside CloudKit's callbacks").
protocol ICloudEngine: AnyObject {
    /// Records to send, by name: the engine asks the owner for them.
    func queue(_ names: [String])
    func unqueue(_ names: [String])
    var queued: Set<String> { get }
    /// Whether it sends what is queued by itself (CKSyncEngine's
    /// automatic sync); otherwise the owner calls `send`.
    var sendsByItself: Bool { get }
    func fetch() async throws
    func send() async throws
    /// Opal's zone, gone from iCloud for every Mac.
    func eraseZone() async throws
    func account() async -> ICloudAccount
    func close()
}

/// Who the engine tells what happened, and asks what to send. Each is
/// awaited by the engine, so what it changes is done before it goes on.
protocol ICloudEngineOwner: AnyObject, Sendable {
    func engine(state: Data) async
    func engine(account change: ICloudAccountChange) async
    func engineZoneDeleted() async
    func engine(fetched: [ICloudItem], deleted: [String]) async
    func engine(saved: [ICloudItem], failed: [(name: String, failure: ICloudSaveFailure)]) async
    /// The records to send for these names, in order; a name with nothing
    /// to send is left out, and the engine stops asking for it.
    func engine(outgoing names: [String]) async -> [ICloudItem]
}

// MARK: - The transport

/// The journal on iCloud: what is dirty goes up in batches, what comes
/// down goes through `deliver` (SyncCenter's merge and mirrors, as
/// SyncClient's did). Its state lives on its own queue; `deliver` and every
/// callback are called there, never on the main thread.
final class ICloudTransport: ICloudEngineOwner, @unchecked Sendable {
    typealias State = SyncClient.State
    typealias Delivery = [(record: SyncKit.Record, version: Int64)]

    /// Why it stopped by itself: sync turns off on this Mac.
    enum Stop: Equatable, Sendable {
        /// Signed out of iCloud, or signed in as someone else.
        case accountChanged
        /// Opal's data deleted from iCloud, on another Mac.
        case zoneDeleted
    }

    /// The most one batch carries.
    static let batch = 250

    let journal: Journal
    /// What came from elsewhere, to merge and write in. Nil merges into
    /// the journal alone.
    var deliver: ((Delivery) -> Void)?
    var stateChanged: (State) -> Void = { _ in }
    var accountNoted: (ICloudAccount) -> Void = { _ in }
    var synced: (Date) -> Void = { _ in }
    /// A line about something that didn't go, or nil once things go again.
    var problem: (String?) -> Void = { _ in }
    var stopped: (Stop) -> Void = { _ in }

    private(set) var state: State = .off { didSet { if state != oldValue { stateChanged(state) } } }
    let queue = DispatchQueue(label: "sync.icloud")
    private let makeEngine: (ICloudTransport, Data?, Bool) -> ICloudEngine
    private var engine: ICloudEngine?
    /// Collections turned off on this Mac (Settings › Sync).
    private var excluded: Set<String>
    /// Make the zone with the first engine: a Mac turning sync on, never
    /// one carrying on, so a zone deleted elsewhere isn't made again.
    private var makeZone: Bool
    /// Each name queued, and the record it stands for.
    private var names: [String: SyncKit.Record.Key] = [:]
    /// Moves with every start and stop: an answer from before is dropped.
    private var generation = 0
    private var retries = 0
    private var retry: DispatchWorkItem?
    /// Shrinks the waits in the tests.
    var retryScale: TimeInterval = 1

    init(journal: Journal, excluding: Set<String> = [], makeZone: Bool,
         makeEngine: @escaping (ICloudTransport, Data?, Bool) -> ICloudEngine) {
        self.journal = journal
        self.excluded = excluding
        self.makeZone = makeZone
        self.makeEngine = makeEngine
    }

    /// The wait before the next try after iCloud couldn't be reached:
    /// 30 s, doubling, at most 15 minutes (Search's backoff).
    static func backoff(_ attempt: Int) -> TimeInterval { min(30 * pow(2, Double(min(attempt, 10))), 900) }

    func sends(_ collection: String) -> Bool { ICloudKinds.may(collection) && !excluded.contains(collection) }

    // MARK: Running

    /// The engine made, everything dirty queued, then the account asked
    /// and what iCloud has fetched: `.live` once caught up.
    func start() {
        queue.async { [self] in
            guard engine == nil else { return }
            generation += 1
            let engine = makeEngine(self, journal.cloudState, makeZone)
            makeZone = false
            self.engine = engine
            names = [:]
            requeue()
            state = .connecting
            connect(generation)
        }
    }

    /// Closed: nothing more sent or taken in until `start`.
    func stop() {
        queue.async { [self] in halt() }
    }

    private func halt() {
        generation += 1
        retry?.cancel()
        retry = nil
        retries = 0
        engine?.close()
        engine = nil
        names = [:]
        state = .off
    }

    /// Something changed in the journal: what is dirty goes.
    func kick() {
        queue.async { [self] in
            guard let engine, state == .live else { return }
            requeue()
            if !engine.sendsByItself, !engine.queued.isEmpty { detachSend(engine, generation) }
        }
    }

    /// Back in front, awake, signed in again: what is new in iCloud.
    func refresh() {
        queue.async { [self] in
            guard engine != nil else { return }
            retry?.cancel()
            retry = nil
            if state == .live { fetch(generation) } else { connect(generation) }
        }
    }

    /// Turned off here or on again. A collection turned back on is fetched
    /// whole again (`refetch`): what came for it while it was off wasn't
    /// taken.
    func setExcluded(_ collections: Set<String>, refetch: Bool = false) {
        queue.async { [self] in
            excluded = collections
            guard engine != nil else { return }
            if refetch {
                journal.cloudState = nil
                halt()
                let generation = self.generation + 1
                self.generation = generation
                let engine = makeEngine(self, nil, false)
                self.engine = engine
                requeue()
                state = .connecting
                connect(generation)
            } else {
                requeue()
            }
        }
    }

    /// Opal's zone deleted from iCloud, for every Mac. `done` on the
    /// transport's queue, with what went wrong if it didn't.
    func erase(_ done: @escaping (Error?) -> Void) {
        queue.async { [self] in
            guard let engine else { return done(nil) }
            let generation = self.generation
            Task.detached { [weak self] in
                do {
                    try await engine.eraseZone()
                    self?.queue.async {
                        guard let self else { return done(nil) }
                        if self.generation == generation { self.halt() }
                        done(nil)
                    }
                } catch {
                    self?.queue.async { done(error) } ?? done(error)
                }
            }
        }
    }

    /// Fetch then send, awaited: the tests' way of letting a step finish.
    func syncNow() async throws {
        let engine: ICloudEngine? = queue.sync { self.engine }
        guard let engine else { return }
        try await Task.detached { try await engine.fetch() }.value
        await onQueue { self.requeue() }
        try await Task.detached { try await engine.send() }.value
        let generation = queue.sync { self.generation }
        await onQueue { if self.generation == generation, self.state == .live { self.synced(Date()) } }
    }

    /// Send alone, awaited, without a fetch first: how a Mac that hasn't
    /// heard of another's save meets it (the tests).
    func sendNow() async throws {
        let engine: ICloudEngine? = queue.sync { self.engine }
        guard let engine else { return }
        await onQueue { self.requeue() }
        try await Task.detached { try await engine.send() }.value
    }

    /// The names waiting to go, for the tests.
    var waiting: Set<String> { queue.sync { engine?.queued ?? [] } }

    // MARK: Asking iCloud

    private func connect(_ generation: Int) {
        guard let engine, generation == self.generation else { return }
        Task.detached { [weak self] in
            let account = await engine.account()
            guard let self else { return }
            let go: Bool = await self.onQueue {
                guard generation == self.generation else { return false }
                self.accountNoted(account)
                guard account == .signedIn else {
                    self.state = .waiting(account.line ?? "Checking iCloud…")
                    if account == .unreachable { self.retryLater() }
                    return false
                }
                return true
            }
            guard go else { return }
            do {
                try await engine.fetch()
            } catch {
                await self.onQueue {
                    guard generation == self.generation else { return }
                    self.state = .waiting(Self.say(error))
                    self.retryLater()
                }
                return
            }
            let send: Bool = await self.onQueue {
                guard generation == self.generation else { return false }
                self.retries = 0
                self.problem(nil)
                self.state = .live
                self.synced(Date())
                self.requeue()
                return !engine.queued.isEmpty
            }
            if send { try? await engine.send() }
        }
    }

    private func fetch(_ generation: Int) {
        guard let engine else { return }
        Task.detached { [weak self] in
            do {
                try await engine.fetch()
                await self?.onQueue { if generation == self?.generation { self?.synced(Date()) } }
            } catch {
                await self?.onQueue { if generation == self?.generation { self?.problem(Self.say(error)) } }
            }
        }
    }

    private func detachSend(_ engine: ICloudEngine, _ generation: Int) {
        Task.detached { [weak self] in
            do { try await engine.send() } catch {
                await self?.onQueue { if generation == self?.generation { self?.problem(Self.say(error)) } }
            }
        }
    }

    /// One try waiting at a time, each wait longer than the last.
    private func retryLater() {
        guard engine != nil, retry == nil else { return }
        let delay = Self.backoff(retries) * retryScale
        retries += 1
        let generation = self.generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.generation else { return }
            self.retry = nil
            self.connect(generation)
        }
        retry = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Every dirty record of a kind that goes, queued once.
    private func requeue() {
        guard let engine else { return }
        var fresh: [String] = []
        let queued = engine.queued
        for key in journal.dirtyKeys() where sends(key.collection) {
            let name = ICloudPayload.name(key)
            if names[name] == nil || !queued.contains(name) {
                names[name] = key
                fresh.append(name)
            }
        }
        if !fresh.isEmpty { engine.queue(fresh) }
    }

    private func onQueue<T>(_ body: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }

    // MARK: ICloudEngineOwner

    func engine(state data: Data) async {
        await onQueue { if self.engine != nil { self.journal.cloudState = data } }
    }

    func engine(account change: ICloudAccountChange) async {
        await onQueue { [self] in
            guard engine != nil else { return }
            switch change {
            case .signedIn:
                // A new engine names the account it found, which the first
                // look already asked about; one waiting for a sign-in
                // carries on now.
                if case .waiting = state { refresh() }
            case .signedOut, .switched:
                // Another person's iCloud, or none: nothing of the last one
                // stays, and sync turns off here (Search's SYNC.md).
                journal.forgetCloud()
                halt()
                stopped(.accountChanged)
            }
        }
    }

    func engineZoneDeleted() async {
        await onQueue { [self] in
            guard engine != nil else { return }
            // Deleted from another Mac: off here, and the zone is not made
            // again; what is on this Mac stays.
            journal.forgetCloud()
            halt()
            stopped(.zoneDeleted)
        }
    }

    func engine(fetched items: [ICloudItem], deleted: [String]) async {
        await onQueue { [self] in
            guard engine != nil else { return }
            var delivery: Delivery = []
            for item in items {
                guard let record = try? ICloudPayload.decode(item.payload, name: item.name), sends(record.collection) else { continue }
                journal.setCloudFields(record.key, item.fields)
                delivery.append((record, 0))
            }
            for name in deleted {
                if let key = names[name] { journal.setCloudFields(key, nil) }
            }
            take(delivery)
        }
    }

    func engine(saved: [ICloudItem], failed: [(name: String, failure: ICloudSaveFailure)]) async {
        await onQueue { [self] in
            guard let engine else { return }
            var sent: Delivery = []
            var again: [String] = []
            for item in saved {
                guard let record = try? ICloudPayload.decode(item.payload, name: item.name) else { continue }
                journal.setCloudFields(record.key, item.fields)
                sent.append((record, 0))
            }
            try? journal.sent(sent)
            for (record, _) in sent {
                let name = ICloudPayload.name(record.key)
                if journal.isDirty(record.key) { again.append(name) } else { names[name] = nil }
            }
            var trouble: String?
            for (name, failure) in failed {
                switch failure {
                case .changed(let theirs):
                    // Merged through `receive` as anything from elsewhere
                    // is, then what the merge holds goes again on top of
                    // iCloud's version.
                    guard let record = try? ICloudPayload.decode(theirs.payload, name: name) else { continue }
                    journal.setCloudFields(record.key, theirs.fields)
                    take([(record, 0)])
                    if journal.isDirty(record.key) { again.append(name) } else { names[name] = nil }
                case .unknownItem:
                    if let key = names[name] { journal.setCloudFields(key, nil) }
                    again.append(name)
                case .zoneGone:
                    journal.forgetCloud()
                    halt()
                    stopped(.zoneDeleted)
                    return
                case .retried:
                    break
                case .other(let line):
                    trouble = trouble ?? line
                }
            }
            if !again.isEmpty { engine.queue(again) }
            if let trouble { problem(trouble) } else if !sent.isEmpty { problem(nil); synced(Date()) }
        }
    }

    func engine(outgoing asked: [String]) async -> [ICloudItem] {
        await onQueue { [self] in
            guard engine != nil else { return [] }
            var out: [ICloudItem] = []
            for name in asked.prefix(Self.batch) {
                guard let key = names[name], sends(key.collection), journal.isDirty(key),
                      let record = journal.record(key), let payload = try? ICloudPayload.encode(record) else {
                    names[name] = nil
                    continue
                }
                out.append(ICloudItem(name: name, payload: payload, fields: journal.cloudFields(key)))
            }
            return out
        }
    }

    /// Into the journal and Opal's files, through SyncCenter's delivery.
    private func take(_ delivery: Delivery) {
        guard !delivery.isEmpty else { return }
        if let deliver { deliver(delivery) } else { _ = try? journal.receive(delivery) }
    }

    static func say(_ error: Error) -> String {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .notAuthenticated: return "Sign in to iCloud in System Settings to sync"
        case .quotaExceeded: return "Your iCloud is full"
        case .limitExceeded: return "Too big for iCloud to take in one piece"
        case .networkFailure, .networkUnavailable: return "Offline. Sync carries on when you’re back"
        default: return error.localizedDescription
        }
    }
}

// MARK: - CloudKit

/// CKSyncEngine on the private database, one zone, handing everything to
/// the transport (Search's CloudKitEngine). Made only by a build signed
/// for iCloud, with sync on; never in a test run.
final class CloudKitEngine: ICloudEngine, CKSyncEngineDelegate, @unchecked Sendable {
    static let zoneID = CKRecordZone.ID(zoneName: ICloudPayload.zoneName, ownerName: CKCurrentUserDefaultName)

    // Read on CKSyncEngine's queue as well as the transport's: set once,
    // cleared only by close().
    private weak var owner: (any ICloudEngineOwner)?
    private let container: CKContainer
    private var engine: CKSyncEngine!
    private let lock = NSLock()
    /// What each record in flight carried, for `saved`.
    private var sending: [CKRecord.ID: Data] = [:]
    /// Large records' assets, written here before they go.
    private let staging = FileManager.default.temporaryDirectory.appendingPathComponent("opal-icloud-" + UUID().uuidString, isDirectory: true)

    let sendsByItself = true

    init(owner: any ICloudEngineOwner, state: Data?, makeZone: Bool) {
        self.owner = owner
        container = CKContainer(identifier: ICloudProvisioning.container)
        let serialization = state.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
        var config = CKSyncEngine.Configuration(database: container.privateCloudDatabase,
                                                stateSerialization: serialization, delegate: self)
        config.automaticallySync = true
        engine = CKSyncEngine(config)
        // What is to go is rebuilt from the journal's dirty records, never
        // from what an earlier run left queued.
        engine.state.remove(pendingRecordZoneChanges: engine.state.pendingRecordZoneChanges)
        if makeZone {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudKitEngine.zoneID))])
        }
        // CloudKit's pushes, so a change elsewhere arrives without waiting.
        DispatchQueue.main.async { NSApp.registerForRemoteNotifications() }
    }

    private static func id(_ name: String) -> CKRecord.ID { CKRecord.ID(recordName: name, zoneID: zoneID) }

    func queue(_ names: [String]) {
        engine.state.add(pendingRecordZoneChanges: names.map { .saveRecord(CloudKitEngine.id($0)) })
    }

    func unqueue(_ names: [String]) {
        engine.state.remove(pendingRecordZoneChanges: names.map { .saveRecord(CloudKitEngine.id($0)) })
    }

    var queued: Set<String> {
        Set(engine.state.pendingRecordZoneChanges.compactMap { change -> String? in
            if case .saveRecord(let id) = change { return id.recordName }
            return nil
        })
    }

    func fetch() async throws { try await engine.fetchChanges() }

    func send() async throws { try await engine.sendChanges() }

    func eraseZone() async throws {
        engine.state.add(pendingDatabaseChanges: [.deleteZone(CloudKitEngine.zoneID)])
        try await engine.sendChanges()
    }

    func account() async -> ICloudAccount {
        let status = try? await container.accountStatus()
        // An iCloud account on this Mac at all: "no account" for Opal's
        // container then means iCloud is off for Opal.
        let signedIn = status == .noAccount && FileManager.default.ubiquityIdentityToken != nil
        return ICloudAccount.from(status, signedInToICloud: signedIn)
    }

    func close() {
        owner = nil
        let engine = engine
        Task.detached { await engine?.cancelOperations() }
        try? FileManager.default.removeItem(at: staging)
    }

    // MARK: Records

    private static func fields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func record(fields: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: fields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    private static func item(_ record: CKRecord) -> ICloudItem? {
        guard record.recordType == ICloudPayload.recordType, record.recordID.zoneID == zoneID,
              let payload = try? ICloudPayload.payload(of: record) else { return nil }
        return ICloudItem(name: record.recordID.recordName, payload: payload, fields: fields(of: record))
    }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard let owner else { return }
        switch event {
        case .stateUpdate(let update):
            if let data = try? JSONEncoder().encode(update.stateSerialization) { await owner.engine(state: data) }
        case .accountChange(let change):
            switch change.changeType {
            case .signIn: await owner.engine(account: .signedIn)
            case .signOut: await owner.engine(account: .signedOut)
            case .switchAccounts: await owner.engine(account: .switched)
            @unknown default: break
            }
        case .fetchedDatabaseChanges(let changes):
            if changes.deletions.contains(where: { $0.zoneID == CloudKitEngine.zoneID }) {
                await owner.engineZoneDeleted()
            }
        case .fetchedRecordZoneChanges(let changes):
            let items = changes.modifications.compactMap { CloudKitEngine.item($0.record) }
            let gone = changes.deletions.filter { $0.recordID.zoneID == CloudKitEngine.zoneID }.map(\.recordID.recordName)
            await owner.engine(fetched: items, deleted: gone)
        case .sentRecordZoneChanges(let changes):
            var saved: [ICloudItem] = []
            for record in changes.savedRecords {
                let sent = lock.withLock { sending.removeValue(forKey: record.recordID) }
                guard let payload = sent ?? (try? ICloudPayload.payload(of: record)) else { continue }
                saved.append(ICloudItem(name: record.recordID.recordName, payload: payload, fields: CloudKitEngine.fields(of: record)))
            }
            var failed: [(name: String, failure: ICloudSaveFailure)] = []
            for failure in changes.failedRecordSaves {
                let id = failure.record.recordID
                lock.withLock { _ = sending.removeValue(forKey: id) }
                switch failure.error.code {
                case .serverRecordChanged:
                    if let theirs = failure.error.serverRecord.flatMap(CloudKitEngine.item) {
                        failed.append((id.recordName, .changed(theirs)))
                    } else {
                        failed.append((id.recordName, .other(ICloudTransport.say(failure.error))))
                    }
                case .zoneNotFound, .userDeletedZone:
                    failed.append((id.recordName, .zoneGone))
                case .unknownItem:
                    failed.append((id.recordName, .unknownItem))
                case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy, .operationCancelled, .notAuthenticated:
                    failed.append((id.recordName, .retried))
                default:
                    failed.append((id.recordName, .other(ICloudTransport.say(failure.error))))
                }
            }
            await owner.engine(saved: saved, failed: failed)
        case .sentDatabaseChanges(let changes):
            if let error = changes.failedZoneSaves.first?.error {
                await owner.engine(saved: [], failed: [(name: "", failure: .other(ICloudTransport.say(error)))])
            }
        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard let owner else { return nil }
        // Asked again until a batch has something in it or nothing is left:
        // names with nothing to send are dropped on the way.
        while true {
            let ids = syncEngine.state.pendingRecordZoneChanges
                .filter { context.options.scope.contains($0) }
                .compactMap { change -> CKRecord.ID? in
                    if case .saveRecord(let id) = change, id.zoneID == CloudKitEngine.zoneID { return id }
                    return nil
                }
                .prefix(ICloudTransport.batch)
            guard !ids.isEmpty else { return nil }
            let items = await owner.engine(outgoing: ids.map(\.recordName))
            let byName = Dictionary(items.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            var records: [CKRecord] = []
            var stale: [CKSyncEngine.PendingRecordZoneChange] = []
            for id in ids {
                guard let item = byName[id.recordName] else { stale.append(.saveRecord(id)); continue }
                let record = item.fields.flatMap(CloudKitEngine.record(fields:))
                    ?? CKRecord(recordType: ICloudPayload.recordType, recordID: id)
                do {
                    try ICloudPayload.fill(record, with: item.payload, staging: staging)
                } catch {
                    stale.append(.saveRecord(id))
                    continue
                }
                lock.withLock { sending[id] = item.payload }
                records.append(record)
            }
            if !stale.isEmpty { syncEngine.state.remove(pendingRecordZoneChanges: stale) }
            if !records.isEmpty {
                return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: records, recordIDsToDelete: [], atomicByZone: false)
            }
        }
    }
}
