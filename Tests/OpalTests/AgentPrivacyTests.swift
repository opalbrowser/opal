import Foundation
import Testing
@testable import Opal

/// What an agent may read is decided when it is told, not when it asked,
/// and a project's page is its own chats'.
@MainActor
@Suite(.serialized)
struct AgentPrivacyTests {
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        let began = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        var times: Int { lock.withLock { count } }
        /// The first read waits in the middle, having taken what it reads.
        func take(_ name: String) -> String {
            let first = lock.withLock { count += 1; return count == 1 }
            let on = OtherHistory.reads(name)
            if first { began.signal(); goOn.wait() }
            return on ? "theirs" : "Opal's alone"
        }
    }

    /// A browser's history turned off while it was being read for an agent:
    /// the agent is told what is left without it.
    @Test func aBrowserTurnedOffWhileItIsReadIsNotTold() async {
        let name = "Fixture \(UUID().uuidString)"
        let was = Store.settings.object(forKey: OtherHistory.key)
        defer { if let was { Store.settings.set(was, forKey: OtherHistory.key) } else { Store.settings.removeObject(forKey: OtherHistory.key) } }
        OtherHistory.set(name, reading: true)
        let reads = Reads()
        let said: String? = await withCheckedContinuation { done in
            OtherHistory.answering(while: { true }, { reads.take(name) }, then: { done.resume(returning: $0) })
            reads.began.wait()
            OtherHistory.set(name, reading: false)
            reads.goOn.signal()
        }
        #expect(said == "Opal's alone")
        #expect(reads.times == 2)
    }

    /// The task's permission gone meanwhile: nothing is told.
    @Test func aTaskStoppedWhileItReadsIsToldNothing() async {
        let reads = Reads()
        var allowed = true
        let said: String? = await withCheckedContinuation { done in
            OtherHistory.answering(while: { allowed }, { reads.take("none") }, then: { done.resume(returning: $0) })
            reads.began.wait()
            allowed = false
            reads.goOn.signal()
        }
        #expect(said == nil)
    }

    private func asked(_ verb: String, _ request: [String: Any], by session: String, _ browser: Browser) -> [String: Any] {
        var out: [String: Any] = [:]
        Bench().agentCommand(verb, request.merging(["session": session]) { _, b in b }, browser: browser) { out = $0 }
        return out
    }

    private func task(project: String?) -> Agents.Session {
        let session = Agents.Session(id: UUID().uuidString, cli: "external", name: "Task", prompt: "Look", state: .attached)
        session.project = project
        Agents.shared.register(session)
        return session
    }

    /// A project's page: read, listed and written by its own chats, while
    /// its memory is on, and by no other task.
    @Test func aProjectsPageIsItsOwnChatsAlone() throws {
        let browser = Browser(windowID: UUID()), was = browser.prefs.agentsRemember
        browser.prefs.agentsRemember = true
        var project = Projects.shared.add(name: "Private work")
        let page = project.memoryPage, file = try #require(Memory.projectFile(project.id))
        defer {
            browser.prefs.agentsRemember = was
            Projects.shared.delete(project.id)
            try? FileManager.default.removeItem(at: file)
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
        }
        #expect(Memory.write(page, text: "The secret plan", replacing: nil) == nil)
        let inside = task(project: project.id), outside = task(project: nil), other = task(project: "prj-00000000")
        func reads(_ session: String, _ name: String) -> Bool { "\(asked("agent-memory-read", ["file": name], by: session, browser))".contains("secret plan") }
        func lists(_ session: String) -> Bool { "\(asked("agent-memory-read", ["file": "sites/none.invalid"], by: session, browser))".contains(project.id) }
        func writes(_ session: String, _ text: String) -> Bool {
            _ = asked("agent-memory-write", ["file": page, "text": text], by: session, browser)
            return (try? String(contentsOf: file, encoding: .utf8))?.contains(text) == true
        }
        #expect(reads(inside.id, page) && lists(inside.id) && writes(inside.id, "From inside"))
        for session in [outside.id, other.id, Agents.script] {
            for name in [page, "memory/" + page + ".md", page.uppercased(), page + ".md"] { #expect(!reads(session, name), "\(name)") }
            #expect(!lists(session) && !writes(session, "From outside"))
        }
        // Its memory off: its chats leave the page alone too.
        project.memoryOn = false
        Projects.shared.update(project)
        #expect(!reads(inside.id, page) && !lists(inside.id) && !writes(inside.id, "Once off"))
        // Nor by `opal memory`, which an agent with a terminal reads with.
        #expect(Memory.readOutside(page, mail: true) == nil && !Memory.filesOutside(mail: true).contains { $0.contains(project.id) })
        // An ordinary page named like work in progress is anyone's.
        let plain = "projects/zz-\(UUID().uuidString.prefix(8).lowercased())"
        defer { if let url = Memory.file(plain) { try? FileManager.default.removeItem(at: url) } }
        #expect(asked("agent-memory-write", ["file": plain, "text": "Shared"], by: outside.id, browser)["error"] == nil)
    }

    /// The quiet last turn of a project's chat keeps what it learned in the
    /// project's page, where it is told to, and in no other.
    @Test func aProjectsLastTurnWritesItsOwnPage() throws {
        let browser = Browser(windowID: UUID()), was = browser.prefs.agentsRemember
        browser.prefs.agentsRemember = true
        let project = Projects.shared.add(name: "Kept work")
        let file = try #require(Memory.projectFile(project.id))
        defer {
            browser.prefs.agentsRemember = was
            Projects.shared.delete(project.id)
            try? FileManager.default.removeItem(at: file)
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
        }
        let session = task(project: project.id)
        session.remembering = true
        session.memoryOnly = true
        #expect(Agents.extractionPrompt(session).contains(project.memoryPage))
        let kept = asked("agent-memory-write", ["file": project.memoryPage, "text": "Ships on Fridays"], by: session.id, browser)
        #expect(kept["error"] == nil, "\(kept)")
        #expect(Memory.projectNotes(project.id) == ["Ships on Fridays"])
        #expect(asked("agent-memory-write", ["file": "USER", "text": "Not here"], by: session.id, browser)["error"] != nil)
    }
}
