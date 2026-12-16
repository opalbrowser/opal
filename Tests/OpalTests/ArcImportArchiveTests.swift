import Foundation
import Testing
@testable import Opal

// D2: Arc's archive into the Library's Archive. The file's shape is Cra's
// made-up profile's (Tests/Fixtures/Arc/StorableArchiveItems.json) and its
// reader's (Sources/Cra/Services/Import/Importers.swift lines 359-385);
// see ArcImportFixture. Nothing here was read from a real Arc.
struct ArcImportArchiveTests {
    typealias Fixture = ArcImportFixture
    static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// One entry of Cra's own fixture, word for word.
    @Test func crasFixtureReadsAsCraReadsIt() throws {
        let text = #"{"items": [{"sidebarItem": {"id": "a2", "title": null, "childrenIds": [], "createdAt": 800000000.0, "data": {"tab": {"savedURL": "https://example.com/old/2", "savedTitle": "Old two"}}}, "reason": "manual", "archivedAt": 799999940.0, "source": {"space": {"_0": "work"}}}]}"#
        let items = try #require(ArcArchive.read(Data(text.utf8)))
        #expect(items == [.init(id: "a2", address: "https://example.com/old/2", title: "Old two",
                                at: Date(timeIntervalSinceReferenceDate: 799_999_940), auto: false, space: "work")])
    }

    @Test func aFileThatIsNotArcsIsNotRead() {
        #expect(ArcArchive.read(Data("[]".utf8)) == nil)
        #expect(ArcArchive.read(Data("{\"rules\": []}".utf8)) == nil)
        #expect(ArcArchive.read(Data("{\"items\": []}".utf8)) == [])
    }

    /// A name given in Arc is the title; an entry that is no tab, or a
    /// stray id in the list, is left out; a reason not said is "auto".
    @Test func entriesAreReadForgivingly() throws {
        var named = Fixture.archived("n1", "https://example.com/a", title: "Saved", at: Self.now, reason: "auto", space: nil)
        var item = named["sidebarItem"] as! [String: Any]
        item["title"] = "My name"
        named["sidebarItem"] = item
        var unsaid = Fixture.archived("n2", "https://example.com/b", title: "B", at: Self.now, space: "home")
        unsaid["reason"] = nil
        let folder: [String: Any] = ["sidebarItem": ["id": "f1", "title": "Folder", "data": ["list": [String: Any]()]], "archivedAt": 1.0]
        let data = try JSONSerialization.data(withJSONObject: ["items": ["n1", named, unsaid, folder] as [Any]])
        let items = try #require(ArcArchive.read(data))
        #expect(items.map(\.id) == ["n1", "n2"])
        #expect(items[0].title == "My name")
        #expect(items[0].space == nil)
        #expect(items[1].auto)
    }

    /// The fixture's dozen: eight come, with the time they left Arc, their
    /// title, address, space and reason; three are older than the Archive
    /// keeps and one is no web page, each counted under its reason.
    @Test func theArchiveTakesWhatItsOwnRulesKeep() throws {
        let tag = "a1"
        let alpha = UUID(), beta = UUID()
        let items = try #require(ArcArchive.read(Fixture.archive(tag: tag, now: Self.now)))
        #expect(items.count == 12)
        let plan = ArcArchive.plan(items, spaces: [Fixture.alpha(tag).lowercased(): (alpha, "Alpha"), Fixture.beta(tag).lowercased(): (beta, "Beta")],
                                   have: [], brought: [], now: Self.now)
        #expect(plan.found == 12)
        #expect(plan.present == 0)
        #expect(plan.entries.count == 8)
        #expect(plan.skipped == [.init(what: nil, reason: "Not a web page", count: 1), .init(what: nil, reason: "Older than 30 days", count: 3)])
        // Newest first, each as it was in Arc.
        let first = try #require(plan.entries.first)
        #expect(first.url.absoluteString == "https://a1-old.test/recent/1")
        #expect(first.title == "Recent 1")
        #expect(first.at == Self.now.addingTimeInterval(-86_400))
        #expect(first.reason == .auto)
        #expect(first.space == alpha)
        #expect(first.spaceName == "Alpha")
        #expect(first.batch == nil)
        let third = plan.entries[2]
        #expect(third.reason == .closed)
        #expect(plan.entries[1].space == beta)
        #expect(plan.entries.map(\.at) == plan.entries.map(\.at).sorted(by: >))
        // And the Archive itself keeps every one of them.
        #expect(TabArchive.pruned(plan.entries, now: Self.now).count == 8)
    }

    /// One of Arc's tabs comes once: by the id made of Arc's own while it
    /// is in the Archive, and by Arc's id remembered once it has left.
    @Test func bringingAgainAddsNothing() throws {
        let tag = "a2"
        let items = try #require(ArcArchive.read(Fixture.archive(tag: tag, now: Self.now)))
        let first = ArcArchive.plan(items, spaces: [:], have: [], brought: [], now: Self.now)
        let again = ArcArchive.plan(items, spaces: [:], have: Set(first.entries.map(\.id)), brought: [], now: Self.now)
        #expect(again.entries.isEmpty)
        #expect(again.present == 8)
        // Opened again or forgotten here since: still not brought twice.
        let later = ArcArchive.plan(items, spaces: [:], have: [], brought: Set(first.arc.values), now: Self.now)
        #expect(later.entries.isEmpty)
        #expect(later.present == 8)
        // The same id every time, and never one item's for another.
        #expect(ArcArchive.entryID("x") == ArcArchive.entryID("x"))
        #expect(ArcArchive.entryID("x") != ArcArchive.entryID("y"))
        // The same tab twice in the file is one tab.
        let twice = ArcArchive.plan(items + items, spaces: [:], have: [], brought: [], now: Self.now)
        #expect(twice.found == 12)
        #expect(twice.entries.count == 8)
    }

    /// What the Archive never keeps is not brought: an address with a
    /// name or password in it, one with no time, one that is no page.
    @Test func whatTheArchiveNeverKeepsIsCounted() {
        let items: [ArcArchive.Item] = [
            .init(id: "1", address: "https://user:secret@example.com/", title: "", at: Self.now, auto: true, space: nil),
            .init(id: "2", address: "https://example.com/undated", title: "", at: nil, auto: true, space: nil),
            .init(id: "3", address: "file:///Users/someone/notes.html", title: "", at: Self.now, auto: true, space: nil),
            .init(id: "4", address: "arc://settings", title: "", at: Self.now, auto: true, space: nil),
            .init(id: "5", address: "https://example.com/kept", title: "Kept", at: Self.now, auto: false, space: "gone"),
        ]
        let plan = ArcArchive.plan(items, spaces: [:], names: ["gone": "Old Space"], have: [], brought: [], now: Self.now)
        #expect(plan.entries.map(\.url.absoluteString) == ["https://example.com/kept"])
        // Its space did not come: no space here, Arc's name for it kept.
        #expect(plan.entries.first?.space == nil)
        #expect(plan.entries.first?.spaceName == "Old Space")
        #expect(plan.skipped == [
            .init(what: nil, reason: "Not a web page", count: 2),
            .init(what: nil, reason: "A name or password in its address", count: 1),
            .init(what: nil, reason: "Arc does not say when it was archived", count: 1),
        ])
    }

    /// Arc's own names for its spaces, from its sidebar file.
    @Test func arcsSpaceNamesAreReadFromItsSidebar() {
        let names = ArcArchive.spaceNames(in: Fixture.sidebar(tag: "a3"))
        #expect(names == ["a3-alpha": "Alpha a3", "a3-beta": "Beta a3"])
    }
}
