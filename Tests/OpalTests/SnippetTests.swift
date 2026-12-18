import AppKit
import Foundation
import Testing
@testable import Opal

// Snippets everywhere (docs/snippets.md): where each works, an older Opal's
// mail snippets kept as Mail's, {date} and {clipboard} filled in a page's
// box and the mail's own variables left alone there, a key of their own
// checked as Shortcuts checks keys, ⌘; in the browser, and what is pasted
// counted by digest alone.

struct SnippetTests {
    let day = Date(timeIntervalSince1970: 1_790_852_400)
    let us = Locale(identifier: "en_US")
    let utc = TimeZone(identifier: "UTC")!

    @Test func aPageGetsDateAndClipboardAndLeavesTheMailsOwn() {
        let filled = MailSnippets.fillPage("Hi {first_name}, on {date} see {clipboard} and {{link}}", date: day,
                                           clipboard: "https://fold.studio", locale: us, zone: utc)
        #expect(filled == "Hi {first_name}, on October 1, 2026 see https://fold.studio and {{link}}")
        // In a mail {clipboard} is filled too, and an empty one is a place.
        #expect(MailSnippets.fill("Link: {clipboard}", to: nil, me: "", date: day, clipboard: "x.com", locale: us, zone: utc) == "Link: x.com")
        #expect(MailSnippets.fill("Link: {clipboard}", to: nil, me: "", date: day, clipboard: "", locale: us, zone: utc) == "Link: {{clipboard}}")
    }

    @MainActor @Test func anOlderOpalsSnippetsWithMailThingsStayMailsOwn() throws {
        let folder = MailSnippetTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("snippets.json")
        // As 0.0.23 kept them: no mailOnly, no hotkey.
        let old = """
        [{"id":"a","name":"Intro","body":"Hi","to":"Anna <anna@fold.studio>","cc":"","bcc":"","subject":"","files":[],"uses":0,"made":0},
         {"id":"b","name":"Thanks","body":"Thanks!","to":"","cc":"","bcc":"","subject":"","files":[],"uses":0,"made":0}]
        """
        try Data(old.utf8).write(to: file)
        let snippets = MailSnippets(file: file)
        #expect(snippets.snippet("a")?.mailOnly == true)
        #expect(snippets.snippet("b")?.mailOnly == false)
        #expect(snippets.snippet("b")?.hotkey == "")
        // A page is offered only those that work everywhere.
        #expect(snippets.matching("", pages: true).map(\.id) == ["b"])
        #expect(snippets.matching("").count == 2)
        // Made everywhere, what only a mail takes goes.
        var intro = try #require(snippets.snippet("a"))
        intro.mailOnly = false
        snippets.change(intro)
        #expect(snippets.snippet("a")?.to == "")
        // Kept with where it works and its key.
        let made = snippets.add(name: "Sign-off", body: "Best,\nSerena", hotkey: Hotkey("s", [.control, .option]).stored)
        #expect(made.mailOnly == false)
        let again = MailSnippets(file: file)
        #expect(again.snippet(made.id)?.hotkey == Hotkey("s", [.control, .option]).stored)
        #expect(again.holding(Hotkey("s", [.control, .option]))?.id == made.id)
        #expect(again.holding(Hotkey("s", [.control, .option]), besides: made.id) == nil)
        #expect(again.freeName("Thanks") == "Thanks-2")
        #expect(SnippetOffers.command(" my link!") == "my-link")
    }

    @MainActor @Test func aSnippetsKeyNeedsAModifier() {
        let snippets = MailSnippets(file: MailSnippetTests.folder().appendingPathComponent("snippets.json"))
        if case .refused = snippets.clash(Hotkey("a", []), for: nil) {} else { Issue.record("a bare key was taken") }
        if case .refused = snippets.clash(Hotkey("a", .shift), for: nil) {} else { Issue.record("⇧A was taken") }
    }

    @MainActor @Test func commandSemicolonOpensSnippetsInTheBrowser() {
        #expect(Shortcut.byAction[.snippets]?.key == Hotkey(";", .command))
        #expect(Shortcut.context(.snippets) == .browser)
        #expect(FieldPlace.snippets.shortcut == .snippets)
        #expect(FieldPlace.named("snipp") == .snippets)
        #expect(SettingsPage.snippets.parent == nil && SettingsTab.browsing.shownPages.contains(.snippets))
    }

    @Test func onlyWordsAreCountedNeverCodesOrKeys() {
        #expect(!SnippetOffers.counts("short"))
        #expect(!SnippetOffers.counts("123 456 789 012"))
        #expect(!SnippetOffers.counts("Xk9#mQ2!vL8@pR"))
        #expect(SnippetOffers.counts("https://www.linkedin.com/in/serena"))
        #expect(SnippetOffers.counts("Thanks for reaching out, I'll get back to you"))
        // The same words however they are spaced.
        #expect(SnippetOffers.digest("  Thanks  for reaching out ") == SnippetOffers.digest("Thanks for reaching out"))
        #expect(SnippetOffers.name(for: "https://www.linkedin.com/in/serena") == "linkedin")
        #expect(SnippetOffers.name(for: "sam@2labs.test") == "email")
        #expect(SnippetOffers.name(for: "Thanks for reaching out") == "thanks-for")
    }

    @MainActor @Test func fiftyPastesInAWeekAskOnceThenNotForAMonth() {
        let folder = MailSnippetTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let offers = SnippetOffers(file: folder.appendingPathComponent("pastes.json"))
        let words = "https://www.linkedin.com/in/serena"
        #expect(offers.count(words, now: day) == nil)
        // A paste older than a week is forgotten.
        #expect(offers.count(words, now: day.addingTimeInterval(8 * 86_400)) == nil)
        // All 49 recent pastes stay below the agreed 50-paste threshold;
        // the paste from day zero must not contribute to it.
        for n in 1..<49 {
            #expect(offers.count(words, now: day.addingTimeInterval(8 * 86_400 + Double(n))) == nil)
        }
        let offered = day.addingTimeInterval(8 * 86_400 + 49)
        #expect(offers.count(words, now: offered) == 50)
        // Only digests are kept.
        let kept = (try? String(contentsOf: folder.appendingPathComponent("pastes.json"), encoding: .utf8)) ?? ""
        #expect(!kept.contains("linkedin"))
        // Put off: not again for 30 days, though pasted again.
        offers.log.quiet[SnippetOffers.digest(words)] = offered
        for n in 1...50 { #expect(offers.count(words, now: offered.addingTimeInterval(Double(n))) == nil) }
        // After the month, another full week of pastes can offer it again.
        let later = offered.addingTimeInterval(31 * 86_400)
        for n in 0..<49 { #expect(offers.count(words, now: later.addingTimeInterval(Double(n))) == nil) }
        #expect(offers.count(words, now: later.addingTimeInterval(49)) == 50)
    }

    /// Nothing pasted since: a launch forgets too, and writes it.
    @MainActor @Test func aLaunchForgetsWhatIsPastItsTime() throws {
        let folder = MailSnippetTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("pastes.json")
        func ago(_ days: Double) -> Date { day.addingTimeInterval(-days * 86_400) }
        let log = SnippetOffers.Log(pastes: ["old": [ago(40)], "both": [ago(9), ago(2)]], quiet: ["month": ago(31), "week": ago(8)])
        try JSONEncoder().encode(log).write(to: file)
        let offers = SnippetOffers(file: file, now: day)
        #expect(offers.log.pastes == ["both": [ago(2)]])
        // Put off for 30 days, as the card says nothing of a week.
        #expect(Set(offers.log.quiet.keys) == ["week"])
        #expect(try JSONDecoder().decode(SnippetOffers.Log.self, from: Data(contentsOf: file)) == offers.log)
        // Left open, with nothing pasted: the same.
        offers.forget(now: day.addingTimeInterval(6 * 86_400))
        #expect(offers.log.pastes.isEmpty)
    }

    /// A paste past its week whose file couldn't be written then goes from
    /// the disk at the next hour, not at the next launch.
    @MainActor @Test func whatCouldNotBeForgottenOnDiskIsTriedAgain() throws {
        let folder = MailSnippetTests.folder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("pastes.json")
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        func disk() throws -> SnippetOffers.Log { try JSONDecoder().decode(SnippetOffers.Log.self, from: Data(contentsOf: file)) }
        let offers = SnippetOffers(file: file, now: day)
        _ = offers.count("words pasted now and then", now: day)
        #expect(try disk().pastes.count == 1)
        let later = day.addingTimeInterval(8 * 86_400)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        offers.forget(now: later)
        #expect(try offers.log.pastes.isEmpty && disk().pastes.count == 1, "a folder that can't be written")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        offers.forget(now: later.addingTimeInterval(3600))
        #expect(try disk().pastes.isEmpty)
    }
}
