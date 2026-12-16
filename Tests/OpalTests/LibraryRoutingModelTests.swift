import Foundation
import Testing
@testable import Opal

// The Library's Routing as values (LibraryRoutingModel.swift): what a rule's
// row says of how it takes a link and of where it sends it, what the row
// for links no rule takes says, and when the section has nothing to list.
// And the line under the section's title, held to what the matcher does
// (LinkRoutes.best): the closest rule, not the first.
struct LibraryRoutingModelTests {
    static let work = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
    static let home = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!
    static let names = [work: "Work", home: "Personal"]

    private func rule(_ site: String, _ space: UUID = work, main: Bool? = nil) -> LinkRoute {
        LinkRoute(site: site, space: space, opensInMain: main)
    }

    // MARK: - what the line under the title promises

    /// The rules kept in an order where the first that matches and the
    /// closest that matches are not the same one: the matcher takes the
    /// closest, whichever way round they are kept, and the section says so.
    @Test func theClosestRuleWinsAndTheSectionSaysSo() throws {
        let link = try #require(URL(string: "https://docs.google.com/spreadsheets/d/1"))
        let wide = rule("google.com", Self.home)
        let host = rule("docs.google.com", Self.home)
        let path = rule("docs.google.com/spreadsheets", Self.work)
        for kept in [[wide, host, path], [path, host, wide], [host, path, wide]] {
            #expect(LinkRoutes.best(kept, for: link)?.site == "docs.google.com/spreadsheets")
        }
        // A longer host over a shorter one, and a word or a pattern over any site.
        #expect(LinkRoutes.best([wide, host], for: link)?.site == "docs.google.com")
        #expect(LinkRoutes.best([path, rule("*spreadsheets*", Self.home)], for: link)?.site == "*spreadsheets*")
        #expect(LibrarySection.routing.subtitle == "Where links open. The closest match wins.")
    }

    // MARK: - a rule's row

    @Test func aRowSaysHowItsRuleTakesALink() {
        let site = LibraryRoutingModel.line(rule("linear.app"))
        #expect(site.how == .site)
        #expect(site.how.said == "is on")
        #expect(site.what == "linear.app")

        let path = LibraryRoutingModel.line(rule("docs.google.com/spreadsheets"))
        #expect(path.how == .under)
        #expect(path.how.said == "is under")
        #expect(path.what == "docs.google.com/spreadsheets")

        // A word typed is kept as *word*: the row says the word.
        let word = LibraryRoutingModel.line(rule("*megatron*"))
        #expect(word.how == .contains)
        #expect(word.how.said == "contains")
        #expect(word.what == "megatron")

        // Any other pattern is said whole, stars and all.
        for glob in ["arxiv.org/abs/*", "*.example.com", "*a*b*", "*?utm_source=*mail"] {
            let line = LibraryRoutingModel.line(rule(glob))
            #expect(line.how == .matches, "\(glob)")
            #expect(line.how.said == "matches")
            #expect(line.what == glob)
        }
    }

    @Test func aRowIsItsRuleInTheStore() {
        let kept = [rule("b.test", Self.home, main: true), rule("a.test"), rule("*word*")]
        let lines = LibraryRoutingModel.lines(kept)
        // The order they are kept in, as Settings lists them: there is no
        // order to how they match.
        #expect(lines.map(\.id) == ["b.test", "a.test", "*word*"])
        #expect(lines.map(\.space) == [Self.home, Self.work, Self.work])
        #expect(lines.map(\.main) == [true, false, false])
    }

    // MARK: - where it sends a link

    @Test func aRowNamesTheSpaceItsLinksOpenIn() {
        #expect(LibraryRoutingModel.destination(Self.work, names: Self.names) == .init(title: "Work", kind: .space))
        #expect(LibraryRoutingModel.destination(LinkRoutes.recentSpaceID, names: Self.names)
                == .init(title: "Recent space", kind: .recent))
        // A space deleted since takes its rules with it (LinkRoutes.forget);
        // one left behind says so and is drawn faint.
        #expect(LibraryRoutingModel.destination(UUID(), names: Self.names) == .init(title: "Deleted space", kind: .gone))
    }

    @Test func linksNoRuleTakesOpenWhereTheDefaultSays() {
        #expect(LibraryRoutingModel.fallback(nil, names: Self.names) == .init(title: "Current space", kind: .current))
        #expect(LibraryRoutingModel.fallback(LinkRoutes.recentSpaceID, names: Self.names)
                == .init(title: "Recent space", kind: .recent))
        #expect(LibraryRoutingModel.fallback(Self.home, names: Self.names) == .init(title: "Personal", kind: .space))
        #expect(LibraryRoutingModel.fallback(UUID(), names: Self.names).kind == .gone)
    }

    @Test func aRowReadsAsOneSentence() {
        let line = LibraryRoutingModel.line(rule("*megatron*"))
        #expect(LibraryRoutingModel.sentence(line, destination: "Work") == "When the link contains megatron, open it in Work")
    }

    // MARK: - nothing to list

    @Test func theSectionIsEmptyOnlyWithNoRuleAndNoDefault() {
        #expect(LibraryRoutingModel.barren(routes: [], fallback: nil))
        #expect(!LibraryRoutingModel.barren(routes: [rule("a.test")], fallback: nil))
        // A default space is a choice made: it is listed, with no rule above it.
        #expect(!LibraryRoutingModel.barren(routes: [], fallback: Self.home))
        let words = LibraryRoutingModel.empty
        #expect(words.title == "No rules yet")
        #expect(words.detail == "Links open in the space you are in.")
        #expect(words.action == "Add rule")
    }

    // MARK: - a space by name, for the bench

    @Test func aSpaceIsFoundByItsName() {
        let spaces = [(id: Self.work, name: "Work"), (id: Self.home, name: "Personal")]
        #expect(LibraryRoutingModel.space(named: "work", in: spaces) == Self.work)
        #expect(LibraryRoutingModel.space(named: " Personal ", in: spaces) == Self.home)
        #expect(LibraryRoutingModel.space(named: "recent", in: spaces) == LinkRoutes.recentSpaceID)
        #expect(LibraryRoutingModel.space(named: Self.home.uuidString, in: spaces) == Self.home)
        #expect(LibraryRoutingModel.space(named: "nowhere", in: spaces) == nil)
    }
}
