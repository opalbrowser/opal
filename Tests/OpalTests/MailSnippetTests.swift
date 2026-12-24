import Foundation
import Testing
@testable import Opal

// Snippets (docs/snippets.md): the list kept on this Mac, most used first.

struct MailSnippetTests {
    @MainActor @Test func keptOnThisMacMostUsedFirst() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("mail/snippets.json")
        let snippets = MailSnippets(file: file)
        let intro = snippets.add(name: "Intro", body: "Hi {first_name}, meet {{who}}.")
        let thanks = snippets.add(name: "Thanks for the call", body: "Thanks for the call, {first_name}.")
        let pricing = snippets.add(name: "Pricing", body: "Our prices: {{link}}")
        // Never used: by name.
        #expect(snippets.ordered.map(\.name) == ["Intro", "Pricing", "Thanks for the call"])
        let then = Date()
        snippets.used(thanks.id, at: then)
        snippets.used(thanks.id, at: then)
        snippets.used(pricing.id, at: then)
        snippets.used(intro.id, at: then.addingTimeInterval(60))
        // Most used first; of as many uses, the one used last.
        #expect(snippets.ordered.map(\.name) == ["Thanks for the call", "Intro", "Pricing"])
        snippets.used(intro.id, by: -1)
        #expect(snippets.snippet(intro.id)?.uses == 0)

        // Kept in the file, read back the same, with everything it says.
        let again = MailSnippets(file: file)
        #expect(again.all == snippets.all)
        #expect(again.ordered.map(\.name) == ["Thanks for the call", "Pricing", "Intro"])
        // By name whatever its case; the picker by the name's start, or a word's.
        #expect(again.named("  INTRO ")?.id == intro.id && again.named("intr") == nil)
        #expect(again.matching("th").map(\.name) == ["Thanks for the call"])
        #expect(again.matching("call").map(\.name) == ["Thanks for the call"])
        #expect(again.matching("ri").map(\.name) == ["Pricing"])
        #expect(again.matching("").count == 3)
        // Kept under a name it has already: its place taken, its uses kept.
        let redone = again.add(name: "thanks for the call", body: "Thank you, {first_name}!")
        #expect(redone.id == thanks.id && redone.uses == 2 && again.all.count == 3)
        #expect(MailSnippets(file: file).named("Thanks for the call")?.body == "Thank you, {first_name}!")
        // Renamed and changed as Settings changes it.
        var changed = try #require(again.snippet(pricing.id))
        changed.name = "Prices"
        changed.body = "Our prices, {first_name}: {{link}}"
        again.change(changed)
        #expect(MailSnippets(file: file).snippet(pricing.id)?.name == "Prices")
        // A file that doesn't read is set aside, not written over.
        try Data("not json".utf8).write(to: file)
        #expect(MailSnippets(file: file).all.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).contains { $0.hasPrefix("snippets.unreadable-") })
    }

    // MARK: - helpers

    static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snippets-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
