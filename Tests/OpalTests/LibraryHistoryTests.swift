import AppKit
import Foundation
import SwiftUI
import OpalStore
import Testing
@testable import Opal

/// The browser's tab, not SwiftUI's.
private typealias Tab = Opal.Tab

// The Library's History against a diary (LibraryHistory.swift, and the
// `words:` of Diary.list): what the diary hands over for the words typed
// and a span of time, a page of rows at a time; what the list holds as the
// chips are picked, as it is scrolled and as words are typed; and the
// window's side of a row, opened, opened behind, and taken out with an
// undo. The rows and filters as values are LibraryHistoryModelTests'.
//
// Fixture data only: a diary of its own in a temporary folder, its visits
// planted around a Wednesday noon the list is told is now, so a week and a
// month begin where the test says whatever day it is run on.
@Suite(.serialized)
@MainActor
struct LibraryHistoryTests {
    /// Wednesday 20 May 2026, noon: its week began on the 17th or the 18th,
    /// its month on the 1st.
    static let noon: Date = {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 5; parts.day = 20; parts.hour = 12
        return Calendar.current.date(from: parts)!
    }()

    static func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var parts = DateComponents()
        parts.year = 2026; parts.month = month; parts.day = day; parts.hour = hour; parts.minute = minute; parts.second = second
        return Calendar.current.date(from: parts)!
    }

    static func page(_ link: String, _ title: String, _ at: Date) -> Diary.Planted {
        Diary.Planted(url: URL(string: link)!, title: title, at: at)
    }

    static func diary() -> (Diary, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-history-" + UUID().uuidString)
        return (Diary.scratch(folder.appendingPathComponent("diary.sqlite")), folder)
    }

    /// Three pages today, two yesterday (one of them today's again), three
    /// visits earlier in the month (two of one page), and two older ones.
    static let visits: [Diary.Planted] = [
        page("https://news.test/a", "Alpha report", at(5, 20, 11)),
        page("https://shop.test/kettle", "Electric kettle", at(5, 20, 10)),
        page("https://news.test/b", "Beta notes", at(5, 20, 9)),
        page("https://news.test/a", "Alpha report", at(5, 19, 15)),
        page("https://docs.test/guide", "Field guide", at(5, 19, 14)),
        page("https://shop.test/kettle", "Electric kettle", at(5, 5, 10, 5)),
        page("https://shop.test/kettle", "Electric kettle", at(5, 5, 10)),
        page("https://wiki.test/cafe", "Café culture", at(5, 5, 8)),
        page("https://old.test/one", "Old one", at(4, 10, 9)),
        page("https://old.test/two", "Old two", at(3, 1, 9)),
    ]

    static func listed(_ diary: Diary, before: Date? = nil, from: Date? = nil, words: String? = nil,
                       limit: Int = 60) async -> [LibraryHistoryRow] {
        await withCheckedContinuation { done in
            diary.list(before: before?.timeIntervalSince1970, from: from?.timeIntervalSince1970, words: words, limit: limit) { rows in
                done.resume(returning: rows.compactMap(LibraryHistoryRow.init(diary:)))
            }
        }
    }

    /// A list over a diary of its own, told it is that Wednesday noon and
    /// asking at once.
    private func list(_ diary: Diary) -> LibraryHistoryList {
        let list = LibraryHistoryList()
        list.diary = diary
        list.now = { Self.noon }
        list.pause = 0
        return list
    }

    /// Waits for the diary's answer, and for what it is to hold.
    private func settled(_ list: LibraryHistoryList, _ ready: (LibraryHistoryList.Shown) -> Bool = { _ in true }) async throws {
        for _ in 0..<500 {
            let shown = list.shown
            if shown.asked, !shown.loading, ready(shown) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the diary never answered")
    }

    private func paths(_ rows: [LibraryHistoryRow]) -> [String] {
        rows.map { URL(string: $0.url)?.path ?? "" }
    }

    // MARK: - the diary's words

    @Test func wordsKeepThePagesWithEveryOneInTheirTitleOrAddress() async {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        // No words, the list as it was.
        #expect(await Self.listed(diary).count == 9, "a page once a day: the kettle's two visits one row")
        #expect(await Self.listed(diary, words: "").count == 9)
        #expect(await Self.listed(diary, words: "   ").count == 9)
        // A word of the title, whatever its case, on each day it was visited.
        let alpha = await Self.listed(diary, words: "ALPHA")
        #expect(alpha.map(\.url) == ["https://news.test/a", "https://news.test/a"])
        #expect(alpha.map(\.at) == [Self.at(5, 20, 11), Self.at(5, 19, 15)], "newest first")
        // One word in the title and one in the address.
        let kettle = await Self.listed(diary, words: "electric shop.test")
        #expect(kettle.map(\.visits) == [1, 2])
        #expect(await Self.listed(diary, words: "kettle news").isEmpty, "every word, not any")
        #expect(await Self.listed(diary, words: "guide").map(\.title) == ["Field guide"])
        #expect(await Self.listed(diary, words: "nowhere").isEmpty)
    }

    @Test func wordsAreLookedForAsTyped() async {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant([
            Self.page("https://cloth.test/1", "100% cotton", Self.at(5, 20, 11)),
            Self.page("https://cloth.test/2", "1000 threads", Self.at(5, 20, 10)),
            Self.page("https://code.test/snake_case", "Naming", Self.at(5, 20, 9)),
            Self.page("https://code.test/snakeXcase", "Naming again", Self.at(5, 20, 8)),
        ])
        // A percent sign and an underscore are themselves, not any letters.
        #expect(await Self.listed(diary, words: "100%").map(\.title) == ["100% cotton"])
        #expect(await Self.listed(diary, words: "snake_case").map(\.title) == ["Naming"])
        #expect(await Self.listed(diary, words: "100").count == 2)
    }

    @Test func wordsStayInsideTheSpanAsked() async {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        #expect(await Self.listed(diary, from: Self.at(5, 20, 0), words: "alpha").count == 1)
        #expect(await Self.listed(diary, from: Self.at(5, 19, 0), words: "alpha").count == 2)
        let before = await Self.listed(diary, before: Self.at(5, 20, 0), words: "kettle")
        #expect(before.map(\.visits) == [2], "only the earlier day's")
        #expect(await Self.listed(diary, before: Self.at(5, 20, 0), from: Self.at(5, 6, 0), words: "kettle").isEmpty)
    }

    @Test func aSearchIsPagedWithNoRowTwice() async {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Twenty-five pages the words find, over three days, among as many
        // they do not.
        var planted: [Diary.Planted] = []
        for index in 0..<25 {
            let at = Self.at(5, 20 - index / 10, 11, 0, 59 - index)
            planted.append(Self.page("https://paged.test/found/\(index)", "Paged story \(index)", at))
            planted.append(Self.page("https://paged.test/other/\(index)", "Something else \(index)", at.addingTimeInterval(-0.5)))
        }
        await diary.plant(planted)
        var rows: [LibraryHistoryRow] = []
        var pages = 0
        var before: Date?
        while pages < 10 {
            let page = await Self.listed(diary, before: before, words: "paged story", limit: 10)
            pages += 1
            rows = LibraryHistoryModel.appended(rows, page)
            before = LibraryHistoryModel.oldest(page, before: before)
            if LibraryHistoryModel.ended(page.count, limit: 10) { break }
        }
        #expect(pages == 3, "ten, ten, and the five that end it")
        #expect(rows.count == 25)
        #expect(Set(rows.map(\.id)).count == 25, "no row twice")
        #expect(rows.allSatisfy { $0.title.hasPrefix("Paged story") })
        #expect(rows.map(\.at) == rows.map(\.at).sorted(by: >), "newest first across the pages")
    }

    // MARK: - the list

    @Test func theListOpensOnThisWeekAndFollowsTheChips() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        let list = list(diary)
        #expect(list.shown.filter.when == .week)
        #expect(list.shown.filter.sort == .date)
        #expect(!list.shown.asked)
        list.reload()
        #expect(list.shown.loading)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/a", "/kettle", "/b", "/a", "/guide"], "this week, newest first")
        #expect(list.shown.ended)
        #expect(!list.shown.barren)

        list.pick(.today)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/a", "/kettle", "/b"])

        list.pick(.month)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/a", "/kettle", "/b", "/a", "/guide", "/kettle", "/cafe"])
        #expect(list.shown.rows[5].visits == 2)

        list.pick(.any)
        try await settled(list)
        #expect(list.shown.rows.count == 9)
        let days = LibraryHistoryModel.grouped(list.shown.rows, sort: .date, now: Self.noon)
        #expect(days.map(\.rows.count) == [3, 2, 2, 1, 1], "under their days")
    }

    @Test func aVisitMadeWhileTheSectionIsOpenComesIntoIt() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        let list = list(diary)
        list.settle = (0.05, 0.05)
        list.reload()
        try await settled(list)
        #expect(list.shown.rows.count == 5)
        list.follow(true)
        // The watch is set up on the diary's queue: let it in first.
        diary.flushAtQuit()
        await diary.plant([Self.page("https://news.test/fresh", "Fresh visit", Self.at(5, 20, 11, 30))])
        try await settled(list) { $0.rows.count == 6 }
        #expect(paths(list.shown.rows).first == "/fresh")

        // Out of sight, it stands still again.
        list.follow(false)
        await diary.plant([Self.page("https://news.test/later", "Later visit", Self.at(5, 20, 11, 45))])
        try await Task.sleep(for: .milliseconds(300))
        #expect(list.shown.rows.count == 6)
    }

    // MARK: - by profile (A10)

    static let work = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!
    static let clients = UUID(uuidString: "00000000-0000-0000-0000-0000000000B3")!
    static let reading = UUID(uuidString: "00000000-0000-0000-0000-0000000000B4")!

    /// Personal (the first space, and Reading, which shares its sign-ins),
    /// Work (its own), and Clients (signed in with Work's).
    static let spaces: [Space] = [
        Space(id: Space.firstID, name: "Personal", icon: "house", ownSignIns: false),
        Space(id: work, name: "Work", icon: "briefcase", ownSignIns: true),
        Space(id: clients, name: "Clients", icon: "person", ownSignIns: true, signInWith: work),
        Space(id: reading, name: "Reading", icon: "book", ownSignIns: false),
    ]

    static func visit(_ link: String, _ title: String, _ at: Date, _ space: UUID?) -> Diary.Planted {
        var planted = page(link, title, at)
        planted.space = space?.uuidString ?? ""
        return planted
    }

    @Test func profilesAreTheSpacesSignInsNamedForTheirOwnSpace() {
        let profiles = LibraryHistoryModel.profiles(Self.spaces)
        #expect(profiles.map(\.name) == ["Personal", "Work"])
        #expect(profiles[0].spaces == [Space.firstID, Self.reading])
        #expect(profiles[1].spaces == [Self.work, Self.clients])
        #expect(profiles[0].scope.unspaced && !profiles[1].scope.unspaced)
        #expect(LibraryHistoryModel.profiles([Self.spaces[0]]).count == 1)
    }

    @Test func aRenamedProfileNamesItsChip() {
        let saved = [BrowsingProfile(id: Self.work, name: "Office", edited: 1),
                     BrowsingProfile(id: UUID(), name: "Side", edited: 2)]
        let profiles = LibraryHistoryModel.profiles(Self.spaces, saved: saved)
        // One kept with no space has no history to show: it gets no chip.
        #expect(profiles.map(\.name) == ["Personal", "Office"])
        #expect(profiles[1].id == Self.work)
        #expect(profiles[1].spaces == [Self.work, Self.clients])
        // With no space in the first profile, it has no chip either.
        #expect(LibraryHistoryModel.profiles([Self.spaces[1]], saved: saved).map(\.name) == ["Office"])
    }

    @Test func theListKeepsToTheWindowsProfileAndVisitsWithNoSpaceArePersonal() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant([
            Self.visit("https://home.test/a", "Home page", Self.at(5, 20, 11), Space.firstID),
            Self.visit("https://book.test/b", "Book notes", Self.at(5, 20, 10), Self.reading),
            Self.visit("https://work.test/c", "Work board", Self.at(5, 20, 9), Self.work),
            Self.visit("https://client.test/d", "Client brief", Self.at(5, 20, 8), Self.clients),
            Self.visit("https://older.test/e", "Before spaces", Self.at(5, 19, 8), nil),
        ])
        diary.queue.sync { diary.run("UPDATE visits SET space = NULL WHERE key = 'older.test/e'", []) }
        let list = list(diary)
        list.readProfiles = { LibraryHistoryModel.profiles(Self.spaces) }

        list.start(in: Self.clients)
        #expect(list.shown.profiles.map(\.name) == ["Personal", "Work"])
        #expect(list.shown.filter.profile == Self.work)
        list.reload()
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/c", "/d"])

        list.pick(profile: Space.firstID)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/a", "/b", "/e"], "a visit with no space counts as Personal")

        list.pick(profile: nil)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/a", "/b", "/c", "/d", "/e"])

        // Opened again, it keeps the pick rather than the window's.
        list.start(in: Self.work)
        #expect(list.shown.filter.profile == nil)
    }

    @Test func theSubtitleSaysWhoseHistoryIsListed() {
        let profiles = LibraryHistoryModel.profiles(Self.spaces)
        #expect(LibraryHistory.subtitle(nil, among: []) == "Every page you visited in this profile.")
        #expect(LibraryHistory.subtitle(nil, among: profiles) == "Every page you visited, in every profile.")
        #expect(LibraryHistory.subtitle(Self.work, among: profiles) == "Every page you visited in Work.")
    }

    @Test func oneProfileShowsNoPickerAndEverything() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant([Self.visit("https://home.test/a", "Home page", Self.at(5, 20, 11), Space.firstID)])
        let list = list(diary)
        list.readProfiles = { LibraryHistoryModel.profiles([Self.spaces[0]]) }
        list.start(in: Space.firstID)
        #expect(list.shown.profiles.isEmpty)
        #expect(list.shown.filter.profile == nil)
    }

    @Test func clearingOneProfileKeepsPagesAnotherVisited() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant([
            Self.visit("https://shared.test/x", "Shared page", Self.at(5, 20, 11), Self.work),
            Self.visit("https://shared.test/x", "Shared page", Self.at(5, 19, 11), Space.firstID),
            Self.visit("https://work.test/only", "Work only", Self.at(5, 20, 10), Self.clients),
        ])
        let work = LibraryHistoryModel.profiles(Self.spaces)[1]
        #expect(await withCheckedContinuation { done in diary.forget(work.scope) { done.resume(returning: $0) } })
        diary.flushAtQuit()
        diary.queue.sync {
            #expect(diary.int("SELECT COUNT(*) FROM visits", []) == 1)
            #expect(diary.string("SELECT space FROM visits", []) == Space.firstID.uuidString)
            #expect(diary.int("SELECT count FROM pages WHERE key = 'shared.test/x'", []) == 1)
            #expect(diary.double("SELECT last FROM pages WHERE key = 'shared.test/x'", []) == Self.at(5, 19, 11).timeIntervalSince1970)
            #expect(diary.int("SELECT COUNT(*) FROM pages WHERE key = 'work.test/only'", []) == 0)
            #expect(diary.int("SELECT COUNT(*) FROM words WHERE key = 'work.test/only'", []) == 0)
            #expect(diary.int("SELECT COUNT(*) FROM words WHERE key = 'shared.test/x'", [])! > 0)
        }
    }

    /// The file held by something else: what did not go is not called gone.
    @Test func aProfileNotClearedSaysSo() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant([Self.visit("https://work.test/only", "Work only", Self.at(5, 20, 10), Self.work)])
        let work = LibraryHistoryModel.profiles(Self.spaces)[1]
        let other = try #require(SQLiteConnection(path: folder.appendingPathComponent("diary.sqlite").path))
        func clear() async -> Bool { await withCheckedContinuation { done in diary.forget(work.scope) { done.resume(returning: $0) } } }
        #expect(other.exec("BEGIN IMMEDIATE"))
        #expect(await !clear())
        #expect(other.exec("ROLLBACK"))
        #expect(await clear())
    }

    @Test func bySiteAndMostVisitedPutTheWholeSpanInOrder() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        // More than a page of it, so the first page alone would be wrong.
        var planted = Self.visits
        for index in 0..<120 {
            planted.append(Self.page("https://many.test/\(index)", "Many \(index)", Self.at(5, 18, 10, index / 60, index % 60)))
        }
        // The page visited most is older than a page of rows reaches.
        for visit in 0..<4 {
            planted.append(Self.page("https://zebra.test/often", "Often", Self.at(5, 2, 9, visit)))
        }
        await diary.plant(planted)
        let list = list(diary)
        list.pick(.any)
        try await settled(list)
        #expect(list.shown.rows.count == LibraryHistoryList.page)
        #expect(!list.shown.ended)
        #expect(!list.shown.rows.contains { $0.host == "zebra.test" })

        list.pick(.visits)
        #expect(list.shown.loading, "the span is asked for whole")
        try await settled(list)
        #expect(list.shown.ended)
        #expect(list.shown.rows.first?.url == "https://zebra.test/often")
        #expect(list.shown.rows.first?.visits == 4)
        #expect(list.shown.rows.count == 128, "one row a page: 120, the seven of the fixture, and the one visited most")
        #expect(list.shown.rows.first { $0.url == "https://news.test/a" }?.visits == 2, "its two days added up")

        list.pick(.site)
        #expect(!list.shown.loading, "it is all here already")
        let sites = LibraryHistoryModel.grouped(list.shown.rows, sort: .site, now: Self.noon).map(\.title)
        #expect(sites == ["docs.test", "many.test", "news.test", "old.test", "shop.test", "wiki.test", "zebra.test"])

        // Back by date, and a narrower span is asked for again.
        list.pick(.date)
        list.pick(.today)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/a", "/kettle", "/b"])
    }

    @Test func theNextPageComesAsTheListIsScrolled() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Two hundred pages over four days, each at a second of its own.
        var planted: [Diary.Planted] = []
        for index in 0..<200 {
            planted.append(Self.page("https://scroll.test/\(index)", "Scroll \(index)", Self.at(5, 20 - index / 50, 11, index % 50 / 10, index % 10)))
        }
        await diary.plant(planted)
        let list = list(diary)
        list.pick(.any)
        try await settled(list)
        #expect(list.shown.rows.count == 80)
        #expect(!list.shown.ended)

        list.more()
        #expect(list.shown.loading)
        // Asked again while the answer is on its way: once is enough.
        list.more()
        try await settled(list)
        #expect(list.shown.rows.count == 160)
        #expect(!list.shown.ended)

        list.more()
        try await settled(list)
        #expect(list.shown.rows.count == 200)
        #expect(list.shown.ended, "a short page is the last")
        #expect(Set(list.shown.rows.map(\.id)).count == 200, "no row twice")
        #expect(list.shown.rows.map(\.at) == list.shown.rows.map(\.at).sorted(by: >))

        // Nothing more to ask for.
        list.more()
        #expect(!list.shown.loading)

        // The section come back to: as many rows as were listed.
        list.reload()
        try await settled(list)
        #expect(list.shown.rows.count == 200)
    }

    @Test func wordsSearchAllOfItNewestFirstAndTheChipsAreKept() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        let list = list(diary)
        list.pick(.today)
        list.pick(.site)
        try await settled(list)
        #expect(list.shown.rows.count == 3)

        list.type("old")
        #expect(list.shown.filter.searching)
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/one", "/two"], "any time and by date, whatever the chips say")
        #expect(list.shown.filter.when == .today)
        #expect(list.shown.filter.sort == .site)
        #expect(!list.shown.barren)

        list.type("kettle")
        try await settled(list)
        #expect(list.shown.rows.map(\.visits) == [1, 2])

        list.type("nothing like it")
        try await settled(list)
        #expect(list.shown.rows.isEmpty)
        #expect(LibraryHistory.empty(list.shown.filter, barren: list.shown.barren).title == "No matches")

        list.type("")
        try await settled(list)
        #expect(!list.shown.filter.searching)
        #expect(list.shown.rows.count == 3, "today's again, by site")
        #expect(LibraryHistoryModel.grouped(list.shown.rows, sort: .site, now: Self.noon).map(\.title) == ["news.test", "shop.test"])
    }

    @Test func typingWaitsAMomentBeforeTheDiaryIsAsked() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        let list = list(diary)
        list.reload()
        try await settled(list)
        list.pause = 0.05
        list.type("o")
        list.type("ol")
        list.type("old")
        // What is here already narrows at once; the rest is on its way.
        #expect(list.shown.loading)
        #expect(list.shown.rows.isEmpty, "nothing of this week has the word")
        try await settled(list)
        #expect(paths(list.shown.rows) == ["/one", "/two"])
    }

    @Test func anAnswerToAnEarlierQuestionIsDropped() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        await diary.plant(Self.visits)
        let list = list(diary)
        list.reload()
        try await settled(list)
        // Two questions one after the other: the first's answer comes
        // first, and is not the list's.
        list.pick(.today)
        list.pick(.any)
        var first: LibraryHistoryList.Shown?
        for _ in 0..<100_000 where first == nil {
            if !list.shown.loading { first = list.shown }
            await Task.yield()
        }
        #expect(first?.filter.when == .any)
        #expect(first?.rows.count == 9, "never today's three under Any time")
    }

    @Test func noHistoryIsToldFromAnEmptySpan() async throws {
        let (diary, folder) = Self.diary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = list(diary)
        list.reload()
        try await settled(list)
        #expect(list.shown.rows.isEmpty)
        #expect(list.shown.barren)
        let none = LibraryHistory.empty(list.shown.filter, barren: true)
        #expect(none.title == "No history yet")
        #expect(none.detail == "Pages you visit are listed here.")

        // Only old pages: this week has none, and says so.
        await diary.plant([Self.page("https://old.test/one", "Old one", Self.at(4, 10, 9))])
        list.reload()
        try await settled(list)
        #expect(list.shown.rows.isEmpty)
        #expect(!list.shown.barren)
        #expect(LibraryHistory.empty(list.shown.filter, barren: false).title == "No pages this week")
        list.pick(.today)
        try await settled(list)
        #expect(LibraryHistory.empty(list.shown.filter, barren: list.shown.barren).title == "No pages today")
        list.pick(.month)
        try await settled(list)
        #expect(LibraryHistory.empty(list.shown.filter, barren: list.shown.barren).title == "No pages this month")
        list.pick(.any)
        try await settled(list)
        #expect(list.shown.rows.count == 1)
    }

    @Test func whatHistorySaysAroundItsRows() {
        #expect(LibraryHistory.count(1) == "1 result")
        #expect(LibraryHistory.count(12) == "12 results")
        #expect(LibraryHistory.count(80, more: true) == "80+ results", "until the end of it is reached")
        let once = LibraryHistoryRow(url: "https://news.test/a", title: "Alpha report", at: Self.at(5, 20, 11))
        var often = once
        often.visits = 7
        #expect(LibraryHistory.trailing(once, sort: .visits, now: Self.noon) == "1 visit")
        #expect(LibraryHistory.trailing(often, sort: .visits, now: Self.noon) == "7 visits")
        #expect(LibraryHistory.trailing(once, sort: .date, now: Self.noon) == LibraryArchive.time(once.at, now: Self.noon))
        // Under a site's heading no day stands above a row: today's say
        // the time, any other its day.
        #expect(LibraryHistory.trailing(once, sort: .site, now: Self.noon) == LibraryArchive.time(once.at, now: Self.noon))
        let yesterday = LibraryHistoryRow(url: "https://news.test/b", title: "Beta report", at: Self.at(5, 19, 11))
        #expect(LibraryHistory.trailing(yesterday, sort: .date, now: Self.noon) == LibraryArchive.time(yesterday.at, now: Self.noon),
                "the time, under its day")
        // The day in the order the Mac's region puts it: "May 19", "19 May".
        let day = yesterday.at.formatted(AppDates.dateTime.month(.abbreviated).day())
        #expect(LibraryHistory.trailing(yesterday, sort: .site, now: Self.noon) == day)
        #expect(day.contains("19") && day != LibraryArchive.time(yesterday.at, now: Self.noon))
        #expect(LibrarySectionView.empty(.history, searching: false).detail == "Pages you visit are listed here.")
    }

    // MARK: - the window's side

    /// A window with one tab and the Library open on History, its list
    /// over a diary of its own.
    private func world(_ body: (Browser, LibraryHistoryList, Diary, Tab) async throws -> Void) async throws {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: LibraryState.key)
        let (diary, folder) = Self.diary()
        await diary.plant(Self.visits)
        let window = UUID()
        let browser = Browser(windowID: window, purpose: .normal)
        let tab = Tab()
        tab.restore(url: URL(string: "https://library-history.test/here")!, title: "Here")
        browser.prepare(tab)
        browser.lay([tab])
        browser.activeID = tab.id
        let list = browser.library.history
        list.diary = diary
        list.now = { Self.noon }
        list.pause = 0
        let wasHand = Browser.pretendHand
        Browser.pretendHand = true
        defer {
            Browser.pretendHand = wasHand
            browser.closeLibrary()
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            for tab in browser.everyTab { tab.close() }
            browser.dropSpare()
            TabArchive.shared.remove(ids: Set(TabArchive.shared.entries.filter { $0.host.hasSuffix(".test") }.map(\.id)))
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
            try? FileManager.default.removeItem(at: folder)
            if let saved { Store.settings.set(saved, forKey: LibraryState.key) }
            else { Store.settings.removeObject(forKey: LibraryState.key) }
        }
        browser.openLibrary(at: .history)
        list.reload()
        try await settled(list)
        try await body(browser, list, diary, tab)
    }

    @Test func aRowOpensInTheTabYouAreOnAndPutsTheLibraryAway() async throws {
        try #require(Store.testing)
        try await world { browser, list, _, tab in
            #expect(browser.libraryOpen)
            let row = try #require(list.shown.rows.first { $0.url == "https://docs.test/guide" })
            let tabs = browser.tabs.count
            browser.openHistory(row)
            #expect(!browser.libraryOpen)
            #expect(browser.tabs.count == tabs, "in the tab you are on")
            #expect(browser.active === tab)
            #expect(tab.address?.absoluteString == "https://docs.test/guide")
        }
    }

    @Test func openInNewTabOpensBehindAndTheLibraryStays() async throws {
        try #require(Store.testing)
        try await world { browser, list, _, tab in
            let row = try #require(list.shown.rows.first { $0.url == "https://docs.test/guide" })
            let tabs = browser.tabs.count
            browser.openHistoryBehind(row)
            #expect(browser.libraryOpen)
            #expect(browser.library.section == .history)
            #expect(browser.tabs.count == tabs + 1)
            #expect(browser.active === tab, "behind: you stay where you are")
            #expect(tab.address?.absoluteString == "https://library-history.test/here")
            #expect(browser.tabs.contains { $0.address?.absoluteString == "https://docs.test/guide" })
        }
    }

    @Test func removeFromHistoryTakesEveryVisitOfThePageAndUndoBringsThemBack() async throws {
        try #require(Store.testing)
        try await world { browser, list, diary, _ in
            let row = try #require(list.shown.rows.first { $0.url == "https://news.test/a" })
            #expect(list.shown.rows.filter { $0.key == row.key }.count == 2, "visited on two days")
            browser.removeFromHistory(row)
            // Gone from the list at once, both days.
            #expect(!list.shown.rows.contains { $0.key == row.key })
            #expect(list.shown.rows.count == 3)
            // And from the diary.
            #expect(await Self.listed(diary, words: "alpha").isEmpty)
            #expect(await Self.listed(diary).count == 7)
            #expect(browser.toaster.shown)
            #expect(browser.toaster.undo != nil, "with an Undo in the corner")
            #expect(browser.canUndoWindow)

            #expect(browser.undoWindow())
            try await settled(list) { shown in shown.rows.contains { $0.key == row.key } }
            #expect(list.shown.rows.filter { $0.key == row.key }.count == 2)
            #expect(list.shown.rows.count == 5)
            #expect(await Self.listed(diary, words: "alpha").count == 2)
            #expect(await Self.listed(diary).count == 9)
        }
    }

    // MARK: - a line

    @Test func aLineUnderThePointerOffersWhatCanBeDone() throws {
        _ = NSApplication.shared
        let row = LibraryHistoryRow(url: "https://news.test/a", title: "Alpha report", at: Self.at(5, 20, 11))
        func picture(hot: Bool, sited: Bool = true) throws -> NSBitmapImageRep {
            let line = HistoryLine(row: row, trailing: "11:00", sited: sited, hot: hot, open: {}, behind: {}, remove: {})
            let host = NSHostingView(rootView: line.frame(width: 700).background(Palette.ground).environment(\.colorScheme, .dark))
            host.frame = NSRect(x: 0, y: 0, width: 700, height: HistoryLine.height)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let cold = try picture(hot: false)
        let hot = try picture(hot: true)
        let narrow = try picture(hot: false, sited: false)
        #expect(cold.tiffRepresentation != hot.tiffRepresentation, "under the pointer it is drawn another way")
        #expect(cold.tiffRepresentation != narrow.tiffRepresentation, "with no room for it, the site is left out")
        if let shots = ProcessInfo.processInfo.environment["OPAL_SHOTS"] {
            for (name, rep) in [("history-line-cold", cold), ("history-line-hot", hot), ("history-line-narrow", narrow)] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name + ".png"))
            }
        }
    }
}
