import AppKit
import Foundation
import JavaScriptCore
import Testing
import WebKit
@testable import Opal

// Reading mode's scripts are Swift strings until WebKit runs them, where a
// backslash lost in the escaping or a stray brace fails silently: ⌥⌘R would
// just say there is no article. Each one has to parse.
struct ReaderTests {
    static func parses(_ source: String) -> String? {
        let context = JSGlobalContextCreate(nil)
        defer { JSGlobalContextRelease(context) }
        let script = JSStringCreateWithUTF8CString(source)
        defer { JSStringRelease(script) }
        var exception: JSValueRef?
        guard !JSCheckScriptSyntax(context, script, nil, 1, &exception) else { return nil }
        guard let exception, let text = JSValueToStringCopy(context, exception, nil) else { return "unknown" }
        defer { JSStringRelease(text) }
        return JSStringCopyCFString(nil, text) as String
    }

    @Test func enterParses() { #expect(Self.parses(Reader.enter) == nil) }
    @Test func asyncArticleScriptsParse() {
        for script in [Reader.readableWhenReady, Reader.enterWhenReady] {
            #expect(Self.parses("(async function () {" + script + "})") == nil)
        }
    }
    @Test func leaveParses() { #expect(Self.parses(Reader.leave) == nil) }
    @Test func showingParses() { #expect(Self.parses(Reader.showing) == nil) }
    @Test func readableParses() { #expect(Self.parses(Reader.readable) == nil) }
    @Test func themeParses() {
        var prefs = ReaderPrefs()
        prefs.change { $0.colors = ReaderColors("123456", "abcdef") }
        #expect(Self.parses(Reader.configure(prefs)) == nil)
        for id in ReaderThemeID.allCases {
            prefs.theme = id
            #expect(Self.parses(Reader.configure(prefs)) == nil)
        }
    }
    @Test func unreadableCustomInkGetsContrastingFallback() {
        for level in stride(from: 0, through: 255, by: 5) {
            let hex = String(format: "%02x%02x%02x", level, level, level)
            let colors = ReaderColors(hex, hex)
            #expect(ReaderColors.contrast(colors.background, colors.text) >= 4.5)
        }
    }
    // MARK: what the column holds
    //
    // Pages where Opal's own finder (best()) showed more or less than the
    // article: the smallest element holding four fifths of the prose stops
    // above an article whose comments or sidebar carry as much prose as it
    // does, and goes down into the first part of one an ad break splits.

    /// A paragraph of an article, a comment or a sidebar, `mark` its own.
    static func paragraphs(_ mark: String, _ count: Int) -> String {
        (1...count).map { n in
            "<p>\(mark) \(n): the water came down from the hills in spring, as it had for a hundred years, and the town below it learned, "
                + "slowly and at some cost, to build its houses on the higher ground, where the old maps had always said they belonged, "
                + "though nobody had read them in a generation.</p>"
        }.joined()
    }

    static func comments(_ count: Int) -> String {
        (1...count).map { n in
            "<div class=\"response\"><p class=\"byline\">Reader \(n)</p><p>COMMENTMARK \(n): I grew up three streets from the river, "
                + "and my grandmother, who kept the bakery, always said the water would come back one day, which it did, "
                + "in the spring the year my brother was born, and we carried the flour upstairs in sacks.</p></div>"
        }.joined()
    }

    /// Reader.enter in Opal's world over `body`, as ⌥⌘R runs it, and the
    /// reader's column read back; nil when it found nothing to read.
    @MainActor
    static func column(_ body: String) async throws -> String? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: configuration)
        defer { web.stopLoading() }
        web.loadHTMLString("<!doctype html><html><head><meta charset=utf-8><title>The river that moved | Daily Test</title></head><body>"
                           + body + "</body></html>", baseURL: URL(string: "https://news.test/2026/12/river"))
        // The fixture's own document, not the blank one before it.
        for _ in 0..<250 {
            if (try? await evaluate(web, "document.readyState === 'complete' && document.title.indexOf('river') >= 0")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard try await evaluate(web, Reader.enter) as? String == "read" else { return nil }
        return try await evaluate(web, "document.querySelector('#opal-reader .opal-column').textContent") as? String
    }

    @MainActor
    static func evaluate(_ web: WKWebView, _ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Any?, Error>) in
            web.evaluateJavaScript(script, in: nil, in: Web.world) { result in
                switch result {
                case .success(let value): done.resume(returning: value)
                case .failure(let error): done.resume(throwing: error)
                }
            }
        }
    }

    /// Comments with as much prose as the article, under names best()
    /// doesn't know: it showed both.
    @MainActor @Test func theCommentsUnderAnArticleStayOut() async throws {
        let text = try await Self.column("""
        <header><a href="/">Daily Test</a><nav><a href="/world">World</a> <a href="/science">Science</a></nav></header>
        <main>
          <article class="story"><h1>The river that moved</h1>\(Self.paragraphs("ARTICLEMARK", 5))</article>
          <section id="responses" class="community"><h2>Responses</h2>\(Self.comments(8))</section>
        </main>
        """)
        let column = try #require(text)
        #expect(column.contains("ARTICLEMARK 1"))
        #expect(column.contains("ARTICLEMARK 5"))
        #expect(!column.contains("COMMENTMARK"))
        // Titled with the article's own heading, as before Readability,
        // not the window title with the site's name after it.
        #expect(column.contains("The river that moved"))
        #expect(!column.contains("| Daily Test"))
    }

    /// A blog's sidebar of widgets beside the post, laid out the way
    /// WordPress themes are: best() stopped at the box holding both.
    @MainActor @Test func aSidebarOfProseStaysOut() async throws {
        let blurbs = (1...3).map { n in
            "<section class=\"widget widget_text\"><h2 class=\"widget-title\">From the archive \(n)</h2><div class=\"textwidget\">"
                + "<p>SIDEBARMARK \(n)a: Notes from a small town on a big river, written on Sundays since 2009 by a retired surveyor who walks the banks.</p>"
                + "<p>SIDEBARMARK \(n)b: Letters are welcome and answered in the order they arrive, which is usually the order they were sent.</p>"
                + "</div></section>"
        }.joined()
        let text = try await Self.column("""
        <div id="page" class="site"><div id="content" class="site-content">
          <div id="primary" class="content-area"><main id="main" class="site-main">
            <article class="post hentry"><header class="entry-header"><h1 class="entry-title">The river that moved</h1></header>
              <div class="entry-content">\(Self.paragraphs("ARTICLEMARK", 5))</div></article>
          </main></div>
          <div id="secondary" class="widget-area">\(blurbs)</div>
        </div></div>
        """)
        let column = try #require(text)
        #expect(column.contains("ARTICLEMARK 1"))
        #expect(column.contains("ARTICLEMARK 5"))
        #expect(!column.contains("SIDEBARMARK"))
    }

    /// A long article an ad break splits in two, the first part holding
    /// most of it: best() went down into that part and lost the ending.
    @MainActor @Test func thePartAfterAnAdBreakIsKept() async throws {
        let text = try await Self.column("""
        <nav><a href="/">Daily Test</a></nav>
        <article class="story"><h1>The river that moved</h1>
          <div class="story-part">\(Self.paragraphs("ARTICLEMARK", 10))</div>
          <div class="ad-slot" aria-label="Advertisement"></div>
          <div class="story-part">\(Self.paragraphs("ENDMARK", 2))</div>
        </article>
        """)
        let column = try #require(text)
        #expect(column.contains("ARTICLEMARK 1"))
        #expect(column.contains("ARTICLEMARK 10"))
        #expect(column.contains("ENDMARK 1"))
        #expect(column.contains("ENDMARK 2"))
    }

    @MainActor @Test func aGeneratedReaderImageKeepsItsOwnSource() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/ReaderImages")
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600), configuration: configuration)
        defer { web.stopLoading() }
        web.loadFileURL(fixture.appendingPathComponent("article.html"), allowingReadAccessTo: fixture)
        let deadline = ContinuousClock.now + .seconds(5)
        while ((try? await Self.evaluate(web, "document.images[0]?.naturalWidth > 0 && document.images[0].currentSrc.endsWith('/cover.png')")) as? Bool) != true {
            try #require(ContinuousClock.now < deadline, "the fixture must select the responsive cover")
            try await Task.sleep(for: .milliseconds(20))
        }

        let entered = try await Self.evaluate(web, Reader.enter) as? String
        try #require(entered == "read")
        let images = try await Self.evaluate(web, """
        Array.from(document.querySelectorAll('#opal-reader .opal-column img'), el => el.src.split('/').pop())
        """) as? [String]
        #expect(images == ["cover.png", "chart.png"])
        let marker = try await Self.evaluate(web, "document.querySelector('#opal-reader .opal-column img').getAttribute('data-opal-n')") as? String
        #expect(marker == "0")
        // App-level checks exercise the animated exit. This unattached view
        // pauses WebKit animations, but it can still verify the chosen images.
        let left = try await Self.evaluate(web, Reader.leave) as? String
        #expect(left == "left")
    }

    @Test func customColorsAreValidatedAndRetained() {
        let colors = ReaderColors("#1C1C1E", "E5E5E7")
        #expect(colors.background == "#1c1c1e")
        #expect(colors.text == "#e5e5e7")
        #expect(colors.dark)
        #expect(ReaderColors("red;}", "bad").background == "#ffffff")
        #expect(ReaderColors.hex("123456;}") == nil)
    }
}
