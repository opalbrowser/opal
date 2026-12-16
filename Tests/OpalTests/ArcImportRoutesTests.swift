import Foundation
import Testing
@testable import Opal

// D1: Arc's Air Traffic Control rules as link rules. The file's shape is
// Cra's made-up profile's (Tests/Fixtures/Arc/StorableLinkRouting.json)
// and its reader's (Sources/Cra/Services/Import/Importers.swift lines
// 424-451); see ArcImportFixture. Nothing here was read from a real Arc.
struct ArcImportRoutesTests {
    typealias Fixture = ArcImportFixture

    /// Cra's own fixture, word for word: its three rules read as it reads
    /// them (ImporterFixtureTests: contains to the space used last,
    /// contains to Little Arc, "matches" to a space by id).
    @Test func crasFixtureReadsAsCraReadsIt() throws {
        let text = #"{"rules": [{"id": "rule-meet", "sourceComponents": [{"id": "src-meet", "componentType": {"urlMatch": {"_0": {"contains": {}}, "_1": "meet.google.com"}}}], "destination": {"space": {"_0": {"mostRecent": {}}}}}, {"id": "rule-work", "sourceComponents": [{"id": "src-work", "componentType": {"urlMatch": {"_0": {"contains": {}}, "_1": "work.example.com"}}}], "destination": {"littleArc": {"_0": {"space": {"_0": "work"}}}}}, {"id": "rule-standup", "sourceComponents": [{"id": "src-standup", "componentType": {"urlMatch": {"_0": {"matches": {}}, "_1": "example.com/standup"}}}], "destination": {"space": {"_0": {"space": {"_0": "home"}}}}}], "defaultDestination": {"littleArc": {"_0": {"mostRecent": {}}}}, "version": 1}"#
        let rules = try #require(ArcLinkRules.read(Data(text.utf8)))
        #expect(rules == [
            .init(match: .contains, text: "meet.google.com", destination: .recent),
            .init(match: .contains, text: "work.example.com", destination: .littleArc),
            .init(match: .equals, text: "example.com/standup", destination: .space("home")),
        ])
    }

    @Test func aFileThatIsNotArcsIsNotRead() {
        #expect(ArcLinkRules.read(Data("[]".utf8)) == nil)
        #expect(ArcLinkRules.read(Data("{\"items\": []}".utf8)) == nil)
        #expect(ArcLinkRules.read(Data("not json".utf8)) == nil)
        #expect(ArcLinkRules.read(Data("{\"rules\": []}".utf8)) == [])
    }

    /// The fixture's three rules: two come, each to the space Arc's came
    /// to, and the one that opens Little Arc is listed with why.
    @Test func rulesComeToTheSpacesTheImportMade() throws {
        let tag = "r1"
        let alpha = UUID(), beta = UUID()
        let rules = try #require(ArcLinkRules.read(Fixture.routing(tag: tag)))
        let plan = ArcLinkRules.plan(rules, spaces: [Fixture.alpha(tag).lowercased(): alpha, Fixture.beta(tag).lowercased(): beta], existing: [])
        #expect(plan.routes == [
            LinkRoute(site: "*meet.r1.test*", space: alpha, opensInMain: true),
            LinkRoute(site: "r1.test/standup", space: LinkRoutes.recentSpaceID, opensInMain: true),
        ])
        #expect(plan.present.isEmpty)
        #expect(plan.refused == [.init(text: "peek.r1.test", reason: "It opens Little Arc, and a rule here names a space")])
        // "Is equal to" is wider here, and the report says so.
        #expect(plan.notes.count == 1)
        #expect(plan.notes.first?.contains("r1.test/standup") == true)
        // The rules as LinkRoutes matches them.
        let meet = try #require(LinkRoutes.best(plan.routes, for: URL(string: "https://meet.r1.test/abc-defg?authuser=1")!))
        #expect(meet.space == alpha)
        #expect(LinkRoutes.best(plan.routes, for: URL(string: "https://www.r1.test/standup")!)?.space == LinkRoutes.recentSpaceID)
        #expect(LinkRoutes.best(plan.routes, for: URL(string: "https://r1.test/other")!) == nil)
        #expect(LinkRoutes.best(plan.routes, for: URL(string: "https://peek.r1.test/")!) == nil)
    }

    /// Bringing the same file again adds nothing: every site has its rule.
    @Test func bringingAgainAddsNoRule() throws {
        let tag = "r2"
        let spaces = [Fixture.alpha(tag).lowercased(): UUID()]
        let rules = try #require(ArcLinkRules.read(Fixture.routing(tag: tag)))
        let first = ArcLinkRules.plan(rules, spaces: spaces, existing: [])
        let again = ArcLinkRules.plan(rules, spaces: spaces, existing: Set(first.routes.map(\.site)))
        #expect(again.routes.isEmpty)
        #expect(again.present == first.routes.map(\.site))
        #expect(again.refused == first.refused)
    }

    /// A rule of your own for the same site is never replaced.
    @Test func aRuleAlreadyHereIsLeftAsItIs() throws {
        let rules = try #require(ArcLinkRules.read(Fixture.rulesFile([
            Fixture.rule("a", "matches", "docs.example.com", to: Fixture.toRecent),
        ])))
        let plan = ArcLinkRules.plan(rules, spaces: [:], existing: ["docs.example.com"])
        #expect(plan.routes.isEmpty)
        #expect(plan.present == ["docs.example.com"])
    }

    /// What Opal's matcher cannot say is not brought, each with its reason;
    /// no text is ever made a pattern of more than itself between stars.
    @Test func whatCannotBeSaidIsRefusedWithWhy() throws {
        let home = UUID()
        func plan(_ rules: [[String: Any]]) throws -> ArcLinkRules.Plan {
            let read = try #require(ArcLinkRules.read(Fixture.rulesFile(rules)))
            return ArcLinkRules.plan(read, spaces: ["home": home], existing: [])
        }
        // A star in the text would be a wildcard here, which it was not there.
        var out = try plan([Fixture.rule("a", "contains", "exa*mple.com", to: Fixture.toRecent)])
        #expect(out.routes.isEmpty)
        #expect(out.refused.first?.reason == "Its text has a *, which is a wildcard in Opal")
        // A regular expression's text is refused, never run.
        out = try plan([Fixture.rule("a", "contains", "^https://(a|b)\\.example\\.com/.*$", to: Fixture.toRecent)])
        #expect(out.routes.isEmpty)
        #expect(out.refused.count == 1)
        // A way of matching Opal does not know, by the name Arc wrote.
        out = try plan([Fixture.rule("a", "regex", "example\\.com", to: Fixture.toRecent)])
        #expect(out.refused.first?.reason == "Arc matches it by “regex”, which Opal has no rule for")
        // A space that did not come.
        out = try plan([Fixture.rule("a", "contains", "example.com", to: Fixture.toSpace("elsewhere"))])
        #expect(out.refused.first?.reason == "Its space was not brought from Arc")
        // A destination Opal does not know.
        out = try plan([Fixture.rule("a", "contains", "example.com", to: ["window": ["_0": "new"]])])
        #expect(out.refused.first?.reason == "It opens somewhere Opal does not know")
        // No text, a space in it, a look past the #.
        out = try plan([Fixture.rule("a", "contains", "", to: Fixture.toRecent),
                        Fixture.rule("b", "contains", "two words", to: Fixture.toRecent),
                        Fixture.rule("c", "contains", "example.com/#inbox", to: Fixture.toRecent)])
        #expect(out.routes.isEmpty)
        #expect(out.refused.count == 3)
        // Two conditions in one rule.
        var two = Fixture.rule("a", "contains", "example.com", to: Fixture.toRecent)
        two["sourceComponents"] = (two["sourceComponents"] as! [[String: Any]]) + (two["sourceComponents"] as! [[String: Any]])
        out = try plan([two])
        #expect(out.refused.first?.reason == "It has 2 conditions, and a rule here has one")
        // Space ids are matched whatever their case.
        out = try plan([Fixture.rule("a", "contains", "example.com", to: Fixture.toSpace("HOME"))])
        #expect(out.routes == [LinkRoute(site: "*example.com*", space: home, opensInMain: true)])
    }

    /// Arc took the first rule that matched: one an earlier "Contains"
    /// always beat never ran there, and is not brought to run here.
    @Test func aRuleAnEarlierOneAlwaysBeatIsNotBrought() throws {
        let home = UUID()
        let rules = try #require(ArcLinkRules.read(Fixture.rulesFile([
            Fixture.rule("a", "contains", "example.com", to: Fixture.toRecent),
            Fixture.rule("b", "contains", "docs.example.com", to: Fixture.toSpace("home")),
            Fixture.rule("c", "matches", "example.com/standup", to: Fixture.toSpace("home")),
            Fixture.rule("d", "contains", "other.test", to: Fixture.toSpace("home")),
        ])))
        let plan = ArcLinkRules.plan(rules, spaces: ["home": home], existing: [])
        #expect(plan.routes.map(\.site) == ["*example.com*", "*other.test*"])
        #expect(plan.refused.map(\.text) == ["docs.example.com", "example.com/standup"])
        #expect(plan.refused.allSatisfy { $0.reason == "The earlier Arc rule “example.com” took its links first" })
    }

    /// How Arc reads a rule's text: no case, scheme or www; "Is equal to"
    /// without what follows the path.
    @Test func aRulesTextIsReadAsArcReadsIt() {
        #expect(ArcLinkRules.normalized("  HTTPS://WWW.Example.com/Path ") == "example.com/path")
        #expect(ArcLinkRules.page("example.com/standup/?x=1#y") == "example.com/standup")
        #expect(ArcLinkRules.said(.init(match: .equals, text: "https://www.Example.com/a/", destination: .recent)) == .site("example.com/a", wider: true))
        #expect(ArcLinkRules.said(.init(match: .contains, text: "Figma.com/file", destination: .recent)) == .site("*figma.com/file*", wider: false))
        // A single word is a pattern either way in Opal: said as one.
        #expect(ArcLinkRules.said(.init(match: .contains, text: "zoom", destination: .recent)) == .site("*zoom*", wider: false))
    }
}
