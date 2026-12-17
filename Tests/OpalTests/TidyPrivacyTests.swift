import Foundation
import Testing
import WebKit
@testable import Opal

@Suite(.serialized, .alone(.tidy))
struct TidyPrivacyTests {
    private func fields(_ url: String, title: String = "Night trains", level: TidyPrivacy, details: [String: Any]? = nil) -> [String: Any] {
        let line = TidyMetadata.line(title: title, url: URL(string: url), level: level, details: details.flatMap { TidyPageDetails($0) })
        return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
    }

    private let said: [String: Any] = ["description": "Sleeper routes", "headings": ["Routes", "Cabins", "Booking", "Fourth"]]

    @Test func eachLevelSendsOnlyItsOwnFields() {
        let url = "https://rail.example/guides/night-trains?user=someone#prices"
        #expect(Set(fields(url, level: .sites, details: said).keys) == ["title", "host"])
        #expect(Set(fields(url, level: .addresses, details: said).keys) == ["title", "host", "path"])
        let whole = fields(url, level: .details, details: said)
        #expect(Set(whole.keys) == ["title", "host", "path", "description", "headings"])
        #expect(whole["path"] as? String == "/guides/night-trains")
        #expect(whole["headings"] as? [String] == ["Routes", "Cabins", "Booking"])
        // The card in Settings names the same fields, one for one.
        #expect(TidyPrivacy.allCases.map(\.fields.count) == [2, 3, 5])
    }

    @Test func aPathThatLooksLikeItHoldsACodeStaysOut() {
        for path in ["/reset/abc", "/invite/Xy12", "/account/verify", "/u/someone@example.com", "/d/1AbCdEfGhIjKlMnOp2QrSt/edit", "/o/123456789012",
                     "/f/3F2504E0-4F89-11D3-9A0C-0305E82C3301", "/a%2Fb", "/a%25b", "/x;jsessionid=1", "/k/aBcDeFgHiJkLmNoPqRsTu", ""] {
            #expect(fields("https://site.example\(path)", level: .details)["path"] == nil, "\(path)")
        }
        for path in ["/wiki/2026_Winter_Olympics", "/guides/night-trains", "/r/swift/comments/1abc2d/title", "/a/b%20c"] {
            #expect(fields("https://site.example\(path)", level: .addresses)["path"] != nil, "\(path)")
        }
        #expect(fields("https://me:secret@site.example/guides", level: .details, details: said)["path"] == nil)
        #expect(fields("https://me:secret@site.example/guides", level: .details, details: said)["description"] == nil)
        #expect(fields("file:///Users/someone/taxes.html", level: .details, details: said).keys.sorted() == ["host", "title"])
    }

    @Test func pageWordsAreCleanedAsTitlesAre() {
        let url = "https://site.example/orders?code=SECRET99"
        let sent = fields(url, level: .details, details: ["description": "Your code is secret99", "headings": ["See https://x.example/a?b=c now", String(repeating: "a", count: 190)]])
        #expect(sent["description"] == nil)
        #expect(sent["headings"] as? [String] == ["See [link] now", String(repeating: "a", count: 100)])
        #expect(TidyPageDetails(["description": "", "headings": [3, ""]] as [String: Any]) == nil)
        #expect(TidyPageDetails("words") == nil)
    }

    @Test func anUnknownLevelIsTheLeastAndTheChoiceStaysOnThisMac() {
        #expect(TidyPrivacy.read(nil) == .sites)
        #expect(TidyPrivacy.read(9) == .sites)
        #expect(TidyPrivacy.read("details") == .sites)
        #expect(TidyPrivacy.read(2) == .details)
        #expect(!SyncShapes.syncs(TidyPrivacy.key))
    }

    @Test func theCardNamesWhoIsAskedInOrder() {
        #expect(TidyPrivacy.destinations(agents: ["claude", "codex"], apple: true)
            == "Claude first. If its answer can’t be used, the same goes to Codex, then to Apple Intelligence, which stays on this Mac.")
        #expect(TidyPrivacy.destinations(agents: ["codex"], apple: true)
            == "Codex first. If its answer can’t be used, the same goes to Apple Intelligence, which stays on this Mac.")
        #expect(TidyPrivacy.destinations(agents: ["codex", "claude"], apple: false) == "Codex first. If its answer can’t be used, the same goes to Claude.")
        #expect(TidyPrivacy.destinations(agents: ["claude"], apple: false) == "Claude.")
        #expect(TidyPrivacy.destinations(agents: [], apple: true) == "Apple Intelligence, which stays on this Mac.")
    }

    /// Merging topics, and a Mac's model that couldn't take the whole of it,
    /// are told titles and sites alone.
    @MainActor @Test func detailsStayOutOfExamplesAndTheShorterAsk() async {
        let lines = (1...61).map { "tab \($0) DETAIL" }, brief = (1...61).map { "tab \($0)" }
        var merges: [String] = [], locals: [String] = []
        _ = await TidyTabs.groups(lines, brief: brief, writer: { prompt in
            if prompt.hasPrefix("Merge") { merges.append(prompt) }
            return (#"{"groups":[]}"#, "claude")
        }, localModel: { _ in nil })
        #expect(!merges.isEmpty && merges.allSatisfy { !$0.contains("DETAIL") && $0.contains("tab 61") })
        _ = await TidyTabs.groups(Array(lines.prefix(5)), brief: Array(brief.prefix(5)), writer: { _ in ("", nil) }, localModel: { locals.append($0); return nil })
        #expect(locals.count == 2 && locals[0].contains("DETAIL") && !locals[1].contains("DETAIL"))
    }

    /// A sleeping tab has no page, and reading must not make one.
    @MainActor @Test func aTabWithNoPageIsNotWoken() async throws {
        let tab = Tab()
        tab.restore(url: try #require(URL(string: "https://rail.example/guides")), title: "Guides")
        #expect(await TidyPageDetails.read([tab]).isEmpty)
        #expect(tab.builtPage == nil)
    }

    /// The script itself, on a page: the first headings a person can see, and
    /// nothing hidden, in a form, in a box being written in, or in a frame.
    @MainActor @Test func onlyWhatAPersonCanSeeIsReadFromThePage() async throws {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        web.loadHTMLString("""
        <meta name="description" content="  Sleeper   routes  ">
        <h1 style="display:none">Hidden</h1><h2 style="opacity:0">Clear</h2><div aria-hidden="true"><h2>Aside</h2></div>
        <form><h2>Card number</h2></form><div contenteditable><h2>Draft</h2></div><iframe srcdoc="<h1>Frame</h1>"></iframe>
        <h1>Routes <script>1</script></h1><p>Body text</p><h2>Cabins</h2><h2>Cabins</h2><h2>Booking</h2><h2>Fourth</h2>
        """, baseURL: nil)
        while web.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let answer = try await web.callAsyncJavaScript(TidyPageDetails.script, arguments: [:], in: nil, contentWorld: .world(name: "opal-tidy"))
        let read = try #require(TidyPageDetails(answer))
        #expect(read.description == "Sleeper routes")
        #expect(read.headings == ["Routes", "Cabins", "Booking"])
    }
}
