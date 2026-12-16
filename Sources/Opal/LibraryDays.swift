import Foundation

// The headings the Library's lists are cut under, one rule for the Archive,
// History and Downloads so the three never disagree about where a day ends:
// Today, Yesterday, the five days before that each under its weekday and
// date ("Monday, October 26"), then a month's name, with its year when it is
// not this year's ("October", "December 2025").
//
// Days are counted between the starts of the two days, never in seconds, so
// the hour lost or gained to daylight saving cannot move a row to the day
// before or after.
//
// Where this came from:
// - Vane, Sources/Vane/LibraryWindow.swift: `Library.bucket`, `bucketKey`,
//   `daysBack` and `grouped`, and `DateText` in HistoryWindow.swift for the
//   kept formatters. (c) 2026 Nuh Naci Kusculu, MIT. Vane heads its groups
//   "3 days ago" and "1 week ago"; the headings here are the ones named above.
// - The earlier Opal, search-browser/Sources/Opal/LibraryParts.swift: `LibraryDays`, the weekday for
//   the days of the past week. (c) 2026 Office Commun, MIT.
//
// Named LibraryBuckets, not LibraryDays: the Library's parts
// (LibraryParts.swift) carry the earlier Opal's `LibraryDays` as it was, a heading per
// day and no months, and two types of one name do not build. When the lists
// are cut by this one, that one can go.

enum LibraryBuckets {
    /// The language the headings are written in. The app's dates are
    /// English whatever the Mac's language (AppDates in
    /// EnglishFormatting.swift); the callers there can pass `AppDates.locale`.
    static let locale = Locale(identifier: "en_US")

    /// Whole days from `date` back from `now`, counted between the two days.
    static func daysBack(_ date: Date, now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// The heading as a number nothing has to be formatted to work out: two
    /// dates under one heading share it. 0 today (and anything dated ahead),
    /// 1 to 6 the days before, then one for each month of each year, so
    /// October 2025 and October 2026 are never one group.
    static func bucketKey(_ date: Date, now: Date, calendar: Calendar) -> Int {
        let days = daysBack(date, now: now, calendar: calendar)
        switch days {
        case ..<1: return 0
        case 1...6: return days
        default: return 1000 + calendar.component(.year, from: date) * 12 + calendar.component(.month, from: date)
        }
    }

    /// The heading a date falls under, and its key.
    static func bucket(_ date: Date, now: Date = Date(), calendar: Calendar = .current,
                       locale: Locale = LibraryBuckets.locale) -> (key: Int, title: String) {
        let days = daysBack(date, now: now, calendar: calendar)
        let key = bucketKey(date, now: now, calendar: calendar)
        switch days {
        case ..<1:
            return (key, "Today")
        case 1:
            return (key, "Yesterday")
        case 2...6:
            return (key, text(date, template: "EEEEMMMMd", calendar: calendar, locale: locale))
        default:
            let thisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return (key, text(date, template: thisYear ? "MMMM" : "MMMMy", calendar: calendar, locale: locale))
        }
    }

    /// Rows under the heading they belong to, newest first, the headings
    /// too. Rows of the same instant keep the order they came in. The name
    /// of a heading is written once per group, not once per row: a list
    /// regrouped at every keystroke would otherwise spend its time formatting.
    static func grouped<T>(_ items: [T], by date: (T) -> Date, now: Date = Date(), calendar: Calendar = .current,
                           locale: Locale = LibraryBuckets.locale) -> [(title: String, items: [T])] {
        let dated = items.enumerated()
            .map { (offset: $0.offset, at: date($0.element), item: $0.element) }
            .sorted { $0.at != $1.at ? $0.at > $1.at : $0.offset < $1.offset }
        var groups: [(title: String, items: [T])] = []
        var last: Int?
        for row in dated {
            let key = bucketKey(row.at, now: now, calendar: calendar)
            if key != last {
                groups.append((title: bucket(row.at, now: now, calendar: calendar, locale: locale).title, items: []))
                last = key
            }
            groups[groups.count - 1].items.append(row.item)
        }
        return groups
    }

    // MARK: - the words

    private static let lock = NSLock()
    private static var formatters: [String: DateFormatter] = [:]

    /// A date written to a template in the calendar's own time zone, the
    /// formatter kept: making one costs far more than using it.
    private static func text(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let name = "\(template)|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)"
        lock.lock()
        defer { lock.unlock() }
        if let kept = formatters[name] { return kept.string(from: date) }
        // The calendar may carry a language of its own: the headings are in
        // one language, the one asked for.
        var worded = calendar
        worded.locale = locale
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = worded
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        formatters[name] = formatter
        return formatter.string(from: date)
    }
}
