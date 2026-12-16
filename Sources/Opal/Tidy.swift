import AppKit
import Combine
import SwiftUI

// Tabs you haven't looked at in a while, put away, the way Arc archives them.
//
// A tab left alone for twelve hours (or a day, a week, a month, or never,
// Settings → Tabs) is closed the next time you come back to the app: at
// launch, before the window's first frame, so nothing vanishes in front of
// you, when the Mac wakes, when you switch back to it. So the morning
// starts with yesterday's forty tabs down to the ones you kept, and a notice
// in the corner says as much, with Undo on it. ⌘⇧T does the same.
//
// What stays, whatever its age: the page on screen, pinned tabs, the tabs
// kept above the line (Kept.swift), and anything
// sleep keeps awake, sound, a call, a download, a video out in the little
// window, something typed and not sent. When tabs don't sleep, sleep's
// reasons are asked here directly.
//
// It only looks when you come back, never in the middle of reading: a tab
// disappearing from under you while you work is not tidying.

enum Tidy: Int, CaseIterable, Identifiable {
    case never = 0
    case halfDay = 12
    case day = 24
    case week = 168
    case month = 720

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .never: return "Never"
        case .halfDay: return "12 h"
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        }
    }

    var seconds: TimeInterval? { self == .never ? nil : TimeInterval(rawValue) * 3600 }
}

extension Browser {
    /// How long a tab has to go without being looked at: the setting, or
    /// `tidy.after` in seconds, for the bench and for trying it.
    var tidyAfter: TimeInterval? {
        let set = Store.settings.double(forKey: "tidy.after")
        return set > 0 ? set : prefs.tidyAfter.seconds
    }

    /// Started once, at launch.
    func watchForTidy() {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.tidy(); Chats.shared.archiveOld() } }
            .store(in: &tidyWatch)
        // A beat after waking, so the window is up to show the notice.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .delay(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.tidy(); Chats.shared.archiveOld() } }
            .store(in: &tidyWatch)
    }

    /// Every tab gone long enough unseen, put away in one batch. At launch
    /// it runs while the session is read, before anything is drawn: the
    /// window opens already tidy, and the notice follows once it is up.
    func tidy(atLaunch: Bool = false) {
        guard let wait = tidyAfter else { return }
        let now = Date()
        // With today's in every window, a tab looked at in another window
        // is no older here: closed here, it would close there too.
        let elsewhere = seenElsewhere()
        var old = tabs.filter { tab in
            let seen = elsewhere[KeptEverywhere.key(tab)].map { max($0, tab.touched) } ?? tab.touched
            return now.timeIntervalSince(seen) >= wait && tidyable(tab)
        }
        // A search's folder goes whole or not at all, one batch, as it came.
        let going = Set(old.map(\.id))
        let staying = Set(tabs.compactMap { tab in tab.nest.flatMap { $0.today && !going.contains(tab.id) ? ObjectIdentifier($0) : nil } })
        if !staying.isEmpty { old.removeAll { $0.nest.map { staying.contains(ObjectIdentifier($0)) } ?? false } }
        guard !old.isEmpty, let batch = putAway(old) else { return }
        WrappedLedger.shared.add(.tabsTidied, Double(old.count))
        tidied.append(batch)
        // Put away for being left alone, not closed by hand: the Library's
        // Archive says so (TabArchive).
        TabArchive.shared.retag(batch: batch, as: .auto)
        guard atLaunch else {
            tidier.show(old.count, batch: batch)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, tidied.contains(batch) else { return }
            tidier.show(old.count, batch: batch)
        }
    }

    /// Clear, on the line under the kept tabs: today's tabs put away now,
    /// whatever their age, but for what tidying up always leaves.
    func tidyNow() {
        guard dusting.isEmpty else { return }
        let going = tabs.filter(sweepable)
        let empty = folderBook.empties.filter { nest in
            guard nest.ordinaryToday else { return false }
            let root = nest.chain.first ?? nest
            return tabs(in: root).allSatisfy { tab in going.contains { $0 === tab } }
        }
        guard !going.isEmpty || !empty.isEmpty else { return }
        let land: ([Tab]) -> Void = { [weak self] left in
            guard let self else { return }
            let batch = putAway(left) ?? UUID()
            if !empty.isEmpty {
                clearedEmptyFolders[batch] = (spaceID, empty)
                for nest in empty { folderBook.removeEmpty(nest) }
            }
            tidied.append(batch)
            tidier.show(left.count, batch: batch)
        }
        if !dust(going, then: land) { land(going) }
    }

    /// Whether Clear would put anything away.
    var canTidyNow: Bool { dusting.isEmpty && (tabs.contains(where: sweepable) || folderBook.empties.contains { $0.ordinaryToday && tabs(in: $0.chain.first ?? $0).isEmpty }) }

    /// Today's rows on screen gone to dust as a wave, top to bottom, each
    /// giving up its room a beat after it sets off, so what stays rides up
    /// behind the dust (Dust.swift); all of them put away once the last has
    /// folded, when nothing moves for it: `land` is given those still open
    /// then. False when there is nothing of them on screen or no dust to be
    /// had now: then nothing has happened and they go as they always did.
    /// Clear's, and closing the others or those above or below (Browser).
    func dust(_ going: [Tab], then land: @escaping ([Tab]) -> Void) -> Bool {
        guard dusting.isEmpty, let column, column.shown else { return false }
        let floor = keptLine?.maxY ?? -.infinity
        let clip = rowsClip ?? column.bounds
        let ids = Set(going.map(\.id))
        let folders = folderBook
        let seen: (CGRect) -> Bool = { rect in
            let shown = rect.intersection(clip)
            return rect.minY >= floor - 1 && !shown.isNull && shown.height >= 8
        }
        // The rows drawn now, each once, from where the list has them
        // (DrawnRows): a tab tucked in a shut folder or scrolled out of the
        // list has no row, and goes with the batch as it always did.
        var rows: [(rect: CGRect, tabs: [Tab.ID], key: String?)] = []
        for tab in going {
            if let place = folders.place(of: tab), !place.shown { continue }
            guard let rect = drawnRows[DrawnRows.tab(tab.id)], seen(rect) else { continue }
            // A pair on one row, drawn on its first: one row, given up only
            // when both halves go. One half going alone leaves the row be,
            // and goes when the batch does.
            if let pair = pair(of: tab.id), pair.first == tab.id, drawnRows[DrawnRows.tab(pair.second)] == nil {
                guard ids.contains(pair.second) else { continue }
                rows.append((rect, [tab.id, pair.second], nil))
            } else {
                rows.append((rect, [tab.id], nil))
            }
        }
        // A folder whose tabs all go goes with them, its own row and the
        // "N more" under it in the wave too, rather than left standing
        // empty until the batch is put away.
        for folder in folders.folders where !folder.members.isEmpty && folder.members.allSatisfy(ids.contains) {
            for key in [DrawnRows.folder(folder.id), DrawnRows.more(folder.id)] {
                if let rect = drawnRows[key], seen(rect) { rows.append((rect, [], key)) }
            }
        }
        rows.sort { $0.rect.minY < $1.rect.minY }
        guard !rows.isEmpty else { return false }
        let step = rows.count > 1 ? min(Dust.waveStep, Dust.waveSpan / Double(rows.count - 1)) : 0
        let wave = rows.enumerated().map { k, row in
            DustRow(rect: row.rect.intersection(clip), start: Double(k) * step, fold: row.rect.height + SideBar.gap)
        }
        guard column.dust(wave) else { return false }
        // The half of a pair on one row going alone stays drawn: hiding it
        // would hide the row, the other half with it.
        let halves = Set(going.compactMap { tab in
            pair(of: tab.id).flatMap { pair in
                drawnRows[DrawnRows.tab(pair.second)] == nil && !(ids.contains(pair.first) && ids.contains(pair.second)) ? tab.id : nil
            }
        })
        dusting = ids.subtracting(halves)
        dustingRows = Set(rows.compactMap(\.key))
        for (k, row) in rows.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + wave[k].start + Dust.foldDelay) { [weak self] in
                guard let self else { return }
                let tabs = row.tabs.filter { self.dusting.contains($0) }
                let key = row.key.flatMap { self.dustingRows.contains($0) ? $0 : nil }
                guard !tabs.isEmpty || key != nil else { return }
                withAnimation(Dust.fold) {
                    if let key { _ = self.dustFoldedRows.insert(key) }
                    self.dustFolded.formUnion(tabs)
                }
            }
        }
        let end = (wave.last?.start ?? 0) + Dust.foldDelay + Dust.foldTime
        DispatchQueue.main.asyncAfter(deadline: .now() + end) { [weak self] in
            guard let self else { return }
            let left = tabs.filter { ids.contains($0.id) }
            dustLanding = true
            land(left)
            dusting = []
            dustFolded = []
            dustingRows = []
            dustFoldedRows = []
            DispatchQueue.main.async { self.dustLanding = false }
        }
        return true
    }

    /// Today's, and nothing keeping it: sound, a call, a download, a video
    /// out, something typed, a task's. Awake is no reason here, it may just
    /// have been looked at.
    private func sweepable(_ tab: Tab) -> Bool {
        if onScreen(tab.id) || tab.pin != nil || tab.kept || tab.bench || tab.isBlank || tasksHold(tab) { return false }
        return tab.asleep || awake(because: tab) == nil
    }

    /// A task's and not done with: one at work in it or its subagents still
    /// out, Opal's own out of sight, or what a finished one left that you
    /// haven't come to see. Its folder puts those away itself, once you
    /// have (Agents.putAway, AgentFeed).
    private func tasksHold(_ tab: Tab) -> Bool {
        if tab.unread != nil { return true }
        let agents = Agents.shared
        for id in [tab.worker, tab.agent, tab.answering, tab.began] {
            guard let id else { continue }
            if agents.sealed(id) { return true }
            guard let task = agents.session(agents.root(of: id)) else { continue }
            if task.state.live || agents.children(of: task.id).contains(where: { $0.state.live }) { return true }
        }
        return false
    }

    /// For the bench: every tab of yours but the one on screen, last seen
    /// this long ago.
    func ageForTidy(hours: Double) {
        let then = Date().addingTimeInterval(-hours * 3600)
        for tab in tabs where tab.id != activeID && !tab.bench { tab.touch(at: then) }
    }

    private func tidyable(_ tab: Tab) -> Bool {
        if onScreen(tab.id) || tab.pin != nil || tab.kept || tab.bench || tab.isBlank || tasksHold(tab) { return false }
        if tab.asleep { return true }
        // Awake this long while tabs sleep means something kept it awake,
        // and that something is the reason to leave it be.
        if prefs.sleepsTabs { return false }
        return awake(because: tab) == nil
    }
}

/// Where each row of the column is drawn while the list has it: a tab's
/// (a pair's on its first), a folder's own, a folder's "N more". What
/// Clear's dust is taken from. Unlike `KeySky.tabs`, which keeps a tab's
/// last place for a card to hang from, a row gone from the list takes its
/// place back: a tab tucked in a shut folder, or scrolled out, has none,
/// so the dust is never taken from a row drawn there since.
@MainActor
final class DrawnRows {
    private var frames: [String: (rect: CGRect, by: UUID)] = [:]

    subscript(key: String) -> CGRect? { frames[key]?.rect }

    func put(_ key: String, _ rect: CGRect, by: UUID) { frames[key] = (rect, by) }

    /// Only its own word: the same row drawn anew may have spoken since.
    func take(_ key: String, by: UUID) {
        if frames[key]?.by == by { frames[key] = nil }
    }

    nonisolated static func tab(_ id: Tab.ID) -> String { "tab:" + id.uuidString }
    nonisolated static func folder(_ id: String) -> String { "folder:" + id }
    nonisolated static func more(_ id: String) -> String { "more:" + id }
}

/// A row of the column telling `DrawnRows` where it is, while it is.
struct DrawnRow: ViewModifier {
    let key: String
    let rows: DrawnRows
    @State private var by = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [rows, key, by] in rows.put(key, $0, by: by) }
            .onDisappear { [rows, key, by] in rows.take(key, by: by) }
    }
}

/// Whether "Cleared" is up, and over how many. An object of its own for
/// the reason Toaster is one.
@MainActor
final class Tidier: ObservableObject {
    @Published private(set) var shown = false
    @Published private(set) var count = 0
    /// Every batch the notice is about, so Undo takes all it counted.
    private(set) var batches: [UUID] = []

    private var hush: DispatchWorkItem?

    func show(_ count: Int, batch: UUID) {
        NoticeFeedback.success.play()
        if shown {
            self.count += count
            batches.append(batch)
        } else {
            self.count = count
            batches = [batch]
            shown = true
        }
        later(6)
    }

    func hide() {
        hush?.cancel()
        shown = false
    }

    /// The pointer over it holds it up; leaving gives it a little longer.
    func hold(_ on: Bool) {
        guard shown else { return }
        if on { hush?.cancel() } else { later(2) }
    }

    private func later(_ seconds: Double) {
        hush?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.shown = false }
        hush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// A broom with two sparks, in three pieces so they can move apart: the broom
/// turns about the foot of its handle, each spark grows from its own middle.
struct Broom: View {
    var sweep: Double
    var big: CGFloat
    var small: CGFloat

    var body: some View {
        ZStack {
            piece(Broom.stick)
                .rotationEffect(.degrees(sweep), anchor: UnitPoint(x: 20 / 24, y: 3 / 24))
            piece(Broom.bigSpark)
                .scaleEffect(big, anchor: UnitPoint(x: 10.5 / 24, y: 4.5 / 24))
            piece(Broom.smallSpark)
                .scaleEffect(small, anchor: UnitPoint(x: 5.5 / 24, y: 8.5 / 24))
        }
    }

    private func piece(_ image: NSImage?) -> some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().renderingMode(.template)
            }
        }
    }

    private static func art(_ path: String) -> NSImage? {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none">"# + path + "</svg>"
        let image = NSImage(data: Data(svg.utf8))
        image?.isTemplate = true
        return image
    }

    // Opal's own drawings: the handle, the band and its brush, and two four-pointed sparks.
    static let stick = art(##"<g stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 3L14.6 11"/><path d="M10.4 10.2L17.6 15"/><path d="M10.4 10.2C9 13.4 6.6 15.6 3.4 17L13.2 22C15.6 20.2 17.2 18 17.6 15"/><path d="M8.4 19.4L10.8 16.4"/></g>"##)
    static let bigSpark = art(##"<path d="M10.5 2.1Q10.98 4.02 12.9 4.5Q10.98 4.98 10.5 6.9Q10.02 4.98 8.1 4.5Q10.02 4.02 10.5 2.1Z" fill="#000"/>"##)
    static let smallSpark = art(##"<path d="M5.5 5.5Q6.1 7.9 8.5 8.5Q6.1 9.1 5.5 11.5Q4.9 9.1 2.5 8.5Q4.9 7.9 5.5 5.5Z" fill="#000"/>"##)
}

// MARK: - archive at quit

/// Today's tabs of a row as its file has them, for a launch that archives
/// them before the row is read (LaunchPlan.swift): which go to the
/// Library's Archive, and the row without them.
enum QuitArchive {
    /// One of today's, this window's own: not a pin, not kept, and not
    /// another window's copy of the list every window shares
    /// (KeptEverywhere), which the first window's row answers for.
    nonisolated static func todays(_ entry: Session.Entry) -> Bool {
        entry.pin == nil && entry.kept != true && entry.shared != true
    }

    /// Whether it goes: one of today's the Archive keeps, last looked at
    /// by `date`, or whenever with none. A page on this Mac is never kept
    /// there (TabArchive.eligible), so it stays in its row rather than be
    /// lost. One with no time written was left before times were.
    nonisolated static func goes(_ entry: Session.Entry, before date: Date?) -> Bool {
        guard todays(entry), let url = URL(string: entry.url), TabArchive.eligible(url: url, private: false) else { return false }
        return date.map { (entry.seen ?? 0) <= $0.timeIntervalSince1970 } ?? true
    }

    /// The row without those, and those with the place each stood at. The
    /// tab in front stays in front if it stays; if it went, none is. A
    /// pair that lost a half is no pair.
    nonisolated static func split(_ row: Session.Shape, before date: Date?) -> (left: Session.Shape, gone: [(at: Int, entry: Session.Entry)]) {
        var gone: [(at: Int, entry: Session.Entry)] = []
        var stays: [Session.Entry] = []
        var moved: [Int: Int] = [:]
        for (at, entry) in row.tabs.enumerated() {
            if goes(entry, before: date) {
                gone.append((at, entry))
            } else {
                moved[at] = stays.count
                stays.append(entry)
            }
        }
        guard !gone.isEmpty else { return (row, []) }
        // Below zero: one of the shared pins, which are not in this row.
        let front = row.front.flatMap { $0 < 0 ? $0 : moved[$0] }
        let pairs = row.pairs?.compactMap { pair -> Session.Pair? in
            guard let first = moved[pair.first], let second = moved[pair.second] else { return nil }
            return Session.Pair(first: first, second: second, share: pair.share)
        }
        return (Session.Shape(tabs: stays, front: front, pairs: pairs), gone)
    }

    /// The Archive's lines for them: put away by Opal, not closed by hand,
    /// one batch, each under its tab's own id, so the same row swept
    /// twice is archived once.
    nonisolated static func entries(_ gone: [(at: Int, entry: Session.Entry)], space: UUID, spaceName: String?,
                                    batch: UUID = UUID(), now: Date = Date()) -> [ArchivedTab] {
        gone.compactMap { at, entry in
            guard let url = URL(string: entry.url) else { return nil }
            return TabArchive.entry(id: entry.id.flatMap(UUID.init(uuidString:)) ?? UUID(), url: url, title: entry.title, reason: .auto,
                                    space: space, spaceName: spaceName, index: at, batch: batch,
                                    folder: entry.folder == nil ? nil : entry.folderName, private: false, at: now)
        }
    }
}

extension Browser {
    /// A space's row in its file, before it is read for the first time in
    /// a run whose launch archives (LaunchPlan): today's tabs from before
    /// then go to the Library's Archive and the file is written without
    /// them, so none of them is ever made a tab or drawn. Once a run for
    /// each space: what reaches the file later is this run's. The
    /// Archive's file has them before the row's file loses them, and with
    /// an Archive that cannot be written the row is left as it is.
    func archiveRowFile(_ space: UUID, into archive: TabArchive = .shared) {
        guard let date = launch.archivesBefore, windowPurpose == .normal, space != Space.pinsID,
              launchArchived.insert(space).inserted else { return }
        let (left, gone) = QuitArchive.split(Session.read(space: space, window: windowID), before: date)
        guard !gone.isEmpty, archive.ready() else { return }
        let name = space == Space.mailID ? Space.mail.name : spaces.first { $0.id == space }?.name
        archive.add(QuitArchive.entries(gone, space: space, spaceName: name))
        archive.flush()
        Session.write(now: true, space: space, window: windowID, left)
        Spaces.pageCounts[space] = nil
    }

    /// Every space's row file through that, the ones not shown yet too:
    /// soon after a launch that archives (AppStartup), and on Start Fresh.
    /// The Library lists a space's tabs from its file, and would go on
    /// listing as open what the launch was to put away.
    func archiveEveryRowFile() {
        guard launch.archivesBefore != nil else { return }
        for space in spaces { archiveRowFile(space.id) }
        archiveRowFile(Space.mailID)
    }

    /// Today's tabs last looked at by `date`, here and in the spaces read
    /// since launch, put away as the tidy-up puts them: in the Library's
    /// Archive, and back with ⇧⌘T. One in front goes too, and the field
    /// asks in its place. Pins, kept tabs, an agent's and a page the
    /// Archive does not keep stay. The batch of the row on screen, nil
    /// when nothing of it went.
    @discardableResult
    func archive(before date: Date) -> UUID? {
        guard windowPurpose == .normal else { return nil }
        // These rows are in hand: their files are not swept behind them.
        launchArchived.formUnion(parked.keys)
        launchArchived.insert(spaceID)
        let old: (Tab) -> Bool = { tab in
            guard tab.pin == nil, !tab.kept, tab.everywhere == nil, !tab.bench, !tab.shy, !Agents.shared.sealed(tab),
                  let url = tab.address, TabArchive.eligible(url: url, private: false) else { return false }
            return tab.touched <= date
        }
        for (space, row) in parked where space != Space.pinsID {
            let going = row.tabs.enumerated().filter { old($0.element) }
            guard !going.isEmpty else { continue }
            let batch = UUID()
            for (index, tab) in going.reversed() {
                remember(tab, at: index, batch: batch, space: space)
                dropPeek(of: tab)
                dropAsks(tab)
                closeParked(tab, in: space)
            }
            TabArchive.shared.retag(batch: batch, as: .auto)
        }
        let going = tabs.filter(old)
        guard !going.isEmpty else { return nil }
        let ids = Set(going.map(\.id))
        // putAway leaves the page on screen: it goes too, both halves of
        // a pair, and the field stands where it was.
        if tabs.contains(where: { ids.contains($0.id) && onScreen($0.id) }) {
            activeID = nil
            askNew()
        }
        pairs.removeAll { ids.contains($0.first) || ids.contains($0.second) }
        guard let batch = putAway(going) else { return nil }
        TabArchive.shared.retag(batch: batch, as: .auto)
        return batch
    }
}
