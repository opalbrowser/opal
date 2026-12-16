import Testing
@testable import Opal

/// `open` that came to nothing says what Opal said: a refused or unheard
/// call read as "could not open <url>", and agents gave up on the site.
struct McpOpenSaysWhyTests {
    @Test func whatOpalSaidIsKept() {
        let url = "https://example.com/"
        #expect(Mcp.notOpened(url, said: nil) == "could not open https://example.com/")
        #expect(Mcp.notOpened(url, said: "") == "could not open https://example.com/")
        #expect(Mcp.notOpened(url, said: BenchCaller.refusal)
            == "could not open https://example.com/: Only Opal's own opal command and opal mcp can use Opal's socket.")
        #expect(Mcp.notOpened(url, said: "Opal isn't running.") == "could not open https://example.com/: Opal isn't running.")
        // Already said in the same words: not twice.
        #expect(Mcp.notOpened(url, said: "could not open that space's store") == "could not open that space's store")
    }

    @Test func onlyAnOpenThatReachedOpalIsTriedAgain() {
        for unreached in [BenchCaller.refusal, "Opal isn't running.", "This task's permission expired.",
                          "This task's permission expired. Start a new task.", ContextConsent.unavailable,
                          "Opal is open, but agents are off: turn on Opal › Settings › Developers › “Let agents use Opal”.",
                          "Agents are off in Opal: run `opal setup command`, or turn on Opal › Settings › Developers › “Let agents use Opal”."] {
            #expect(Mcp.unreached(unreached), "\(unreached)")
        }
        for reached in ["open needs a url", "no tab “abc”, see tabs", "a leftover tab went away"] {
            #expect(!Mcp.unreached(reached), "\(reached)")
        }
    }
}
