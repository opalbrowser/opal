import AppKit
import Foundation
import Testing
@testable import Opal

// Chapter 3, Nothing gets lost: where a tab left alone goes (`away`) and
// the Library that keeps it (`library`). The put-away picture is a drawing:
// nothing here closes a tab or writes the archive, and a pick writes only
// the setting. Tests that add to the archive take out what they added.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct WelcomeLostTests {
    typealias Beat = WelcomeStage.Beat
    private typealias Window = WelcomeTestWindow

    private func moment(_ beat: Beat, _ phase: String = "rest") -> WelcomeMoment {
        WelcomeMoment(beat: beat, phase: phase)
    }

    /// The bench's Arc, brought, shown at rest.
    private func arc() -> WelcomePretend {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        return pretend
    }

    /// A part and every part inside it, with their frames on the stage.
    private func parts(in part: StagePart, origin: CGPoint = .zero) -> [(key: String, frame: CGRect, part: StagePart)] {
        let frame = part.frame.offsetBy(dx: origin.x, dy: origin.y)
        return [(part.key, frame, part)] + part.children.flatMap { parts(in: $0, origin: frame.origin) }
    }

    private func keys(_ board: WelcomeBoard) -> [String] {
        board.parts.flatMap { parts(in: $0).map(\.key) }
    }

    /// A window of `count` Today's tabs, the setting as `after`, the board
    /// drawn over it; all put back after.
    private func over(tabs count: Int, after: Tidy = .halfDay, _ body: (WelcomeStage, Window) throws -> Void) throws {
        let window = Window()
        let prefs = window.browser.prefs
        let before = prefs.tidyAfter
        defer {
            prefs.tidyAfter = before
            window.close()
        }
        prefs.tidyAfter = after
        let tabs = (0..<count).map { index in window.page("Tab \(index)", "https://lost-\(index).welcome.test/") }
        window.browser.lay(tabs)
        try WelcomeStage.over(window.browser) { stage in try body(stage, window) }
    }

    // MARK: - the path

    @Test func awayAndLibraryAreAlwaysOnThePath() {
        @MainActor func check(_ stage: WelcomeStage, _ said: String) {
            let path = stage.path
            guard let away = path.firstIndex(of: .away), let look = path.firstIndex(of: .look) else {
                Issue.record("\(said): \(path)")
                return
            }
            #expect(path[away + 1] == .library, "\(said)")
            #expect(away + 1 < look, "\(said)")
        }
        WelcomeStage.staged(arc()) { check($0, "Arc brought") }
        var dia = WelcomePretend()
        dia.browsers = .dia
        dia.bring = .brought
        dia.arcBefore = false
        WelcomeStage.staged(dia) { check($0, "Dia brought") }
        dia.bring = .fresh
        WelcomeStage.staged(dia) { check($0, "fresh") }
        dia.bring = nil
        dia.browsers = WelcomePretend.Browsers.none
        WelcomeStage.staged(dia) { check($0, "none found") }
        var replay = WelcomePretend()
        replay.browsers = .dia
        replay.arcBefore = true
        WelcomeStage.staged(replay) { stage in
            let coming = stage.coming
            defer { stage.coming = coming }
            stage.coming = .replay
            stage.brought = false
            check(stage, "replay")
        }
    }

    // MARK: - away

    @Test func theSubFollowsThePickAndTheSource() {
        #expect(WelcomeLost.title == "Nothing gets lost.")
        #expect(WelcomeLost.sub(.halfDay, arc: true) == "A tab left alone for twelve hours is put away, the way Arc archived it.")
        #expect(WelcomeLost.sub(.day, arc: true) == "A tab left alone for a day is put away, the way Arc archived it.")
        #expect(WelcomeLost.sub(.week, arc: true) == "A tab left alone for a week is put away, the way Arc archived it.")
        #expect(WelcomeLost.sub(.month, arc: true) == "A tab left alone for a month is put away, the way Arc archived it.")
        #expect(WelcomeLost.sub(.halfDay, arc: false) == "A tab left alone for twelve hours is put away.")
        #expect(WelcomeLost.sub(.month, arc: false) == "A tab left alone for a month is put away.")
        #expect(WelcomeLost.sub(.never, arc: true) == "Tabs stay open until you close them.")
        #expect(WelcomeLost.sub(.never, arc: false) == "Tabs stay open until you close them.")
        #expect(WelcomeLost.options.map(\.words) == ["12 hours", "A day", "A week", "A month", "Never"])
        #expect(WelcomeLost.options.map(\.after) == [.halfDay, .day, .week, .month, .never])
        #expect(WelcomeLost.head == "Put tabs away after")

        WelcomeStage.staged(arc()) { stage in
            let words = WelcomeLost.words(moment(.away), stage)
            #expect(words.title == "Nothing gets lost.")
            #expect(words.sub == WelcomeLost.sub(WelcomeLost.after(stage), arc: true))
            #expect(words.primary == "Continue")
            #expect(words.quiet == nil)
        }
    }

    @Test func theNoticeCountsWhatLeftAndOneTabOrNoneLeavesNothing() throws {
        try over(tabs: 5) { stage, _ in
            let board = WelcomeLost.board(moment(.away), stage)
            let keys = keys(board)
            #expect(keys.contains("y-t-0"))
            for index in 1...4 { #expect(!keys.contains("y-t-\(index)"), "y-t-\(index)") }
            let notice = try #require(board.parts.first { $0.key == "notice" })
            #expect(notice.version == AnyHashable("Cleared 4 tabs"))
            // Before they leave, every tab stands and nothing is said.
            let arriving = WelcomeLost.board(moment(.away, "arrive"), stage)
            for index in 0...4 { #expect(self.keys(arriving).contains("y-t-\(index)")) }
            #expect(!arriving.parts.contains { $0.key == "notice" })
        }
        try over(tabs: 2) { stage, _ in
            let board = WelcomeLost.board(moment(.away), stage)
            #expect(keys(board).contains("y-t-0"))
            #expect(!keys(board).contains("y-t-1"))
            #expect(board.parts.first { $0.key == "notice" }?.version == AnyHashable("Cleared a tab"))
        }
        for count in [1, 0] {
            try over(tabs: count) { stage, _ in
                let board = WelcomeLost.board(moment(.away), stage)
                #expect(WelcomeLost.left(WelcomeWindowNow.read(stage), .halfDay) == 0)
                if count == 1 { #expect(keys(board).contains("y-t-0")) }
                #expect(!board.parts.contains { $0.key == "notice" }, "\(count) tabs")
            }
        }
        try over(tabs: 5, after: .never) { stage, _ in
            let board = WelcomeLost.board(moment(.away), stage)
            for index in 0...4 { #expect(keys(board).contains("y-t-\(index)")) }
            #expect(!board.parts.contains { $0.key == "notice" })
            #expect(WelcomeLost.left(WelcomeWindowNow.read(stage), .never) == 0)
            #expect(WelcomeLost.words(moment(.away), stage).sub == "Tabs stay open until you close them.")
        }
    }

    @Test func pickingWritesTheSettingAndPutsNothingAway() throws {
        _ = TabArchive.shared.ready()
        try over(tabs: 5) { stage, window in
            let browser = window.browser
            let archived = TabArchive.shared.entries.count
            let saved = (stage.started, stage.pretend)
            defer {
                stage.pretendStarted(saved.0)
                stage.pretend = saved.1
            }
            stage.pretend.reduceMotion = true
            stage.pretendStarted(true)
            // Left alone long enough for the shortest time: a pass now
            // would put them away.
            browser.ageForTidy(hours: 13)
            stage.go(.away)
            #expect(stage.beat == .away)
            #expect(browser.tabs.count == 5)
            WelcomeLost.pick(.week, browser.prefs)
            #expect(browser.prefs.tidyAfter == .week)
            WelcomeLost.pick(.halfDay, browser.prefs)
            #expect(browser.prefs.tidyAfter == .halfDay)
            stage.refresh()
            #expect(browser.tabs.count == 5)
            #expect(TabArchive.shared.entries.count == archived)
            #expect(browser.tidied.isEmpty)
        }
    }

    @Test func theNoticeSitsAtThePagesBottomRightAndTakesNoClicks() throws {
        try WelcomeStage.staged(arc()) { stage in
            for sidebar in [true, false] {
                stage.held.sidebar = sidebar
                let board = WelcomeLost.board(moment(.away), stage)
                let window = try #require(board.parts.first { $0.key == "wtb" })
                let page = try #require(WelcomeYours.frame(of: "y-page", in: window))
                let notice = try #require(board.parts.first { $0.key == "notice" })
                #expect(abs(notice.frame.maxX - (page.maxX - WelcomeLost.noticeInset.width)) < 0.5, "sidebar \(sidebar)")
                #expect(abs(notice.frame.maxY - (page.maxY - WelcomeLost.noticeInset.height)) < 0.5, "sidebar \(sidebar)")
                #expect(notice.frame.height == Notice.side)
                #expect(!notice.takesClicks)
            }
        }
    }

    @Test func thePickerShowsTheSettingNow() throws {
        try over(tabs: 2, after: .month) { stage, _ in
            #expect(WelcomeLost.after(stage) == .month)
            let card = try #require(WelcomeLost.board(moment(.away), stage).parts.first { $0.key == "away-card" })
            #expect(card.version == AnyHashable("A month"))
            #expect(card.takesClicks)
            #expect(card.frame.origin == CGPoint(x: 824, y: 160))
            #expect(card.frame.maxY + 16 + 16 < 716)
        }
    }

    /// On the space the welcome began on, the window-to-be's rows keep
    /// their keys from `landed` through chapter 2 into `away`, so they glide.
    @Test func theRowsCarryFromLandedOnTheStartingSpace() throws {
        try WelcomeStage.staged(arc()) { stage in
            @MainActor func rows(_ board: WelcomeBoard) throws -> Set<String> {
                let wtb = try #require(board.parts.first { $0.key == "wtb" })
                return Set(parts(in: wtb).map(\.key).filter { $0.hasPrefix("y-pin-") || $0.hasPrefix("y-f-") })
            }
            stage.held.sidebar = true
            let landed = try rows(WelcomeLanded.board(moment(.landed), stage))
            #expect(!landed.isEmpty)
            #expect(try rows(WelcomeKeys.board(moment(.arcKeysTry), stage)) == landed)
            #expect(try rows(WelcomeLost.board(moment(.away), stage)) == landed)
            #expect(try rows(WelcomeLost.board(moment(.away, "arrive"), stage)) == landed)
            #expect(try rows(WelcomeLost.board(moment(.library), stage)) == landed)
        }
    }

    // MARK: - library

    @Test func theLibrarySaysWhereTheArchiveIs() {
        var dia = WelcomePretend()
        dia.browsers = .dia
        dia.bring = .brought
        WelcomeStage.staged(dia) { stage in
            let words = WelcomeLost.words(moment(.library), stage)
            #expect(words.title == "Nothing gets lost.")
            #expect(words.sub == "It waits in the Library for 30 days.")
            #expect(words.primary == "Continue")
        }
        WelcomeStage.staged(arc()) { stage in
            #expect(WelcomeLost.words(moment(.library), stage).sub == "It waits in the Library for 30 days. Your Arc archive is already there.")
        }
        // This run's report added archived tabs.
        WelcomeStage.staged(WelcomePretend()) { stage in
            defer { stage.bringing.forget() }
            stage.bringing.forget()
            #expect(WelcomeLost.words(moment(.library), stage).sub == "It waits in the Library for 30 days.")
            var report = ImportReport()
            report[.archived].added = 12
            stage.bringing.pretendReport(report)
            #expect(WelcomeLost.words(moment(.library), stage).sub == "It waits in the Library for 30 days. Your Arc archive is already there.")
        }
    }

    @Test func theRailIsTheAppsWithArchiveChosen() throws {
        try WelcomeStage.staged(arc()) { stage in
            let board = WelcomeLost.board(moment(.library), stage)
            let rail = try #require(board.parts.first { $0.key == "lib-rail" })
            let rows = rail.children.compactMap { $0.version?.base as? WelcomeLost.RailRow }
            #expect(rows.map(\.title) == LibrarySection.rail(private: false).map(\.title))
            #expect(rows.map(\.title) == ["Archive", "History", "Downloads", "Media", "Spaces", "Routing", "Settings"])
            #expect(rail.children.map(\.key) == LibrarySection.rail(private: false).map { "rail-" + $0.rawValue })
            #expect(rows.filter(\.chosen).map(\.title) == ["Archive"])
            #expect(rail.children.first { $0.key == "rail-archive" }.flatMap { $0.version?.base as? WelcomeLost.RailRow }?.chosen == true)
            #expect(rail.frame.width == LibraryMetrics.rail)
            #expect(board.parts.contains { $0.key == "wtb" })
            #expect(board.parts.contains { $0.key == "lib-dim" })
            // The search says what the app's own field says.
            let panel = try #require(board.parts.first { $0.key == "lib-panel" })
            let said = try #require(panel.version?.base as? String)
            #expect(WelcomeLost.search == "Search " + LibrarySection.archive.title.lowercased())
            #expect(said.hasPrefix("Search archive "))
            let rowKeys = board.parts.map(\.key).filter { $0.hasPrefix("lib-row-") }
            #expect(rowKeys == (0..<5).map { "lib-row-\($0)" })
            // The rows come in 30 ms apart.
            let delays = board.parts.filter { $0.key.hasPrefix("lib-row-") }.map { $0.delay ?? 0 }
            for (a, b) in zip(delays, delays.dropFirst()) { #expect(abs(b - a - 0.03) < 0.0001) }
        }
    }

    @Test func anEmptyArchiveShowsTheTabsThatLeftUnderToday() throws {
        _ = TabArchive.shared.ready()
        try over(tabs: 5) { stage, window in
            // A space of its own, and the Library listing this space only:
            // nothing anyone archived before is in it.
            let browser = window.browser
            browser.prefs.usesSpaces = true
            let lost = window.space("Lost", color: .systemTeal)
            browser.switchSpace(to: lost)
            browser.lay((0..<5).map { index in window.page("Tab \(index)", "https://lost-\(index).welcome.test/") })
            let here = browser.library.archiveHere
            defer { browser.library.archiveHere = here }
            browser.library.archiveHere = true
            let now = Date()
            let empty = WelcomeLost.archive(stage, now: now)
            #expect(empty.count == 1)
            #expect(empty.first?.day == "Today")
            #expect(empty.first?.titles == ["Tab 1", "Tab 2", "Tab 3", "Tab 4"])

            // Archived tabs: the app's own headings, six rows at most.
            let ages: [TimeInterval] = [60, 120, 180, 86_400 + 60, 86_400 + 120, 3 * 86_400, 3 * 86_400 + 60, 4 * 86_400]
            let added = ages.enumerated().map { index, age in
                ArchivedTab(url: URL(string: "https://archived-\(index).welcome.test/")!, title: "Archived \(index)",
                            at: now.addingTimeInterval(-age), space: lost, spaceName: "Lost")
            }
            TabArchive.shared.add(added)
            defer { TabArchive.shared.remove(ids: Set(added.map(\.id))) }
            let listed = WelcomeLost.archive(stage, now: now)
            let rows = LibraryArchive.rows(TabArchive.listed(TabArchive.shared.drawn, space: lost, now: now))
            let days = LibraryBuckets.grouped(rows, by: \.at, now: now, locale: AppDates.locale)
            #expect(listed.map(\.day) == Array(days.map(\.title).prefix(listed.count)))
            #expect(listed.first?.day == "Today")
            #expect(listed.first?.titles == ["Archived 0", "Archived 1", "Archived 2"])
            #expect(listed.reduce(0) { $0 + $1.titles.count } == 6)
        }
    }

    /// The Archive read while it is still loading, or changed while the
    /// beat is up: the stage draws `library` again with what it holds now,
    /// and lets the archive go on leaving the beat.
    @Test func theLibraryFollowsTheArchive() async throws {
        _ = NSApplication.shared
        _ = TabArchive.shared.ready()
        let window = Window()
        let stage = WelcomeStage.shared
        let saved = (stage.pretend, stage.beat, stage.browser, stage.started)
        let browser = window.browser
        let here = browser.library.archiveHere
        var added: [ArchivedTab] = []
        defer {
            TabArchive.shared.remove(ids: Set(added.map(\.id)))
            browser.library.archiveHere = here
            browser.welcoming = false
            if saved.1 == .welcome { stage.reset() } else { stage.go(saved.1) }
            stage.standOver(saved.2)
            stage.pretendStarted(saved.3)
            stage.pretend = saved.0
            window.close()
        }
        // A space of its own, one tab: nothing leaves, nothing archived.
        browser.prefs.usesSpaces = true
        let lost = window.space("Lost", color: .systemTeal)
        browser.switchSpace(to: lost)
        browser.lay([window.page("Only", "https://only.welcome.test/")])
        browser.library.archiveHere = true

        var pretend = WelcomePretend()
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        stage.pretend = pretend
        browser.welcoming = true
        stage.standOver(browser)
        stage.pretendStarted(true)
        stage.go(.library)
        #expect(stage.beat == .library)
        #expect(!stage.view.keys.contains("lib-row-0"))

        added = [ArchivedTab(url: URL(string: "https://archived-late.welcome.test/")!, title: "Archived late",
                             space: lost, spaceName: "Lost")]
        TabArchive.shared.add(added)
        let end = Date().addingTimeInterval(2)
        while !stage.view.keys.contains("lib-row-0"), Date() < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(stage.view.keys.contains("lib-row-0"))
        #expect(WelcomeLost.following)

        stage.go(.look)
        #expect(!WelcomeLost.following)
    }

    @Test func pretendedArcSuppliesItsArchive() {
        WelcomeStage.staged(arc()) { stage in
            let listed = WelcomeLost.archive(stage)
            #expect(listed.map(\.day) == ["Today", "Yesterday"])
            #expect(listed.map(\.titles.count) == [3, 2])
        }
    }

    @Test func theWaysFollowTheLayoutAndTheKey() {
        WelcomeStage.staged(arc()) { stage in
            let key = Keymap.shared.keys(.library)
            stage.held.sidebar = true
            let side = WelcomeLost.ways(stage)
            #expect(side.map(\.name) == (key == nil ? ["Sidebar", "Trackpad"] : ["Sidebar", "Keyboard", "Trackpad"]))
            #expect(side.first?.words == "The button at the bottom")
            #expect(side.last?.words == "Swipe past your first space")
            if let key { #expect(side.first { $0.name == "Keyboard" }?.words == key.text) }
            stage.held.sidebar = false
            #expect(!WelcomeLost.ways(stage).contains { $0.name == "Sidebar" })
        }
        let library = Hotkey("l", [.option, .shift])
        #expect(WelcomeLost.ways(sidebar: true, key: library).map(\.name) == ["Sidebar", "Keyboard", "Trackpad"])
        #expect(WelcomeLost.ways(sidebar: true, key: library).first { $0.name == "Keyboard" }?.words == "⌥⇧L")
        #expect(WelcomeLost.ways(sidebar: false, key: library).map(\.name) == ["Keyboard", "Trackpad"])
        // The Library's key cleared: no Keyboard row.
        #expect(WelcomeLost.ways(sidebar: true, key: nil).map(\.name) == ["Sidebar", "Trackpad"])
    }

    @Test func nothingHereOpensTheRealLibrary() throws {
        try over(tabs: 3) { stage, window in
            _ = WelcomeLost.board(moment(.library), stage)
            _ = WelcomeLost.archive(stage)
            #expect(!window.browser.libraryOpen)
        }
    }
}
