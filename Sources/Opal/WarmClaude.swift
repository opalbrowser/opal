import Foundation
import OpalStore

// One Claude Code kept running between asks (stream-json in and out), so an
// answer doesn't wait out its start: cold, Claude Code takes five to ten
// seconds before a word comes, nearly all of it its own start; kept warm,
// Haiku says a few words in about a second. Form drafts (FormDraft) and
// the names of ⌘-click folders (LinkFolders) each keep one. It goes after
// `idle` seconds without an ask or a warm, since each holds memory: Haiku's
// 127 MB footprint on adhd (208 MB resident).

@MainActor
final class WarmClaude {
    /// Where it runs and keeps its stderr, under Store.
    let room: String
    let idle: TimeInterval
    /// Answers after which it is started afresh, so a long day's turns
    /// don't make each ask slower; nil keeps one for as long as it runs.
    let turns: Int?
    /// Claude Code's arguments after -p and the stream-json ones: the model,
    /// the system prompt.
    let args: () -> [String]
    /// Set in its environment over the plan's.
    let env: [String: String]
    let tidy: Bool
    let background: Bool
    private let consent: ProviderConsent?
    private let resolveLaunch: (() async -> AgentLaunch?)?
    private nonisolated(unsafe) var aiObserver: NSObjectProtocol?

    init(room: String, idle: TimeInterval, turns: Int? = nil, env: [String: String] = [:], tidy: Bool = false, background: Bool = false, consent: ProviderConsent? = nil, resolveLaunch: (() async -> AgentLaunch?)? = nil, args: @escaping () -> [String]) {
        self.room = room
        self.idle = idle
        self.turns = turns
        self.env = env
        self.tidy = tidy
        self.background = background
        self.consent = consent
        self.resolveLaunch = resolveLaunch
        self.args = args
        Self.instances.append(Weak(self))
        if !tidy {
            aiObserver = NotificationCenter.default.addObserver(forName: AIUse.changed, object: nil, queue: nil) { [weak self] _ in
                let check: @MainActor () -> Void = {
                    guard let self else { return }
                    let settings = self.permission?.settings ?? self.starting?.permit.settings
                    guard let settings else { return }
                    if self.permission?.valid == false || self.admission?.valid == false || self.starting?.permit.valid == false
                        || self.starting?.admission?.valid == false || AIUse.level(in: settings) == .off {
                        self.stop()
                    }
                }
                if Thread.isMainThread { MainActor.assumeIsolated(check) }
                else { DispatchQueue.main.async { MainActor.assumeIsolated(check) } }
            }
        }
    }

    deinit {
        if let aiObserver { NotificationCenter.default.removeObserver(aiObserver) }
    }

    private final class Weak { weak var value: WarmClaude?; init(_ value: WarmClaude) { self.value = value } }
    private static var instances: [Weak] = []
    /// Revoking general provider consent does not revoke Tidy's own switch.
    static func revoke() { instances.forEach { if $0.value?.tidy != true { $0.value?.stop() } } }
    private var permission: ProviderLaunchPermit?
    private var admission: AIUse.RequestPermit?
    private var process: Process?
    private var processGeneration: UUID?
    private var writer: NonBlockingPipeWriter?
    /// A request's place in line. Claude Code answers in the order it is
    /// asked, so one given up on keeps its place, empty, and its late answer
    /// is dropped rather than handed to the next ask.
    private final class Waiter {
        let id = UUID()
        let bytes: Int
        let deadline: TimeInterval
        let admission: AIUse.RequestPermit?
        var text: String?
        var done: ((String?) -> Void)?
        var timeout: DispatchWorkItem?
        var generation: UUID?
        var sent: Bool { generation != nil }
        var holdsBytes = true
        init(_ text: String, within: TimeInterval, admission: AIUse.RequestPermit?, done: @escaping (String?) -> Void) {
            self.text = text
            bytes = text.utf8.count
            deadline = ProcessInfo.processInfo.systemUptime + within
            self.admission = admission
            self.done = done
        }
    }
    private var waiting: [Waiter] = []
    private var requests: [UUID: Waiter] = [:]
    private var requestedBytes = 0
    private static let maximumRequestBytes = 4 << 20
    private static let maximumRequests = 256

    private func complete(_ waiter: Waiter, with answer: String?, finished: Bool) {
        let done = waiter.done
        waiter.done = nil
        waiter.text = nil
        waiter.timeout?.cancel()
        waiter.timeout = nil
        if waiter.holdsBytes { requestedBytes -= waiter.bytes; waiter.holdsBytes = false }
        // A sent request keeps its FIFO slot after timeout. Keep the count
        // reservation too, until its late reply or process exit consumes it.
        if finished || !waiter.sent {
            requests[waiter.id] = nil
            starting?.callbacks.removeAll { $0.id == waiter.id }
        }
        done?(answer)
    }

    private func expireRequests() {
        let now = ProcessInfo.processInfo.systemUptime
        for waiter in Array(requests.values) where waiter.done != nil && waiter.deadline <= now {
            said = "timed out"
            complete(waiter, with: nil, finished: false)
        }
    }
    /// Starts asked for while one is on its way: they all hear that one.
    private struct Callback {
        let id: UUID?
        let ready: (Bool) -> Void
    }
    private struct Opening {
        let id: UUID
        let permit: ProviderLaunchPermit
        let admission: AIUse.RequestPermit?
        var keepsWarm: Bool
        var callbacks: [Callback]
    }
    private var starting: Opening?
    private var stopping: DispatchWorkItem?
    private var buffer = Data()
    private var answered = 0
    /// Whether it can be had at all: Claude Code found, and not given up on.
    private(set) var usable = true
    /// What happened last, for the bench: "started", "no claude", "ended", "timed out".
    private(set) var said = ""
    var running: Bool { process?.isRunning ?? false }
    var asked: Int { requests.values.filter { $0.done != nil }.count }

    /// The answer's text, or nil when it can't be had or takes longer than
    /// `within` seconds.
    func ask(_ text: String, within: TimeInterval, admission: AIUse.BackgroundPermit? = nil, done: @escaping (String?) -> Void) {
        guard usable, within.isFinite, within > 0 else { return done(nil) }
        let provider = tidy ? ProviderLaunchPermit.forTidy("claude") : (consent ?? ProviderConsent.shared).permit("claude")
        guard let provider else { return done(nil) }
        // Capture the choice before counting or retaining the prompt and
        // before any asynchronous executable lookup can cross a setting change.
        let access = tidy ? nil : AIUse.requestPermit(in: provider.settings)
        guard tidy || access != nil else { return done(nil) }
        if permission?.valid == false || self.admission?.valid == false { stop() }
        expireRequests()
        let bytes = text.utf8.count
        guard requests.count < Self.maximumRequests, bytes <= Self.maximumRequestBytes - requestedBytes else { return done(nil) }
        let waiter = Waiter(text, within: within, admission: access, done: done)
        requests[waiter.id] = waiter
        requestedBytes += waiter.bytes
        let timeout = DispatchWorkItem { [weak self, weak waiter] in
            guard let self, let waiter, waiter.done != nil else { return }
            self.said = "timed out"
            self.complete(waiter, with: nil, finished: false)
        }
        waiter.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + within, execute: timeout)
        start(admission: admission, access: access, request: waiter.id) { [weak self, weak waiter] ok in
            guard let self, let waiter, waiter.done != nil else { return }
            guard ok, waiter.admission?.valid != false, waiter.deadline > ProcessInfo.processInfo.systemUptime,
                  self.process?.isRunning == true, let generation = self.processGeneration, self.writer != nil, let text = waiter.text else {
                self.complete(waiter, with: nil, finished: true)
                return
            }
            waiter.text = nil
            waiter.generation = generation
            self.waiting.append(waiter)
            self.send(text)
        }
    }

    func ask(_ text: String, within: TimeInterval, admission: AIUse.BackgroundPermit? = nil) async -> String? {
        await withCheckedContinuation { go in ask(text, within: within, admission: admission) { go.resume(returning: $0) } }
    }

    /// Started ahead of the first ask; nothing is asked yet, and the idle
    /// time begins again.
    func warm() {
        guard usable else { return }
        start(warming: true) { _ in }
    }

    private func start(admission: AIUse.BackgroundPermit? = nil, access: AIUse.RequestPermit? = nil, warming: Bool = false, request: UUID? = nil, _ ready: @escaping (Bool) -> Void) {
        // Claude Code runs unasked here: only once you connected it (a
        // test world's stand-in aside).
        guard !background || admission != nil else { return ready(false) }
        let permission = tidy ? ProviderLaunchPermit.forTidy("claude") : (consent ?? ProviderConsent.shared).permit("claude")
        let scoped: ProviderLaunchPermit?
        if let admission { scoped = permission?.forBackground(admission) } else { scoped = permission }
        guard let permit = scoped, permit.valid, (tidy || AIUse.level(in: permit.settings) != .off) else { return ready(false) }
        let access = tidy ? nil : (access ?? AIUse.requestPermit(in: permit.settings))
        guard tidy || access?.valid == true else { return ready(false) }
        if process?.isRunning == true, self.permission?.valid != true || self.admission?.valid == false { stop() }
        stopping?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        stopping = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idle, execute: work)
        if let process, process.isRunning { return ready(true) }
        // One process at a time: a second start while the first is on its
        // way waits for it, instead of launching another.
        if let opening = starting {
            if opening.permit.valid, opening.admission?.valid != false {
                if warming { starting?.keepsWarm = true }
                else { starting?.callbacks.append(Callback(id: request, ready: ready)) }
                return
            }
            starting = nil
            opening.callbacks.forEach { $0.ready(false) }
        }
        let turn = UUID()
        starting = Opening(id: turn, permit: permit, admission: access, keepsWarm: warming, callbacks: [Callback(id: request, ready: ready)])
        let ready: (Bool) -> Void = { [weak self] ok in
            guard let self, self.starting?.id == turn else { return }
            let all = self.starting?.callbacks ?? []
            self.starting = nil
            all.forEach { $0.ready(ok) }
        }
        Task { @MainActor [weak self] in
            let launch: AgentLaunch?
            if let resolveLaunch = self?.resolveLaunch { launch = await resolveLaunch() }
            else { launch = AgentLaunch.resolve("claude", in: await AgentLaunch.environment()) }
            guard let self else { return }
            guard self.starting?.id == turn else { return }
            self.expireRequests()
            guard permit.valid, access?.valid != false,
                  self.starting?.keepsWarm == true || !self.requests.isEmpty else { return ready(false) }
            // The copy, account and environment a chat on Claude starts with.
            guard let launch else {
                self.said = "no claude"
                self.usable = false
                return ready(false)
            }
            let process = Process()
            let args = [
                "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                "--no-session-persistence", "--tools", "", "--strict-mcp-config",
            ] + self.args()
            Agents.throughShell(process, launch.binary, args)
            process.environment = AgentCopies.environment(for: launch.binary, base: launch.env.merging(self.env) { $1 })
            let room = Store.file(self.room)
            try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
            process.currentDirectoryURL = room
            let out = Pipe(), into = Pipe()
            process.standardOutput = out
            // What it says there, the last run's only, for when answers don't come.
            let log = room.appendingPathComponent("stderr.log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            process.standardError = (try? FileHandle(forWritingTo: log)) ?? FileHandle.nullDevice
            process.standardInput = into
            out.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil }
                guard let process else { return }
                DispatchQueue.main.async { self?.heard(data, from: process, permit: permit) }
            }
            process.terminationHandler = { [weak self] ended in
                DispatchQueue.main.async { self?.retire(ended, generation: turn) }
            }
            self.buffer = Data()
            self.answered = 0
            do {
                var launched = false
                // Preserve the established provider -> AI order. start's
                // provider lock is recursive and the actual run stays inside
                // both admissions, never after an asynchronous validity check.
                _ = try permit.perform {
                    if let access { _ = try access.perform { launched = try permit.start(process) } }
                    else { launched = try permit.start(process) }
                }
                guard launched else { return ready(false) }
                self.permission = permit
                self.admission = access
            } catch {
                self.said = "couldn't start \(launch.binary): \(error.localizedDescription)"
                return ready(false)
            }
            self.said = "started \(launch.binary)"
            self.process = process
            self.processGeneration = turn
            self.writer = NonBlockingPipeWriter(handle: into.fileHandleForWriting, permission: permit, admission: access) { [weak self, weak process] in
                DispatchQueue.main.async {
                    guard let self, let process else { return }
                    self.retire(process, generation: turn, stop: true)
                }
            }
            ready(true)
        }
    }

    /// A child can exit before its main-queue callback runs. A replacement
    /// may already be opening, or running, by then: only this generation's
    /// sent requests and process state belong to its cleanup.
    private func retire(_ child: Process, generation: UUID, stop: Bool = false) {
        if process === child {
            said = "ended"
            writer?.cancel()
            writer = nil
            process = nil
            processGeneration = nil
            permission = nil
            admission = nil
            buffer = Data()
        }
        if stop { Shell.end(child, grace: 2) }
        let left = waiting.filter { $0.generation == generation }
        waiting.removeAll { $0.generation == generation }
        left.forEach { complete($0, with: nil, finished: true) }
    }

    private func send(_ text: String) {
        guard let permission, permission.valid, (tidy || admission?.valid == true) else { stop(); return }
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": [["type": "text", "text": text]]]]
        guard var line = try? JSONSerialization.data(withJSONObject: message), let writer else { return }
        line.append(0x0A)
        if !writer.enqueue(line) { stop() }
    }

    private func heard(_ data: Data, from process: Process, permit: ProviderLaunchPermit) {
        // An old pipe may deliver after its process was replaced. It must
        // neither answer a new waiter's request nor stop the new process.
        guard self.process === process, let generation = processGeneration else { return }
        guard permit.valid, permission?.valid == true, (tidy || admission?.valid == true) else { stop(); return }
        guard !data.isEmpty else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            buffer.removeSubrange(buffer.startIndex...end)
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  event["type"] as? String == "result" else { continue }
            answered += 1
            guard let index = waiting.firstIndex(where: { $0.generation == generation }) else { continue }
            complete(waiting.remove(at: index), with: event["result"] as? String ?? "", finished: true)
        }
        // Enough turns and nothing in line: a fresh one, warm at once.
        if let turns, answered >= turns, waiting.isEmpty {
            stop()
            warm()
        }
    }

    func stop() {
        let opening = starting
        starting = nil
        opening?.callbacks.forEach { $0.ready(false) }
        stopping?.cancel()
        writer?.cancel()
        if let process { Shell.end(process, grace: 2) }
        process = nil
        processGeneration = nil
        permission = nil
        admission = nil
        writer = nil
        let left = Array(requests.values)
        waiting = []
        left.forEach { complete($0, with: nil, finished: true) }
    }
}
