import AppKit
import SwiftUI

// The Library's History: every page visited in this profile, as the diary
// keeps them (Diary.swift), a page of rows at a time as the list is scrolled.
// Narrowed by when (today, this week, this month, any time), put in order
// by date, by site or by how often a page was visited, searched by the
// words in a title or an address; a page opened again where you are or in a
// tab behind, taken out of the history with ⌘Z to bring it back, and the
// whole history cleared after a yes.
//
// This file is the list that asks the diary, the section as drawn, and the
// window's side of it. The rows, the filters and the paging as values are
// LibraryHistoryModel.swift.
//
// The section follows the Archive's (LibraryArchive.swift, ported from
// the earlier Opal: search-browser/Sources/Opal/LibraryArchive.swift and
// LibraryHistory.swift, the filters over the list, a row lit under the
// pointer with what it offers; (c) 2026 Office Commun, MIT), redrawn to
// this browser's design: chips for when and for the order, one line a row.

/// History's rows as the Library holds them: what the diary has handed
/// over so far for the span and the words asked about, and in the order
/// picked. One for each window (LibraryState.history).
///
/// Observed as LibraryState is (docs/state-observation.md): everything a
/// body draws is in `shown`, read through `drawn`.
@MainActor @Observable
final class LibraryHistoryList {
    /// Rows asked for at a time while the list is in order of date.
    static let page = 80
    /// The most rows put in order by site or by visits: the span has to be
    /// in before either is right, and this is as much of it as is read.
    static let span = 20_000

    struct Shown {
        var filter = LibraryHistoryModel.Filter()
        /// The rows listed, in the filter's order.
        var rows: [LibraryHistoryRow] = []
        /// The diary has answered at least once.
        var asked = false
        /// It has no more rows of this span to hand over.
        var ended = false
        /// An answer is on its way.
        var loading = false
        /// Nothing listed, and nothing in the diary at all: no history yet.
        var barren = false
        /// The profiles to pick among, when there is more than one.
        var profiles: [LibraryHistoryModel.Profile] = []
    }

    private(set) var shown = Shown() {
        didSet { settled &+= 1 }
    }
    /// See LibraryState.settled: a body run inside a change is told again.
    private(set) var settled = 0

    var drawn: Shown {
        _ = settled
        return shown
    }

    /// The diary asked: the store's, or a test's own.
    @ObservationIgnored var diary: Diary = .shared
    @ObservationIgnored var now: () -> Date = { Date() }
    /// How long the keys are waited on before the diary is asked.
    @ObservationIgnored var pause: TimeInterval = 0.12

    /// The rows as the diary handed them over, newest first.
    @ObservationIgnored private var loaded: [LibraryHistoryRow] = []
    /// The oldest row handed over, listed or not: where the next page starts.
    @ObservationIgnored private var cursor: Date?
    /// Counts what is asked, so an answer to an earlier question is dropped.
    @ObservationIgnored private var question = 0
    /// The last answer was the whole span's, as By site and Most visited need.
    @ObservationIgnored private var whole = false
    @ObservationIgnored private var waiting: DispatchWorkItem?
    /// The diary's news of new visits while the section is in sight, and
    /// the reload they wait on.
    @ObservationIgnored private var watch: Diary.Watch?
    @ObservationIgnored private var refresh: DispatchWorkItem?
    /// How long after the last new visit the list is asked again: a second
    /// in order of date (Lilo holds its history writes a second too), longer
    /// for the orders that read the whole span.
    @ObservationIgnored var settle: (date: TimeInterval, whole: TimeInterval) = (1, 5)
    /// The profiles there are: the spaces', or a test's own.
    @ObservationIgnored var readProfiles: () -> [LibraryHistoryModel.Profile] = { LibraryHistoryModel.profiles(Spaces.read(), saved: Profiles.saved()) }
    /// The window's profile has been picked once, as the section first came up.
    @ObservationIgnored private var started = false

    var filter: LibraryHistoryModel.Filter { shown.filter }

    func pick(_ when: LibraryHistoryModel.When) {
        var next = shown.filter
        next.when = when
        set(next)
    }

    func pick(_ sort: LibraryHistoryModel.Sort) {
        var next = shown.filter
        next.sort = sort
        set(next)
    }

    /// Whose history is listed: one profile's, or every profile's (nil).
    func pick(profile: UUID?) {
        var next = shown.filter
        next.profile = profile
        set(next)
    }

    /// The section comes up in a window: the profiles read again, and the
    /// first time, the window's own picked, when there is more than one.
    func start(in space: UUID) {
        let all = readProfiles()
        shown.profiles = all.count > 1 ? all : []
        if !started {
            started = true
            if all.count > 1, let mine = all.first(where: { $0.spaces.contains(space) }) {
                shown.filter.profile = mine.id
            }
        }
        // A profile whose spaces are all gone: every profile's again.
        if let picked = shown.filter.profile, !all.contains(where: { $0.id == picked }) {
            shown.filter.profile = nil
        }
    }

    /// The diary's side of the profile picked.
    private func scope(_ profile: UUID?) -> Diary.SpaceScope? {
        guard let profile else { return nil }
        return shown.profiles.first { $0.id == profile }?.scope
    }

    /// The words typed. What is listed narrows at once to the rows that
    /// have them; the diary is asked a moment after the last key.
    func type(_ query: String) {
        var next = shown.filter
        next.query = query
        set(next, soon: true)
    }

    /// The section comes up, or the history changed under it: asked again,
    /// for as many rows as were listed.
    func reload(query: String? = nil) {
        if let query { shown.filter.query = query }
        load(atLeast: loaded.count)
    }

    /// While the section is in sight, visits made since come into it,
    /// without the section being opened again (A3 left it standing still).
    func follow(_ on: Bool) {
        if on {
            guard watch == nil else { return }
            watch = diary.watchVisits { [weak self] in
                Task { @MainActor [weak self] in self?.visitsChanged() }
            }
        } else {
            watch?.cancel()
            watch = nil
            refresh?.cancel()
            refresh = nil
        }
    }

    private func visitsChanged() {
        guard watch != nil else { return }
        refresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        refresh = work
        let wait = shown.filter.listed.sort == .date ? settle.date : settle.whole
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func set(_ filter: LibraryHistoryModel.Filter, soon: Bool = false) {
        let was = shown.filter.listed
        guard filter != shown.filter else { return }
        shown.filter = filter
        let listed = filter.listed
        let wider = listed.sort != .date && !shown.ended && !whole
        guard !shown.asked || was.when != listed.when || was.words != listed.words || was.profile != listed.profile || wider else {
            arrange()
            return
        }
        // What is here already, in the new order and narrowed by the new
        // words, until the diary answers.
        arrange()
        if soon, pause > 0 {
            waiting?.cancel()
            // Whatever is on its way answers another question.
            question += 1
            shown.loading = true
            let work = DispatchWorkItem { [weak self] in self?.load() }
            waiting = work
            DispatchQueue.main.asyncAfter(deadline: .now() + pause, execute: work)
        } else {
            load()
        }
    }

    private func load(atLeast: Int = 0) {
        waiting?.cancel()
        waiting = nil
        question += 1
        let asked = question
        let filter = shown.filter.listed
        let all = filter.sort != .date
        let page = LibraryHistoryModel.firstPage(when: filter.when, now: now(),
                                                 limit: all ? Self.span : max(Self.page, atLeast))
        shown.loading = true
        let profile = scope(filter.profile)
        diary.list(before: page.before, from: page.from, words: filter.searching ? filter.words : nil, profile: profile,
                   limit: page.limit) { [weak self] rows in
            guard let self, self.question == asked else { return }
            let got = rows.compactMap(LibraryHistoryRow.init(diary:))
            self.whole = all
            self.cursor = LibraryHistoryModel.oldest(got)
            self.loaded = LibraryHistoryModel.appended([], got)
            let ended = LibraryHistoryModel.ended(rows.count, limit: page.limit)
            // Nothing in a span, or for the words: is there any at all?
            guard got.isEmpty, filter.when != .any || filter.searching else {
                self.took(ended: ended, barren: got.isEmpty)
                return
            }
            self.diary.list(before: nil, profile: profile, limit: 1) { [weak self] any in
                guard let self, self.question == asked else { return }
                self.took(ended: ended, barren: any.isEmpty)
            }
        }
    }

    /// The next page, as the list's foot comes into sight. By date only:
    /// the other orders have the span whole, or as much as is read of it.
    func more() {
        let filter = shown.filter.listed
        guard shown.asked, !shown.ended, !shown.loading, filter.sort == .date,
              let page = LibraryHistoryModel.nextPage(before: cursor, when: filter.when, now: now(), limit: Self.page) else { return }
        let asked = question
        let had = loaded.count
        shown.loading = true
        diary.list(before: page.before, from: page.from, words: filter.searching ? filter.words : nil, profile: scope(filter.profile),
                   limit: page.limit) { [weak self] rows in
            guard let self, self.question == asked else { return }
            let got = rows.compactMap(LibraryHistoryRow.init(diary:))
            self.cursor = LibraryHistoryModel.oldest(got, before: self.cursor)
            self.loaded = LibraryHistoryModel.appended(self.loaded, got)
            self.took(ended: LibraryHistoryModel.ended(rows.count, limit: page.limit), barren: false)
            // A page of nothing but the second halves of days listed
            // already: nothing new to scroll to, so the next is asked for.
            if self.loaded.count == had { self.more() }
        }
    }

    private func took(ended: Bool, barren: Bool) {
        var next = shown
        next.asked = true
        next.ended = ended
        next.loading = false
        next.barren = barren
        next.rows = LibraryHistoryModel.rows(loaded, filter: next.filter.listed, now: now())
        shown = next
    }

    private func arrange() {
        shown.rows = LibraryHistoryModel.rows(loaded, filter: shown.filter.listed, now: now())
    }

    /// A page taken out of the history: its rows gone from the list at
    /// once, every day's.
    func drop(key: String) {
        loaded.removeAll { $0.key == key }
        arrange()
    }
}

/// What History says around its rows.
enum LibraryHistory {
    /// The line under the search: how many were found, so far.
    /// The line under the title: whose history is listed, when there are
    /// profiles to pick among.
    static func subtitle(_ profile: UUID?, among profiles: [LibraryHistoryModel.Profile]) -> String {
        guard !profiles.isEmpty else { return LibrarySection.history.subtitle }
        guard let picked = profiles.first(where: { $0.id == profile }) else { return "Every page you visited, in every profile." }
        return "Every page you visited in \(picked.name)."
    }

    static func count(_ results: Int, more: Bool = false) -> String {
        more ? "\(results)+ results" : LibraryArchive.count(results)
    }

    /// What the section says with nothing listed: no history at all, or
    /// none in the span picked. A search that found nothing says what every
    /// section says (LibrarySectionView.empty).
    static func empty(_ filter: LibraryHistoryModel.Filter, barren: Bool) -> (title: String, detail: String) {
        if filter.searching || barren { return LibrarySectionView.empty(.history, searching: filter.searching) }
        switch filter.when {
        case .today: return ("No pages today", "")
        case .week: return ("No pages this week", "")
        case .month: return ("No pages this month", "")
        case .any: return LibrarySectionView.empty(.history, searching: false)
        }
    }

    /// What a row ends in: when it was visited, or by visits, how often.
    /// Under a site's heading no day is named above it, so only today's
    /// say the time and the rest say their day.
    static func trailing(_ row: LibraryHistoryRow, sort: LibraryHistoryModel.Sort, now: Date = Date(),
                         calendar: Calendar = .current) -> String {
        switch sort {
        case .date: return LibraryArchive.time(row.at, now: now, calendar: calendar)
        case .site:
            if LibraryBuckets.daysBack(row.at, now: now, calendar: calendar) < 1 {
                return row.at.englishFormatted(date: .omitted, time: .shortened)
            }
            return row.at.formatted(AppDates.dateTime.month(.abbreviated).day())
        case .visits: return row.visits == 1 ? "1 visit" : "\(row.visits) visits"
        }
    }

    /// Under a list put in order from only part of a long span.
    static func partial(_ rows: Int) -> String {
        "The \(rows.formatted(.number.locale(AppDates.locale))) most recent visits."
    }
}

extension Browser {
    /// A row clicked: the page in the tab you are on, and the Library put
    /// away to show it. With ⌘ held or the middle button it opens behind,
    /// as a bookmark does (`visit`), and the Library stays.
    func openHistory(_ row: LibraryHistoryRow) {
        guard let url = URL(string: row.url) else { return }
        let beside = Browser.beside(NSApp.currentEvent)
        visit(url)
        if beside != false { closeLibrary() }
    }

    /// Open in New Tab: behind, the Library still up.
    func openHistoryBehind(_ row: LibraryHistoryRow) {
        guard let url = URL(string: row.url) else { return }
        _ = open(url, foreground: false, from: active)
    }

    /// Remove from History: the page gone from the diary and from what the
    /// address field finishes from, every visit of it, with ⌘Z or the
    /// corner's Undo to bring it back (PlacePicks, `undoable`).
    func removeFromHistory(_ row: LibraryHistoryRow) {
        guard let url = URL(string: row.url) else { return }
        let list = library.history
        list.drop(key: row.key)
        let gone = history.take([History.key(for: url)])
        list.diary.take(keys: [row.key]) { [weak self] taken in
            guard let self else { return }
            self.undoable("Removed from History", mark: "trash") { [weak self, weak list] in
                self?.history.putBack(gone)
                list?.diary.giveBack(taken) { [weak list] in list?.reload() }
            }
        }
    }

    /// Clear history…: asked as Settings asks it, and then all of it
    /// (`clearHistory`), or with a profile picked, that profile's
    /// (`clearHistory(of:)`).
    func askClearHistory(_ profile: LibraryHistoryModel.Profile? = nil) {
        Task { @MainActor [weak self] in
            let yes = await Questions.shared.ask(profile.map { profile in
                Question(title: "Clear \u{201C}\(profile.name)\u{201D}\u{2019}s history?",
                         detail: "Remove this profile\u{2019}s browsing history from this Mac. Pages also visited in another profile stay there. Bookmarks and passwords are kept.",
                         glyph: "clock", yes: "Clear History", danger: true)
            } ?? Question(
                title: "Clear all your history?", detail: "Remove all browsing history from this Mac. Bookmarks and passwords are kept.",
                glyph: "clock", yes: "Clear History", danger: true
            ))
            guard yes, let self else { return }
            if let profile {
                self.clearHistory(of: profile)
            } else {
                self.clearHistory()
                self.library.history.reload()
            }
        }
    }

    /// One profile's history: what the address field finishes from in it,
    /// and its visits in the diary (Diary.forget(_:then:)). The Archive,
    /// agents' findings and site data are every profile's: Clear All's.
    func clearHistory(of profile: LibraryHistoryModel.Profile, on corner: Toaster? = nil) {
        let record = History.profile(profile.id)
        record.forget()
        Diary.shared.forget(profile.scope) { gone in
            Task { @MainActor [weak self] in
                let whole = await record.flush() && gone
                guard let self else { return }
                self.library.history.reload()
                self.announce(whole ? "History cleared for \(profile.name)" : "Some history could not be cleared",
                              mark: "clock.arrow.circlepath", feedback: whole ? .success : nil, on: corner)
            }
        }
    }
}

/// The History section: its header and search, the chips, and the rows
/// under their days, their sites, or in one list by visits.
struct LibraryHistoryView: View {
    let browser: Browser
    let state: LibraryState
    /// How wide the section is, for what a row has room to say.
    @State private var width: CGFloat = 0

    var body: some View {
        let section = LibrarySection.history
        let list = state.history
        let shown = list.drawn
        let query = state.search(in: section)
        let searching = shown.filter.searching
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader(title: section.title, subtitle: LibraryHistory.subtitle(shown.filter.profile, among: shown.profiles)) {
                LibrarySearch(text: Binding(get: { state.search(in: section) }, set: { state.queries[section] = $0 }),
                              prompt: "Search " + section.title.lowercased())
            }
            .padding(.bottom, 12)
            if searching {
                // Nothing found says so in the middle of the section, once.
                if !shown.rows.isEmpty, !shown.loading {
                    Text(LibraryHistory.count(shown.rows.count, more: !shown.ended))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.muted)
                }
            } else if shown.asked, !shown.barren {
                chips(shown.filter, list: list)
            }
            if !shown.rows.isEmpty {
                rows(shown, list: list)
            } else if shown.asked, !shown.loading {
                let words = LibraryHistory.empty(shown.filter, barren: shown.barren)
                LibraryEmpty(symbol: section.symbol, title: words.title, detail: words.detail)
            } else {
                Spacer(minLength: 0)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Asked as the section comes up, so a page visited since the last
        // time is in it, and again as the words change.
        .onAppear {
            list.start(in: browser.spaceID)
            list.reload(query: query)
            list.follow(true)
        }
        .onDisappear { list.follow(false) }
        .onChange(of: query) { _, text in list.type(text) }
    }

    /// When, a hairline, the order, and Clear at the far end; in a narrow
    /// window the order goes under.
    private func chips(_ filter: LibraryHistoryModel.Filter, list: LibraryHistoryList) -> some View {
        let when = HStack(spacing: 6) {
            ForEach(LibraryHistoryModel.When.allCases, id: \.self) { each in
                LibraryChip(each.title, on: filter.when == each) { list.pick(each) }
            }
        }
        let sort = HStack(spacing: 6) {
            ForEach(LibraryHistoryModel.Sort.allCases, id: \.self) { each in
                LibraryChip(each.title, on: filter.sort == each) { list.pick(each) }
            }
        }
        let choices = list.drawn.profiles
        let picked = choices.first { $0.id == filter.profile }
        let profiles = HStack(spacing: 6) {
            LibraryChip("All", on: filter.profile == nil) { list.pick(profile: nil) }
            ForEach(choices) { each in
                LibraryChip(each.name, on: filter.profile == each.id) { list.pick(profile: each.id) }
            }
        }
        let clear = LibraryChip("Clear history…", on: false) { browser.askClearHistory(picked) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                if !choices.isEmpty {
                    profiles
                    Rectangle().fill(Palette.hairline).frame(width: 1, height: 18).padding(.horizontal, 6)
                }
                when
                Rectangle().fill(Palette.hairline).frame(width: 1, height: 18).padding(.horizontal, 6)
                sort
                Spacer(minLength: 8)
                clear
            }
            VStack(alignment: .leading, spacing: 6) {
                if !choices.isEmpty { profiles }
                HStack(spacing: 6) {
                    when
                    Spacer(minLength: 8)
                    clear
                }
                sort
            }
        }
    }

    private func rows(_ shown: LibraryHistoryList.Shown, list: LibraryHistoryList) -> some View {
        let now = Date()
        let filter = shown.filter.listed
        // The headings in the app's own dates (AppDates), as the Archive's.
        let groups = LibraryHistoryModel.grouped(shown.rows, sort: filter.sort, now: now, locale: AppDates.locale)
        let sited = width == 0 || width >= 520
        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.title) { _, group in
                    LibraryLabel(group.title)
                        .padding(.horizontal, 10)
                        .padding(.top, 16)
                        .padding(.bottom, 6)
                    ForEach(group.rows) { row in
                        HistoryLine(row: row, trailing: LibraryHistory.trailing(row, sort: filter.sort, now: now), sited: sited,
                                    open: { browser.openHistory(row) },
                                    behind: { browser.openHistoryBehind(row) },
                                    remove: { browser.removeFromHistory(row) })
                    }
                }
                if !shown.ended {
                    if filter.sort == .date {
                        // The list's foot in sight: the next page. A new
                        // one after each, so a short page asks on.
                        Color.clear
                            .frame(height: 1)
                            .onAppear { list.more() }
                            .id(shown.rows.count)
                    } else {
                        Text(LibraryHistory.partial(LibraryHistoryList.span))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 10)
                            .padding(.top, 12)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        // From the top again for another span, another order, a search.
        .id("\(filter.when.rawValue).\(filter.sort.rawValue).\(filter.searching)")
    }
}

/// One line: the site's icon, the page's title, its site, and when it was
/// visited; under the pointer, Open in New Tab and Remove where the time
/// was. A click anywhere else on it opens the page.
///
/// The line is a button, and the two under the pointer stand over it, not
/// in it: a button in a button hears nothing (ArchiveLine).
struct HistoryLine: View {
    let row: LibraryHistoryRow
    /// The time, the day, or how many visits.
    let trailing: String
    /// Whether there is room for the site.
    let sited: Bool
    let open: () -> Void
    let behind: () -> Void
    let remove: () -> Void
    @State private var hovering: Bool

    static let height: CGFloat = 38

    /// `hot`: drawn as under the pointer from the start, for a picture of it.
    init(row: LibraryHistoryRow, trailing: String, sited: Bool, hot: Bool = false,
         open: @escaping () -> Void, behind: @escaping () -> Void, remove: @escaping () -> Void) {
        self.row = row
        self.trailing = trailing
        self.sited = sited
        self.open = open
        self.behind = behind
        self.remove = remove
        _hovering = State(initialValue: hot)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: open) {
                HStack(spacing: 12) {
                    icon
                    Text(row.label)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if sited {
                        Text(row.site)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 190, alignment: .leading)
                    }
                    if hovering {
                        // Their room, kept in the line: they stand over it.
                        actions.hidden()
                    } else {
                        Text(trailing)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(width: 64, alignment: .trailing)
                    }
                }
                .frame(height: Self.height)
                .libraryRow(lit: hovering)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAction(named: "Open in New Tab", behind)
            .accessibilityAction(named: "Remove from History", remove)
            if hovering {
                actions.padding(.horizontal, 10)
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open", action: open)
            Button("Open in New Tab", action: behind)
            Divider()
            Button("Remove from History", action: remove)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button("Open in New Tab", action: behind)
                .buttonStyle(.opal(.secondary, .small))
            Button("Remove", action: remove)
                .buttonStyle(.opal(.secondary, .small))
                .accessibilityLabel("Remove from History")
        }
        .fixedSize()
    }

    @ViewBuilder
    private var icon: some View {
        if let url = URL(string: row.url) {
            PlacePageMark(url: url)
        } else {
            Mark(icon: nil, letter: row.site.first.map { String($0).uppercased() } ?? "", size: Omnibox.tile - 4)
                .frame(width: Omnibox.tile, height: Omnibox.tile)
        }
    }

    private var label: String {
        [row.label, row.site, trailing].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
