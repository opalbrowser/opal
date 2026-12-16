import Foundation
import Testing
@testable import Opal

// What a space's card lists (LibrarySpacesModel.swift), apart from any
// window: a row of tabs, live or as its file has it, as the lines of the
// card, its pins and kept tabs over the line and today's under it, a folder
// one line over its own; how wide the cards stand; which drop moves a tab.
struct LibrarySpacesModelTests {
    private typealias Folder = LibrarySpaceItem.Folder

    private func item(_ title: String, pinned: Bool = false, kept: Bool = false, in folders: [String] = []) -> LibrarySpaceItem {
        LibrarySpaceItem(id: "tab-" + title, title: title, url: URL(string: "https://spaces.test/\(title.lowercased())")!,
                         pinned: pinned, kept: kept, folders: folders.map { Folder(id: "folder-" + $0, name: $0) })
    }

    /// A line as the tests say it: "  Title" a tab, two spaces a step in;
    /// "[Name]" a folder.
    private func said(_ rows: [LibrarySpaceRow]) -> [String] {
        rows.map { String(repeating: "  ", count: $0.depth) + ($0.kind == .folder ? "[\($0.title)]" : $0.title) }
    }

    // MARK: - the lines

    @Test func aCardListsItsPinsAndKeptOverTheLineAndTodaysUnderIt() {
        let lists = LibrarySpacesModel.lists([
            item("Mail", pinned: true), item("Linear", kept: true), item("Calendar", kept: true),
            item("GRDB"), item("Sparkle"),
        ])
        #expect(said(lists.pinned) == ["Mail", "Linear", "Calendar"])
        #expect(said(lists.tabs) == ["GRDB", "Sparkle"])
        #expect(lists.count == 5)
        #expect(!lists.isEmpty)
        #expect(lists.pinned.map(\.id) == ["tab-Mail", "tab-Linear", "tab-Calendar"], "a tab's line goes by the tab's id")
        #expect(lists.pinned[0].url == URL(string: "https://spaces.test/mail"))
    }

    @Test func aRowOutOfOrderIsStillPinsThenKeptThenTodays() {
        // A file written by hand, or by a build with another order.
        let lists = LibrarySpacesModel.lists([item("Today"), item("Kept", kept: true), item("Pin", pinned: true)])
        #expect(said(lists.pinned) == ["Pin", "Kept"])
        #expect(said(lists.tabs) == ["Today"])
    }

    @Test func aFolderIsOneLineOverItsTabsAndAFolderInItAStepIn() {
        let lists = LibrarySpacesModel.lists([
            item("Ramen", kept: true, in: ["Trip", "Food"]), item("Sushi", kept: true, in: ["Trip", "Food"]),
            item("Flights", kept: true, in: ["Trip"]), item("Mail", kept: true), item("Today"),
        ])
        #expect(said(lists.pinned) == ["[Trip]", "  [Food]", "    Ramen", "    Sushi", "  Flights", "Mail"])
        #expect(said(lists.tabs) == ["Today"])
        #expect(lists.count == 5, "a folder is not a tab")
        let folders = lists.pinned.filter { $0.kind == .folder }
        #expect(folders.map(\.id) == ["folder-Trip", "folder-Food"])
        #expect(folders.allSatisfy { $0.url == nil })
    }

    @Test func twoFoldersSideBySideAreTwoLines() {
        let lists = LibrarySpacesModel.lists([
            item("A", kept: true, in: ["One"]), item("B", kept: true, in: ["Two"]), item("C", kept: true, in: ["Two", "Deep"]),
        ])
        #expect(said(lists.pinned) == ["[One]", "  A", "[Two]", "  B", "  [Deep]", "    C"])
    }

    @Test func aFolderOfTodaysStandsAmongTodays() {
        let lists = LibrarySpacesModel.lists([item("Kept", kept: true), item("Kyoto 1", in: ["Kyoto"]), item("Kyoto 2", in: ["Kyoto"]), item("Loose")])
        #expect(said(lists.pinned) == ["Kept"])
        #expect(said(lists.tabs) == ["[Kyoto]", "  Kyoto 1", "  Kyoto 2", "Loose"])
    }

    @Test func aFoldersRunBrokenInTwoIsTwoLinesEachItsOwn() {
        // Never written so, but a list's lines must not share a name.
        let lists = LibrarySpacesModel.lists([item("A", kept: true, in: ["Trip"]), item("B", kept: true), item("C", kept: true, in: ["Trip"])])
        #expect(said(lists.pinned) == ["[Trip]", "  A", "B", "[Trip]", "  C"])
        #expect(Set(lists.pinned.map(\.id)).count == lists.pinned.count)
    }

    @Test func anEmptyFolderStandsAtTheKeptsEnd() {
        let trip = Folder(id: "folder-Trip", name: "Trip")
        let lists = LibrarySpacesModel.lists([item("Flights", kept: true, in: ["Trip"]), item("Today")],
                                             empties: [[trip, Folder(id: "folder-Later", name: "Later")], [Folder(id: "folder-Ideas", name: "Ideas")]])
        // Later is in Trip, which is listed already; Ideas at the top.
        #expect(said(lists.pinned) == ["[Trip]", "  Flights", "  [Later]", "[Ideas]"])
        #expect(lists.count == 2)
        // A space with only an empty folder is not an empty card.
        let only = LibrarySpacesModel.lists([], empties: [[trip]])
        #expect(said(only.pinned) == ["[Trip]"])
        #expect(!only.isEmpty && only.count == 0)
    }

    @Test func aSpaceWithNothingInItListsNothing() {
        let lists = LibrarySpacesModel.lists([])
        #expect(lists.isEmpty && lists.pinned.isEmpty && lists.tabs.isEmpty && lists.count == 0)
        #expect(LibrarySpacesModel.said(0) == "No tabs")
        #expect(LibrarySpacesModel.said(1) == "1 tab")
        #expect(LibrarySpacesModel.said(12) == "12 tabs")
    }

    // MARK: - a row as its file has it

    @Test func aSavedTabReadsAsItsLine() throws {
        let plain = try #require(LibrarySpacesModel.item(Session.Entry(url: "https://spaces.test/a", title: "A page", id: "ID-1")))
        #expect(plain == LibrarySpaceItem(id: "ID-1", title: "A page", url: URL(string: "https://spaces.test/a")!))
        // The name you gave it stands for the page's title, as in the column.
        var entry = Session.Entry(url: "https://spaces.test/b", title: "B page", pin: "B", name: "Mine", id: "ID-2")
        var read = try #require(LibrarySpacesModel.item(entry))
        #expect(read.title == "Mine" && read.pinned && !read.kept)
        // Kept, in Food, which is in Trip.
        entry = Session.Entry(url: "https://spaces.test/c", title: "Ramen", kept: true, folder: "F2", folderName: "Food",
                              folderPath: [Session.Step(id: "F1", name: "Trip")], id: "ID-3")
        read = try #require(LibrarySpacesModel.item(entry))
        #expect(read.kept && !read.pinned)
        #expect(read.folders == [Folder(id: "F1", name: "Trip"), Folder(id: "F2", name: "Food")])
        // One of today's in a folder of today's.
        entry = Session.Entry(url: "https://spaces.test/d", title: "Kyoto", folder: "F3", folderName: "Kyoto", folderToday: true, id: "ID-4")
        read = try #require(LibrarySpacesModel.item(entry))
        #expect(!read.kept && read.folders == [Folder(id: "F3", name: "Kyoto")])
    }

    @Test func aSavedTabWithNoTitleGoesByItsAddressAndOneWithNoAddressIsLeftOut() throws {
        let bare = try #require(LibrarySpacesModel.item(Session.Entry(url: "https://www.spaces.test/reading/list", title: "")))
        #expect(bare.title == Address.shown(URL(string: "https://www.spaces.test/reading/list")!))
        #expect(!bare.title.isEmpty)
        #expect(!bare.id.isEmpty, "a line of its own even from a file written before tabs had ids")
        #expect(LibrarySpacesModel.item(Session.Entry(url: "", title: "Nowhere")) == nil)
        // A folder's name on a tab that is neither kept nor today's folder's
        // is a leftover: the column would not draw it either.
        let stray = try #require(LibrarySpacesModel.item(Session.Entry(url: "https://spaces.test/e", title: "E", folder: "F9", folderName: "Gone")))
        #expect(stray.folders.isEmpty)
        // A pin is never in a folder, whatever its entry says.
        let pin = try #require(LibrarySpacesModel.item(Session.Entry(url: "https://spaces.test/f", title: "F", pin: "F", kept: true, folder: "F9", folderName: "Gone")))
        #expect(pin.pinned && !pin.kept && pin.folders.isEmpty)
    }

    // MARK: - the cards' room

    @Test func theCardsAreTheDesignsWidthWhileThereIsRoomAndNarrowerBeforeTheyScroll() {
        // The panel at its full 1180: the rail's 104 and the section's two
        // margins of 28 off it.
        let room: CGFloat = 1180 - 104 - 56
        #expect(LibrarySpacesModel.cardWidth(1, in: room) == 300)
        #expect(LibrarySpacesModel.cardWidth(3, in: room) == 300, "three and the plus, as the design has them")
        let four = LibrarySpacesModel.cardWidth(4, in: room)
        #expect(four < 300 && four >= LibrarySpacesModel.narrowest, "four still side by side")
        #expect(4 * four + 4 * LibrarySpacesModel.gap + LibrarySpacesModel.plus <= room)
        #expect(LibrarySpacesModel.cardWidth(9, in: room) == LibrarySpacesModel.narrowest, "past that the row scrolls")
        #expect(LibrarySpacesModel.cardWidth(2, in: 300) == LibrarySpacesModel.narrowest, "a narrow window's too")
        #expect(LibrarySpacesModel.cardWidth(0, in: room) == 300)
        #expect(LibrarySpacesModel.cardWidth(3, in: 0) == LibrarySpacesModel.narrowest, "before the room is measured")
    }

    // MARK: - a tab let go on another card

    @Test func onlyATabOfTheSpaceOnScreenMovesAndNeverOntoItsOwnCard() {
        let here = UUID(), work = UUID(), travel = UUID()
        #expect(LibrarySpacesModel.moves(from: here, to: work, onScreen: here))
        #expect(!LibrarySpacesModel.moves(from: here, to: here, onScreen: here))
        #expect(!LibrarySpacesModel.moves(from: work, to: travel, onScreen: here), "a parked row is not the window's to move")
        #expect(!LibrarySpacesModel.moves(from: work, to: here, onScreen: here))
    }
}
