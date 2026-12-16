import Darwin
import Foundation
import XCTest
@testable import Opal

/// Synthetic hosts only. The process fixtures and ownership cases follow
/// Search's HostPipeTests, Copyright (c) 2026 Office Commun, MIT licensed.
/// See Tests/Fixtures/NativeHostLifecycle/LICENSE.Search.
final class ExtensionNativeLifecycleTests: XCTestCase {
    private var folder: URL!
    private var pidFiles: [URL] = []

    override func setUpWithError() throws {
        let root = ProcessInfo.processInfo.environment["OPAL_C3_FIXTURE_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        folder = root.appendingPathComponent("opal-native-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for file in pidFiles {
            if let pid = pid(file), running(pid) { kill(pid, SIGKILL) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    private func host(_ body: String) throws -> URL {
        let script = folder.appendingPathComponent("host-\(UUID().uuidString).py")
        let source = """
        #!/usr/bin/python3 -I
        import json, os, signal, struct, sys, time
        def read():
            head = sys.stdin.buffer.read(4)
            if len(head) < 4: return None
            return json.loads(sys.stdin.buffer.read(struct.unpack('<I', head)[0]))
        def send(obj):
            data = json.dumps(obj).encode()
            sys.stdout.buffer.write(struct.pack('<I', len(data)) + data)
            sys.stdout.buffer.flush()
        \(body)
        """
        try source.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func pidFile(_ name: String = UUID().uuidString) -> URL {
        let file = folder.appendingPathComponent(name + ".pid")
        pidFiles.append(file)
        return file
    }

    private func pid(_ file: URL) -> pid_t? {
        (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0) }
    }

    private func running(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    private func settle(_ seconds: TimeInterval = 5, until condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        } while Date() < end
        return condition()
    }

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var messages: [[String: Int]] = []
        private var ends = 0
        func hear(_ value: Any) { lock.withLock { if let value = value as? [String: Int] { messages.append(value) } } }
        func end() { lock.withLock { ends += 1 } }
        var values: [[String: Int]] { lock.withLock { messages } }
        var exits: Int { lock.withLock { ends } }
    }

    private func handoff(detach: Bool, doubleFork: Bool = false, endAfterReply: Bool = false) throws -> (HostPipe, URL, Heard) {
        let child = pidFile()
        let script = try host("""
        if os.fork() == 0:
            if \(detach ? "True" : "False"): os.setsid()
            if \(doubleFork ? "True" : "False") and os.fork() != 0: os._exit(0)
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            with open(\(String(reflecting: child.path)), 'w') as f: f.write(str(os.getpid()))
            while True:
                m = read()
                if m is None: break
                send({'echo': m['n'], 'from': os.getpid()})
                if \(endAfterReply ? "True" : "False"): os._exit(0)
            while True: time.sleep(60)
        time.sleep(0.05)
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        let heard = Heard()
        pipe.onMessage = { heard.hear($0) }
        pipe.onExit = { heard.end() }
        try pipe.start()
        XCTAssertTrue(settle { self.pid(child) != nil && pipe.exitedByItself }, "launcher exited after creating child")
        return (pipe, child, heard)
    }

    private func repliesAfterHandoff(detach: Bool, doubleFork: Bool = false) throws {
        let (pipe, child, heard) = try handoff(detach: detach, doubleFork: doubleFork)
        defer { pipe.stop() }
        // Past the old immediate finish and Search's 1.5 second exit grace.
        Thread.sleep(forTimeInterval: 1.8)
        XCTAssertEqual(heard.exits, 0, "parent exit must keep a child-owned connection")
        for n in 0..<3 {
            try pipe.write(["n": n])
            XCTAssertTrue(settle { heard.values.count == n + 1 })
        }
        XCTAssertEqual(heard.values.map { $0["echo"]! }, [0, 1, 2])
        XCTAssertEqual(heard.values.last?["from"], pid(child).map(Int.init))
        pipe.stop()
        XCTAssertTrue(settle { self.pid(child).map { !self.running($0) } ?? false }, "child must not outlive closed port")
        XCTAssertEqual(heard.exits, 1)
    }

    func testChildInGroupKeepsConnectionThenStops() throws { try repliesAfterHandoff(detach: false) }
    func testDetachedChildKeepsConnectionThenStops() throws { try repliesAfterHandoff(detach: true) }
    func testDoubleForkChildKeepsConnectionThenStops() throws { try repliesAfterHandoff(detach: true, doubleFork: true) }

    func testFinalChildReplyPrecedesExactlyOneDisconnect() throws {
        let (pipe, child, heard) = try handoff(detach: true, endAfterReply: true)
        defer { pipe.stop() }
        Thread.sleep(forTimeInterval: 0.2)
        try pipe.write(["n": 7])
        XCTAssertTrue(settle { heard.exits == 1 })
        XCTAssertEqual(heard.values.first?["echo"], 7)
        XCTAssertTrue(settle { self.pid(child).map { !self.running($0) } ?? false })
        pipe.stop()
        XCTAssertEqual(heard.exits, 1)
    }

    func testStopImmediatelyAfterParentExitReapsDetachedChild() throws {
        let (pipe, child, heard) = try handoff(detach: true)
        pipe.stop()
        XCTAssertTrue(settle { self.pid(child).map { !self.running($0) } ?? false }, "detached child left running")
        XCTAssertEqual(heard.exits, 1)
    }

    func testUnrelatedProcessSurvivesOwnedChildCleanup() throws {
        let unrelatedFile = pidFile()
        let unrelatedScript = try host("""
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: unrelatedFile.path)), 'w') as f: f.write(str(os.getpid()))
        while True: time.sleep(60)
        """)
        let unrelated = Process()
        unrelated.executableURL = unrelatedScript
        unrelated.standardInput = FileHandle.nullDevice
        unrelated.standardOutput = FileHandle.nullDevice
        try unrelated.run()
        defer { if unrelated.isRunning { kill(unrelated.processIdentifier, SIGKILL) } }
        XCTAssertTrue(settle { self.pid(unrelatedFile) != nil })
        let (pipe, child, _) = try handoff(detach: true)
        pipe.stop()
        XCTAssertTrue(settle { self.pid(child).map { !self.running($0) } ?? false })
        XCTAssertTrue(unrelated.isRunning)
    }

    func testOneShotKeepsProgramItLaunchedRunning() throws {
        let child = pidFile()
        let script = try host("""
        if os.fork() == 0:
            os.close(0); os.close(1)
            with open(\(String(reflecting: child.path)), 'w') as f: f.write(str(os.getpid()))
            while True: time.sleep(60)
        send({'echo': 9})
        """)
        let heard = Heard()
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/", buffersReplies: true)
        pipe.onMessage = { heard.hear($0) }
        pipe.onExit = { heard.end() }
        try pipe.start()
        defer { pipe.stop() }
        XCTAssertTrue(settle { heard.exits == 1 && self.pid(child) != nil })
        pipe.stop()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertEqual(heard.values.first?["echo"], 9)
        XCTAssertTrue(pid(child).map(running) ?? false, "one-shot launches outlive the native message")
    }

    func testStopAllReapsStubbornHostAndDetachedChildWithinBudget() throws {
        let stubborn = pidFile()
        let script = try host("""
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: stubborn.path)), 'w') as f: f.write(str(os.getpid()))
        while True: time.sleep(60)
        """)
        let direct = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        try direct.start()
        defer { direct.stop() }
        XCTAssertTrue(settle { self.pid(stubborn) != nil })
        let (detached, child, heard) = try handoff(detach: true, doubleFork: true)
        defer { detached.stop() }
        let began = Date()
        HostPipe.stopAll(within: 0.15)
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.8)
        XCTAssertTrue(settle(2) {
            [stubborn, child].allSatisfy { self.pid($0).map { !self.running($0) } ?? false }
        }, "a native host survived browser termination")
        XCTAssertEqual(heard.exits, 1)
    }

    func testStopAllKillsDetachedHolderFoundWhileStoppingAnotherPort() throws {
        let children = [pidFile(), pidFile()]
        var pipes: [HostPipe] = []
        for child in children {
            let ready = pidFile()
            let script = try host("""
            with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
            while True:
                m = read()
                if m is None: break
                if os.fork() == 0:
                    os.setsid()
                    signal.signal(signal.SIGTERM, signal.SIG_IGN)
                    with open(\(String(reflecting: child.path)), 'w') as f: f.write(str(os.getpid()))
                    while True: time.sleep(60)
            """)
            let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
            try pipe.start()
            pipes.append(pipe)
            XCTAssertTrue(settle { self.pid(ready) != nil })
        }
        defer { pipes.forEach { $0.stop() } }
        // Dictionary order is immaterial: whichever port stops first asks
        // the other still-open host to hand off. stopAll has already done
        // every initial scan, while the other port's final scan is still ahead.
        for pipe in pipes {
            pipe.onExit = {
                for (index, other) in pipes.enumerated() {
                    do {
                        try other.write(["fork": true])
                        XCTAssertTrue(self.settle { self.pid(children[index]) != nil })
                    } catch { /* The port already stopped. */ }
                }
            }
        }
        HostPipe.stopAll(within: 0.1)
        let created = children.compactMap(pid)
        XCTAssertEqual(created.count, 1, "exactly the other still-open host handed off")
        // Its ordinary SIGKILL is one second after stop. Quit's own final
        // snapshot must kill it now, while the process is still here to do so.
        XCTAssertTrue(settle(0.2) { created.allSatisfy { !self.running($0) } },
                      "quit left a holder found only by the final ownership scan")
    }

    func testStopAllAfterPortClosedDoesNotReadClosedHandles() throws {
        let (pipe, child, heard) = try handoff(detach: true)
        pipe.stop()
        // Recently finished pipes remain tracked through their kill grace.
        // Foundation throws an Objective-C exception if their closed
        // FileHandle is asked for fileDescriptor during a fresh lookup.
        HostPipe.stopAll(within: 0.1)
        XCTAssertTrue(settle { self.pid(child).map { !self.running($0) } ?? false })
        XCTAssertEqual(heard.exits, 1)
    }

    func testUnreadInputDoesNotBlockMainThreadAndKeepsFrameOrder() throws {
        let ready = pidFile()
        let script = try host("""
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
        time.sleep(0.75)
        for _ in range(3):
            m = read()
            send({'echo': m['n'], 'size': len(m['body'])})
        time.sleep(1)
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        let heard = Heard()
        pipe.onMessage = { heard.hear($0) }
        try pipe.start()
        defer { pipe.stop() }
        XCTAssertTrue(settle { self.pid(ready) != nil })
        XCTAssertTrue(Thread.isMainThread, "reproduce the UI's actual call boundary")
        let began = Date()
        for n in 0..<3 { try pipe.write(["n": n, "body": String(repeating: "x", count: 500_000)]) }
        let elapsed = Date().timeIntervalSince(began)
        print("native main-thread acceptance: \(elapsed) seconds")
        XCTAssertLessThan(elapsed, 0.2, "an unread host's stdin blocked the main thread")
        XCTAssertTrue(settle { heard.values.count == 3 })
        XCTAssertEqual(heard.values.map { $0["echo"]! }, [0, 1, 2])
        XCTAssertEqual(heard.values.map { $0["size"]! }, [500_000, 500_000, 500_000])
    }

    func testStopDiscardsBufferedTailAndEndsOnce() throws {
        let ready = pidFile(), received = folder.appendingPathComponent("received.txt")
        let script = try host("""
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
        time.sleep(0.4)
        body = sys.stdin.buffer.read()
        with open(\(String(reflecting: received.path)), 'w') as f: f.write(str(len(body)))
        while True: time.sleep(60)
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        let heard = Heard()
        pipe.onExit = { heard.end() }
        try pipe.start()
        defer { pipe.stop() }
        XCTAssertTrue(settle { self.pid(ready) != nil })
        try pipe.write(String(repeating: "x", count: 500_000))
        // Let the writer fill kernel space before cancellation.
        Thread.sleep(forTimeInterval: 0.05)
        let began = Date()
        pipe.stop()
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.2)
        XCTAssertThrowsError(try pipe.write(["after": "stop"]))
        XCTAssertTrue(settle { FileManager.default.fileExists(atPath: received.path) })
        let size = try XCTUnwrap(Int(String(contentsOf: received, encoding: .utf8)))
        XCTAssertLessThan(size, 500_000, "stop delivered the queued tail after cancellation")
        XCTAssertEqual(heard.exits, 1)
        pipe.stop()
        XCTAssertEqual(heard.exits, 1)
    }

    func testUnreadInputHasBoundedBackpressure() throws {
        let ready = pidFile()
        let script = try host("""
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
        time.sleep(0.75)
        while read() is not None: pass
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        try pipe.start()
        defer { pipe.stop() }
        XCTAssertTrue(settle { self.pid(ready) != nil })
        let began = Date()
        var rejected = false
        for _ in 0..<32 {
            do { try pipe.write(String(repeating: "x", count: 500_000)) }
            catch { rejected = true; break }
        }
        XCTAssertTrue(rejected, "a host that never reads must not grow an unlimited queue")
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.2, "backpressure must not wait for the host")
    }

    func testStopAllIsNotHeldByAHostThatDoesNotRead() throws {
        let ready = pidFile()
        let script = try host("""
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
        while True: time.sleep(60)
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        try pipe.start()
        defer { pipe.stop() }
        XCTAssertTrue(settle { self.pid(ready) != nil })
        let writer = DispatchGroup()
        writer.enter()
        DispatchQueue.global().async {
            defer { writer.leave() }
            try? pipe.write(String(repeating: "x", count: 500_000))
        }
        XCTAssertEqual(writer.wait(timeout: .now() + 0.2), .success, "backpressure must not block the caller")
        let quit = DispatchGroup()
        quit.enter()
        DispatchQueue.global().async { HostPipe.stopAll(within: 0.15); quit.leave() }
        XCTAssertEqual(quit.wait(timeout: .now() + 1), .success, "termination waited on a blocked write")
        XCTAssertEqual(writer.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(settle { self.pid(ready).map { !self.running($0) } ?? false })
    }

    func testInputCloseWaitsForOwnershipLookup() throws {
        let ready = pidFile()
        let script = try host("""
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
        while True: time.sleep(60)
        """)
        let input = Pipe()
        let witness = dup(input.fileHandleForReading.fileDescriptor)
        XCTAssertGreaterThanOrEqual(witness, 0)
        defer { close(witness) }
        _ = fcntl(witness, F_SETFL, fcntl(witness, F_GETFL) | O_NONBLOCK)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/", input: input)
        try pipe.start()
        defer { pipe.stop() }
        XCTAssertTrue(settle { self.pid(ready) != nil })
        try pipe.write(String(repeating: "x", count: 500_000))
        // Pause exactly where stopAll looks up ownership. Reflection is
        // only a scheduling gate; the assertion observes real pipe EOF.
        let ownership = try XCTUnwrap(Mirror(reflecting: pipe).children.first { $0.label == "outputLock" }?.value as? NSLock)
        ownership.lock()
        let stopping = DispatchGroup()
        stopping.enter()
        DispatchQueue.global().async { pipe.stop(); stopping.leave() }
        XCTAssertEqual(stopping.wait(timeout: .now() + 0.1), .timedOut)
        var bytes = [UInt8](repeating: 0, count: 65536)
        var count: Int
        repeat { count = Darwin.read(witness, &bytes, bytes.count) } while count > 0
        let failure = errno
        XCTAssertEqual(count, -1, "stdin closed while its pipe identity was being checked")
        XCTAssertTrue(failure == EAGAIN || failure == EWOULDBLOCK)
        ownership.unlock()
        XCTAssertEqual(stopping.wait(timeout: .now() + 1), .success)
        XCTAssertTrue(settle {
            repeat { count = Darwin.read(witness, &bytes, bytes.count) } while count > 0
            return count == 0
        }, "stdin did not close after the ownership scan")
        XCTAssertThrowsError(try pipe.write(["after": "stop"]))
    }

    func testWriteFailureDrainsFinalStdoutBeforeOneExit() throws {
        let closed = folder.appendingPathComponent("stdin-closed")
        let script = try host("""
        send({'echo': 0})
        time.sleep(0.05)
        send({'echo': 1})
        os.close(0)
        with open(\(String(reflecting: closed.path)), 'w') as f: f.write('closed')
        time.sleep(2)
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        let heard = Heard(), gate = DispatchSemaphore(value: 0), entered = DispatchSemaphore(value: 0)
        pipe.onMessage = { value in
            heard.hear(value)
            if (value as? [String: Int])?["echo"] == 0 {
                entered.signal()
                _ = gate.wait(timeout: .now() + 2)
            }
        }
        pipe.onExit = { heard.end() }
        try pipe.start()
        defer { gate.signal(); pipe.stop() }
        XCTAssertEqual(entered.wait(timeout: .now() + 1), .success)
        XCTAssertTrue(settle { FileManager.default.fileExists(atPath: closed.path) })
        try pipe.write(["after": "stdin closed"])
        // The reader is deliberately inside its first callback while the
        // independent writer observes EPIPE. Neither lock may lose stdout.
        Thread.sleep(forTimeInterval: 0.15)
        gate.signal()
        XCTAssertTrue(settle { heard.exits == 1 })
        XCTAssertEqual(heard.values.map { $0["echo"]! }, [0, 1])
        XCTAssertEqual(heard.exits, 1)
    }

    func testInputConfigurationFailureDoesNotLaunchTheHost() throws {
        let started = pidFile()
        let script = try host("""
        with open(\(String(reflecting: started.path)), 'w') as f: f.write(str(os.getpid()))
        while read() is not None: pass
        """)
        let pipe = HostPipe(program: script, origin: "chrome-extension://synthetic/", configureInput: { _ in throw POSIXError(.EBADF) })
        defer { pipe.stop() }
        XCTAssertThrowsError(try pipe.start())
        XCTAssertEqual(pipe.processIdentifier, 0, "a failed nonblocking setup must not admit a blocking writer")
        XCTAssertFalse(FileManager.default.fileExists(atPath: started.path))
    }

    func testReleasingIdleWriterDoesNotCrash() throws {
        let ready = pidFile()
        let script = try host("""
        with open(\(String(reflecting: ready.path)), 'w') as f: f.write(str(os.getpid()))
        while read() is not None: pass
        """)
        var pipe: HostPipe? = HostPipe(program: script, origin: "chrome-extension://synthetic/")
        try pipe!.start()
        XCTAssertTrue(settle { self.pid(ready) != nil })
        pipe = nil
        XCTAssertTrue(settle { self.pid(ready).map { !self.running($0) } ?? false }, "releasing an idle writer must close stdin")
    }

    func testConcurrentStopCallsEndAndReapOnlyOnce() throws {
        let (pipe, child, heard) = try handoff(detach: true)
        DispatchQueue.concurrentPerform(iterations: 16) { _ in pipe.stop() }
        XCTAssertTrue(settle { self.pid(child).map { !self.running($0) } ?? false })
        XCTAssertEqual(heard.exits, 1)
    }
}
