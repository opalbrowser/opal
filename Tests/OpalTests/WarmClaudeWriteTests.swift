import Darwin
import Foundation
import XCTest
import OpalStore
@testable import Opal

/// Synthetic executables only. No provider executable, account or discovery.
@MainActor
final class WarmClaudeWriteTests: XCTestCase {
    private func script(in folder: URL, _ body: String) throws -> URL {
        let file = folder.appendingPathComponent("synthetic-helper.py")
        try ("#!/usr/bin/python3 -I\nimport json, os, signal, sys, time\n" + body)
            .write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file
    }

    private func warm(_ script: URL, fixture: IsolatedProviderConsent, room: String, background: Bool = true) -> WarmClaude {
        let launch = AgentLaunch(cli: "claude", binary: script.path, account: nil, env: ProcessInfo.processInfo.environment)
        return WarmClaude(room: room, idle: 30, background: background, consent: fixture.consent,
                          resolveLaunch: { launch }) { [] }
    }

    private func settle(_ seconds: TimeInterval = 2, until condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    func testSlowReaderDoesNotBlockMainActor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-e2-warm-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let executable = try script(in: folder, """
        time.sleep(0.75)
        json.loads(sys.stdin.readline())
        print(json.dumps({'type': 'result', 'result': 'ok'}), flush=True)
        time.sleep(1)
        """)
        let fixture = IsolatedProviderConsent("claude")
        let room = "agent/test-warm-write-\(UUID())"
        let helper = warm(executable, fixture: fixture, room: room)
        defer { helper.stop(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        let probe = WarmMainLagProbe()
        probe.start()
        let answer = await helper.ask(String(repeating: "x", count: 500_000), within: 3,
                                      admission: AIUse.backgroundPermit(in: fixture.settings))
        let lag = probe.stop()
        print("warm helper maximum main-queue lag: \(lag) seconds")
        XCTAssertEqual(answer, "ok")
        XCTAssertLessThan(lag, 0.2, "a slow helper blocked the main actor")
    }

    private func offCancelsTail(background: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-e2-warm-off-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let capture = folder.appendingPathComponent("received.txt")
        let ready = folder.appendingPathComponent("ready")
        let executable = try script(in: folder, """
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write('ready')
        time.sleep(0.5)
        body = sys.stdin.buffer.read()
        with open(\(String(reflecting: capture.path)), 'w') as f: f.write(str(len(body)))
        while True: time.sleep(60)
        """)
        let fixture = IsolatedProviderConsent("claude")
        let room = "agent/test-warm-off-\(UUID())"
        let helper = warm(executable, fixture: fixture, room: room, background: background)
        defer { helper.stop(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        let ask = Task { @MainActor in
            await helper.ask(String(repeating: "x", count: 500_000), within: 3,
                             admission: background ? AIUse.backgroundPermit(in: fixture.settings) : nil)
        }
        let started = await settle { helper.running && FileManager.default.fileExists(atPath: ready.path) }
        XCTAssertTrue(started)
        try await Task.sleep(for: .milliseconds(50))
        let began = Date()
        AIUse.set(.off, in: fixture.settings)
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.2, "AI Off waited for helper stdin")
        XCTAssertFalse(helper.running, "AI Off must stop this helper immediately")
        helper.stop()
        let answer = await ask.value
        XCTAssertNil(answer)
        let captured = await settle { (try? String(contentsOf: capture, encoding: .utf8)).flatMap(Int.init) != nil }
        XCTAssertTrue(captured)
        let size = try XCTUnwrap(Int(String(contentsOf: capture, encoding: .utf8)))
        XCTAssertLessThan(size, 500_000, "queued prompt bytes were delivered after AI Off")
    }

    func testLateReplyKeepsItsWaiterSlotAndMessageOrder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-e2-warm-order-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let executable = try script(in: folder, """
        time.sleep(0.4)
        for _ in range(2):
            message = json.loads(sys.stdin.readline())
            text = message['message']['content'][0]['text']
            print(json.dumps({'type': 'result', 'result': text}), flush=True)
        time.sleep(1)
        """)
        let fixture = IsolatedProviderConsent("claude")
        let room = "agent/test-warm-order-\(UUID())"
        let helper = warm(executable, fixture: fixture, room: room)
        defer { helper.stop(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        let first = Task { @MainActor in await helper.ask("first", within: 0.05, admission: AIUse.backgroundPermit(in: fixture.settings)) }
        try await Task.sleep(for: .milliseconds(20))
        let second = await helper.ask("second", within: 3, admission: AIUse.backgroundPermit(in: fixture.settings))
        let late = await first.value
        XCTAssertNil(late)
        XCTAssertEqual(second, "second", "a late first reply must not answer the second request")
    }

    func testWriterBoundsBytesAndMessageCountAndRejectsAfterCancel() throws {
        let fixture = IsolatedProviderConsent("claude")
        defer { fixture.close() }
        let permission = try XCTUnwrap(fixture.consent.permit("claude"))
        let input = Pipe()
        let writer = NonBlockingPipeWriter(handle: input.fileHandleForWriting, permission: permission, onFailure: {})
        defer { writer.cancel() }
        let body = Data(repeating: 120, count: 500_000)
        var accepted = 0
        for _ in 0..<32 { if writer.enqueue(body) { accepted += 1 } }
        XCTAssertEqual(accepted, 8, "unread stdin must retain at most four MiB of messages")
        writer.cancel()
        XCTAssertFalse(writer.enqueue(body))
        let smallInput = Pipe()
        let small = NonBlockingPipeWriter(handle: smallInput.fileHandleForWriting, permission: permission, onFailure: {})
        defer { small.cancel() }
        XCTAssertTrue(small.enqueue(body))
        var messages = 1
        for _ in 0..<512 { if small.enqueue(Data([120])) { messages += 1 } }
        XCTAssertEqual(messages, 256, "tiny messages must also bound queue bookkeeping")
    }

    func testBackgroundAIOffNotificationCancelsWriterBeforeReturning() async throws {
        let fixture = IsolatedProviderConsent("claude")
        defer { fixture.close() }
        let permission = try XCTUnwrap(fixture.consent.permit("claude"))
        let input = Pipe()
        let writer = NonBlockingPipeWriter(handle: input.fileHandleForWriting, permission: permission, onFailure: {})
        defer { writer.cancel() }
        XCTAssertTrue(writer.enqueue(Data(repeating: 120, count: 500_000)))
        let changed = DispatchGroup()
        changed.enter()
        DispatchQueue.global().async { AIUse.set(.off, in: permission.settings); changed.leave() }
        XCTAssertEqual(changed.wait(timeout: .now() + 1), .success)
        XCTAssertFalse(writer.enqueue(Data([120])), "AIUse.set on a background thread returned before cancellation")
    }

    private func fixtureFolder(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-e2-\(name)-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func testOffThenOnCannotReviveASuspendedAskedLaunch() async throws {
        let folder = try fixtureFolder("warm-generation")
        let started = folder.appendingPathComponent("started")
        let executable = try script(in: folder, """
        with open(\(String(reflecting: started.path)), 'w') as f: f.write('launched')
        for line in sys.stdin:
            message = json.loads(line)
            print(json.dumps({'type': 'result', 'result': message['message']['content'][0]['text']}), flush=True)
        """)
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: executable.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-generation-\(UUID())"
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: { await gate.resolve(launch) }) { [] }
        defer { helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        let old = Task { @MainActor in await helper.ask("old", within: 2) }
        let suspended = await settle { gate.waiting }
        XCTAssertTrue(suspended)
        let settings = try XCTUnwrap(fixture.consent.permit("claude"))
        let changed = DispatchGroup(); changed.enter()
        DispatchQueue.global().async {
            AIUse.set(.off, in: settings.settings)
            AIUse.set(.on, in: settings.settings)
            changed.leave()
        }
        XCTAssertEqual(changed.wait(timeout: .now() + 1), .success, "main actor intentionally busy during Off/On")
        gate.release()
        let answer = await old.value
        XCTAssertNil(answer, "Off then On revived an old asked prompt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: started.path), "the old request launched a process")
        AIUse.set(.asked, in: fixture.settings)
        let next = Task { @MainActor in await helper.ask("fresh", within: 2) }
        let again = await settle { gate.waiting }
        XCTAssertTrue(again)
        gate.release()
        let fresh = await next.value
        XCTAssertEqual(fresh, "fresh", "a new explicit request must work in When Asked")
    }

    func testOffDuringArgumentConstructionPreventsActualLaunch() async throws {
        let folder = try fixtureFolder("warm-launch-admission")
        let executable = try script(in: folder, "time.sleep(60)")
        let fixture = IsolatedProviderConsent("claude")
        let launch = AgentLaunch(cli: "claude", binary: executable.path, account: nil, env: ProcessInfo.processInfo.environment)
        let permission = try XCTUnwrap(fixture.consent.permit("claude"))
        let room = "agent/test-warm-launch-admission-\(UUID())"
        let before = ConsentAudit.snapshot()["cli.start.claude", default: 0]
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: { launch }) {
            let changed = DispatchGroup(); changed.enter()
            DispatchQueue.global().async { AIUse.set(.off, in: permission.settings); changed.leave() }
            XCTAssertEqual(changed.wait(timeout: .now() + 1), .success)
            return []
        }
        defer { helper.stop(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        let answer = await helper.ask("must not launch", within: 2)
        XCTAssertNil(answer)
        XCTAssertEqual(ConsentAudit.snapshot()["cli.start.claude", default: 0], before,
                       "Off arrived after permission lookup but before the actual launch")
    }

    func testDeadlineStartsBeforeTheLaunchResolverReturns() async throws {
        let folder = try fixtureFolder("warm-entry-deadline")
        let executable = try script(in: folder, "time.sleep(60)")
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: executable.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-entry-deadline-\(UUID())"
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: { await gate.resolve(launch) }) { [] }
        defer { helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        var answers = 0
        helper.ask("expired", within: 0.05) { answer in XCTAssertNil(answer); answers += 1 }
        let suspended = await settle { gate.waiting }
        XCTAssertTrue(suspended)
        let expired = await settle(0.5) { answers == 1 }
        XCTAssertTrue(expired, "a suspended resolver postponed the request deadline")
        let before = ConsentAudit.snapshot()["cli.start.claude", default: 0]
        gate.release()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(helper.running, "an expired request launched a helper")
        XCTAssertEqual(ConsentAudit.snapshot()["cli.start.claude", default: 0], before)
        XCTAssertEqual(answers, 1)
    }

    func testSuspendedResolverBoundsPromptBytesAndRequestCount() async throws {
        let folder = try fixtureFolder("warm-opening-cap")
        let executable = try script(in: folder, "time.sleep(60)")
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: executable.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-opening-cap-\(UUID())"
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: { await gate.resolve(launch) }) { [] }
        defer { helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        var largeRejected = 0, smallRejected = 0
        for _ in 0..<32 { helper.ask(String(repeating: "x", count: 500_000), within: 30) { if $0 == nil { largeRejected += 1 } } }
        XCTAssertEqual(largeRejected, 24, "the cold-start queue must reserve at most four MiB")
        for _ in 0..<300 { helper.ask("x", within: 30) { if $0 == nil { smallRejected += 1 } } }
        XCTAssertEqual(smallRejected, 52, "the cold-start queue must reserve at most 256 request slots")
        let suspended = await settle { gate.waiting }
        XCTAssertTrue(suspended)
    }

    func testOversizedOpeningRequestDoesNotStrandItsNextCallback() async throws {
        let folder = try fixtureFolder("warm-opening-batch")
        let executable = try script(in: folder, """
        for line in sys.stdin:
            message = json.loads(line)
            print(json.dumps({'type': 'result', 'result': message['message']['content'][0]['text']}), flush=True)
        """)
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: executable.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-opening-batch-\(UUID())"
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: { await gate.resolve(launch) }) { [] }
        defer { helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        var oversized = 0, small = 0
        helper.ask(String(repeating: "x", count: 5 << 20), within: 30) { XCTAssertNil($0); oversized += 1 }
        helper.ask("small", within: 30) { if $0 == "small" { small += 1 } }
        let suspended = await settle { gate.waiting }
        XCTAssertTrue(suspended)
        gate.release()
        let completed = await settle(1.5) { oversized == 1 && small == 1 }
        XCTAssertTrue(completed, "an oversized opening request stranded a later callback")
    }

    func testRetiredBackgroundPermissionDoesNotCancelANewOpening() async throws {
        let folder = try fixtureFolder("warm-retired-permission")
        let executable = try script(in: folder, """
        for line in sys.stdin:
            message = json.loads(line)
            print(json.dumps({'type': 'result', 'result': message['message']['content'][0]['text']}), flush=True)
        """)
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: executable.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-retired-permission-\(UUID())"
        var resolves = 0
        let helper = WarmClaude(room: room, idle: 30, background: true, consent: fixture.consent, resolveLaunch: {
            resolves += 1
            return resolves == 1 ? launch : await gate.resolve(launch)
        }) { [] }
        defer { helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        let first = await helper.ask("first", within: 2, admission: AIUse.backgroundPermit(in: fixture.settings))
        XCTAssertEqual(first, "first")
        AIUse.set(.off, in: fixture.settings)
        AIUse.set(.on, in: fixture.settings)
        let next = Task { @MainActor in await helper.ask("next", within: 2, admission: AIUse.backgroundPermit(in: fixture.settings)) }
        let suspended = await settle { gate.waiting }
        XCTAssertTrue(suspended)
        AIUse.setRowsHidden(true, in: fixture.settings)
        gate.release()
        let answer = await next.value
        XCTAssertEqual(answer, "next", "a retired helper's permit canceled a valid new opening")
    }

    private func replacementFixture(in folder: URL) throws -> (program: URL, ready: URL, exit: URL) {
        let ready = folder.appendingPathComponent("old-ready"), exit = folder.appendingPathComponent("old-exit")
        let executable = try script(in: folder, """
        message = json.loads(sys.stdin.readline())
        text = message['message']['content'][0]['text']
        if text == 'old':
            with open(\(String(reflecting: ready.path)), 'w') as f: f.write('ready')
            while not os.path.exists(\(String(reflecting: exit.path))): time.sleep(0.005)
        else:
            print(json.dumps({'type': 'result', 'result': text}), flush=True)
            time.sleep(1)
        """)
        return (executable, ready, exit)
    }

    func testRetiredProcessDoesNotCompleteItsReplacementOpening() async throws {
        let folder = try fixtureFolder("warm-generation-opening")
        let files = try replacementFixture(in: folder)
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: files.program.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-generation-opening-\(UUID())"
        var resolves = 0, oldAnswers: [String?] = [], newAnswers: [String?] = []
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: {
            resolves += 1
            return resolves == 1 ? launch : await gate.resolve(launch)
        }) { [] }
        defer { helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        helper.ask("old", within: 4) { oldAnswers.append($0) }
        let ready = await settle { FileManager.default.fileExists(atPath: files.ready.path) }
        XCTAssertTrue(ready)
        try "exit".write(to: files.exit, atomically: true, encoding: .utf8)
        // Keep main occupied until Foundation has observed the child exit,
        // leaving its actual main-queue termination callback undelivered.
        XCTAssertTrue(settleSynchronous { !helper.running })
        helper.ask("replacement", within: 4) { newAnswers.append($0) }
        let retired = await settle { gate.waiting && oldAnswers.count == 1 }
        XCTAssertTrue(retired)
        XCTAssertEqual(newAnswers.count, 0, "old process cleanup completed a replacement's unsent request")
        gate.release()
        let replied = await settle { newAnswers.count == 1 }
        XCTAssertTrue(replied)
        XCTAssertEqual(oldAnswers.count, 1)
        XCTAssertNil(oldAnswers.first ?? nil)
        XCTAssertEqual(newAnswers.first ?? nil, "replacement")
    }

    func testReplacementReplyCannotConsumeARetiredProcessWaiter() async throws {
        let folder = try fixtureFolder("warm-generation-reply")
        let files = try replacementFixture(in: folder)
        let fixture = IsolatedProviderConsent("claude"), gate = WarmLaunchGate()
        let launch = AgentLaunch(cli: "claude", binary: files.program.path, account: nil, env: ProcessInfo.processInfo.environment)
        let room = "agent/test-warm-generation-reply-\(UUID())"
        var resolves = 0, oldAnswers: [String?] = [], newAnswers: [String?] = []
        let helper = WarmClaude(room: room, idle: 30, consent: fixture.consent, resolveLaunch: {
            resolves += 1
            return resolves == 1 ? launch : await gate.resolve(launch)
        }) { [] }
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal(); helper.stop(); gate.release(); fixture.close(); try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: Store.file(room)) }
        helper.ask("old", within: 4) { oldAnswers.append($0) }
        let ready = await settle { FileManager.default.fileExists(atPath: files.ready.path) }
        XCTAssertTrue(ready)
        // Scheduling only: preserve the real production termination callback,
        // holding its worker until the replacement has delivered a real reply.
        let process = try XCTUnwrap(Mirror(reflecting: helper).children.first { $0.label == "process" }?.value as? Process)
        let terminated = try XCTUnwrap(process.terminationHandler)
        process.terminationHandler = { ended in
            entered.signal()
            _ = release.wait(timeout: .now() + 3)
            terminated(ended)
        }
        try "exit".write(to: files.exit, atomically: true, encoding: .utf8)
        XCTAssertTrue(settleSynchronous { !helper.running })
        XCTAssertEqual(entered.wait(timeout: .now() + 1), .success)
        helper.ask("replacement", within: 4) { newAnswers.append($0) }
        let suspended = await settle { gate.waiting }
        XCTAssertTrue(suspended)
        gate.release()
        let replied = await settle(1) { newAnswers.count == 1 }
        XCTAssertTrue(replied, "a new generation's reply was consumed by the old FIFO slot")
        XCTAssertEqual(oldAnswers.count, 0, "the new reply answered a retired process's request")
        release.signal()
        let retired = await settle { oldAnswers.count == 1 }
        XCTAssertTrue(retired)
        XCTAssertNil(oldAnswers.first ?? nil)
        XCTAssertEqual(newAnswers.count, 1)
        XCTAssertEqual(newAnswers.first ?? nil, "replacement")
    }

    func testTidyWriterKeepsItsSeparateAuthorizationWhenAIIsOff() throws {
        let fixture = IsolatedProviderConsent("claude")
        defer { fixture.close() }
        AIUse.set(.off, in: fixture.settings)
        let permission = ProviderLaunchPermit.forTidy("claude", settings: fixture.settings)
        let input = Pipe()
        let writer = NonBlockingPipeWriter(handle: input.fileHandleForWriting, permission: permission, onFailure: {})
        defer { writer.cancel() }
        XCTAssertTrue(writer.enqueue(Data([120])))
        _ = fcntl(input.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK)
        var byte: UInt8 = 0
        XCTAssertTrue(settleSynchronous { Darwin.read(input.fileHandleForReading.fileDescriptor, &byte, 1) == 1 })
        XCTAssertEqual(byte, 120)
    }

    private func settleSynchronous(until condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(1)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        } while Date() < end
        return condition()
    }

    func testRequestAdmissionRetiresAcrossLevelChangesAndKeepsBackgroundRules() throws {
        let fixture = IsolatedProviderConsent("claude")
        defer { fixture.close() }
        let initial = try XCTUnwrap(AIUse.requestPermit(in: fixture.settings))
        let background = try XCTUnwrap(AIUse.backgroundPermit(in: fixture.settings))
        AIUse.setRowsHidden(true, in: fixture.settings)
        XCTAssertTrue(initial.valid)
        AIUse.set(.asked, in: fixture.settings)
        XCTAssertFalse(initial.valid)
        XCTAssertFalse(background.valid)
        let asked = try XCTUnwrap(AIUse.requestPermit(in: fixture.settings))
        XCTAssertTrue(asked.valid)
        XCTAssertNil(AIUse.backgroundPermit(in: fixture.settings))
        AIUse.set(.off, in: fixture.settings)
        XCTAssertNil(AIUse.requestPermit(in: fixture.settings))
        AIUse.set(.on, in: fixture.settings)
        XCTAssertFalse(asked.valid)
        XCTAssertFalse(initial.valid)
        XCTAssertNotNil(AIUse.requestPermit(in: fixture.settings))
    }

    func testRequestAdmissionSerializesActualEffectWithAIOff() throws {
        let fixture = IsolatedProviderConsent("claude")
        defer { fixture.close() }
        let admission = try XCTUnwrap(AIUse.requestPermit(in: fixture.settings))
        let provider = try XCTUnwrap(fixture.consent.permit("claude"))
        let inside = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let finished = DispatchGroup(), changed = DispatchGroup()
        finished.enter()
        DispatchQueue.global().async {
            _ = admission.perform { inside.signal(); _ = release.wait(timeout: .now() + 1) }
            finished.leave()
        }
        XCTAssertEqual(inside.wait(timeout: .now() + 1), .success)
        changed.enter()
        DispatchQueue.global().async { AIUse.set(.off, in: provider.settings); changed.leave() }
        XCTAssertEqual(changed.wait(timeout: .now() + 0.05), .timedOut, "Off must serialize with the admitted actual effect")
        release.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)
        XCTAssertEqual(changed.wait(timeout: .now() + 1), .success)
        XCTAssertFalse(admission.perform { XCTFail("an effect ran after Off returned") })
    }

    func testAIOffCancelsBackgroundWriteAndTail() async throws { try await offCancelsTail(background: true) }
    func testAIOffCancelsAskedWriteAndTail() async throws { try await offCancelsTail(background: false) }
}

private final class WarmMainLagProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var longest: TimeInterval = 0
    func start() {
        lock.withLock { active = true }
        DispatchQueue.global().async { [self] in
            while lock.withLock({ active }) {
                let began = Date()
                let reply = DispatchGroup()
                reply.enter()
                DispatchQueue.main.async {
                    self.lock.withLock { self.longest = max(self.longest, Date().timeIntervalSince(began)) }
                    reply.leave()
                }
                _ = reply.wait(timeout: .now() + 2)
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }
    func stop() -> TimeInterval { lock.withLock { active = false; return longest } }
}

@MainActor
private final class WarmLaunchGate {
    private var continuation: CheckedContinuation<AgentLaunch?, Never>?
    private var launch: AgentLaunch?
    var waiting: Bool { continuation != nil }
    func resolve(_ launch: AgentLaunch) async -> AgentLaunch? {
        self.launch = launch
        return await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        let next = continuation
        continuation = nil
        next?.resume(returning: launch)
    }
}
