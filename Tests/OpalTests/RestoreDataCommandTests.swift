import AppKit
import Foundation
import Testing
@testable import Opal

/// Restore Data… as the field and the menus have it: found by name ahead of
/// history and web suggestions, in the half of the catalog everyone has
/// (AGENTS.md, "Menu actions stay discoverable in the command field"), and
/// the words its list and its question say.
@MainActor
@Suite(.serialized)
struct RestoreDataCommandTests {
    private func withPage(_ body: (Browser) throws -> Void) rethrows {
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        let suite = "app.opal.browser.test.restore-data-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        browser.favorites = FieldFavorites(defaults: defaults)
        let tab = Tab(bench: true)
        tab.restore(url: URL(string: "https://restore-\(UUID().uuidString.lowercased()).example/")!, title: "A page")
        browser.lay([tab])
        browser.activeID = tab.id
        let suggestions = browser.prefs.searchSuggest
        let requests = browser.prefs.fieldRequests
        let commands = FieldUnder.shared.commands
        let more = browser.prefs.menuCommands
        let ask = RestoreData.ask
        browser.prefs.searchSuggest = false
        browser.prefs.fieldRequests = false
        FieldUnder.shared.commands = true
        browser.history = History([])
        defer {
            defaults.removePersistentDomain(forName: suite)
            RestoreData.ask = ask
            browser.dismiss()
            browser.letGo()
            browser.dozing?.invalidate()
            browser.stuck.timer?.invalidate()
            browser.pressure?.cancel()
            browser.prefs.searchSuggest = suggestions
            browser.prefs.fieldRequests = requests
            browser.prefs.menuCommands = more
            FieldUnder.shared.commands = commands
            if let id = browser.windowID {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            }
        }
        try body(browser)
    }

    /// With More Commands in the Field off as well as on.
    @Test(arguments: [false, true])
    func typingItsNameOffersItFirst(more: Bool) throws {
        try withPage { browser in
            browser.prefs.menuCommands = more
            // A page visited often under the same words must not lead it.
            let url = URL(string: "https://restore.example.test/data")!
            browser.history = History([Visit(url: url.absoluteString, key: Address.pretty(url),
                                             title: "Restore Data", count: 200, last: Date(), typed: 100)])
            #expect(Command.restoreData.available(in: browser))
            for words in ["restore data", "Restore Data", "Restore Data…", "restore backup", "restore sidebar", "backups"] {
                browser.replaceTyped(words)
                #expect(browser.offers.first?.kind == .command(.restoreData), "\(words): \(browser.offers.prefix(3).map { String(describing: $0.kind) })")
                let merged = SearchSuggestions.merge([Suggestion(key: words + " mac", title: "", url: nil, kind: .suggested)],
                                                     into: browser.offers, lead: browser.query.lead)
                #expect(merged.list.first?.kind == .command(.restoreData), "\(words), with suggestions")
            }
        }
    }

    @Test func runningItOpensTheListOfBackups() throws {
        try withPage { browser in
            var asked: [Browser] = []
            RestoreData.ask = { asked.append($0) }
            Command.restoreData.run(in: browser)
            #expect(asked.count == 1)
            #expect(asked.first === browser)
        }
    }

    @Test func theCommandIsInTheCatalogEveryoneHas() {
        #expect(Command.restoreData.title == "Restore Data…")
        #expect(MenuCommands.everyone.contains(.restoreData))
        #expect(MenuCommands.global.contains(.restoreData))
        #expect(Command.restoreData.opens)
    }

    /// With sync on a restore keeps what was opened since (SyncRestore),
    /// and the question and the report say so; without it, not a word.
    @Test func withSyncOnTheQuestionAndTheReportSayWhatStays() {
        let stays = "With sync on, tabs and spaces opened since the backup stay."
        let row = RestoreData.Row(point: .init(url: URL(fileURLWithPath: "/tmp/2026-06-01T120000-quit"), date: Date(), reason: .quit),
                                  holds: .init(spaces: 4, pinned: 14, tabs: 37))
        let plain = RestoreData.warning(restoring: row, over: nil)
        let synced = RestoreData.warning(restoring: row, over: nil, signedOut: ["Work"], synced: true)
        #expect(!plain.contains("sync"))
        #expect(synced.contains("saved as a backup first, so you can go back. " + stays + " Opal will quit and reopen."))
        #expect(synced.hasSuffix(RestoreData.signedOutWords(["Work"])))
        let point = "2026-06-01T120000-quit"
        let told = RestoreData.said(Backups.Outcome(point: point, restored: true, before: "2026-06-02T120000-restore", synced: true)).text
        #expect(told.contains("as they were in the backup from"))
        #expect(told.contains(". " + stays + " What you had before was saved"))
        #expect(!RestoreData.said(Backups.Outcome(point: point, restored: true)).text.contains("sync"))
        #expect(!RestoreData.said(Backups.Outcome(point: point, restored: false, why: .late, synced: true)).text.contains("sync"))
    }

    // MARK: Settings › General › Backups

    @Test func backupsIsFoundInSettingsSearch() {
        // A page further in from General, never in the sidebar.
        #expect(SettingsPage.backups.parent == .general && SettingsPage.backups.englishTitle == "Backups")
        #expect(SettingsPage.backups.inSheet && SettingsPage.backups.tab == .general)
        #expect(SettingsPage.backups.blurb == "Opal keeps a copy of your spaces, pinned tabs and tabs once a day and each time it quits.")
        #expect(SettingsResult.search("Backups").rows.contains(.page(.backups)))
        let rows: [(id: String, page: SettingsPage, title: String)] = [
            ("backups", .general, "Backups"), ("backups-days", .backups, "Keep backups for"),
            ("backups-restore", .backups, "Restore Data"), ("backups-export", .backups, "Export Backup"),
            ("backups-restore-file", .backups, "Restore Backup"),
        ]
        func finds(_ words: String, _ id: String) -> Bool {
            SettingsResult.search(words).rows.contains { if case .item(let item) = $0 { return item.id == id } else { return false } }
        }
        for row in rows {
            let item = SettingsItem.all.first { $0.id == row.id }
            #expect(item?.page == row.page && item?.title == row.title, "\(row.id)")
            #expect(finds(row.title, row.id), "\(row.title)")
        }
        // By what someone would call them.
        #expect(finds("recovery points", "backups-days"))
        #expect(finds("opalbackup", "backups-export") && finds("opalbackup", "backups-restore-file"))
        #expect(finds("deleted space", "backups-restore"))
        #expect(BackupDays.allCases.map(\.title) == ["7 days", "14 days", "30 days", "90 days"])
    }

    /// Putting a backup back, saving one and taking one in are the
    /// person's to do; how long copies are kept is a choice like any other,
    /// this Mac's own.
    @Test func theBackupButtonsAreThePersons() throws {
        for id in ["backups-restore", "backups-export", "backups-restore-file"] {
            let item = try #require(SettingsItem.all.first { $0.id == id })
            #expect(NativeActions.classification(item) == "user_only", "\(id)")
        }
        // A shorter time removes the older copies at once: the person's too.
        let days = try #require(SettingsItem.all.first { $0.id == "backups-days" })
        #expect(NativeActions.classification(days) == "user_only")
        #expect(!NativeSetting.all.contains { $0.id == "backups-days" })
        #expect(!SyncShapes.settingKeys.contains(BackupDays.key))
        // The row on General only opens the page.
        let row = try #require(SettingsItem.all.first { $0.id == "backups" })
        #expect(NativeActions.classification(row) == "ui_only" && NativeActions.uiOnly.contains("backups"))
    }

    /// The question names each space the backup holds, a line each under
    /// what it replaces, and above who comes back signed out.
    @Test func theConfirmationListsTheSpaces() {
        let row = RestoreData.Row(point: .init(url: URL(fileURLWithPath: "/tmp/2026-06-01T120000-quit"), date: Date(), reason: .quit),
                                  holds: .init(spaces: 3, pinned: 12, tabs: 14))
        let spaces = [Backups.Held(space: "Personal", pinned: 5, tabs: 6), Backups.Held(space: "Work", pinned: 2, tabs: 5),
                      Backups.Held(space: "Travel", pinned: 0, tabs: 1)]
        let lines = "Personal: 5 pinned, 6 tabs\nWork: 2 pinned, 5 tabs\nTravel: 0 pinned, 1 tab"
        #expect(RestoreData.lines(spaces) == lines)
        let plain = RestoreData.warning(restoring: row, over: nil)
        #expect(RestoreData.warning(restoring: row, over: nil, spaces: spaces) == plain + "\n\n" + lines)
        let both = RestoreData.warning(restoring: row, over: nil, signedOut: ["Work"], synced: true, spaces: spaces)
        #expect(both.hasSuffix("Opal will quit and reopen.\n\n" + lines + "\n\n" + RestoreData.signedOutWords(["Work"])))
        // A backup with no list of spaces: the question as it was.
        #expect(RestoreData.warning(restoring: row, over: nil, spaces: []) == plain)
    }

    @Test func theListAndTheQuestionSayWhatACopyHolds() {
        #expect(RestoreData.words(.init(spaces: 1, pinned: 1, tabs: 1)) == "1 space, 1 pinned tab, 1 tab")
        #expect(RestoreData.words(.init(spaces: 3, pinned: 12, tabs: 0)) == "3 spaces, 12 pinned tabs, 0 tabs")
        #expect(Backups.Reason.allCases.allSatisfy { !RestoreData.why($0).isEmpty })
        let row = RestoreData.Row(point: .init(url: URL(fileURLWithPath: "/tmp/2026-06-01T120000-quit"), date: Date(), reason: .quit),
                                  holds: .init(spaces: 4, pinned: 14, tabs: 37))
        let warning = RestoreData.warning(restoring: row, over: .init(spaces: 3, pinned: 12, tabs: 40))
        // What goes, what comes, that it can be undone, and that the app reopens.
        #expect(warning.contains("3 spaces, 12 pinned tabs, 40 tabs"))
        #expect(warning.contains("4 spaces, 14 pinned tabs, 37 tabs"))
        #expect(warning.contains("saved as a backup first"))
        #expect(warning.contains("quit and reopen"))
        #expect(RestoreData.when(Date()).hasPrefix("Today"))
    }

    // MARK: a restore that does not start, and what a launch says of one

    @Test func aRestartThatDoesNotHappenTakesTheAskingBack() throws {
        let backups = FileManager.default.temporaryDirectory.appendingPathComponent("restore-data-\(UUID())")
        let copy = backups.appendingPathComponent("2026-06-01T120000-quit")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: backups) }
        let point = Backups.Point(url: copy, date: Date(), reason: .quit)
        let marker = Backups.marker(in: backups)
        var asked: [Bool] = []
        // The restart is tried with the restore asked for, and could not
        // be started: the browser is still here.
        let stayed = try #require(RestoreData.begin(point, backups: backups, relaunch: {
            asked.append(FileManager.default.fileExists(atPath: marker.path))
            return false
        }))
        #expect(asked == [true])
        #expect(stayed == .notRestarted)
        // Nothing is left to be done at some later launch, or to keep the
        // copy at quit from being taken.
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(Backups.outcome(in: backups) == nil)
        #expect(RestoreData.said(stayed).title == "Opal could not restart")
        #expect(RestoreData.said(stayed).text.contains("Nothing was changed"))

        // Under way, the quit put off a moment: the asking stays for the
        // launch that follows...
        #expect(RestoreData.begin(point, backups: backups, relaunch: { true }) == nil)
        #expect(FileManager.default.fileExists(atPath: marker.path))
        // ...and is taken back if the quit never comes.
        #expect(RestoreData.stillHere(backups: backups) == .notRestarted)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(RestoreData.stillHere(backups: backups) == nil)
    }

    @Test func whatALaunchSaysOfARestore() {
        let copy = "2026-06-01T120000-quit", before = "2026-06-03T091500-before-restore"
        let done = RestoreData.said(.init(point: copy, restored: true, before: before))
        #expect(done.title == "Your sidebar was restored")
        #expect(done.text.contains("Jun 1, 2026"))
        #expect(done.text.contains("Restore Data…"))
        // Each way it can fail says nothing was changed, in its own words.
        var said: Set<String> = []
        for why in [Backups.Outcome.Why.late, .unreadable, .notSaved, .notPlaced] {
            let words = RestoreData.said(.init(point: copy, restored: false, why: why))
            #expect(words.title == "The backup was not restored", "\(why)")
            #expect(words.text.contains("Nothing was changed"), "\(why)")
            said.insert(words.text)
        }
        #expect(said.count == 4)
        // Except the one where something was: it says where the way back is.
        let partly = RestoreData.said(.init(point: copy, restored: false, why: .partial, before: before))
        #expect(partly.title == "The backup was only partly restored")
        #expect(!partly.text.contains("Nothing was changed"))
        #expect(partly.text.contains("Jun 3, 2026"))
        #expect(partly.text.contains("Before a restore"))
    }

    @Test func theTableShowsEachCopy() {
        let rows: [RestoreData.Row] = (0..<3).map { n in
            let url = URL(fileURLWithPath: "/tmp/\(n)")
            let date = Date().addingTimeInterval(Double(-n) * 86_400)
            let point = Backups.Point(url: url, date: date, reason: n == 0 ? .removal : .daily)
            let holds = Backups.Holds(spaces: n + 1, pinned: n, tabs: 2 * n)
            return RestoreData.Row(point: point, holds: holds)
        }
        let list = RestoreList(rows)
        #expect(list.numberOfRows(in: list.table) == 3)
        // The newest is picked to begin with.
        #expect(list.chosen == rows[0])
        #expect(list.words(0, "why") == "Before a space was deleted")
        #expect(list.words(1, "when").hasPrefix("Yesterday"))
        #expect(list.words(2, "holds") == "3 spaces, 2 pinned tabs, 4 tabs")
    }
}
