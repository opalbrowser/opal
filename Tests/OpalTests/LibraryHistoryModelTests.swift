import Foundation
import Testing
@testable import Opal

// The Library's History as values (LibraryHistoryModel.swift): what When
// keeps, what the words find, the three orders, the headings, and the pages
// of rows asked of the diary. Dates are made in a fixed calendar and time
// zone, with the week starting on Monday.
//
// Adapted from the earlier Opal's search-browser/Tests/OpalTests/LibraryTests.swift
// (testWhenReachesBackToTheStartOfTheDayWeekOrMonth,
// testHistoryFiltersByWhenAndProfile, testHistorySortsBySiteAndByVisits;
// (c) 2026 Office Commun, MIT). Profiles are left out: this browser's
// history is one diary.
struct LibraryHistoryModelTests {
    static let english = Locale(identifier: "en_US")

    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.locale = LibraryHistoryModelTests.english
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Wednesday, October 28, 2026, mid-afternoon.
    var now: Date { at(2026, 10, 28, 15) }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func visit(_ url: String, _ title: String, _ at: Date, visits: Int = 1) -> LibraryHistoryRow {
        LibraryHistoryRow(url: url, title: title, at: at, visits: visits)
    }

    // MARK: - when

    /// The earlier Opal testWhenReachesBackToTheStartOfTheDayWeekOrMonth.
    @Test func whenReachesBackToTheStartOfTheDayWeekOrMonth() {
        typealias When = LibraryHistoryModel.When
        #expect(When.today.start(now: now, calendar: calendar) == at(2026, 10, 28, 0))
        #expect(When.week.start(now: now, calendar: calendar) == at(2026, 10, 26, 0), "Monday, as this calendar counts weeks")
        #expect(When.month.start(now: now, calendar: calendar) == at(2026, 10, 1, 0))
        #expect(When.any.start(now: now, calendar: calendar) == nil)
        #expect(When.allCases.map(\.title) == ["Today", "This week", "This month", "Any time"], "as the design writes them")

        // A week that starts on Sunday starts a day sooner.
        var sundays = calendar
        sundays.firstWeekday = 1
        #expect(When.week.start(now: now, calendar: sundays) == at(2026, 10, 25, 0))
    }

    /// The earlier Opal testHistoryFiltersByWhenAndProfile, without the profiles.
    @Test func whenKeepsOnlyItsSpan() {
        let visits = [
            visit("https://a.example/1", "This morning", at(2026, 10, 28, 9)),
            visit("https://b.example/2", "Midnight exactly", at(2026, 10, 28, 0)),
            visit("https://c.example/3", "Last night", at(2026, 10, 27, 23, 59)),
            visit("https://d.example/4", "Monday", at(2026, 10, 26, 8)),
            visit("https://e.example/5", "Sunday", at(2026, 10, 25, 20)),
            visit("https://f.example/6", "The first", at(2026, 10, 1, 7)),
            visit("https://g.example/7", "September", at(2026, 9, 30, 22)),
        ]
        func titles(_ when: LibraryHistoryModel.When) -> [String] {
            LibraryHistoryModel.rows(visits, filter: .init(when: when), now: now, calendar: calendar).map(\.title)
        }
        #expect(titles(.today) == ["This morning", "Midnight exactly"])
        #expect(titles(.week) == ["This morning", "Midnight exactly", "Last night", "Monday"])
        #expect(titles(.month) == ["This morning", "Midnight exactly", "Last night", "Monday", "Sunday", "The first"])
        #expect(titles(.any).count == 7)
        #expect(titles(.any).last == "September")
    }

    // MARK: - the words

    @Test func everyWordIsInTheTitleOrTheAddress() {
        let visits = [
            visit("https://www.lemonde.fr/culture/cafe", "Café society", at(2026, 10, 28, 9)),
            visit("https://docs.example.com/swift/language", "Swift Guide", at(2026, 10, 28, 8)),
            visit("https://news.example.org/today", "", at(2026, 10, 28, 7)),
        ]
        func titles(_ query: String) -> [String] {
            LibraryHistoryModel.rows(visits, filter: .init(when: .any, query: query), now: now, calendar: calendar).map(\.title)
        }
        #expect(titles("") == ["Café society", "Swift Guide", ""])
        #expect(titles("  ") == ["Café society", "Swift Guide", ""])
        #expect(titles("CAFE") == ["Café society"], "whatever the case and the accents")
        #expect(titles("guide language") == ["Swift Guide"], "one word in the title, one in the address")
        #expect(titles("today") == [""], "by its address alone")
        #expect(titles("swift today").isEmpty, "every word, not any")
        #expect(titles("nothing").isEmpty)

        // As the section opens: this week, newest first, nothing typed.
        var filter = LibraryHistoryModel.Filter()
        #expect(filter.when == .week && filter.sort == .date)
        #expect(!filter.searching)
        filter.query = "   "
        #expect(!filter.searching, "spaces are no words")
        #expect(filter.listed == filter)
        filter.sort = .visits
        filter.query = " swift "
        #expect(filter.searching)
        #expect(filter.words == "swift")
        #expect(filter.listed == LibraryHistoryModel.Filter(when: .any, sort: .date, query: " swift "),
                "a search is of all of it, newest first, whatever the chips say")
    }

    // MARK: - the orders

    /// The earlier Opal testHistorySortsBySiteAndByVisits.
    @Test func bySiteAndByVisitsAndByDate() {
        let visits = [
            visit("https://www.zeta.example/a", "Zeta", at(2026, 10, 28, 14), visits: 2),
            visit("https://alpha.example/old", "Alpha old", at(2026, 10, 27, 9), visits: 9),
            visit("https://alpha.example/new", "Alpha new", at(2026, 10, 28, 12), visits: 1),
        ]
        let bySite = LibraryHistoryModel.rows(visits, filter: .init(sort: .site), now: now, calendar: calendar)
        #expect(bySite.map(\.title) == ["Alpha new", "Alpha old", "Zeta"], "sites in order, newest first within each")
        let sites = LibraryHistoryModel.grouped(bySite, sort: .site, now: now, calendar: calendar, locale: Self.english)
        #expect(sites.map(\.title) == ["alpha.example", "zeta.example"], "a site is its host without www.")
        #expect(sites.first?.rows.map(\.title) == ["Alpha new", "Alpha old"])

        let most = LibraryHistoryModel.rows(visits, filter: .init(sort: .visits), now: now, calendar: calendar)
        #expect(most.map(\.title) == ["Alpha old", "Zeta", "Alpha new"])
        let one = LibraryHistoryModel.grouped(most, sort: .visits, now: now, calendar: calendar, locale: Self.english)
        #expect(one.map(\.title) == ["Most visited"])
        #expect(one.first?.rows == most)
        #expect(LibraryHistoryModel.grouped([], sort: .visits, now: now, calendar: calendar, locale: Self.english).isEmpty)

        let byDate = LibraryHistoryModel.rows(visits, filter: .init(), now: now, calendar: calendar)
        #expect(byDate.map(\.title) == ["Zeta", "Alpha new", "Alpha old"])
        let days = LibraryHistoryModel.grouped(byDate, sort: .date, now: now, calendar: calendar, locale: Self.english)
        #expect(days.map(\.title) == ["Today", "Yesterday"])
        #expect(days.first?.rows.map(\.title) == ["Zeta", "Alpha new"])
        #expect(LibraryHistoryModel.Sort.allCases.map(\.title) == ["By date", "By site", "Most visited"])
    }

    /// The diary lists a page once for each day it was visited on. By date
    /// that is what the list shows; by site and by visits it is one page.
    @Test func aPageVisitedOnSeveralDaysIsOneRowBySiteAndByVisits() {
        let visits = [
            visit("https://a.example/page", "A, today", at(2026, 10, 28, 9), visits: 2),
            visit("https://b.example/page", "B", at(2026, 10, 27, 9), visits: 4),
            visit("https://a.example/page", "A, on Monday", at(2026, 10, 26, 9), visits: 3),
        ]
        let byDate = LibraryHistoryModel.rows(visits, filter: .init(), now: now, calendar: calendar)
        #expect(byDate.map(\.title) == ["A, today", "B", "A, on Monday"])

        let most = LibraryHistoryModel.rows(visits, filter: .init(sort: .visits), now: now, calendar: calendar)
        #expect(most.map(\.title) == ["A, today", "B"], "the day it was last visited names it")
        #expect(most.map(\.visits) == [5, 4])
        #expect(most.first?.at == at(2026, 10, 28, 9))

        // Only the visits in the span are counted.
        let today = LibraryHistoryModel.rows(visits, filter: .init(when: .today, sort: .visits), now: now, calendar: calendar)
        #expect(today.map(\.visits) == [2])

        let bySite = LibraryHistoryModel.rows(visits, filter: .init(sort: .site), now: now, calendar: calendar)
        #expect(bySite.map(\.title) == ["A, today", "B"])
        #expect(LibraryHistoryModel.pages([]).isEmpty)
    }

    @Test func rowsTheOrderDoesNotTellApartStayAsTheyCame() {
        let same = at(2026, 10, 28, 9)
        let visits = [
            visit("https://one.example/", "First", same, visits: 3),
            visit("https://two.example/", "Second", same, visits: 3),
            visit("https://three.example/", "Third", same, visits: 3),
        ]
        #expect(LibraryHistoryModel.rows(visits, filter: .init(), now: now, calendar: calendar).map(\.title)
                == ["First", "Second", "Third"])
        #expect(LibraryHistoryModel.rows(visits, filter: .init(sort: .visits), now: now, calendar: calendar).map(\.title)
                == ["First", "Second", "Third"])
    }

    // MARK: - the diary's rows

    @Test func aRowOfTheDiaryIsRead() throws {
        let stamp = at(2026, 10, 28, 9).timeIntervalSince1970
        let row = try #require(LibraryHistoryRow(diary: [
            "key": "example.com/a", "at": stamp * 1000, "count": Int64(3), "url": "https://www.example.com/a",
            "title": "A page", "host": "www.example.com", "shot": "",
        ]))
        #expect(row.key == "example.com/a")
        #expect(row.at == at(2026, 10, 28, 9))
        #expect(row.visits == 3)
        #expect(row.site == "example.com")
        #expect(row.label == "A page")
        #expect(row.id == "example.com/a@\(Int(stamp))")

        // What may be missing: the title, the host, the key, the count.
        let bare = try #require(LibraryHistoryRow(diary: ["url": "https://www.example.org/b", "at": stamp * 1000]))
        #expect(bare.key == "https://www.example.org/b")
        #expect(bare.host == "www.example.org")
        #expect(bare.label == "example.org")
        #expect(bare.visits == 1)
        #expect(LibraryHistoryRow(diary: ["title": "No address"]) == nil)
        #expect(LibraryHistoryRow(diary: ["url": ""]) == nil)
    }

    @Test func aPageOfRowsAtATime() {
        let first = LibraryHistoryModel.firstPage(when: .today, now: now, calendar: calendar, limit: 3)
        #expect(first == LibraryHistoryModel.Page(before: nil, from: at(2026, 10, 28, 0).timeIntervalSince1970, limit: 3))
        #expect(LibraryHistoryModel.firstPage(when: .any, now: now, calendar: calendar).from == nil)
        #expect(LibraryHistoryModel.nextPage(before: nil, when: .any, now: now, calendar: calendar) == nil)
        #expect(LibraryHistoryModel.oldest([]) == nil)

        let listed = [
            visit("https://a.example/", "A", at(2026, 10, 28, 12), visits: 3),
            visit("https://b.example/", "B", at(2026, 10, 28, 11, 30)),
            visit("https://c.example/", "C", at(2026, 10, 28, 11, 45)),
        ]
        let cut = LibraryHistoryModel.oldest(listed)
        #expect(cut == at(2026, 10, 28, 11, 30), "the oldest row, wherever it stands")
        let next = LibraryHistoryModel.nextPage(before: cut, when: .any, now: now, calendar: calendar, limit: 3)
        #expect(next == LibraryHistoryModel.Page(before: at(2026, 10, 28, 11, 30).timeIntervalSince1970, from: nil, limit: 3))
        #expect(!LibraryHistoryModel.ended(3, limit: 3))
        #expect(LibraryHistoryModel.ended(2, limit: 3))

        // A was visited at 10, 11 and 12 today: cut at 11:30 it comes back
        // with its two earlier visits, and the list has today's row for it.
        let more = [
            visit("https://a.example/", "A", at(2026, 10, 28, 11), visits: 2),
            visit("https://d.example/", "D", at(2026, 10, 28, 10, 30)),
            visit("https://a.example/", "A", at(2026, 10, 27, 16)),
        ]
        let all = LibraryHistoryModel.appended(listed, more, calendar: calendar)
        #expect(all.map(\.title) == ["A", "B", "C", "D", "A"])
        #expect(all.first?.visits == 3, "the first row for the day is the one that counted every visit")
        #expect(all.last?.at == at(2026, 10, 27, 16), "yesterday's row for the same page is another row")

        // A page of nothing but second halves lists nothing new, and the
        // next is still asked for from further back: from the oldest row
        // handed over, not the oldest listed.
        let halves = [visit("https://a.example/", "A", at(2026, 10, 28, 11)), visit("https://b.example/", "B", at(2026, 10, 28, 10))]
        let same = LibraryHistoryModel.appended(listed, halves, calendar: calendar)
        #expect(same == listed)
        #expect(LibraryHistoryModel.oldest(halves, before: cut) == at(2026, 10, 28, 10))
        #expect(LibraryHistoryModel.oldest(same) == cut, "the oldest listed has not moved")
    }
}
