import Foundation

// Promises in Now (docs/promises.md): what you said you'd do, and what
// people said they'd do for you, as one row in Now on the day it is due,
// and never before. Said on sites (what you sent from a page, and what a
// site's notification brought you), read on this Mac (MailPromise, at the
// end of this file); shown by rules that
// keep it quiet: a promise is a row only in its window (its day, its last
// two hours when a time was said, after its day when it is theirs and they
// have gone quiet), one at most in the field's two rows, two different
// ones a day at most, none that sat there three days untouched, and none
// at all once nobody has opened one for two weeks. A row goes by itself
// when the promise is kept.

@MainActor
final class Promises {
    static let shared = Promises()

    private init() {}

    // MARK: - what is open

    /// A promise as Now sees it: the sentence's reading, and where it lives.
    struct Item: Equatable {
        var promise: MailPromised
        /// They wrote again since its day: they spoke up, nothing to nudge.
        var heard = false
        /// The page it was said on, and the site's name ("Slack").
        var page: URL? = nil
        var source: String? = nil

        var id: String { (promise.theirs ? "promise.theirs.web." : "promise.mine.web.") + promise.message }
    }

    /// Every open promise, both ways.
    func items(now: Date) -> [Item] {
        web.filter { $0.promise.state == .open || $0.promise.state == .judgment }
    }

    // MARK: - its window

    /// How long after its day a promise stays: a week, then it is history.
    nonisolated static let after: TimeInterval = 7 * 86_400
    /// One with no day: from its third day to its fourteenth.
    nonisolated static let undatedFrom: TimeInterval = 3 * 86_400
    nonisolated static let undatedUntil: TimeInterval = 14 * 86_400
    /// Anything said longer ago than this is no longer a promise.
    nonisolated static let stale: TimeInterval = 21 * 86_400

    /// Whether a promise is a row in Now at all now: in its window, not a
    /// maybe, not stale. Its place in the field is the budget's.
    nonisolated static func due(_ item: Item, now: Date, calendar: Calendar = .current) -> Bool {
        let promise = item.promise
        guard promise.state == .open || promise.state == .judgment,
              now.timeIntervalSince(promise.at) < stale, now >= promise.at else { return false }
        guard let due = promise.due else {
            // No day: only a thing or an intro of yours, from its third day.
            guard !promise.theirs, promise.kind != .word else { return false }
            let age = now.timeIntervalSince(promise.at)
            return age >= undatedFrom && age < undatedUntil
        }
        if now.timeIntervalSince(due) > after { return false }
        if promise.theirs {
            // Theirs: once its day has gone and they have said nothing since.
            return due < now && !calendar.isDate(due, inSameDayAs: now) && !item.heard
        }
        if promise.timed { return due.timeIntervalSince(now) < 2 * 3600 }
        if promise.soft {
            // A week's: from the day before its end (Thursday for a Friday).
            let from = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: due)) ?? due
            return now >= from
        }
        return now >= calendar.startOfDay(for: due)
    }

    // MARK: - the row

    /// The rows Now has for promises now, before the budget picks which
    /// may stand in the field.
    func rows(now: Date) -> [Hint] {
        let attention = self.attention
        let not = notSaid
        return items(now: now).filter { item in
            Promises.due(item, now: now) && !not.contains(Promises.fingerprint(item.promise.quote))
                && attention[item.id].map { !$0.away(now: now) } ?? true
        }.map { item in
            Promises.hint(item, still: attention[item.id]?.ignored(now: now) ?? false, now: now)
        }
    }

    /// Open promises whose window hasn't come: theirs before their day,
    /// yours days ahead. Only in Now's place, under Promises.
    func upcoming(now: Date) -> [Hint] {
        items(now: now).filter { item in
            let promise = item.promise
            guard !Promises.due(item, now: now), let due = promise.due, due > now,
                  now.timeIntervalSince(promise.at) < Promises.stale else { return false }
            return attention[item.id].map { !$0.away(now: now) } ?? true
        }.map { Promises.hint($0, now: now) }
    }

    nonisolated static func hint(_ item: Item, still: Bool = false, now: Date) -> Hint {
        let promise = item.promise
        let host = item.page?.host() ?? promise.address.split(separator: "@").last.map(String.init)
        let words = Promises.words(promise, now: now)
        let detail = (still ? "Still on? · " : "") + words + (item.source.map { " · " + $0 } ?? "")
        return Hint(id: item.id, icon: .picture(promise.theirs ? "mail" : "reply", site: host), title: title(promise), detail: detail,
                    url: item.page, due: promise.due, quote: promise.quote, source: .noticed,
                    kind: promise.theirs ? Noticing.Kind.promiseTheirs.rawValue : Noticing.Kind.promiseMine.rawValue,
                    sender: promise.address.isEmpty ? nil : Hint.Sender(address: promise.address, name: first(promise.person, promise.address)),
                    day: promise.due != nil && !promise.timed ? true : nil)
    }

    nonisolated static func first(_ person: String, _ address: String) -> String {
        let name = person.split(separator: " ").first.map(String.init) ?? ""
        if !name.isEmpty, !name.contains("@") { return name }
        return address.split(separator: "@").first.map(String.init) ?? address
    }

    // MARK: - its title

    /// The thing to do, from the words said: "I'll send you the deck by
    /// Friday" to Olya is "Send Olya the deck"; theirs "Mark owes you the
    /// term sheet". The words are kept as they are where the rules can't
    /// make a clean phrase of them.
    nonisolated static func title(_ promise: MailPromised) -> String {
        // Said on a site to a channel: no one's name to put in for "you".
        let name = promise.person.isEmpty && !promise.address.contains("@") ? "" : first(promise.person, promise.address)
        var words = promise.quote.replacingOccurrences(of: "’", with: "'")
        // Up to the promise: what comes before "I'll" is a greeting or a reason.
        let leads = ["I'll ", "I will ", "I'm going to ", "I am going to ", "We'll ", "We will ", "Will ", "Let me ", "I can ",
                     "i'll ", "i will ", "we'll ", "we will ", "will ", "let me ", "You'll have ", "you'll have ", "You will have ",
                     "You'll get ", "you'll get "]
        var thing = ""
        var gives = false
        for lead in leads {
            if let range = words.range(of: lead) {
                thing = String(words[range.upperBound...])
                gives = lead.lowercased().hasPrefix("you")
                break
            }
        }
        if thing.isEmpty { return fallback(promise, name) }
        words = thing
        // The day it names is the row's end, not its title.
        let days = #"\s*(,\s*)?\b(by|on|before|until|till|at|first thing|later|sometime)?\s*(tonight|today|tomorrow( morning)?|this (week|evening|afternoon|morning)|next week|early next week|end of (the )?(day|week|month)|eod|eow|(next )?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)|noon|\d{1,2}(:\d{2})?\s?(am|pm)|\d{1,2}:\d{2}|in (a couple of|a few|\d+) days)\b"#
        words = words.replacingOccurrences(of: days, with: "", options: [.regularExpression, .caseInsensitive])
        words = words.trimmingCharacters(in: CharacterSet(charactersIn: " .,!;:")).replacingOccurrences(of: "  ", with: " ")
        guard !words.isEmpty else { return fallback(promise, name) }
        if promise.theirs {
            // "I'll send you the contract" from Dana: what Dana owes you.
            let owed = words.replacingOccurrences(of: #"^(send|get|share|forward|have|bring|drop)( (you|over))?\s+"#, with: "",
                                                  options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"\s+(and\s+)?(back\s+)?(to|over to) you$"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"^(it|this|that)( over)?$"#, with: "an answer", options: [.regularExpression, .caseInsensitive])
            return clip("\(name) owes you " + (owed.isEmpty || owed == words && promise.kind == .word ? "an answer" : owed))
        }
        if gives {
            // "You'll have the numbers by Friday": send them the numbers.
            return clip(name.isEmpty ? "Send " + words : "Send \(name) " + words)
        }
        // "send you the deck": "send Olya the deck"; "intro you to Kenji": "Introduce Olya to Kenji".
        // To a channel: "share the deck with you" is "share the deck".
        words = name.isEmpty ? words.replacingOccurrences(of: #"\s*\b((with|to|for) )?you\b"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            : words.replacingOccurrences(of: #"\byou\b"#, with: name, options: .regularExpression)
        words = words.replacingOccurrences(of: #"^intro\b"#, with: "introduce", options: [.regularExpression, .caseInsensitive])
        // To a channel there is no one's to say: "review your PR" is "review the PR".
        words = words.replacingOccurrences(of: #"\byour\b"#, with: name.isEmpty ? "the" : name + "'s", options: .regularExpression)
        return clip(words.prefix(1).uppercased() + words.dropFirst())
    }

    nonisolated private static func fallback(_ promise: MailPromised, _ name: String) -> String {
        if promise.theirs { return "\(name) owes you an answer" }
        switch promise.kind {
        case .file: return "Send \(name) what you promised"
        case .intro: return "Make the intro for \(name)"
        case .word: return "Get back to \(name)"
        }
    }

    nonisolated private static func clip(_ title: String) -> String {
        title.count > 60 ? String(title.prefix(59)).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    // MARK: - where it stands, in words

    /// Its end in the field, in a word or two: "Due today", "In 40m",
    /// "2 days late", "This week", "4 days ago". Calendar days, never a
    /// countdown to a time nobody said.
    nonisolated static func status(_ promise: MailPromised, now: Date, calendar: Calendar = .current) -> String {
        let words = Self.words(promise, now: now, calendar: calendar)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The same words as the detail starts with: "due today", "in 40m".
    nonisolated static func words(_ promise: MailPromised, now: Date, calendar: Calendar = .current) -> String {
        guard let due = promise.due else {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: promise.at), to: calendar.startOfDay(for: now)).day ?? 0
            return days < 1 ? "said today" : days == 1 ? "said yesterday" : "\(days) days ago"
        }
        let today = calendar.isDate(due, inSameDayAs: now)
        if promise.timed && due > now, let until = Hints.until(due, now: now) { return until }
        if due < now && !today {
            let late = calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 1
            return late <= 1 ? "1 day late" : late >= 7 ? "a week late" : "\(late) days late"
        }
        if today {
            if promise.timed && due <= now { return "late" }
            let hour = calendar.component(.hour, from: due)
            return hour >= 20 ? "due tonight" : hour < 12 && !promise.timed ? "due this morning" : "due today"
        }
        if promise.soft { return "this week" }
        if calendar.isDate(due, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: now) ?? now) { return "due tomorrow" }
        if due.timeIntervalSince(now) < 6 * 86_400 { return "due " + due.formatted(AppDates.dateTime.weekday(.abbreviated)) }
        return "due " + due.formatted(AppDates.dateTime.month(.abbreviated).day())
    }

    // MARK: - the budget (anti-nag)

    /// What a promise's row has been through: the days it stood in the
    /// field, when it was last dealt with, a nudge, a later.
    struct Seen: Codable, Equatable {
        /// Days ("2026-10-15") it stood in the field's two rows.
        var days: [String] = []
        /// Opened, done, handed to the agent or put off: dealt with.
        var acted: Double? = nil
        /// A nudge sent or written: their move for three days.
        var nudged: Double? = nil
        /// Put off until then.
        var until: Double? = nil

        /// Not a row now: put off, or nudged in the last three days.
        func away(now: Date) -> Bool {
            if let until, now.timeIntervalSince1970 < until { return true }
            if let nudged, now.timeIntervalSince1970 - nudged < 3 * 86_400 { return true }
            return false
        }

        /// Stood in the field three days or more since it was last dealt
        /// with: the field leaves it be, Show All asks "Still on?".
        func ignored(now: Date) -> Bool {
            let since = acted.map { Promises.day(Date(timeIntervalSince1970: $0)) } ?? ""
            return days.filter { $0 > since }.count >= 3
        }
    }

    nonisolated static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private(set) var attention: [String: Seen] {
        get { Store.settings.data(forKey: "promises.attention").flatMap { try? JSONDecoder().decode([String: Seen].self, from: $0) } ?? [:] }
        set {
            // A month is plenty: what is older is gone or history.
            let cut = Promises.day(Hints.now.addingTimeInterval(-30 * 86_400))
            let kept = newValue.filter { _, seen in
                (seen.days.last ?? "") >= cut || (seen.acted ?? 0) > Hints.now.addingTimeInterval(-30 * 86_400).timeIntervalSince1970
            }
            Store.settings.set(try? JSONEncoder().encode(kept), forKey: "promises.attention")
        }
    }

    /// When a promise row of any kind was last dealt with.
    private var lastActed: Double {
        get { Store.settings.double(forKey: "promises.acted") }
        set { Store.settings.set(newValue, forKey: "promises.acted") }
    }

    /// The field put these promise rows in its two rows today.
    func stood(_ ids: [String], now: Date) {
        guard !ids.isEmpty else { return }
        var all = attention
        let today = Promises.day(now)
        var changed = false
        for id in ids where !(all[id]?.days.contains(today) ?? false) {
            all[id, default: Seen()].days.append(today)
            changed = true
        }
        if changed { attention = all }
    }

    /// Dealt with by hand: opened, done, handed over, put off.
    func acted(_ id: String, now: Date? = nil) {
        let now = now ?? Hints.now
        var all = attention
        all[id, default: Seen()].acted = now.timeIntervalSince1970
        attention = all
        lastActed = now.timeIntervalSince1970
    }

    func nudged(_ id: String, now: Date? = nil) {
        let now = now ?? Hints.now
        var all = attention
        all[id, default: Seen()].nudged = now.timeIntervalSince1970
        all[id, default: Seen()].acted = now.timeIntervalSince1970
        attention = all
        lastActed = now.timeIntervalSince1970
    }

    func putOff(_ id: String, until: Date) {
        var all = attention
        all[id, default: Seen()].until = until.timeIntervalSince1970
        all[id, default: Seen()].acted = Hints.now.timeIntervalSince1970
        attention = all
        lastActed = Hints.now.timeIntervalSince1970
    }

    /// Which promise rows may stand in the field's two rows now: not one
    /// that sat there three days untouched, not a third different one
    /// today, and none while the whole of it has gone unused (rows stood on
    /// five days or more in the last two weeks and none was dealt with).
    func mayStand(now: Date) -> (String) -> Bool {
        let all = attention
        let today = Promises.day(now)
        let todays = Set(all.filter { $0.value.days.contains(today) }.map(\.key))
        let twoWeeks = Promises.day(now.addingTimeInterval(-14 * 86_400))
        let days = Set(all.values.flatMap { $0.days.filter { $0 >= twoWeeks } })
        let dormant = days.count >= 5 && lastActed < now.addingTimeInterval(-14 * 86_400).timeIntervalSince1970
        return { id in
            guard !dormant else { return false }
            if all[id]?.ignored(now: now) == true { return false }
            return todays.contains(id) || todays.count < 2
        }
    }

    // MARK: - not a promise

    /// Sentences said not to be promises, by their shape: never read as one
    /// again, here or anywhere.
    private var notSaid: Set<String> {
        Set(Store.settings.stringArray(forKey: "promises.not") ?? [])
    }

    /// A sentence's shape: lowercased, names and numbers out.
    nonisolated static func fingerprint(_ quote: String) -> String {
        quote.lowercased().replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}# ]"#, with: "", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }

    /// Not a promise: closed for good, its shape remembered.
    func notAPromise(_ hint: Hint) {
        if let quote = hint.quote {
            var list = Store.settings.stringArray(forKey: "promises.not") ?? []
            let print = Promises.fingerprint(quote)
            if !list.contains(print) { list.append(print) }
            Store.settings.set(Array(list.suffix(300)), forKey: "promises.not")
        }
        set(hint, state: .not)
        acted(hint.id)
        Hints.shared.compose()
    }

    /// Done by hand: kept for good.
    func done(_ hint: Hint) {
        set(hint, state: .done)
        acted(hint.id)
        Hints.shared.compose()
    }

    /// The promise behind a row put in a state.
    private func set(_ hint: Hint, state: MailPromised.State) {
        var all = web
        for index in all.indices where all[index].id == hint.id { all[index].promise.state = state }
        web = all
    }

    // MARK: - said on sites

    /// Promises said on sites (what you sent, and what notifications brought
    /// you), kept on this Mac: the sentence, the place and its link, never
    /// the rest of a message. A month at most, three hundred at most.
    private(set) var web: [Item] {
        get {
            (Store.settings.data(forKey: "promises.web").flatMap { try? JSONDecoder().decode([Said].self, from: $0) } ?? []).map(\.item)
        }
        set {
            let cut = Hints.now.addingTimeInterval(-30 * 86_400)
            let kept = newValue.filter { $0.promise.at > cut }.suffix(300).map(Said.init)
            Store.settings.set(try? JSONEncoder().encode(Array(kept)), forKey: "promises.web")
        }
    }

    /// One promise said on a site, as kept.
    struct Said: Codable {
        var id: String, quote: String, person: String, address: String, kind: String, due: Double?, at: Double, state: String
        var theirs: Bool, soft: Bool, timed: Bool, page: String, source: String, place: String
        var heard: Bool? = nil

        init(_ item: Item) {
            let p = item.promise
            id = p.message; quote = p.quote; person = p.person; address = p.address; kind = p.kind.rawValue
            due = p.due?.timeIntervalSince1970; at = p.at.timeIntervalSince1970; state = p.state.rawValue
            theirs = p.theirs; soft = p.soft; timed = p.timed
            page = item.page?.absoluteString ?? ""; source = item.source ?? ""; place = p.thread
            heard = item.heard ? true : nil
        }

        var item: Item {
            let promise = MailPromised(message: id, thread: place, quote: quote, person: person, address: address,
                                       kind: MailPromised.Kind(rawValue: kind) ?? .word, due: due.map(Date.init(timeIntervalSince1970:)),
                                       at: Date(timeIntervalSince1970: at), state: MailPromised.State(rawValue: state) ?? .open,
                                       theirs: theirs, soft: soft, timed: timed)
            return Item(promise: promise, heard: heard == true, page: URL(string: page), source: source.isEmpty ? nil : source)
        }
    }

    /// A site's name for a row's end: "Slack", "Linear", "GitHub".
    nonisolated static func site(_ host: String) -> String {
        let known = ["slack.com": "Slack", "linear.app": "Linear", "github.com": "GitHub", "notion.so": "Notion",
                     "docs.google.com": "Docs", "web.telegram.org": "Telegram", "web.whatsapp.com": "WhatsApp",
                     "discord.com": "Discord", "x.com": "X", "linkedin.com": "LinkedIn", "teams.microsoft.com": "Teams",
                     "figma.com": "Figma", "app.slack.com": "Slack", "mail.google.com": "Gmail"]
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        // An address by its numbers (a page served on this Mac): as it is.
        if bare.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }) { return bare }
        if let name = known[bare] { return name }
        if let name = known.first(where: { bare.hasSuffix("." + $0.key) })?.value { return name }
        let main = bare.split(separator: ".").dropLast().last.map(String.init) ?? bare
        return main.prefix(1).uppercased() + main.dropFirst()
    }

    /// The place a page is, for one row a place and for keeping: the
    /// site and its path (a channel, an issue, a pull request).
    nonisolated static func place(_ url: URL) -> String {
        (url.host() ?? "") + url.path()
    }

    /// A message you sent from a site's composer (sent.js): its promises
    /// kept, and the promises said there before it kept by it: a link or a
    /// file for a thing, any message for words.
    func sent(_ body: [String: Any], in tab: Tab) {
        guard Noticing.shared.promisesOn, let url = (body["url"] as? String).flatMap(URL.init(string:)) ?? tab.address,
              let host = url.host() else { return }
        let now = Hints.now
        let place = Promises.place(url)
        let carried = body["link"] as? Bool == true || body["file"] as? Bool == true
        var all = web
        var changed = false
        // What this message keeps of what was said here before.
        for index in all.indices where !all[index].promise.theirs && all[index].promise.thread == place
            && (all[index].promise.state == .open || all[index].promise.state == .judgment)
            && now.timeIntervalSince(all[index].promise.at) > 120 {
            if all[index].promise.kind == .word || carried {
                all[index].promise.state = .done
                changed = true
            }
        }
        let not = notSaid
        for sentence in body["said"] as? [String] ?? [] where !not.contains(Promises.fingerprint(sentence)) {
            guard let read = MailPromise.reading(sentence) else { continue }
            let due = MailPromise.when(in: sentence, at: now)
            let quote = sentence.count > 140 ? String(sentence.prefix(139)) + "…" : sentence
            let promise = MailPromised(message: UUID().uuidString, thread: place, quote: quote, person: "", address: host,
                                       kind: read.kind, due: due?.date, at: now, state: read.judgment ? .judgment : .open,
                                       soft: due?.soft ?? false, timed: due?.timed ?? false)
            all.append(Item(promise: promise, page: url, source: Promises.site(host)))
            changed = true
        }
        if changed {
            web = all
            Hints.shared.compose()
        }
    }

    /// A site's notification: a promise someone made you in it ("I'll send
    /// the contract by Monday"), kept as theirs, the sender from its title.
    func heard(origin: URL, title: String, body: String) {
        guard Noticing.shared.promisesOn, let host = origin.host() else { return }
        let now = Hints.now
        let not = notSaid
        // "Dana Lee", "#design: Dana Lee", "Dana Lee (Slack)": the person.
        let person = title.components(separatedBy: ":").last?.replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces) ?? ""
        var all = web
        var changed = false
        // Anything from them here keeps quiet what they owe: they spoke up.
        for index in all.indices where all[index].promise.theirs && all[index].promise.person == person
            && all[index].promise.address == host && (all[index].promise.due.map { $0 < now } ?? false) {
            all[index].heard = true
            changed = true
        }
        for sentence in MailPromise.sentences(body) where !not.contains(Promises.fingerprint(sentence)) {
            guard !person.isEmpty, let read = MailPromise.theirReading(sentence) else { continue }
            let due = MailPromise.when(in: sentence, at: now)
            let promise = MailPromised(message: UUID().uuidString, thread: host + ":" + person, quote: sentence, person: person,
                                       address: host, kind: read.kind, due: due?.date, at: now, state: read.judgment ? .judgment : .open,
                                       theirs: true, soft: due?.soft ?? false, timed: due?.timed ?? false)
            all.append(Item(promise: promise, page: origin, source: Promises.site(host)))
            changed = true
        }
        if changed {
            web = all
            Hints.shared.compose()
        }
    }

    // MARK: - bench

    func state(now: Date) -> [String: Any] {
        let stand = mayStand(now: now)
        let all = items(now: now) + web.filter { $0.promise.state != .open && $0.promise.state != .judgment }
        return ["items": all.map { item -> [String: Any] in
            ["id": item.id, "quote": item.promise.quote, "title": Promises.title(item.promise), "theirs": item.promise.theirs,
             "due": item.promise.due.map { ISO8601DateFormatter().string(from: $0) } ?? "", "window": Promises.due(item, now: now),
             "status": Promises.status(item.promise, now: now), "may": stand(item.id), "state": item.promise.state.rawValue,
             "source": item.source ?? "", "page": item.page?.absoluteString ?? ""]
        }, "attention": attention.mapValues { ["days": $0.days, "acted": $0.acted ?? 0] }]
    }

    /// A test world starts over.
    func forget() {
        Store.settings.removeObject(forKey: "promises.attention")
        Store.settings.removeObject(forKey: "promises.acted")
        Store.settings.removeObject(forKey: "promises.not")
        Store.settings.removeObject(forKey: "promises.web")
    }
}

// MARK: - reading a promise

// A promise is a thing someone said they would do, for someone, in the
// first person and the future ("I'll send them by Friday", "Will intro you
// to Kenji tomorrow"), never a question, a plan ("I'll be in Berlin"), a
// wish ("we should grab coffee"), a maybe ("I'll try to") or a condition
// ("if you send the logo, I'll…"). Read on this Mac by rules alone; strict
// on the way in, since a row that isn't a promise costs more than one
// missed.

struct MailPromised: Equatable, Sendable {
    /// What was promised: a file (numbers, a deck), an introduction, or
    /// words (a reply, a look).
    enum Kind: String, Sendable { case file, intro, word }
    /// Open; done (kept, or closed by hand); moved (a later promise in
    /// the same place took its place); a judgment call ("let me think about
    /// it"), shown only after a few days; not (said not to be a promise).
    enum State: String, Sendable { case open, done, moved, judgment, not }

    /// Its own id, and which of its message's promises.
    var message: String
    var n: Int = 0
    var thread: String
    /// The sentence, as it was written.
    var quote: String
    /// Whom it was to (yours) or who said it (theirs).
    var person: String
    var address: String
    var kind: Kind
    var due: Date?
    /// When it was said.
    var at: Date
    var state: State = .open
    /// Said by them to you, not by you.
    var theirs = false
    /// A span, not a day: "this week", "next week". Late from its end.
    var soft = false
    /// A time of day was written ("by 11:30", "at 3pm").
    var timed = false

    init(message: String, n: Int = 0, thread: String, quote: String, person: String, address: String, kind: Kind,
                due: Date? = nil, at: Date, state: State = .open, theirs: Bool = false, soft: Bool = false, timed: Bool = false) {
        self.message = message
        self.n = n
        self.thread = thread
        self.quote = quote
        self.person = person
        self.address = address
        self.kind = kind
        self.due = due
        self.at = at
        self.state = state
        self.theirs = theirs
        self.soft = soft
        self.timed = timed
    }
}

enum MailPromise {
    // MARK: - reading a sentence

    /// Words split into sentences, short ones kept whole.
    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        let flat = text.replacingOccurrences(of: "\r\n", with: "\n")
        for line in flat.components(separatedBy: "\n") {
            var current = ""
            for char in line {
                current.append(char)
                if ".!?".contains(char) {
                    let one = current.trimmingCharacters(in: .whitespaces)
                    if !one.isEmpty { out.append(one) }
                    current = ""
                }
            }
            let rest = current.trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { out.append(rest) }
        }
        return out
    }

    private static let starts = [
        "i'll ", "i will ", "i'm going to ", "i am going to ", "i shall ", "we'll ", "we will ",
        "will send", "will share", "will get ", "will follow up", "will intro", "will introduce", "will forward", "will loop",
        "will circle back", "will reply", "will review", "will update", "will have ", "will fix", "will finish", "will write",
        "let me send", "let me share", "let me check", "let me get back", "let me follow up", "let me look", "let me find",
        "let me dig", "let me loop", "let me think",
        "you'll have ", "you will have ", "you'll get ", "you will get ",
    ]
    /// Plans, nothing owed: being somewhere, having to, needing.
    private static let plans = ["i'll be ", "i will be ", "we'll be ", "we will be ", "i'll have to ", "i'll need ", "we'll need ",
                                "i'll miss ", "i'll pass", "i'll take that as", "will be out", "be out of office", "out of the office",
                                "keep this brief", "keep it brief", "keep this short", "keep it short", "we will need", "leave you be",
                                "take you off", "disappear", "stop reaching out", "won't bother", "make like"]
    /// Words that ask, or hang the promise on someone else.
    private static let asking = ["let me know", "if you ", "would you", "could you", "can you", "will you", "do you", "once you ",
                                 "when you ", "after you ", "unless ", "as soon as you", "if we ", "if i ", "if it ", "if they ",
                                 "if that", "if this", "provided ", "assuming ", "reply \"", "reply with", "reply and",
                                 "just reply", "reply yes", "reply no", "reply stop", "write back", "say the word", "if so", "if you'd", "if you're", "if interested",
                                 "would like", "interested"]
    /// A maybe is not a promise: "I'll try", "hopefully", "probably".
    private static let maybes = ["try to", "i'll try", "will try", "trying to", "hopefully", "hope to", "maybe", "probably", "might ",
                                 "should be able", "if possible", "if i can", "when i can", "at some point", "sometime", "some time",
                                 "one day", "eventually", "we'll see", "no promises", "not sure", "i think i'll", "possibly"]
    /// Saying no, or that it can't be done.
    private static let refusals = ["won't", "will not", "can't", "cannot", "unable", "not going to", "never ", "don't think"]
    /// What a company sends, said as a promise: a code, a receipt, a shipment.
    private static let robots = ["you'll receive", "you will receive", "we'll email you", "we will email you", "we'll notify",
                                 "we will notify", "will be shipped", "will be delivered", "verification code", "your order",
                                 "your subscription", "your account", "unsubscribe", "this email", "reply to this"]

    /// A sentence that promises something; nil, none. A judgment call when
    /// it promises no thing and names no day.
    static func reading(_ sentence: String) -> (kind: MailPromised.Kind, judgment: Bool)? {
        let lower = " " + plain(sentence)
        guard !lower.hasSuffix("?"), lower.count < 260 else { return nil }
        for words in [asking, plans, maybes, refusals, robots] where words.contains(where: lower.contains) { return nil }
        guard starts.contains(where: { lower.contains(" " + $0) }) else { return nil }
        let kind = kind(lower)
        let vague = ["get back to you", "think about", "think it over", "circle back", "look into"].contains(where: lower.contains)
        return (kind, vague && kind == .word)
    }

    /// A sentence lowercased, its curly quotes straight, for the word lists.
    static func plain(_ sentence: String) -> String {
        sentence.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            .trimmingCharacters(in: .whitespaces)
    }

    static func kind(_ lower: String) -> MailPromised.Kind {
        if ["intro ", "introduce", "connect you", "put you in touch"].contains(where: lower.contains) { return .intro }
        let sending = ["send", "share", "forward", "attach", "you'll have", "you will have", "you'll get", "you will get", "get you ",
                       "get the ", "back to you", "bring", "deliver"].contains(where: lower.contains)
        let thing = ["deck", "number", "file", "doc", "pdf", "notes", "slides", "invoice", "contract", "link", "draft", "sheet",
                     "figures", "report", "logo", "design", "mock", "proposal", "quote", "estimate", "recording", "screenshot",
                     "them", "it over"]
            .contains(where: lower.contains)
        return sending && thing ? .file : .word
    }

    /// Whether a sentence of theirs promises something to you: their own
    /// words, the first person, and you in it ("I'll send you the contract
    /// Monday", "You'll have it by Friday"), or a thing for you.
    static func theirReading(_ sentence: String) -> (kind: MailPromised.Kind, judgment: Bool)? {
        guard let read = reading(sentence) else { return nil }
        let lower = " " + plain(sentence)
        let toYou = [" you", " your"].contains(where: lower.contains)
        guard toYou || read.kind != .word else { return nil }
        return read
    }

    // MARK: - the day it names

    /// The day a promise names, and how: a span ("this week"), a time of day.
    struct Due: Equatable, Sendable {
        var date: Date
        var soft = false
        var timed = false
    }

    /// The day a promise names, from when it was said.
    static func due(in sentence: String, at: Date, calendar: Calendar = .current) -> Date? {
        when(in: sentence, at: at, calendar: calendar)?.date
    }

    /// The day a promise names, from when it was said: a time of day,
    /// tonight, today, tomorrow (its morning), a weekday, this week, next
    /// week, the end of the month, in a few days, or a date written out.
    /// A day without a time is due at its end of the working day.
    static func when(in sentence: String, at: Date, calendar: Calendar = .current) -> Due? {
        let lower = plain(sentence)
        let start = calendar.startOfDay(for: at)
        func day(_ add: Int, hour: Int = 18, minute: Int = 0) -> Date? {
            calendar.date(byAdding: DateComponents(day: add, hour: hour, minute: minute), to: start)
        }
        func has(_ pattern: String) -> Bool { lower.range(of: pattern, options: .regularExpression) != nil }
        let weekday = calendar.component(.weekday, from: start)
        // The day it falls on, before a time of day is read.
        var offset: Int? = nil
        var soft = false
        var hour = 18
        if has(#"\b(tonight|this evening)\b"#) { offset = 0; hour = 21 }
        else if has(#"\b(today|eod|end of (the )?day|this afternoon|this morning)\b"#) { offset = 0 }
        else if has(#"\b(day after tomorrow)\b"#) { offset = 2 }
        else if has(#"\btomorrow morning\b"#) { offset = 1; hour = 10 }
        else if has(#"\b(tomorrow|tmrw|tmr)\b"#) { offset = 1 }
        // A week ends on its Friday; said on a weekend, the coming week's.
        // Early next week is the Tuesday of the week next week names, three
        // days before its Friday.
        else if has(#"\bearly next week\b"#) { offset = (6 - weekday + 7) % 7 + 4; soft = true }
        else if has(#"\b(next week)\b"#) { offset = (6 - weekday + 7) % 7 + 7; soft = true }
        else if has(#"\b(end of (the )?week|this week|eow|by the weekend)\b"#) {
            offset = (6 - weekday + 7) % 7; soft = true
        } else if has(#"\b(end of (the )?month|eom)\b"#) {
            let range = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
            offset = range - calendar.component(.day, from: start); soft = true
        } else if let match = lower.range(of: #"\bin (\d{1,2}|a couple of|a few|two|three) days\b"#, options: .regularExpression) {
            let said = String(lower[match])
            let n = Int(said.filter(\.isNumber)) ?? (said.contains("couple") || said.contains("two") ? 2 : 3)
            offset = n; soft = !said.contains(where: \.isNumber)
        } else {
            let names: [(String, Int)] = [("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4), ("thursday", 5), ("friday", 6),
                                          ("saturday", 7)]
            if let (_, wanted) = names.first(where: { has(#"\b"# + $0.0 + #"\b"#) }) {
                var ahead = (wanted - weekday + 7) % 7
                // The same day: today while it is still early, else next week's.
                if ahead == 0, calendar.component(.hour, from: at) >= 15 { ahead = 7 }
                if has(#"\bnext "# + names.first(where: { $0.1 == wanted })!.0) && ahead < 7 && ahead <= 2 { ahead += 7 }
                offset = ahead
            }
        }
        // A time of day written out: "by 11:30", "at 3pm", "by noon".
        var timed = false
        var minute = 0
        if let match = lower.range(of: #"\b(\d{1,2})(:(\d{2}))?\s?(am|pm)\b|\b(\d{1,2}):(\d{2})\b|\bnoon\b"#, options: .regularExpression) {
            let said = String(lower[match])
            if said == "noon" { hour = 12 } else {
                let digits = said.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if var h = digits.first, h <= 23 {
                    if said.hasSuffix("pm"), h < 12 { h += 12 }
                    if said.hasSuffix("am"), h == 12 { h = 0 }
                    hour = h
                    minute = digits.count > 1 ? min(59, digits[1]) : 0
                }
            }
            timed = true
            if offset == nil {
                // A time with no day: today, unless it has gone.
                offset = 0
                if let today = day(0, hour: hour, minute: minute), today < at { offset = 1 }
            }
        }
        if let offset, let date = day(offset, hour: hour, minute: minute) {
            return Due(date: date, soft: soft && !timed, timed: timed)
        }
        // A date written out ("by Oct 3"): the detector's own reading. "Before
        // Jan 4" it reads as a span from now to that day: the day is its end.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let match = detector.firstMatch(in: sentence, range: NSRange(location: 0, length: (sentence as NSString).length)),
           let found = match.date {
            let end = found.addingTimeInterval(max(0, match.duration))
            // A day the detector gave midnight means a day: its working end.
            let hourOf = calendar.component(.hour, from: end), minuteOf = calendar.component(.minute, from: end)
            let date = hourOf == 0 && minuteOf == 0 ? (calendar.date(byAdding: .hour, value: 18, to: calendar.startOfDay(for: end)) ?? end) : end
            if date > at.addingTimeInterval(-86_400), date < at.addingTimeInterval(60 * 86_400) { return Due(date: date) }
        }
        return nil
    }
}
