import Foundation
import Testing
@testable import Opal

/// Codex's run of words for Opal's own helpers has no tools: what a mail or
/// a page says can't make it run, read or fetch anything (PlanText).
struct PlanTextTests {
    @Test func codexRunsWithEveryToolFeatureOff() {
        let args = PlanText.codexArgs(out: "/tmp/out.txt", model: nil, effort: "low")
        #expect(args.first == "exec")
        // The prompt is read, not an argument every program could see.
        #expect(args.last == "-")
        for flag in ["--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check"] { #expect(args.contains(flag)) }
        #expect(args.contains(#"web_search="disabled""#))
        let sandbox = args.firstIndex(of: "-s").map { args[$0 + 1] }
        #expect(sandbox == "read-only")
        let off = Set(args.indices.filter { args[$0] == "--disable" }.map { args[$0 + 1] })
        for feature in ["shell_tool", "unified_exec", "code_mode_host", "browser_use", "computer_use", "apps", "plugins", "multi_agent"] {
            #expect(off.contains(feature))
        }
        #expect(!args.contains("-m"))
    }

    @Test func codexTakesTheModelAndEffortGiven() {
        let args = PlanText.codexArgs(out: "/tmp/o", model: "gpt-5.5-mini", effort: "medium")
        #expect(args.firstIndex(of: "-m").map { args[$0 + 1] } == "gpt-5.5-mini")
        #expect(args.contains("model_reasoning_effort=\"medium\""))
        #expect(args.firstIndex(of: "-o").map { args[$0 + 1] } == "/tmp/o")
    }

    /// More than a pipe holds at once (64 KB), so it is fed as it is read.
    @Test func whatAProcessReadsStaysOutOfItsArguments() async {
        let words = String(repeating: "private words ", count: 20_000)
        let ran = await Shell.timed("/bin/bash", ["-c", "echo $#; exec /usr/bin/wc -c"], env: [:], input: words)
        let said = ran.output.split(whereSeparator: \.isWhitespace).map(String.init)
        #expect(ran.code == 0 && said == ["0", String(words.utf8.count)])
    }

    @Test func aProcessThatNeverReadsEndsAsBefore() async {
        let ran = await Shell.timed("/usr/bin/true", [], env: [:], input: String(repeating: "x", count: 300_000))
        #expect(ran.code == 0 && !ran.late)
    }
}
