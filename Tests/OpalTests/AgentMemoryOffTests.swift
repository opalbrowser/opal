import Foundation
import Testing
@testable import Opal

/// Settings › AI: "When memory is off, agents cannot read or update these
/// notes." Off covers what is asked for by a tool, and what Opal itself
/// puts in front of an AI.
@MainActor
@Suite(.serialized)
struct AgentMemoryOffTests {
    /// The notes written with memory as `on` says, in the test world.
    private func world(on: Bool, _ check: (Browser, String) -> Void) throws {
        let browser = Browser(windowID: UUID())
        let marker = "marker\(UUID().uuidString.prefix(8).lowercased())"
        let was = browser.prefs.agentsRemember
        let site = Memory.folder.appendingPathComponent("sites/\(marker).example.md")
        let user = try? Data(contentsOf: Memory.user)
        try FileManager.default.createDirectory(at: site.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# \(marker).example\n\n- The \(marker) note\n".utf8).write(to: site)
        try Data("# You\n\n- The \(marker) line\n".utf8).write(to: Memory.user)
        browser.prefs.agentsRemember = on
        defer {
            browser.prefs.agentsRemember = was
            try? FileManager.default.removeItem(at: site)
            if let user { try? user.write(to: Memory.user) } else { try? FileManager.default.removeItem(at: Memory.user) }
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
        }
        check(browser, marker)
    }

    private func asked(_ verb: String, _ request: [String: Any], _ browser: Browser) -> [String: Any] {
        var out: [String: Any] = [:]
        Bench().agentCommand(verb, request.merging(["session": Agents.script]) { _, b in b }, browser: browser) { out = $0 }
        return out
    }

    @Test(arguments: [true, false]) func aToolReadsNotesOnlyWithMemoryOn(on: Bool) throws {
        try world(on: on) { browser, marker in
            let read = asked("agent-memory-read", ["file": "sites/\(marker).example"], browser)
            let found = asked("agent-memory-search", ["queries": [marker]], browser)
            #expect(String(describing: read).contains("The \(marker) note") == on)
            #expect(String(describing: found["hits"] ?? "").contains(marker) == on)
            #expect((read["error"] == nil) == on && (found["error"] == nil) == on)
            // Nor the names of the pages there are.
            let missing = asked("agent-memory-read", ["file": "sites/none.example"], browser)
            #expect(String(describing: missing).contains(marker) == on)
        }
    }

    /// A routine's words, a command's, a mail's draft: Opal fills these in.
    @Test(arguments: [true, false]) func whatOpalHandsAnAIFollowsTheSwitch(on: Bool) throws {
        try world(on: on) { browser, marker in
            let routine = Routine(id: "r1", when: "every day at 9:00", prompt: "Use this: {memory}")
            #expect(Routines.shared.prompt(for: routine).contains(marker) == on)
            #expect((Memory.forAgents("USER") ?? "").contains(marker) == on)
        }
    }
}
