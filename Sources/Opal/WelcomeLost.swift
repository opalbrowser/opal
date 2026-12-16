import AppKit
import Combine
import Observation
import SwiftUI

// Chapter 3, Nothing gets lost: where a tab left alone goes, and the
// Library that keeps it, for everyone. `away` draws the put-away rule on
// the window-to-be: all but the first of Today's tabs leave, 30 ms apart,
// and a drawing of the corner's own notice ("Cleared 4 tabs") comes in at
// the page's bottom right. It is a picture: no tab is closed, nothing is
// archived, its Undo is no button. The side card picks how long a tab is
// left alone, and that is the setting itself (`prefs.tidyAfter`, Settings
// › Tabs), written on the pick; writing it runs no tidy-up (Tidy.swift
// tidies only when the app comes back to the front or the Mac wakes).
// `library` opens the Library over the window-to-be as the app draws it,
// the Archive chosen on its rail and its own first rows under the app's
// day headings, or the tabs that just left under Today when it is empty.
// Nothing here opens the real Library.

@MainActor
enum WelcomeLost: WelcomeChapter {
    static let title = "Nothing gets lost."

    /// The picker's head and its choices, the setting's own values.
    static let head = "Put tabs away after"
    static let options: [(words: String, after: Tidy)] = [
        ("12 hours", .halfDay), ("A day", .day), ("A week", .week), ("A month", .month), ("Never", .never),
    ]

    /// The notice's distance from the page's bottom right. The corner's
    /// own notice sits at the top right; the picture has this one at the
    /// bottom, where the eye is after the tabs leave.
    static let noticeInset = CGSize(width: 16, height: 16)

    /// The Archive's search, as the app's own field says it.
    static let search = "Search " + LibrarySection.archive.title.lowercased()

    /// The archive's rows drawn, at most, under their days.
    static let most = 6

    /// A rail row of the Library drawn on `library`: a section's title,
    /// and whether it is the one open.
    struct RailRow: Hashable {
        let title: String
        let chosen: Bool
    }

    // MARK: - the path

    static func beats(_ stage: WelcomeStage) -> [WelcomeStage.Beat] { [.away, .library] }

    // MARK: - the setting

    /// The setting now: how long a tab is left alone before it is put away.
    static func after(_ stage: WelcomeStage) -> Tidy {
        stage.browser?.prefs.tidyAfter ?? .halfDay
    }

    /// A pick: the setting itself, written at once, not held to Finish.
    static func pick(_ after: Tidy, _ prefs: Preferences) {
        if prefs.tidyAfter != after { prefs.tidyAfter = after }
    }

    /// How many of Today's tabs leave the picture: all but the first, and
    /// none when nothing is put away.
    static func left(_ now: WelcomeWindowNow, _ after: Tidy) -> Int {
        after == .never ? 0 : max(now.today.count - 1, 0)
    }

    // MARK: - words

    static func sub(_ after: Tidy, arc: Bool) -> String {
        let span: String
        switch after {
        case .never: return "Tabs stay open until you close them."
        case .halfDay: span = "twelve hours"
        case .day: span = "a day"
        case .week: span = "a week"
        case .month: span = "a month"
        }
        return "A tab left alone for \(span) is put away" + (arc ? ", the way Arc archived it." : ".")
    }

    /// This run brought Arc's archive in: its report added archived tabs,
    /// or the bench's Arc was brought.
    static func arcArchive(_ stage: WelcomeStage) -> Bool {
        if WelcomeYours.pretending(stage) { return WelcomeYours.broughtFrom(stage)?.isArc == true }
        return (stage.bringing.report?[.archived].added ?? 0) > 0
    }

    static func words(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeWords {
        if moment.beat == .library {
            let sub = "It waits in the Library for 30 days." + (arcArchive(stage) ? " Your Arc archive is already there." : "")
            return WelcomeWords(title: title, sub: sub)
        }
        return WelcomeWords(title: title, sub: sub(after(stage), arc: WelcomeYours.fromArc(stage)))
    }

    // MARK: - the Library's ways and rows

    static func ways(_ stage: WelcomeStage) -> [(name: String, words: String)] {
        ways(sidebar: stage.held.sidebar, key: Keymap.shared.keys(.library))
    }

    /// The ways to the Library: the column's button, only with tabs at the
    /// side; the key Show or Hide the Library has now, unless cleared; the
    /// swipe.
    static func ways(sidebar: Bool, key: Hotkey?) -> [(name: String, words: String)] {
        var ways: [(name: String, words: String)] = []
        if sidebar { ways.append((name: "Sidebar", words: "The button at the bottom")) }
        if let key, !key.text.isEmpty { ways.append((name: "Keyboard", words: key.text)) }
        ways.append((name: "Trackpad", words: "Swipe past your first space"))
        return ways
    }

    /// The Archive's first rows under the app's own day headings, read as
    /// the Library reads them in this window (Browser.libraryArchiveRows,
    /// without a search), at most `most` rows in all. Empty, the tabs that
    /// left on `away` under Today. A private window keeps no archive, and
    /// shows none. The bench's Arc brings three rows of today and two of
    /// yesterday.
    static func archive(_ stage: WelcomeStage, now: Date = Date()) -> [(day: String, titles: [String])] {
        var days: [(day: String, titles: [String])] = []
        if WelcomeYours.pretending(stage) {
            if stage.pretend.browsers == .arc {
                let yesterday = now.addingTimeInterval(-86_400)
                let sample: [(title: String, at: Date)] = [
                    ("Pricing notes", now), ("Tab groups in Safari", now), ("Core Animation springs", now),
                    ("Trail maps, Sintra", yesterday), ("Readability.js", yesterday),
                ]
                days = LibraryBuckets.grouped(sample, by: \.at, now: now, locale: AppDates.locale)
                    .map { (day: $0.title, titles: $0.items.map(\.title)) }
            }
        } else if let browser = stage.browser {
            guard browser.windowPurpose != .privateOnly else { return [] }
            let listed = TabArchive.listed(TabArchive.shared.drawn, space: browser.library.archiveHere ? browser.spaceID : nil, now: now)
            days = LibraryBuckets.grouped(LibraryArchive.rows(listed), by: \.at, now: now, locale: AppDates.locale)
                .map { (day: $0.title, titles: $0.items.map(\.title)) }
        }
        if days.isEmpty {
            let window = WelcomeWindowNow.read(stage)
            let gone = window.today.dropFirst().prefix(left(window, after(stage))).map(\.title)
            let today = LibraryBuckets.grouped([now], by: { $0 }, now: now, locale: AppDates.locale).first?.title ?? "Today"
            if !gone.isEmpty { days = [(day: today, titles: Array(gone))] }
        }
        var room = most
        var cut: [(day: String, titles: [String])] = []
        for day in days where room > 0 {
            let titles = Array(day.titles.prefix(room))
            room -= titles.count
            cut.append((day: day.day, titles: titles))
        }
        return cut
    }

    // MARK: - playing

    /// `away` from the beat before: every tab standing and the card in,
    /// then those that leave go, 30 ms apart, the last with the notice.
    static func play(_ moment: WelcomeMoment, _ player: WelcomePlayer) async {
        guard moment.beat == .away else {
            player.show()
            return
        }
        let left = left(WelcomeWindowNow.read(player.stage), after(player.stage))
        player.show("arrive")
        guard await player.wait(0.5) else { return }
        for index in 1..<max(left, 1) {
            player.show("leave", index: index)
            guard await player.wait(0.03) else { return }
        }
        player.show()
    }

    // MARK: - the board

    /// The side card, where Landed's and the keys' stand.
    static func cardFrame(rows: CGFloat, head: CGFloat = 0) -> CGRect {
        CGRect(x: 824, y: 160, width: 300, height: 8 + head + 44 * rows)
    }

    /// The Library's panel over the window-to-be: the rail and the Archive
    /// beside it, as wide as the approved picture has it.
    static let panelWidth: CGFloat = 434

    static func board(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        moment.beat == .library ? library(stage) : away(moment, stage)
    }

    /// The window as it is, but for Today's tabs: `standing` of them.
    private static func window(_ stage: WelcomeStage, _ now: WelcomeWindowNow, standing: Int, on beat: WelcomeStage.Beat) -> StagePart {
        var things = now.things
        things.tabs = Array(things.tabs.prefix(standing))
        let window = WelcomeParts.windowToBe("wtb", WelcomeYours.window, look: WelcomeYours.windowLook(stage, on: beat), yours: things,
                                             page: .site, samples: true, enter: .grow94)
        // Keyed as chapter 2 keys them, so they glide on from there.
        return WelcomeKeys.following(window, space: WelcomeKeys.offStart(stage))
    }

    private static func away(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        let now = WelcomeWindowNow.read(stage)
        let after = after(stage)
        let left = left(now, after)
        let resting = moment.phase != "arrive" && moment.phase != "leave"
        let standing: Int
        switch moment.phase {
        case "arrive": standing = now.today.count
        case "leave": standing = now.today.count - min(moment.index, left)
        default: standing = now.today.count - left
        }
        let window = window(stage, now, standing: standing, on: .away)
        var card = StagePart.view("away-card", cardFrame(rows: CGFloat(options.count), head: 38), enter: .rise, delay: 0.06,
                                  takesClicks: true) {
            WelcomeAwayCard(chosen: after) { picked in
                guard let browser = stage.browser else { return }
                pick(picked, browser.prefs)
                stage.refresh()
            }
        }
        card.resize = .pin
        card.version = options.first { $0.after == after }?.words
        var parts = [window, card]
        if resting, left > 0 {
            let say = Say.tidy(left)
            let size = Notice.size(of: say)
            let page = WelcomeYours.frame(of: "y-page", in: window) ?? window.frame
            let frame = CGRect(x: page.maxX - noticeInset.width - size.width, y: page.maxY - noticeInset.height - size.height,
                               width: size.width, height: size.height)
            var notice = StagePart.view("notice", frame, enter: .up6, delay: 0.06) { WelcomeNoticeDrawing(say: say) }
            notice.version = say.head
            parts.append(notice)
        }
        return WelcomeBoard(parts)
    }

    private static func library(_ stage: WelcomeStage) -> WelcomeBoard {
        let now = WelcomeWindowNow.read(stage)
        let window = window(stage, now, standing: now.today.count - left(now, after(stage)), on: .library)
        let sidebar = WelcomeYours.windowLook(stage, on: .library).sidebar
        // Under the strip when tabs are across the top, as the Library stands.
        let top = sidebar ? 0 : Metrics.row
        let frame = WelcomeYours.window
        let room = CGRect(x: frame.minX, y: frame.minY + top, width: frame.width, height: frame.height - top)
        var parts = [window]
        parts.append(StagePart("lib-dim", room, plate: StagePlate(fill: LibraryVeilView.dim, corner: Radius.window), enter: .crossfade))
        let ground = window.plate?.fill.withAlphaComponent(1) ?? Palette.NS.ground
        let panel = CGRect(x: room.minX, y: room.minY, width: panelWidth, height: room.height)
        var plate = StagePart.view("lib-panel", panel, enter: .crossfade) {
            WelcomeLibraryPanel(ground: Color(nsColor: ground), corner: Radius.window, roundsTop: sidebar)
        }
        plate.version = "\(search) \(ground.hex) \(sidebar)"
        parts.append(plate)

        // The rail, the app's own sections, the Archive chosen.
        let railTop: CGFloat = sidebar ? 44 : LibraryMetrics.top
        var rail = StagePart("lib-rail", CGRect(x: room.minX, y: room.minY, width: LibraryMetrics.rail, height: room.height), enter: .crossfade)
        rail.children = LibrarySection.rail(private: false).enumerated().map { index, section in
            let row = RailRow(title: section.title, chosen: section == .archive)
            let tab = CGRect(x: (LibraryMetrics.rail - LibraryMetrics.railTab) / 2, y: railTop + CGFloat(index) * 56,
                             width: LibraryMetrics.railTab, height: 52)
            var part = StagePart.view("rail-" + section.rawValue, tab) { WelcomeRailTab(symbol: section.symbol, row: row) }
            part.version = row
            return part
        }
        parts.append(rail)

        // The Archive's first rows under their days, 30 ms apart.
        let x = room.minX + LibraryMetrics.rail + 16
        let width = panelWidth - LibraryMetrics.rail - 32
        var y = room.minY + 82
        var index = 0
        for (number, day) in archive(stage).enumerated() {
            y += number == 0 ? 0 : 4
            var heading = StagePart.view("lib-day-\(number)", CGRect(x: x, y: y, width: width, height: 26), enter: .up6,
                                         delay: 0.1 + Double(index) * 0.03) { WelcomeLibraryDay(title: day.day) }
            heading.version = day.day
            parts.append(heading)
            y += 26
            for title in day.titles {
                var row = StagePart.view("lib-row-\(index)", CGRect(x: x, y: y, width: width, height: 30), enter: .up6,
                                         delay: 0.1 + Double(index) * 0.03) { WelcomeLibraryRow(title: title) }
                row.version = title
                parts.append(row)
                y += 30
                index += 1
            }
        }

        let ways = ways(stage)
        let caps = Keymap.shared.keys(.library)?.caps ?? []
        var card = StagePart.view("library-card", cardFrame(rows: CGFloat(ways.count)), enter: .rise, delay: 0.06) {
            WelcomeWaysCard(ways: ways.map { (name: $0.name, words: $0.words, caps: $0.name == "Keyboard" ? caps : []) })
        }
        card.resize = .pin
        card.version = ways.map { "\($0.name) \($0.words)" }.joined(separator: "|")
        parts.append(card)
        return WelcomeBoard(parts)
    }

    // MARK: - arriving

    /// The archive watched on `library`, and the stage's beat, to let it go.
    private static var watch: AnyCancellable?
    private static var watching = false

    /// Watching the archive: on `library`, and only there.
    static var following: Bool { watching }

    /// On `library`, the archive watched as the live Library watches it:
    /// one that was still loading, or that changes while the beat is up,
    /// draws the beat again. Let go on leaving the beat.
    static func arrive(_ moment: WelcomeMoment, _ stage: WelcomeStage) {
        letGo()
        guard moment.beat == .library else { return }
        watching = true
        watch = stage.$beat.dropFirst().sink { beat in if beat != .library { letGo() } }
        track(stage)
    }

    /// One change of `TabArchive.shared.drawn` heard, then armed again
    /// while the beat is up.
    private static func track(_ stage: WelcomeStage) {
        withObservationTracking {
            _ = TabArchive.shared.drawn
        } onChange: { [weak stage] in
            DispatchQueue.main.async {
                guard watching, let stage else { return }
                stage.needsRefresh()
                track(stage)
            }
        }
    }

    private static func letGo() {
        watching = false
        watch = nil
    }

    /// Back to the start with the stage.
    static func reset() { letGo() }
}

// MARK: - the cards

/// "Put tabs away after", and the setting's five choices, the one held now
/// ringed.
private struct WelcomeAwayCard: View {
    let chosen: Tidy
    let pick: (Tidy) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(WelcomeLost.head)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 38)
            ForEach(WelcomeLost.options.indices, id: \.self) { index in
                let option = WelcomeLost.options[index]
                Rectangle().fill(Palette.hairline).frame(height: 1)
                Button { pick(option.after) } label: {
                    HStack(spacing: 10) {
                        let on = option.after == chosen
                        Circle()
                            .strokeBorder(on ? Color.accentColor : Palette.muted.opacity(0.5), lineWidth: on ? 5 : 1.5)
                            .frame(width: 16, height: 16)
                        Text(option.words)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 43)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.words)
                .accessibilityAddTraits(option.after == chosen ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, -8) // design: the rows 4 from the card's edge, as the counts card's
        .cardFrame()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The ways to the Library: what, and how, a row each.
private struct WelcomeWaysCard: View {
    let ways: [(name: String, words: String, caps: [String])]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(ways.indices, id: \.self) { index in
                if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) }
                HStack(spacing: 0) {
                    Text(ways[index].name)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 76, alignment: .leading)
                    if ways[index].caps.isEmpty {
                        Text(ways[index].words)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        HotkeyCaps(symbols: ways[index].caps, snug: true)
                            .accessibilityLabel(ways[index].words)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 44 - (index > 0 ? 1 : 0))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, -8) // design: the rows 4 from the card's edge, as the counts card's
        .cardFrame()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - the notice

/// The corner's notice as it says a tidy-up (Notice, Say.tidy), held
/// still: the broom, "Cleared 4 tabs" and its Undo, a word on the plate,
/// never a button.
private struct WelcomeNoticeDrawing: View {
    let say: Say

    var body: some View {
        HStack(spacing: 0) {
            Broom(sweep: 0, big: 1, small: 1)
                .foregroundStyle(HUD.muted)
                .frame(width: Notice.icon, height: Notice.icon)
                .padding(.leading, Notice.trail) // design: the mark as the corner's notice sets it (Notice)
                .padding(.trailing, Notice.gap)
            Text(say.head)
                .font(Font(Notice.font))
                .foregroundStyle(HUD.ink)
                .lineLimit(1)
                .frame(width: Notice.headWidth(say), alignment: .trailing)
            Text(Notice.undo)
                .font(Font(Notice.undoFont))
                .foregroundStyle(HUD.muted)
                .fixedSize()
                .padding(.horizontal, ToastButton.padding + ToastButton.inset)
        }
        .frame(width: Notice.size(of: say).width, height: Notice.side, alignment: .leading)
        .background { HUD.plate(Notice.corner) }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - the Library

/// The Library's panel in the column's place: its ground, the line beside
/// the rail, the window's lights on it with tabs at the side, the Archive's
/// title and its search.
private struct WelcomeLibraryPanel: View {
    let ground: Color
    let corner: CGFloat
    /// The panel has the window's top left corner: tabs at the side.
    let roundsTop: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(topLeadingRadius: roundsTop ? corner : 0, bottomLeadingRadius: corner, style: .continuous)
                .fill(ground)
            Rectangle().fill(Palette.hairline)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .padding(.leading, LibraryMetrics.rail - 1)
            if roundsTop {
                // Where the column keeps them, so they stay put.
                LightsDrawing()
                    .padding(.leading, 9) // design: as the window-to-be's column draws its lights (RowThing)
                    .frame(width: 75, height: 30, alignment: .leading)
                    .offset(x: 11, y: 11) // design: the column's own place for them (columnParts)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(LibrarySection.archive.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 8)
                    .frame(height: 22, alignment: .leading)
                    .padding(.bottom, 10)
                Text(WelcomeLost.search)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 28)
                    .background(Palette.wash, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            }
            .padding(.top, LibraryMetrics.top)
            .padding(.leading, LibraryMetrics.rail + 16) // design: the section beside the rail, 16 in on both sides
            .padding(.trailing, 16)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A section on the Library's rail: its icon in its well, its name under.
private struct WelcomeRailTab: View {
    let symbol: String
    let row: WelcomeLost.RailRow

    var body: some View {
        VStack(spacing: 4) {
            Symbol(symbol, size: 17, weight: .regular)
                .foregroundStyle(row.chosen ? Palette.ink : Palette.muted)
            Text(row.title)
                .font(.system(size: 11))
                .foregroundStyle(row.chosen ? Palette.ink : Palette.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(row.chosen ? Palette.wash : Color.clear, in: RoundedRectangle(cornerRadius: Radius.surface, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.chosen ? [.isSelected] : [])
    }
}

/// A day's heading in the Archive.
private struct WelcomeLibraryDay: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11))
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.bottom, 4)
    }
}

/// A line of the Archive: a page's square and its title.
private struct WelcomeLibraryRow: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                .fill(Palette.wash)
                .frame(width: 16, height: 16)
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
