import AppKit
import SwiftUI

// The Library: what a browser keeps, looked through and tidied in one place,
// in the window's own chrome where the column of tabs stands. Its sections
// go down a rail: the Archive, History, Downloads, Media, Spaces, Routing,
// and Settings. The foot's Library button, ⌥⇧L, View › Show Library and the
// field's command bring it; Escape, ⌘W, the cross on the rail or a click on
// the dimmed page beside it put it away.
//
// This file is the model and what opens and closes it. The model, the
// sections, the measures and the open and close paths are ported from the earlier Opal
// (search-browser/Sources/Opal/Library.swift). How the window
// makes room is this browser's own (`makeLibraryRoom`), since its window is
// laid out another way (ContentView, Reshape).

/// One of the Library's sections, in the rail's order.
enum LibrarySection: String, CaseIterable, Identifiable {
    case archive, history, downloads, media, spaces, routing, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .archive: return "Archive"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .media: return "Media"
        case .spaces: return "Spaces"
        case .routing: return "Routing"
        case .settings: return "Settings"
        }
    }

    /// The line under a section's title.
    var subtitle: String {
        switch self {
        case .archive: return "Tabs you left alone or closed, kept for 30 days in the space they came from. Private tabs are never kept."
        case .history: return "Every page you visited in this profile."
        case .downloads: return "Files you downloaded. Drag one out to use it anywhere."
        case .media: return "Screenshots, images and videos from Downloads and Pictures. Media never leaves this Mac."
        case .spaces: return "Click a space to switch to it. Drag a tab out of the space you are in to move it to another."
        case .routing: return "Where links open. The closest match wins."
        case .settings: return ""
        }
    }

    /// The rail's icon, as near as SF Symbols come to the design's.
    var symbol: String {
        switch self {
        case .archive: return "archivebox"
        case .history: return "clock"
        case .downloads: return "arrow.down.circle"
        case .media: return "photo"
        case .spaces: return "rectangle.split.2x1"
        case .routing: return "arrow.triangle.branch"
        case .settings: return "slider.horizontal.3"
        }
    }

    /// The panel's width with this section open, rail included: Spaces
    /// needs room for its cards side by side.
    var width: CGFloat { self == .spaces ? 1180 : 860 }

    /// Whether the section has a search field in its header.
    var searches: Bool {
        switch self {
        case .archive, .history, .downloads, .media: return true
        case .spaces, .routing, .settings: return false
        }
    }

    /// Settings is on the rail and shown beside it (LibrarySettings.swift),
    /// but it is never where the Library opens by itself: ⌥⇧L comes back
    /// to the section last looked at, and ⌘, is the way to Settings.
    var shown: Bool { self != .settings }

    /// The rail in a window: a private one keeps nothing, belongs to no
    /// space and takes no links from other apps, so the Archive, Spaces
    /// and Routing are left out of it.
    static func rail(private shy: Bool) -> [LibrarySection] {
        shy ? allCases.filter { ![.archive, .spaces, .routing].contains($0) } : allCases
    }
}

/// What the Library is showing, one for each window: which section, if any,
/// the one it opens at next, and each section's search, kept while it is
/// closed so it opens as it was left. The bench reads and sets the same
/// (`bench library`).
///
/// An object of its own, observed property by property
/// (docs/state-observation.md): the window's layout reads `room`, the
/// Library's layer reads `section`, a section reads its own search. The
/// view that lays the window out reads this same object, so the layout
/// follows the state with nothing passed along through Browser.
@MainActor @Observable
final class LibraryState {
    static let key = "library.section"

    /// The section open; nil while the Library is put away.
    var section: LibrarySection? {
        didSet {
            settled &+= 1
            // Settings put away, by any way out of it (SettingsWindow.closed).
            if oldValue == .settings, section != .settings { SettingsWindow.shared.closed(in: self) }
        }
    }
    /// The section it opens at next: the one last looked at.
    var last: LibrarySection
    /// Each section's search text.
    var queries: [LibrarySection: String] = [:] {
        didSet { settled &+= 1 }
    }
    /// The Archive lists the space on screen only, not every space's.
    var archiveHere = false {
        didSet { settled &+= 1 }
    }
    /// The kind of file Downloads lists: all of them, or one kind.
    var downloadKind = LibraryDownloadKind.all {
        didSet { settled &+= 1 }
    }
    /// History's rows, asked of the diary a page at a time
    /// (LibraryHistory.swift), with the span and the order picked.
    @ObservationIgnored let history = LibraryHistoryList()
    /// The room the window's layout gives the Library beside the page,
    /// beyond the column's own (Browser.sideShown). Written when a slide
    /// starts or lands, never on a frame of it: the page is laid out once
    /// (Browser.makeLibraryRoom).
    var room: CGFloat = 0 {
        didSet { settled &+= 1 }
    }
    /// Written once `section`, `room` or a search holds its new value, and
    /// read with them by every body that draws them (`drawn`).
    ///
    /// Observation tells of a change before the property holds it
    /// (docs/state-observation.md, rule 6), and SwiftUI now and then runs a
    /// body right there, inside the setter: it reads the old value, takes
    /// its place in line for the next change, and is told nothing more.
    /// The window stayed laid out for a Library that had gone, the page
    /// still pushed aside (seen in a test world, BodyAudit naming the
    /// window's body inside the setter each time). Told again by this,
    /// after the value is in, such a body reads what is there.
    private(set) var settled = 0

    /// The section and the room as a body reads them: see `settled`.
    var drawn: (section: LibrarySection?, room: CGFloat) {
        _ = settled
        return (section, room)
    }

    /// The Archive's chip as its body reads it.
    var drawnArchiveHere: Bool {
        _ = settled
        return archiveHere
    }

    /// Downloads' chip as its body reads it.
    var drawnDownloadKind: LibraryDownloadKind {
        _ = settled
        return downloadKind
    }

    /// A section's search as its body reads it.
    func search(in section: LibrarySection) -> String {
        _ = settled
        return queries[section] ?? ""
    }
    /// The window's width as the Library's layer last measured it, and the
    /// panel's as last laid out, for the bench and for the room.
    @ObservationIgnored var across: CGFloat = 0
    @ObservationIgnored var drawnWidth: CGFloat = 0
    /// The panel's own view while it is in the window: its edge is moved
    /// with the page's, by the same hand (Browser.makeLibraryRoom).
    @ObservationIgnored weak var panel: LibraryPanelView?
    /// Where the rail's Downloads well stands on the panel, and the part of
    /// the rail its list shows, in the panel's own points from its top
    /// left: where a download in the air comes down while the Library is
    /// open (Browser.libraryLanding).
    @ObservationIgnored var downloadsWell: CGRect?
    @ObservationIgnored var railShown: CGRect?

    init(settings: UserDefaults = Store.settings) {
        last = settings.string(forKey: Self.key).flatMap(LibrarySection.init(rawValue:)).flatMap { $0.shown ? $0 : nil } ?? .archive
    }

    /// Where it opens: the section last looked at, or the rail's first
    /// where that one is not offered (a private window has no Archive).
    func landing(private shy: Bool) -> LibrarySection {
        let rail = LibrarySection.rail(private: shy).filter(\.shown)
        return rail.contains(last) ? last : rail.first ?? .history
    }

    /// The search text of the section open, for Escape.
    var query: String {
        get { section.flatMap { queries[$0] } ?? "" }
        set { if let section { queries[section] = newValue } }
    }
}

/// The rail's and the panel's measures, from the design.
enum LibraryMetrics {
    static let rail: CGFloat = 104
    /// A section's tab on the rail, and the well its icon sits in.
    static let railTab: CGFloat = 84
    static let well: CGFloat = 42
    /// A section's margins.
    static let inset: CGFloat = 28
    static let top: CGFloat = 16
    /// How much of the page stays in sight beside the panel, and in a
    /// window too small for that.
    static let glimpse: CGFloat = 240
    static let smallGlimpse: CGFloat = 160

    /// The panel's width in a window `window` wide: the section's own, but
    /// always with a glimpse of the page beside it, and never narrower
    /// than the rail.
    static func width(for section: LibrarySection, in window: CGFloat) -> CGFloat {
        let kept: CGFloat = window >= section.width + glimpse ? glimpse : smallGlimpse
        return min(max(0, window), min(section.width, max(rail, window - kept)))
    }
}

/// How the Library moves. With Reduce Motion nothing slides: the panel and
/// the page's veil fade, and the page takes its new room at once.
@MainActor
enum LibraryMotion {
    /// The page's and the panel's curve, one for both: Reshape's, a
    /// surface taking its place and the page making room in the same beat.
    static let pace = Reshape.Pace.reshape

    /// Reduce Motion, or in a test world the setting that stands for it
    /// (`library.still`), so both ways can be looked at on one Mac.
    static var reduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || (Store.testing && Store.settings.bool(forKey: "library.still"))
    }

    /// What SwiftUI draws beside them, the veil and the panel coming up
    /// through a docked column: the pace's own curve over the pace's own
    /// time (slowed with it in a test world, `reshape.slow`).
    static var animation: Animation {
        reduced ? .easeOut(duration: 0.15) : .timingCurve(0.2, 0.8, 0.2, 1, duration: pace.duration)
    }
}

extension Browser {
    /// Read through `drawn`: the menus and the field's layer draw by it.
    var libraryOpen: Bool { library.drawn.section != nil }

    /// The Library's rail in this window.
    var libraryRail: [LibrarySection] { LibrarySection.rail(private: windowPurpose == .privateOnly) }

    /// The Library, at the section last looked at.
    func openLibrary() {
        openLibrary(at: library.landing(private: windowPurpose == .privateOnly))
    }

    func openLibrary(at wanted: LibrarySection) {
        // Settings comes through `tuning`, as ⌘, does: SettingsWindow makes
        // its model ready and calls back here with `tuning` set.
        if wanted == .settings, !tuning {
            tuning = true
            return
        }
        let section = libraryRail.contains(wanted) ? wanted : library.landing(private: windowPurpose == .privateOnly)
        // What would fight it for the window goes first: the field over a
        // page, a name being typed into a tab, the column out over the page
        // from the edge, the downloads' cards, the chat column: the Library
        // and the chat are not out together, and putting the Library away
        // does not bring the chat back.
        if !libraryOpen {
            if editing { dismiss() }
            cancelTabEdit()
            if sidePeek { Brim.bring(self, out: false) }
            if hoard.openAt != nil { hoard.openAt = nil }
            if chatMovement.target ?? chatOpen { hideChat() }
        }
        if library.last != section, section.shown {
            library.last = section
            // A private window leaves nothing behind, this neither.
            if windowPurpose != .privateOnly { Store.settings.set(section.rawValue, forKey: LibraryState.key) }
        }
        // Downloads looked at: what waited by the foot's button is seen.
        if section == .downloads { hoard.seen() }
        guard library.section != section else { return }
        let opening = library.section == nil
        // Two fingers bring it: there at once, with no room yet, and the
        // way in is theirs (LibrarySwipeDrive).
        let fingers = LibrarySwipeDrive.shared.leads(self)
        if fingers {
            // No room to make: the page is theirs to carry.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { library.section = section }
        } else {
            withAnimation(LibraryMotion.animation) { library.section = section }
        }
        if fingers {
            // Their way in: nothing set off here.
        } else if opening, BrowserWindows.shared.window(for: self) != nil {
            // A turn later, once the panel is in the window: its edge and
            // the page's then set off in one commit.
            DispatchQueue.main.async { [weak self] in self?.makeLibraryRoom() }
        } else {
            makeLibraryRoom()
        }
        // The keys are the Library's now (LibraryKeys): a field under it,
        // or the page, must not go on taking what is typed.
        if opening, let window = BrowserWindows.shared.window(for: self), !(window.firstResponder is NSWindow) {
            window.makeFirstResponder(nil)
        }
    }

    func closeLibrary() {
        guard library.section != nil else { return }
        // Two fingers took it out: gone at once, its room given back
        // already (LibrarySwipeDrive).
        if LibrarySwipeDrive.shared.leads(self) {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { library.section = nil }
        } else {
            withAnimation(LibraryMotion.animation) { library.section = nil }
            makeLibraryRoom()
        }
        // The keys back where they were, a turn later: to the field if it
        // stands over the window, or to the page.
        DispatchQueue.main.async { [weak self] in
            guard let self, !libraryOpen, editingTab == nil else { return }
            if fieldShowing {
                askFocus()
            } else if let page = active?.builtPage, let window = page.window {
                // Only a page that is built: a sleeping one is not woken
                // for the keys.
                window.makeFirstResponder(page)
            }
        }
    }

    /// ⌥⇧L, the menu and the foot's button: open, or put away.
    func toggleLibrary() {
        if libraryOpen { closeLibrary() } else { openLibrary() }
    }

    /// As it stands if it is open already.
    func showLibrary() {
        if !libraryOpen { openLibrary() }
    }

    /// Escape in the Library: the section's search cleared if anything is
    /// typed there, and only then the Library away.
    func escapeLibrary() {
        guard libraryOpen else { return }
        if library.section == .settings, SettingsWindow.shared.escape() { return }
        // A rule's card over Routing goes first (LibraryRouting.swift).
        if closeLibraryCard() { return }
        if library.query.isEmpty { closeLibrary() } else { library.query = "" }
    }

    // MARK: - the window's room

    /// How wide the panel is with `section` open in this window: never
    /// narrower than a docked column, which it stands in place of.
    func libraryWidth(for section: LibrarySection) -> CGFloat {
        let window = library.across > 0 ? library.across
            : BrowserWindows.shared.window(for: self)?.contentView?.bounds.width ?? 1180
        return max(LibraryMetrics.width(for: section, in: window), sideShown)
    }

    /// Where the page's edge on the Library's side stands, in from the
    /// window's edge, with `room` given to the Library: as ContentView lays
    /// it out, a card keeping its inset from the edge until something of
    /// ours stands along it.
    func libraryEdge(room: CGFloat) -> CGFloat {
        let card = prefs.backdrop != .none && !(fullScreen && tabsAway && !pageShared)
        let side = sideShown + room
        return side + (card ? max(0, Backdrop.inset - side) : 0)
    }

    /// The page making room for the Library, or taking it back, laid out
    /// once and never on a frame of the way (Reshape).
    ///
    /// Losing room, the page is carried aside at the size it has, by Core
    /// Animation, and laid out where it has arrived: laid out first, it
    /// would be a narrower page sliding with a gap behind it. Getting room
    /// back, it is laid out at its new size at once and comes out from
    /// under the panel that is leaving. The panel's own edge is uncovered
    /// and covered again in the same commit, on the same curve
    /// (LibraryPanelView.show), so the two stay together.
    func makeLibraryRoom(animated: Bool = true) {
        // A slide still under way lands first: `room` is then what shows.
        Reshape.landNow(in: BrowserWindows.shared.window(for: self))
        let target = library.section.map { max(0, libraryWidth(for: $0) - sideShown) } ?? 0
        let now = library.room
        let panel = libraryPanelBuilt()
        guard abs(target - now) > 0.5 else {
            if libraryOpen, panel?.revealing != true { panel?.show(sideShown + target) }
            return
        }
        // Laid again without a slide (the window resized, the column changed
        // under the panel), the page's room moves by more than the
        // Library's: the tools' card is left to what it measures then.
        let lay: () -> Void = { [weak self] in
            guard let self else { return }
            layLibraryRoom(target, toolsFollow: animated)
            // Where the page lands, the panel shows as far: one built too
            // late to have been told stayed at the column's width (E16).
            if libraryOpen, let built = library.panel, !built.revealing,
               let shown = built.extent, abs(shown - (sideShown + target)) > 0.5 {
                built.show(sideShown + target)
            }
        }
        guard animated, !LibraryMotion.reduced, let window = BrowserWindows.shared.window(for: self) else {
            lay()
            panel?.show(sideShown + target)
            // A page's question stands against the page where this lays it
            // out, once the window has been laid out (Reshape.asides).
            let window = BrowserWindows.shared.window(for: self)
            DispatchQueue.main.async { [weak window] in Reshape.follow(in: window) }
            return
        }
        let pace = LibraryMotion.pace
        let shift = (libraryEdge(room: target) - libraryEdge(room: now)) * flank.sign
        // A page's question over the window goes with the page too, and
        // stands against it where it lands (Reshape.asides).
        if target > now {
            Reshape.slide(in: window, by: CGSize(width: shift, height: 0), pace: pace, aside: true, land: lay)
        } else {
            Reshape.settle(in: window, from: CGSize(width: -shift, height: 0), pace: pace, aside: true, lay: lay)
        }
        panel?.show(sideShown + target, from: sideShown + now, pace: pace)
    }

    /// The panel's own view, built first if SwiftUI has not yet had the
    /// turn that builds it. ⌘, in a window already in front made the room
    /// before that turn came: the page went aside with no panel to move,
    /// and the panel, built while the page was on its way, showed the
    /// column's width of itself, the window's ground where the rest of
    /// Settings should be (E16).
    private func libraryPanelBuilt() -> LibraryPanelView? {
        if library.panel == nil, library.section != nil,
           let content = BrowserWindows.shared.window(for: self)?.contentView {
            content.layoutSubtreeIfNeeded()
        }
        return library.panel
    }

    /// How far the Library has carried the page from where it stands with
    /// the Library away, right (more than none) or left: what hangs over the
    /// page from something the Library leaves where it is, a page's question
    /// from its tab, goes as far (AskLayer), as the page's bookmarks do.
    var libraryAside: CGFloat {
        let room = library.drawn.room
        guard room > 0.5 else { return 0 }
        return (libraryEdge(room: room) - libraryEdge(room: 0)) * flank.sign
    }

    /// The Library's room given or taken back at once, with no animation,
    /// for the pass that lays the page out once (Reshape). The room the
    /// developer tools' card measures beside the page is told in the same
    /// pass: measured only after it, a card beside the page that no longer
    /// fitted there stood a frame beside a page with no room left before
    /// it went under it (DevLook.fitsBeside, Browser.measuredDevRoom).
    /// `toolsFollow` false when more than the Library's room changes in the
    /// same pass, and the card's room is only known once measured.
    func layLibraryRoom(_ room: CGFloat, toolsFollow: Bool = true) {
        let grows = libraryEdge(room: room) - libraryEdge(room: library.room)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            // Told before the room, as the width it will be: giving the room
            // can lay the window out there and then, inside its setter, and
            // the card's room is measured in that pass (LibraryState.settled).
            // Taken off after that, it was taken off twice, and the card
            // stayed under the page once the Library had gone.
            if toolsFollow, devOpen || devMoving, abs(grows) > 0.5 {
                devRoomWidth = max(0, devRoomWidth - grows)
            }
            library.room = room
        }
    }
}

extension Bench {
    /// What the Library is doing in `browser`'s window, for `bench library`.
    @MainActor static func library(_ browser: Browser) -> [String: Any] {
        let state = browser.library
        var out: [String: Any] = [
            "open": state.section != nil,
            "section": state.section?.rawValue ?? "",
            "width": state.section == nil ? 0 : Double(state.drawnWidth),
            "last": state.last.rawValue,
            "room": Double(state.room),
            "query": state.query,
            "rail": browser.libraryRail.map(\.rawValue),
            "window": Double(state.across),
            "side": Double(browser.sideShown),
            "flank": browser.flank.rawValue,
        ]
        out["settings"] = SettingsWindow.shared.benchWhere
        out["swipe"] = LibrarySwipeDrive.shared.bench
        // What the Archive lists, as its section draws it.
        let listed = browser.libraryArchiveRows
        out["archive"] = [
            "kept": TabArchive.shared.entries.count,
            "loaded": TabArchive.shared.loaded,
            "here": state.archiveHere,
            "searching": listed.searching,
            "rows": listed.rows.prefix(60).map { row in
                ["title": row.title, "site": row.site, "tag": row.tag, "tabs": row.tabs.count,
                 "space": row.spaceName ?? "", "at": row.at.timeIntervalSince1970] as [String: Any]
            },
        ] as [String: Any]
        // What History and Downloads list, as their sections draw them.
        let history = state.history.shown
        out["history"] = [
            "when": history.filter.when.rawValue, "sort": history.filter.sort.rawValue,
            "profile": history.profiles.first { $0.id == history.filter.profile }?.name ?? "all",
            "profiles": history.profiles.map(\.name),
            "searching": history.filter.searching, "asked": history.asked, "ended": history.ended,
            "loading": history.loading, "barren": history.barren, "count": history.rows.count,
            "rows": history.rows.prefix(60).map { row in
                ["title": row.label, "site": row.site, "url": row.url, "visits": row.visits,
                 "at": row.at.timeIntervalSince1970] as [String: Any]
            },
        ] as [String: Any]
        let files = browser.libraryDownloadRows
        out["downloads"] = [
            "kept": browser.loot.kept.count, "kind": state.downloadKind.rawValue, "searching": files.searching,
            "fetches": files.fetches.map { fetch in
                let step = browser.hoard.meter.steps[fetch.id] ?? Hoard.Step()
                return ["name": fetch.name, "said": LibraryDownloads.said(fetch, step: step), "failed": fetch.failed,
                        "stalled": fetch.stalled, "paused": fetch.paused] as [String: Any]
            },
            "rows": files.kept.prefix(60).map { keep in
                let facts = LibraryDownloads.facts(keep.path)
                return ["name": keep.name, "detail": LibraryDownloads.detail(keep, there: facts.there), "there": facts.there,
                        "size": facts.size.map(LibraryDownloadsModel.bytes) ?? "", "path": keep.path,
                        "at": keep.date.timeIntervalSince1970] as [String: Any]
            },
        ] as [String: Any]
        out["spaces"] = Bench.librarySpaces(browser)
        out["routing"] = Bench.libraryRouting(browser)
        out["media"] = Bench.libraryMedia(browser)
        // Where the page in front stands in the window, from its left edge.
        if let page = browser.active?.builtPage, page.window != nil {
            let frame = page.convert(page.bounds, to: nil)
            out["page"] = ["x": Double(frame.minX), "width": Double(frame.width)]
        }
        return out
    }
}

extension Bench {
    /// `bench library do WHAT [VALUE]`: what a row's buttons and the chips
    /// do, by name, for a run with no pointer to rest on a row. A row is
    /// its place in the list as `bench library state` gives it. Answers an
    /// error's words, or nil when it was done.
    @MainActor static func libraryDo(_ browser: Browser, _ request: [String: Any]) -> String? {
        let what = request["what"] as? String ?? ""
        let value = request["value"] as? String ?? ""
        let list = browser.library.history
        func visit(_ act: (LibraryHistoryRow) -> Void) -> String? {
            guard let at = Int(value), list.shown.rows.indices.contains(at) else { return "no such row of History: \(value)" }
            act(list.shown.rows[at])
            return nil
        }
        func file(_ act: (Keep) -> Void) -> String? {
            let kept = browser.libraryDownloadRows.kept
            guard let at = Int(value), kept.indices.contains(at) else { return "no such row of Downloads: \(value)" }
            act(kept[at])
            return nil
        }
        switch what {
        case "history.open": return visit(browser.openHistory)
        case "history.tab": return visit(browser.openHistoryBehind)
        case "history.remove": return visit(browser.removeFromHistory)
        case "history.more": list.more()
        case "history.when":
            guard let when = LibraryHistoryModel.When(rawValue: value) else { return "when: today, week, month or any" }
            list.pick(when)
        case "history.sort":
            guard let sort = LibraryHistoryModel.Sort(rawValue: value) else { return "sort: date, site or visits" }
            list.pick(sort)
        case "history.profile":
            // A profile's chip by its name, or All.
            guard value.lowercased() != "all" else { list.pick(profile: nil); break }
            guard let profile = list.shown.profiles.first(where: { $0.name.lowercased() == value.lowercased() }) else {
                return "profile: all, or one of " + list.shown.profiles.map(\.name).joined(separator: ", ")
            }
            list.pick(profile: profile.id)
        case "downloads.open": return file(browser.openDownload)
        case "downloads.reveal": return file(browser.loot.reveal)
        case "downloads.copy": return file { browser.copyDownload($0) }
        case "downloads.trash": return file(browser.trashDownload)
        case "downloads.forget": return file(browser.forgetDownload)
        case "downloads.kind":
            guard let kind = LibraryDownloadKind(rawValue: value) else { return "kind: all, images, documents or other" }
            browser.library.downloadKind = kind
        case _ where what.hasPrefix("spaces."): return Bench.librarySpacesDo(browser, what, value)
        case _ where what.hasPrefix("routing."): return Bench.libraryRoutingDo(browser, what, value)
        case _ where what.hasPrefix("media."): return Bench.libraryMediaDo(browser, what, value)
        default:
            return "library do history.open|tab|remove N, history.more, history.when WHEN, history.sort SORT, history.profile NAME, "
                + "downloads.open|reveal|copy|trash|forget N, downloads.kind KIND"
        }
        return nil
    }
}
