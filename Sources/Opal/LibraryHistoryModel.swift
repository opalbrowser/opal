import Foundation

// The Library's History, as values: the rows it lists, narrowed by When
// (today, this week, this month, any time) and by the words typed, and put
// in order by date, by site or by how often a page was visited. Nothing here
// knows the diary or a window; it is given rows and gives rows back.
//
// Where the rows come from. The diary lists pages newest first, one row per
// page per day, a page of rows at a time:
//
//     Diary.shared.list(before:from:to:host:words:limit:done:)   Sources/Opal/Diary.swift
//
// Each row is a dictionary made by `Diary.item` with the keys "key", "at"
// (milliseconds since 1970), "count", "url", "title", "host" and "shot";
// `LibraryHistoryRow(diary:)` reads one. The list that asks for them, a
// page as it is scrolled to, is LibraryHistoryList (LibraryHistory.swift):
// `firstPage`, then `nextPage(before:)` with the oldest row the diary has
// handed over so far, which is how the field's History place pages too
// (Browser.askHistory, Places.swift). A page whose day straddles the cut
// comes back once more with its earlier visits, which `appended` drops. By
// site and Most visited put the whole span in order, so they are right only
// once the span is in; By date is right page by page. The words typed are
// looked for by the diary, in titles and addresses (`words:`), and again
// here, so a row handed over is one the list would keep.
//
// Where this came from:
// - The earlier Opal, search-browser/Sources/Opal/LibraryHistory.swift: `HistoryFilter` (When and its
//   start, Sort), `LibraryHistory.rows` and `grouped`. (c) 2026 Office
//   Commun, MIT. The earlier Opal's rows are one per page (History.Trace); the diary's
//   are one per page per day, so By Site and Most Visited first make them
//   one per page (`pages`).
// - Vane, Sources/Vane/LibraryWindow.swift: `Library.matches`, the search
//   that ignores case and accents. (c) 2026 Nuh Naci Kusculu, MIT.

/// One line of History: a page on a day it was visited.
struct LibraryHistoryRow: Identifiable, Equatable, Sendable {
    /// The page's key in the diary: the same page on two days has one key.
    var key: String
    var url: String
    var title: String
    var host: String
    /// The last visit the row stands for.
    var at: Date
    /// How many visits it stands for.
    var visits: Int

    init(key: String? = nil, url: String, title: String, host: String? = nil, at: Date, visits: Int = 1) {
        self.key = key ?? url
        self.url = url
        self.title = title
        self.host = host ?? URL(string: url)?.host() ?? ""
        self.at = at
        self.visits = visits
    }

    /// A row as `Diary.list` hands it over; nil for one with no address.
    init?(diary row: [String: Any]) {
        guard let url = row["url"] as? String, !url.isEmpty else { return nil }
        let count = (row["count"] as? Int64).map { Int($0) } ?? (row["count"] as? Int) ?? 1
        self.init(key: (row["key"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  url: url,
                  title: row["title"] as? String ?? "",
                  host: (row["host"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  at: Date(timeIntervalSince1970: (row["at"] as? Double ?? 0) / 1000),
                  visits: max(1, count))
    }

    /// The page and the second it was last visited: one per row of the list.
    var id: String { "\(key)@\(Int(at.timeIntervalSince1970))" }

    /// The site it is on: the host without its "www.", or the address when
    /// it has no host.
    var site: String {
        let host = host.lowercased()
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return bare.isEmpty ? url : bare
    }

    /// What the row is called: the page's title, or its site.
    var label: String { title.isEmpty ? site : title }
}

enum LibraryHistoryModel {
    /// How far back the list reaches.
    enum When: String, CaseIterable, Sendable {
        case today, week, month, any

        var title: String {
            switch self {
            case .today: return "Today"
            case .week: return "This week"
            case .month: return "This month"
            case .any: return "Any time"
            }
        }

        /// The earliest visit it keeps: the start of today, of this week as
        /// the calendar counts weeks, of this month. Nil for any time.
        func start(now: Date, calendar: Calendar = .current) -> Date? {
            switch self {
            case .today: return calendar.startOfDay(for: now)
            case .week: return calendar.dateInterval(of: .weekOfYear, for: now)?.start
            case .month: return calendar.dateInterval(of: .month, for: now)?.start
            case .any: return nil
            }
        }
    }

    /// The order of the list.
    enum Sort: String, CaseIterable, Sendable {
        case date, site, visits

        var title: String {
            switch self {
            case .date: return "By date"
            case .site: return "By site"
            case .visits: return "Most visited"
            }
        }
    }

    struct Filter: Equatable, Sendable {
        /// As the section opens: this week's pages, newest first.
        var when: When = .week
        var sort: Sort = .date
        var query = ""
        /// The profile whose history is listed (History by profile); nil
        /// for every profile's.
        var profile: UUID? = nil

        /// The words typed, without the air around them.
        var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

        /// Words are typed: the list is what they find, in all of the
        /// history and newest first, whatever the chips say.
        var searching: Bool { !words.isEmpty }

        /// The span and the order the list is in: the chips', or while
        /// searching, any time and by date.
        var listed: Filter { searching ? Filter(when: .any, sort: .date, query: query, profile: profile) : self }
    }

    // MARK: - profiles

    /// A browsing profile's history, as the picker offers it: the sign-ins
    /// some spaces share (Space.profileID), named for the space that is
    /// theirs, or the first of them. As Vane's history picker (MIT,
    /// HistoryWindow.swift) chooses among its profiles.
    struct Profile: Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let spaces: [UUID]

        /// The diary's side: these spaces' visits, and for the first
        /// profile, the one spaces without sign-ins of their own share,
        /// the visits written down with no space too.
        var scope: Diary.SpaceScope {
            Diary.SpaceScope(spaces: spaces.map(\.uuidString), unspaced: id == Space.firstID)
        }
    }

    /// The profiles among the spaces, in the spaces' order, under the names
    /// Settings › Profiles gives them (Profiles.listed). One with no space
    /// in it has no visits to show and gets no chip.
    static func profiles(_ spaces: [Space], saved: [BrowsingProfile] = []) -> [Profile] {
        Profiles.listed(spaces, saved: saved).filter { !$0.spaces.isEmpty }
            .map { Profile(id: $0.id, name: $0.name, spaces: $0.spaces.map(\.id)) }
    }

    // MARK: - the rows

    /// Every word typed is in the title or the address, whatever the case
    /// or the accents. No words match everything.
    static func matches(_ row: LibraryHistoryRow, _ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        let fields = [row.title, row.url, row.host]
        let loosely: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return words.allSatisfy { word in fields.contains { $0.range(of: word, options: loosely) != nil } }
    }

    /// The rows the filter keeps, in its order: newest first; site by site
    /// in the alphabet, newest first within each; most visited first. By
    /// site and by visits a page is one row however many days it was
    /// visited on.
    static func rows(_ rows: [LibraryHistoryRow], filter: Filter, now: Date = Date(),
                     calendar: Calendar = .current) -> [LibraryHistoryRow] {
        let start = filter.when.start(now: now, calendar: calendar)
        let kept = rows.filter { row in (start.map { row.at >= $0 } ?? true) && matches(row, filter.query) }
        switch filter.sort {
        case .date:
            return ordered(kept) { a, b in a.at == b.at ? nil : a.at > b.at }
        case .site:
            return ordered(pages(kept)) { a, b in
                if a.site != b.site { return a.site < b.site }
                return a.at == b.at ? nil : a.at > b.at
            }
        case .visits:
            return ordered(pages(kept)) { a, b in
                if a.visits != b.visits { return a.visits > b.visits }
                return a.at == b.at ? nil : a.at > b.at
            }
        }
    }

    /// One row per page: its visits added up, and the rest from the day it
    /// was last visited. In the order the pages first appear.
    static func pages(_ rows: [LibraryHistoryRow]) -> [LibraryHistoryRow] {
        var order: [String] = []
        var byKey: [String: LibraryHistoryRow] = [:]
        for row in rows {
            guard var page = byKey[row.key] else {
                order.append(row.key)
                byKey[row.key] = row
                continue
            }
            let visits = page.visits + row.visits
            if row.at > page.at { page = row }
            page.visits = visits
            byKey[row.key] = page
        }
        return order.compactMap { byKey[$0] }
    }

    /// The rows under their headings: each day by date (LibraryBuckets), each
    /// site by site, one list by visits. The rows as `rows(_:filter:)` left
    /// them.
    static func grouped(_ rows: [LibraryHistoryRow], sort: Sort, now: Date = Date(), calendar: Calendar = .current,
                        locale: Locale = LibraryBuckets.locale) -> [(title: String, rows: [LibraryHistoryRow])] {
        switch sort {
        case .date:
            return LibraryBuckets.grouped(rows, by: { $0.at }, now: now, calendar: calendar, locale: locale)
                .map { (title: $0.title, rows: $0.items) }
        case .site:
            var order: [String] = []
            var bySite: [String: [LibraryHistoryRow]] = [:]
            for row in rows {
                if bySite[row.site] == nil { order.append(row.site) }
                bySite[row.site, default: []].append(row)
            }
            return order.map { (title: $0, rows: bySite[$0] ?? []) }
        case .visits:
            return rows.isEmpty ? [] : [(title: "Most visited", rows: rows)]
        }
    }

    /// Sorted, and rows the order does not tell apart left as they came.
    private static func ordered(_ rows: [LibraryHistoryRow],
                                _ before: (LibraryHistoryRow, LibraryHistoryRow) -> Bool?) -> [LibraryHistoryRow] {
        rows.enumerated()
            .sorted { a, b in before(a.element, b.element) ?? (a.offset < b.offset) }
            .map(\.element)
    }

    // MARK: - a page of rows at a time

    /// What to ask `Diary.list` for: `before` and `from` in seconds since
    /// 1970, as it takes them.
    struct Page: Equatable, Sendable {
        var before: Double?
        var from: Double?
        var limit: Int
    }

    /// The newest rows of the span.
    static func firstPage(when: When, now: Date = Date(), calendar: Calendar = .current, limit: Int = 80) -> Page {
        Page(before: nil, from: when.start(now: now, calendar: calendar)?.timeIntervalSince1970, limit: limit)
    }

    /// The rows after the oldest one the diary has handed over; nil while
    /// it has handed over none. The oldest handed over, not the oldest
    /// listed: a page of rows that were all a day's second halves
    /// (`appended` drops them) lists nothing new, and asked for again from
    /// the oldest row listed it would come back the same, for ever.
    static func nextPage(before oldest: Date?, when: When, now: Date = Date(),
                         calendar: Calendar = .current, limit: Int = 80) -> Page? {
        guard let oldest else { return nil }
        return Page(before: oldest.timeIntervalSince1970,
                    from: when.start(now: now, calendar: calendar)?.timeIntervalSince1970, limit: limit)
    }

    /// The oldest of the rows, for `nextPage(before:)`.
    static func oldest(_ rows: [LibraryHistoryRow], before known: Date? = nil) -> Date? {
        ([known].compactMap { $0 } + rows.map(\.at)).min()
    }

    /// A short page is the last one.
    static func ended(_ count: Int, limit: Int) -> Bool { count < limit }

    /// The next page after what is listed, without the page that came back
    /// a second time: the diary gives a page whose day straddles the cut
    /// once more with its earlier visits, and the list has that day's row.
    static func appended(_ listed: [LibraryHistoryRow], _ more: [LibraryHistoryRow],
                         calendar: Calendar = .current) -> [LibraryHistoryRow] {
        func day(_ row: LibraryHistoryRow) -> String {
            "\(row.key)@\(Int(calendar.startOfDay(for: row.at).timeIntervalSince1970))"
        }
        var known = Set(listed.map(day))
        return listed + more.filter { known.insert(day($0)).inserted }
    }
}
