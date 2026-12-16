import AppKit
import Foundation

// What a launch reopens, and what it archives first.
//
// Opal comes back as it was left: the same windows, the same tabs. Two
// settings change that. "Archive today's tabs when Opal quits" (Settings ›
// Tabs): a clean quit leaves the time it happened, and the next launch
// opens one window with every tab of today's from before that time in the
// Library's Archive (TabArchive), pinned and kept tabs where they were.
// "If Opal didn't quit cleanly" (Settings › General): continue as it was,
// start fresh the same way, or come back as it was and ask.
//
// It is decided once, in CrashSessions.start, which knows how the last run
// ended, before any window reads a row. The time a quit left is never used
// after an unclean one: the tabs opened since that quit were never looked
// at by it, and the choice above is what the person asked for then.
//
// Where this came from: the three choices and their saved words
// ("continue", "fresh", "ask"), and continuing for any other word, are
// Vane's (Sources/Vane/Crash.swift, offerRestore; SettingsWindow.swift,
// afterCrashChoices). (c) 2026 Nuh Naci Kusculu, MIT.

/// What a launch does after a run that did not quit cleanly.
enum AfterCrash: String, CaseIterable {
    case resume = "continue", fresh, ask

    var title: String {
        switch self {
        case .resume: return "Continue where I left off"
        case .fresh: return "Start fresh"
        case .ask: return "Ask me"
        }
    }

    static let key = "launch.afterCrash"

    /// A word a later version wrote continues, as nothing saved does.
    nonisolated static func saved(in store: UserDefaults) -> AfterCrash {
        store.string(forKey: key).flatMap(AfterCrash.init) ?? .resume
    }

    static var saved: AfterCrash { saved(in: Store.settings) }
}

enum LaunchPlan {
    struct Plan: Equatable {
        /// The windows other than the first come back, as they always did.
        var reopensWindows: Bool
        /// Today's tabs last looked at by then go to the Archive as each
        /// row is first read; nil, none do.
        var archivesBefore: Date?
        /// Everything is back, and the person is asked whether to keep it.
        var asks: Bool

        /// A launch as it always was: everything back, nothing archived.
        static let usual = Plan(reopensWindows: true, archivesBefore: nil, asks: false)
    }

    /// Settings › Tabs' "Archive today's tabs when Opal quits".
    static let atQuitKey = "tidy.atQuit"
    /// When Opal last quit cleanly with that on, in seconds since 1970.
    /// This Mac's own: never synced (SyncShapes.settingKeys).
    static let stampKey = "tidy.quit-stamp"

    /// quitStamp: when Opal last quit cleanly with archive-at-quit on; nil otherwise.
    nonisolated static func plan(unclean: Bool, afterCrash: AfterCrash, quitStamp: Date?, now: Date) -> Plan {
        guard unclean else { return Plan(reopensWindows: quitStamp == nil, archivesBefore: quitStamp, asks: false) }
        switch afterCrash {
        case .resume: return Plan(reopensWindows: true, archivesBefore: nil, asks: false)
        case .fresh: return Plan(reopensWindows: false, archivesBefore: now, asks: false)
        case .ask: return Plan(reopensWindows: true, archivesBefore: nil, asks: true)
        }
    }

    /// The time the last clean quit left, while the setting is still on:
    /// turned off since, on another Mac too, a stamp left behind is not one.
    nonisolated static func quitStamp(in store: UserDefaults) -> Date? {
        guard store.bool(forKey: atQuitKey), let stamp = store.object(forKey: stampKey) as? Double else { return nil }
        return Date(timeIntervalSince1970: stamp)
    }

    /// Opal is quitting to come straight back: an update's restart, or a
    /// restore's (Updater.relaunch, SoftwareUpdate). Nobody quit.
    @MainActor static var restarting = false

    /// A clean quit, every row written: the time is left for the next
    /// launch with the setting on, and taken away with it off. A restart
    /// Opal made itself leaves none: everything comes back as it was.
    nonisolated static func quit(archives: Bool, restarting: Bool = false, at date: Date = Date(), in store: UserDefaults = Store.settings) {
        if archives, !restarting {
            store.set(date.timeIntervalSince1970, forKey: stampKey)
        } else {
            store.removeObject(forKey: stampKey)
        }
    }

    /// The plan from what is saved. `restored`: a backup's rows were put
    /// in place at this launch (Backups.restoreAtLaunch); those are what
    /// was asked for, not old tabs, so the quit before it archives none.
    nonisolated static func decided(unclean: Bool, restored: Bool = false, now: Date, in store: UserDefaults) -> Plan {
        plan(unclean: unclean, afterCrash: AfterCrash.saved(in: store), quitStamp: restored ? nil : quitStamp(in: store), now: now)
    }

    /// This launch's, decided once in CrashSessions.start(), before any
    /// window reads a row. Until then, and in a unit test, a launch as it
    /// always was.
    @MainActor static var now = Plan.usual

    @MainActor static func decide(unclean: Bool, restored: Bool, at date: Date = Date(), in store: UserDefaults = Store.settings) {
        now = decided(unclean: unclean, restored: restored, now: date, in: store)
    }
}

// MARK: - asked after an unclean quit

extension LaunchPlan {
    /// The card "Ask me" puts up once the windows are back. Keep Them is
    /// Return's answer. Start Fresh is the other button and has no key:
    /// Escape, and the card put away any other way, changes nothing.
    @MainActor static var question: Question {
        Question(title: "Opal quit unexpectedly", detail: "Your windows and tabs are back as they were.",
                 icon: NSApplication.shared.applicationIconImage, ownIcon: true, yes: "Keep Them", no: "", other: "Start Fresh")
    }

    /// Whether an answer keeps everything: all but the other button.
    nonisolated static func keeps(yes: Bool, other: Bool) -> Bool { !(yes && other) }

    /// The answer carried out. Keep Them changes nothing. Start Fresh
    /// leaves the first window with today's tabs in the Library's
    /// Archive, as a launch set to start fresh would have: `others`, the
    /// windows shut for it, from their files (BrowserWindows.archiveRows),
    /// the first window's rows where they stand, and a space it has not
    /// shown yet when its row is read. The windows still holding a tab
    /// the Archive does not keep.
    @MainActor @discardableResult
    static func answered(keep: Bool, first: Browser, others: [UUID], at date: Date = Date()) -> [UUID] {
        guard !keep else { return [] }
        let held = BrowserWindows.archiveRows(of: others, spaces: BrowserWindows.spaces(of: first), now: date)
        first.launch = Plan(reopensWindows: false, archivesBefore: date, asks: false)
        first.archive(before: date)
        first.archiveEveryRowFile()
        return held
    }

    /// Asked once, when this launch is to ask and the first window is up.
    /// Hidden, at login or for agents, there is nobody to answer: it stays
    /// owed, and is asked when Opal is shown (Headless.show). `ask`: the
    /// card put up, and whether its answer keeps everything. Nil, nothing
    /// asked.
    @MainActor @discardableResult
    static func askIfOwed(first: Browser, hidden: Bool? = nil,
                          ask: (@MainActor (Question) async -> Bool)? = nil) -> Task<Void, Never>? {
        guard now.asks, !(hidden ?? Headless.hidden) else { return nil }
        now.asks = false
        return Task { @MainActor in
            let keeps: Bool
            if let ask {
                keeps = await ask(question)
            } else {
                let yes = await Questions.shared.ask(question)
                keeps = LaunchPlan.keeps(yes: yes, other: Questions.shared.ticked)
            }
            guard !keeps else { return }
            BrowserWindows.shared.startFresh(first: first)
        }
    }
}
