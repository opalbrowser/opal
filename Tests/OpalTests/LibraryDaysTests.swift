import Foundation
import Testing
@testable import Opal

// The headings of the Library's lists (LibraryBuckets, LibraryDays.swift): Today, Yesterday,
// a weekday and date for the five days before, then months; across midnight,
// the end of the week of weekdays, the turn of the year, and the two nights
// a year a day is not twenty-four hours long. Every date is made in a fixed
// calendar and time zone, and every heading written in a fixed language.
//
// Adapted from the earlier Opal's search-browser/Tests/OpalTests/LibraryTests.swift
// (testDaysAreNamedAsTheBoardsNameThem,
// testGroupingKeepsEachDaysOrderAndPutsTheNewestDayFirst; (c) 2026 Office
// Commun, MIT). The daylight saving cases follow the rule written on Vane's
// `Library.daysBack` (Sources/Vane/LibraryWindow.swift; (c) 2026 Nuh Naci
// Kusculu, MIT).
struct LibraryDaysTests {
    static let english = Locale(identifier: "en_US")

    static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = english
        return calendar
    }

    let london = LibraryDaysTests.calendar("Europe/London")
    let newYork = LibraryDaysTests.calendar("America/New_York")

    private func at(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0,
                    _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    private func title(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        LibraryBuckets.bucket(date, now: now, calendar: calendar, locale: Self.english).title
    }

    private func key(_ date: Date, now: Date, _ calendar: Calendar) -> Int {
        LibraryBuckets.bucket(date, now: now, calendar: calendar, locale: Self.english).key
    }

    /// The earlier Opal testDaysAreNamedAsTheBoardsNameThem, with the date beside the
    /// weekday and a month's name past the week.
    @Test func todayYesterdayThenWeekdaysThenTheMonth() {
        // Wednesday, October 28, 2026, mid-afternoon.
        let now = at(london, 2026, 10, 28, 15)
        #expect(title(at(london, 2026, 10, 28, 10), now: now, london) == "Today")
        #expect(title(at(london, 2026, 10, 27, 10), now: now, london) == "Yesterday")
        #expect(title(at(london, 2026, 10, 26, 10), now: now, london) == "Monday, October 26")
        // The clocks went back in London on Sunday the 25th.
        #expect(title(at(london, 2026, 10, 25, 10), now: now, london) == "Sunday, October 25")
        #expect(title(at(london, 2026, 10, 22, 10), now: now, london) == "Thursday, October 22", "six days back, the last weekday")
        #expect(title(at(london, 2026, 10, 21, 10), now: now, london) == "October", "a week back, its month")
        #expect(title(at(london, 2026, 10, 1, 0), now: now, london) == "October")
        #expect(title(at(london, 2026, 9, 30, 23, 59), now: now, london) == "September")
    }

    @Test func aDayEndsAtMidnightNotTwentyFourHoursBack() {
        // Half a minute into Wednesday.
        let now = at(london, 2026, 10, 28, 0, 0, 30)
        let tenSecondsBeforeMidnight = at(london, 2026, 10, 27, 23, 59, 50)
        let midnight = at(london, 2026, 10, 28, 0, 0, 0)
        #expect(title(tenSecondsBeforeMidnight, now: now, london) == "Yesterday", "forty seconds ago, and yesterday")
        #expect(title(midnight, now: now, london) == "Today")
        #expect(title(at(london, 2026, 10, 27, 0, 0, 0), now: now, london) == "Yesterday")
        #expect(title(at(london, 2026, 10, 26, 23, 59, 59), now: now, london) == "Monday, October 26")

        // And late in the day, the morning is still today.
        let late = at(london, 2026, 10, 28, 23, 59, 59)
        #expect(title(midnight, now: late, london) == "Today")
        #expect(title(tenSecondsBeforeMidnight, now: late, london) == "Yesterday")
    }

    @Test func aDateAheadIsToday() {
        let now = at(london, 2026, 10, 28, 15)
        #expect(title(at(london, 2026, 10, 29, 9), now: now, london) == "Today", "a clock set wrong, not a new heading")
        #expect(key(at(london, 2027, 1, 1), now: now, london) == 0)
    }

    @Test func theTurnOfTheYear() {
        // Friday, January 2, 2026.
        let now = at(london, 2026, 1, 2, 10)
        #expect(title(at(london, 2026, 1, 1, 0, 0, 1), now: now, london) == "Yesterday")
        #expect(title(at(london, 2025, 12, 31, 23, 59), now: now, london) == "Wednesday, December 31", "a weekday needs no year")
        #expect(title(at(london, 2025, 12, 27, 9), now: now, london) == "Saturday, December 27")
        #expect(title(at(london, 2025, 12, 26, 9), now: now, london) == "December 2025", "last year's month says so")
        #expect(title(at(london, 2025, 1, 15), now: now, london) == "January 2025")

        // The same month of two years is two headings.
        let autumn = at(london, 2026, 10, 28, 15)
        #expect(title(at(london, 2026, 10, 10), now: autumn, london) == "October")
        #expect(title(at(london, 2025, 10, 10), now: autumn, london) == "October 2025")
        #expect(key(at(london, 2026, 10, 10), now: autumn, london) != key(at(london, 2025, 10, 10), now: autumn, london))
        #expect(key(at(london, 2026, 10, 10), now: autumn, london) == key(at(london, 2026, 10, 2), now: autumn, london))
    }

    /// New York's clocks go back at 2:00 on Sunday, November 1, 2026: that
    /// Sunday is twenty-five hours long.
    @Test func theLongDayWhenTheClocksGoBack() {
        let now = at(newYork, 2026, 11, 2, 0, 30)
        let saturdayNight = at(newYork, 2026, 10, 31, 23, 45)
        // Under two days in seconds (25 h 45 min), and two days back by the calendar.
        #expect(now.timeIntervalSince(saturdayNight) == 25 * 3600 + 45 * 60)
        #expect(LibraryBuckets.daysBack(saturdayNight, now: now, calendar: newYork) == 2)
        #expect(title(saturdayNight, now: now, newYork) == "Saturday, October 31")

        // Both ends of the long Sunday are one day, yesterday.
        let early = at(newYork, 2026, 11, 1, 0, 30), late = at(newYork, 2026, 11, 1, 23, 30)
        #expect(late.timeIntervalSince(early) == 24 * 3600)
        #expect(title(early, now: now, newYork) == "Yesterday")
        #expect(title(late, now: now, newYork) == "Yesterday")
        #expect(key(early, now: now, newYork) == key(late, now: now, newYork))
    }

    /// And forward at 2:00 on Sunday, March 8, 2026: twenty-three hours.
    @Test func theShortDayWhenTheClocksGoForward() {
        let now = at(newYork, 2026, 3, 9, 0, 10)
        let sundayJustAfterMidnight = at(newYork, 2026, 3, 8, 0, 5)
        // Less than a day in seconds (23 h 5 min), and yesterday by the calendar.
        #expect(now.timeIntervalSince(sundayJustAfterMidnight) == 23 * 3600 + 5 * 60)
        #expect(title(sundayJustAfterMidnight, now: now, newYork) == "Yesterday")
        #expect(title(at(newYork, 2026, 3, 7, 23, 55), now: now, newYork) == "Saturday, March 7")
        #expect(title(at(newYork, 2026, 3, 9, 0, 0), now: now, newYork) == "Today")
    }

    @Test func theSameInstantIsADifferentDayInAnotherTimeZone() {
        // 03:00 in London on the 28th is 23:00 on the 27th in New York.
        let instant = at(london, 2026, 10, 28, 3)
        let now = at(london, 2026, 10, 28, 15)
        #expect(title(instant, now: now, london) == "Today")
        #expect(title(instant, now: now, newYork) == "Yesterday")
    }

    /// The earlier Opal testGroupingKeepsEachDaysOrderAndPutsTheNewestDayFirst; here
    /// the rows of a day are put newest first too.
    @Test func groupsAreNewestFirstAndSoAreTheirRows() {
        let now = at(london, 2026, 10, 28, 15)
        let items = [at(london, 2026, 10, 26, 9), at(london, 2026, 10, 28, 11), at(london, 2026, 10, 26, 18),
                     at(london, 2026, 10, 28, 8)]
        let groups = LibraryBuckets.grouped(items, by: { $0 }, now: now, calendar: london, locale: Self.english)
        #expect(groups.map(\.title) == ["Today", "Monday, October 26"])
        #expect(groups.first?.items == [at(london, 2026, 10, 28, 11), at(london, 2026, 10, 28, 8)])
        #expect(groups.last?.items == [at(london, 2026, 10, 26, 18), at(london, 2026, 10, 26, 9)])
    }

    @Test func aMonthIsOneGroupAndTheYearsStayApart() {
        struct Row: Equatable {
            let name: String
            let at: Date
        }
        let now = at(london, 2026, 10, 28, 15)
        let rows = [
            Row(name: "last October", at: at(london, 2025, 10, 20)),
            Row(name: "early October", at: at(london, 2026, 10, 3)),
            Row(name: "today", at: at(london, 2026, 10, 28, 9)),
            Row(name: "September", at: at(london, 2026, 9, 12)),
            Row(name: "mid October", at: at(london, 2026, 10, 15)),
            Row(name: "yesterday", at: at(london, 2026, 10, 27, 9)),
        ]
        let groups = LibraryBuckets.grouped(rows, by: \.at, now: now, calendar: london, locale: Self.english)
        #expect(groups.map(\.title) == ["Today", "Yesterday", "October", "September", "October 2025"])
        #expect(groups.map { $0.items.map(\.name) }
                == [["today"], ["yesterday"], ["mid October", "early October"], ["September"], ["last October"]])
    }

    @Test func rowsOfTheSameInstantKeepTheirOrderAndNothingGroupsToNothing() {
        struct Row: Equatable {
            let name: String
            let at: Date
        }
        let now = at(london, 2026, 10, 28, 15)
        let instant = at(london, 2026, 10, 28, 9)
        let rows = [Row(name: "first", at: instant), Row(name: "second", at: instant), Row(name: "third", at: instant)]
        let groups = LibraryBuckets.grouped(rows, by: \.at, now: now, calendar: london, locale: Self.english)
        #expect(groups.count == 1)
        #expect(groups.first?.items.map(\.name) == ["first", "second", "third"])
        #expect(LibraryBuckets.grouped([Row](), by: \.at, now: now, calendar: london, locale: Self.english).isEmpty)
    }

    @Test func theHeadingsAreInTheLanguageAskedForNotTheCalendars() {
        var french = london
        french.locale = Locale(identifier: "fr_FR")
        let now = at(london, 2026, 10, 28, 15)
        #expect(LibraryBuckets.bucket(at(london, 2026, 9, 12), now: now, calendar: french, locale: Self.english).title == "September")
        #expect(LibraryBuckets.bucket(at(london, 2026, 9, 12), now: now, calendar: french).title == "September",
                "English unless asked otherwise")
    }
}
