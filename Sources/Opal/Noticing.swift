import AppKit

// What opal notices itself, for the rows under the empty field
// (PLAN-hints.md §4, §5): no agent, no network, no model, only rules and
// arithmetic on this Mac. Each source is a small function of what is
// already in memory, so the field reads a finished list as it opens and
// never waits a frame for it. Hints.compose lays these in with what an
// agent found, in one queue.
//
// Each row says in its gray detail why it is here, in words: "Copied 12s
// ago · Slack", "in 8m · On your calendar", "You open it most Mondays
// around 10 AM". Who noticed it doesn't matter to the person; why it is here
// now does.

/// A link just copied, in any app: where to, when, and in what app (nil
/// in opal itself). Only in memory.
struct CopiedLink: Equatable {
    let url: URL
    let at: Date
    let app: String?
}

@MainActor
final class Noticing {
    static let shared = Noticing()

    private init() {}

    private var browser: Browser? { Agents.shared.browser ?? Clips.shared.browser }

    /// Everything noticed that holds now, in no order: Hints.order sorts.
    func rows(now: Date) -> [Hint] {
        var out: [Hint] = []
        let front = browser?.active.flatMap { $0.isBlank ? nil : $0.address }
        if let copy = Clips.shared.copied,
           let row = Noticing.copied(copy, now: now, front: front, title: browser?.history.title(of: copy.url)) {
            out.append(row)
        }
        // The page just in front on an iPhone of the account (SyncPhone).
        if let page = SyncCenter.shared.phoneOffer(now: now, in: browser) { out.append(SyncPhones.hint(page)) }
        // Only when the Mac already lets opal read the calendars: never asked from here.
        let meetings = Meetings.shared
        if meetings.allowed { out += Noticing.meetings(meetings.list, now: now) }
        out += habitRows(now: now)
        out += taskRows(now: now)
        out += wakeRows(now: now)
        let off = self.off
        // What you promised and what you were promised, each on its day (Promises).
        if !off.kinds.contains(Kind.promises) { out += Promises.shared.rows(now: now) }
        return out.filter { !hiddenToday($0.id, now: now) && !off.hides($0) }
    }

    /// How long ago a mail came, in words: "3:43 AM" today, "yesterday",
    /// "4d".
    nonisolated static func age(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.englishFormatted(date: .omitted, time: .shortened) }
        if calendar.isDate(date, inSameDayAs: now.addingTimeInterval(-86_400)) { return "yesterday" }
        return "\(max(1, Int(now.timeIntervalSince(date) / 86_400)))d"
    }

    /// "in 3h", "tomorrow", "Fri": when something is due, in words.
    nonisolated static func when(_ date: Date, now: Date) -> String {
        let hours = date.timeIntervalSince(now) / 3600
        if hours < 0 { return "was due \(Calendar.current.isDate(date, inSameDayAs: now) ? "today" : "earlier")" }
        if hours < 12 { return "in \(max(1, Int(hours)))h" }
        if Calendar.current.isDateInTomorrow(date) { return "tomorrow" }
        let format = AppDates.formatter()
        format.dateFormat = "EEE"
        return format.string(from: date)
    }

    // MARK: - tasks done

    /// A task asked for in words, done and its answer not opened yet: the
    /// pick itself, not only that it is done, for half a day.
    private func taskRows(now: Date) -> [Hint] {
        let handed = Set(Hints.shared.handed.values)
        return Agents.shared.sessions.filter { session in
            // A row handed over (Do It) says its own task's end itself.
            session.task && session.state == .done && !session.read && !handed.contains(session.id)
                && now.timeIntervalSince(session.ended ?? now) < 12 * 3600
                // A routine's findings are rows of their own: its answer adds one only without them.
                && (Routines.shared.finder(of: session.id)?.found ?? 0) == 0
        }.map { session in
            if let routine = Routines.shared.finder(of: session.id) {
                let pick = TaskAnswer.pick(session.result) ?? routine.name
                return Hint(id: "task." + session.id, icon: .face, title: pick,
                            detail: routine.name + " · " + Routines.stamp(session.ended ?? now, now: now), source: .noticed)
            }
            let title = Folders.title(session.id)
            // The pick, with the task's name before it unless it says it already.
            let first = title.split(separator: " ").first.map { String($0).lowercased() } ?? ""
            let pick = TaskAnswer.pick(session.result).map { $0.lowercased().hasPrefix(first) ? $0 : "\(title): \($0)" } ?? title
            return Hint(id: "task." + session.id, icon: .face, title: pick,
                        detail: "Done " + Hints.ago(session.ended ?? now, now: now), source: .noticed)
        }
    }

    /// A kept plugin's wake, answered and not opened yet: the plugin's name
    /// and the answer's first line, for half a day. Its task kept out of
    /// the tab row; the row opens its chat.
    private func wakeRows(now: Date) -> [Hint] {
        Agents.shared.sessions.filter { session in
            session.boostOrigin != nil && session.quiet && session.parent == nil && session.state == .done && !session.read
                && now.timeIntervalSince(session.ended ?? now) < 12 * 3600
        }.compactMap { session in
            Boosts.headline(session.result).map { line in
                Hint(id: "wake." + session.id, icon: .symbol("puzzlepiece.extension"), title: session.name + ": " + line,
                     detail: "Done " + Hints.ago(session.ended ?? now, now: now), source: .noticed)
            }
        }
    }

    /// A wake's answer, opened: its chat in the column, read.
    func show(woken session: Agents.Session, in browser: Browser) {
        session.read = true
        browser.keepChat(session.id)
        browser.showChat(session.id)
        Hints.shared.compose()
    }

    // MARK: - habits (§5)

    /// Today's habits as last counted, whatever the time; each shows only
    /// in its own window.
    private(set) var habits: [Habit] = []
    private var habitsAt = Date.distantPast
    private var counting = false
    /// Whose history is read changed (OtherHistory): today's habits go, and
    /// are counted again from what may be read now.
    func recountHabits() {
        habits = []
        habitsAt = .distantPast
        Hints.shared.compose()
    }

    /// Visits a test run handed over (hints-visits), in place of the history.
    var visits: [Habits.Visit]? {
        didSet { habitsAt = .distantPast }
    }

    /// A habit whose time it is, unless the place is open in a tab of
    /// yours already (pinned ones among them), you said not to suggest it,
    /// or it was taken or put away today.
    private func habitRows(now: Date) -> [Hint] {
        if now < habitsAt || !Calendar.current.isDate(habitsAt, inSameDayAs: now) {
            countHabits(now: now)
        }
        guard !habits.isEmpty, let browser else { return [] }
        let open = Set(browser.everyTab.compactMap { $0.address?.host().map(Hints.host) })
        let off = offList
        let calendar = Calendar.current
        return habits.filter { habit in
            !open.contains(habit.host) && !off.contains(habit.place) && !openedToday(habit.place, now: now)
                && habit.current(at: now, calendar: calendar)
        }.map { habit in
            Hint(id: "habit." + habit.place, icon: .site(habit.host), title: habit.title ?? habit.place, detail: habit.detail,
                 url: habit.url, source: .habit)
        }
    }

    /// Places opened in opal today, as they are opened: a habit kept stays
    /// kept for the day, even with its tab closed again, without reading
    /// the history for it.
    private var openedToday: (day: Date, places: Set<String>) = (.distantPast, [])

    func opened(_ url: URL) {
        guard let place = Habits.place(url) else { return }
        let day = Calendar.current.startOfDay(for: Hints.now)
        if openedToday.day != day { openedToday = (day, []) }
        guard openedToday.places.insert(place).inserted else { return }
        // A row standing for it goes the next time the field is composed.
        if habits.contains(where: { $0.place == place }) { Hints.shared.compose() }
    }

    private func openedToday(_ place: String, now: Date) -> Bool {
        openedToday.day == Calendar.current.startOfDay(for: now) && openedToday.places.contains(place)
    }

    /// Counted again off the main thread, once a day: habits are made of
    /// the days before today, which don't change, and what is opened today
    /// is followed as it happens (`opened`). Read Opal's diary only;
    /// startup must not open another browser's History.
    func countHabits(now: Date) {
        guard !counting else { return }
        counting = true
        habitsAt = now
        let given = visits
        Task.detached(priority: .utility) {
            let visits = given ?? AgentHistory.visits(days: Habits.history, includingOtherBrowsers: false)
            let found = Habits.find(visits: visits, now: now, calendar: .current)
            await MainActor.run {
                self.counting = false
                guard found != self.habits else { return }
                self.habits = found
                Hints.shared.compose()
            }
        }
    }

    /// Today's habits and why, for the bench.
    func state() -> [String: Any] {
        let now = Hints.now
        let calendar = Calendar.current
        func clock(_ minutes: Int) -> String {
            let value = ((minutes % 1440) + 1440) % 1440
            return String(format: "%02d:%02d", value / 60, value % 60)
        }
        let list: [[String: Any]] = habits.map { habit in
            var out: [String: Any] = ["place": habit.place, "url": habit.url.absoluteString, "detail": habit.detail, "days": habit.days,
                                      "window": clock(habit.center - Habits.half) + "-" + clock(habit.center + Habits.half),
                                      "now": habit.current(at: now, calendar: calendar), "off": offList.contains(habit.place)]
            if let title = habit.title { out["title"] = title }
            if let weekday = habit.weekday { out["weekday"] = weekday }
            return out
        }
        return ["habits": list, "counted": ISO8601DateFormatter().string(from: habitsAt), "given": visits?.count ?? -1,
                "rows": rows(now: now).map(\.id)]
    }

    // MARK: - put away

    /// Rows taken, or put away for the day, and when.
    private var putAway: [String: Date] {
        get {
            (Store.settings.dictionary(forKey: "hints.today") as? [String: Double] ?? [:])
                .mapValues { Date(timeIntervalSince1970: $0) }
        }
        set {
            let now = Hints.now
            // Only today's are worth keeping.
            let kept = newValue.filter { now.timeIntervalSince($0.value) < 86_400 }
            Store.settings.set(kept.mapValues(\.timeIntervalSince1970), forKey: "hints.today")
        }
    }

    private func hiddenToday(_ id: String, now: Date) -> Bool {
        guard let when = putAway[id] else { return false }
        return Calendar.current.isDate(when, inSameDayAs: now)
    }

    /// Not today, or done: back tomorrow, if it still holds. A copied link
    /// put away is gone with it.
    func hideToday(_ hint: Hint) {
        putAway[hint.id] = Hints.now
        if hint.copied != nil { Clips.shared.copied = nil }
        Hints.shared.compose()
    }

    // MARK: - Don't Show Things Like This

    /// What a row of opal's own is a kind of: what Don't Show Things Like
    /// This turns off, said in its menu, in Settings and to the look.
    enum Kind: String, CaseIterable {
        case meeting, copied, task, wake, phone
        case promiseMine = "promise.mine", promiseTheirs = "promise.theirs"

        /// All of promises at once: Settings' switch.
        static let promises = "promise"

        nonisolated static func of(_ hint: Hint) -> Kind? {
            if let kind = hint.kind { return Kind(rawValue: kind) }
            let id = hint.id
            if id.hasPrefix("noticed.meeting.") { return .meeting }
            if id.hasPrefix("noticed.copy.") { return .copied }
            if id.hasPrefix("task.") { return .task }
            if id.hasPrefix("wake.") { return .wake }
            if id.hasPrefix("noticed.phone.") { return .phone }
            return nil
        }

        var isPromise: Bool { rawValue.hasPrefix("promise.") }

        /// In a menu and in Settings.
        var title: String {
            switch self {
            case .meeting: "Meetings About to Start"
            case .copied: "Links You Copied"
            case .task: "Finished Tasks"
            case .wake: "Plugin Answers"
            case .phone: "Pages from Your iPhone"
            case .promiseMine: "What You Promised"
            case .promiseTheirs: "Promised to You"
            }
        }

        /// To the look, so it doesn't bring the same in its own words; nil
        /// for what a look never brings.
        var said: String? {
            switch self {
            case .meeting: "meetings about to start"
            case .promiseMine: "what the user promised others; opal keeps those itself"
            case .promiseTheirs: "what others promised the user; opal keeps those itself"
            case .copied, .task, .wake, .phone: nil
            }
        }
    }

    /// Kinds and people turned off, for good, until Settings shows them again.
    struct Off: Codable, Equatable {
        var kinds: [String] = []
        var people: [Hint.Sender] = []

        func hides(_ hint: Hint) -> Bool {
            if let sender = hint.sender, people.contains(where: { $0.address == sender.address }) { return true }
            guard let kind = Kind.of(hint) else { return false }
            // What You Promised turned off before it was a promise's own kind.
            if kind == .promiseMine, kinds.contains("mail.promised") { return true }
            return kinds.contains(kind.rawValue)
                || (kind.isPromise && kinds.contains(Kind.promises))
        }

        /// For the look's prompt, a line each.
        var said: [String] {
            var out: [String] = kinds.compactMap { Kind(rawValue: $0)?.said }
            out += people.map { "mail from \($0.address)" }
            return out
        }
    }

    var off: Off {
        get { Store.settings.data(forKey: "hints.off").flatMap { try? JSONDecoder().decode(Off.self, from: $0) } ?? Off() }
        set { Store.settings.set(try? JSONEncoder().encode(newValue), forKey: "hints.off") }
    }

    /// Promises by themselves, Settings' switch: both ways at once.
    var promisesOn: Bool {
        get { !off.kinds.contains(Kind.promises) }
        set {
            var off = self.off
            off.kinds.removeAll { $0 == Kind.promises }
            if !newValue { off.kinds.append(Kind.promises) }
            self.off = off
            Hints.shared.compose()
        }
    }

    /// What is turned off, one line each for Settings: a kind, a person, a
    /// habit's place.
    struct Hidden: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
    }

    var hidden: [Hidden] {
        let off = self.off
        return off.people.map { Hidden(id: "person:" + $0.address, title: "Mail from \($0.name)", detail: $0.address) }
            + off.kinds.compactMap { Kind(rawValue: $0) }.map { Hidden(id: "kind:" + $0.rawValue, title: $0.title, detail: "") }
            + offList.sorted().map { Hidden(id: "habit:" + $0, title: $0, detail: "A habit") }
    }

    /// Shown again, from Settings.
    func showAgain(_ id: String) {
        var off = self.off
        if id.hasPrefix("person:") { off.people.removeAll { "person:" + $0.address == id } }
        if id.hasPrefix("kind:") { off.kinds.removeAll { "kind:" + $0 == id } }
        self.off = off
        if id.hasPrefix("habit:") {
            offList.remove(String(id.dropFirst("habit:".count)))
            writeOffList()
        }
        Hints.shared.compose()
    }

    /// Not this, nor anything like it: the person's rows when `person`,
    /// otherwise the row's kind; a habit's place, by itself.
    func never(_ hint: Hint, person: Bool = false) {
        defer {
            if hint.copied != nil { Clips.shared.copied = nil }
            Hints.shared.compose()
        }
        if hint.source == .habit {
            offList.insert(String(hint.id.dropFirst("habit.".count)))
            writeOffList()
            return
        }
        var off = self.off
        if person, let sender = hint.sender {
            if !off.people.contains(where: { $0.address == sender.address }) { off.people.append(sender) }
        } else if let kind = Kind.of(hint) {
            if !off.kinds.contains(kind.rawValue) { off.kinds.append(kind.rawValue) }
        } else {
            return Hints.shared.dismiss(hint)
        }
        self.off = off
    }

    /// Everything said not to show, gone: a test world starting over.
    func forgetOff() {
        Store.settings.removeObject(forKey: "hints.off")
        Store.settings.removeObject(forKey: "hints.mail-aside")
        offList = []
        try? FileManager.default.removeItem(at: Noticing.offFile)
    }

    private func writeOffList() {
        try? FileManager.default.createDirectory(at: Noticing.offFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? offList.sorted().joined(separator: "\n").write(to: Noticing.offFile, atomically: true, encoding: .utf8)
    }

    /// Places you said never to suggest as a habit: kept on this Mac only,
    /// never in an agent's prompt.
    nonisolated private static var offFile: URL { Store.file("hints-habits-off.txt") }
    private lazy var offList: Set<String> = Set(((try? String(contentsOf: Noticing.offFile, encoding: .utf8)) ?? "")
        .split(separator: "\n").map(String.init))

    // MARK: - a meeting soon (§4.3)

    /// A meeting on any of the Mac's calendars starting within the hour, or
    /// begun up to ten minutes ago, one you haven't said no to (Meetings
    /// leaves those out, and all-day and cancelled ones). Its detail counts
    /// down by itself ("in 35m · On your calendar"), and in its last ten
    /// minutes a call's link is offered as Join (HintList.joining).
    nonisolated static func meetings(_ list: [Meeting], now: Date) -> [Hint] {
        list.filter { $0.end > now && $0.start <= now.addingTimeInterval(3600) && $0.start > now.addingTimeInterval(-10 * 60) }
            .map { meeting in
                let call = CallLink.key(meeting.link) == nil ? nil : meeting.link
                return Hint(id: "noticed.meeting." + meeting.id, icon: .picture("meeting", site: nil),
                            title: meeting.title.isEmpty ? "Meeting" : meeting.title, detail: "On your calendar",
                            url: meeting.link, due: meeting.start, join: call, source: .noticed)
            }
    }

    // MARK: - a link just copied (§4.1)

    /// How long a copied link is offered: it is now or never.
    nonisolated static let copiedFor: TimeInterval = 90

    /// The row for a link copied less than a minute and a half ago, unless
    /// it is the page already in front of you. Its title is the page's, if
    /// this Mac has been there, or else its host and path; its detail the
    /// app it came from, or for a copy made in opal, the site.
    nonisolated static func copied(_ copy: CopiedLink, now: Date, front: URL?, title: String?) -> Hint? {
        let age = now.timeIntervalSince(copy.at)
        guard age < copiedFor, age > -5 else { return nil }
        if let front, Hints.place(front.absoluteString) == Hints.place(copy.url.absoluteString) { return nil }
        let host = Hints.host(copy.url.host() ?? "")
        return Hint(id: "noticed.copy." + Hints.place(copy.url.absoluteString), icon: .site(host),
                    title: title ?? Address.pretty(copy.url), detail: copy.app ?? host, url: copy.url,
                    source: .noticed, copied: copy.at)
    }

    // MARK: - taking one

    /// A tab of yours already at a row's page, which the row switches to
    /// rather than opening it again.
    func openTab(for hint: Hint) -> Tab? {
        guard let url = hint.url, let browser else { return nil }
        let place = Hints.place(url.absoluteString)
        return browser.tabs.first { $0.id != browser.activeID && $0.address.map { Hints.place($0.absoluteString) } == place }
    }

    /// A row of opal's own, taken: its page, in the empty tab that asked,
    /// or over a page (⌘L), in a tab of its own; or the tab already there.
    func take(_ hint: Hint, in browser: Browser) {
        if hint.id.hasPrefix("wake."), let session = Agents.shared.session(String(hint.id.dropFirst(5))) {
            browser.close()
            return show(woken: session, in: browser)
        }
        // A task's answer: its chat, in the column.
        if hint.id.hasPrefix("task."), let session = Agents.shared.session(String(hint.id.dropFirst(5))) {
            browser.close()
            session.read = true
            browser.showChat(session.id)
            Hints.shared.compose()
            return
        }
        // A page from an iPhone: the tab that already shows it, in the space
        // it is in there when this Mac has that one, as Open on Mac does.
        if hint.phone != nil, let url = hint.url {
            browser.close()
            // Once in front here it is no longer offered (PhoneFront.offered).
            _ = SyncOpen.show(url, space: hint.space, in: browser)
            Hints.shared.compose()
            return
        }
        // A copied link, once opened, has done its work.
        if hint.copied != nil { Clips.shared.copied = nil }
        // A habit, once kept, is kept for today.
        if hint.source == .habit { putAway[hint.id] = Hints.now }
        defer { Hints.shared.compose() }
        guard let url = hint.url else {
            // A meeting with nowhere to go: the calendar it is on.
            if hint.due != nil {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calendar.app"), configuration: .init())
            }
            return
        }
        if let tab = openTab(for: hint) {
            browser.take(Suggestion(key: tab.label, title: "", url: url, kind: .open, tab: tab.id))
        } else if browser.askingNew {
            browser.take(Suggestion(key: url.host() ?? "", title: hint.title, url: url, kind: .address))
        } else {
            browser.close()
            browser.open(url, foreground: true)
        }
    }
}
