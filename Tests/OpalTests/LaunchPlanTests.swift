import Foundation
import Testing
@testable import Opal

/// What a launch reopens and what it archives first (LaunchPlan.swift):
/// the rules as plain values, the saved choices read from settings of
/// their own, and the ledger's word about the run before, kept past the
/// moment its marker is replaced.
@MainActor @Suite(.serialized)
struct LaunchPlanTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)
    private let stamp = Date(timeIntervalSince1970: 1_990_000)

    private func settings(_ body: (UserDefaults) throws -> Void) rethrows {
        let suite = "launch-plan-" + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        try body(store)
    }

    // MARK: - a restart Opal made itself

    /// An update's restart is Opal's doing, not a quit: it leaves no time,
    /// and takes away the one an earlier quit left, so everything comes
    /// back as it was.
    @Test func aRestartOpalMadeItselfLeavesNoStamp() {
        settings { store in
            store.set(true, forKey: LaunchPlan.atQuitKey)
            LaunchPlan.quit(archives: true, at: stamp, in: store)
            #expect(LaunchPlan.quitStamp(in: store) == stamp)
            LaunchPlan.quit(archives: true, restarting: true, at: now, in: store)
            #expect(LaunchPlan.quitStamp(in: store) == nil)
            #expect(LaunchPlan.decided(unclean: false, now: now, in: store) == .usual)
        }
    }

    // MARK: - the rules

    @Test func aCleanQuitWithAStampOpensOneWindowAndArchivesBeforeIt() {
        let plan = LaunchPlan.plan(unclean: false, afterCrash: .resume, quitStamp: stamp, now: now)
        #expect(plan == .init(reopensWindows: false, archivesBefore: stamp, asks: false))
    }

    @Test func aCleanQuitWithNoStampReopensEverything() {
        for choice in AfterCrash.allCases {
            let plan = LaunchPlan.plan(unclean: false, afterCrash: choice, quitStamp: nil, now: now)
            #expect(plan == .init(reopensWindows: true, archivesBefore: nil, asks: false), "\(choice)")
        }
    }

    @Test func continueAfterAnUncleanQuitReopensEverything() {
        let plan = LaunchPlan.plan(unclean: true, afterCrash: .resume, quitStamp: nil, now: now)
        #expect(plan == .init(reopensWindows: true, archivesBefore: nil, asks: false))
    }

    @Test func startFreshAfterAnUncleanQuitArchivesEverythingUpToNow() {
        let plan = LaunchPlan.plan(unclean: true, afterCrash: .fresh, quitStamp: nil, now: now)
        #expect(plan == .init(reopensWindows: false, archivesBefore: now, asks: false))
    }

    @Test func askAfterAnUncleanQuitReopensEverythingThenAsks() {
        let plan = LaunchPlan.plan(unclean: true, afterCrash: .ask, quitStamp: nil, now: now)
        #expect(plan == .init(reopensWindows: true, archivesBefore: nil, asks: true))
    }

    @Test func aStampIsNeverAppliedAfterAnUncleanQuit() {
        #expect(LaunchPlan.plan(unclean: true, afterCrash: .resume, quitStamp: stamp, now: now)
            == .init(reopensWindows: true, archivesBefore: nil, asks: false))
        #expect(LaunchPlan.plan(unclean: true, afterCrash: .ask, quitStamp: stamp, now: now)
            == .init(reopensWindows: true, archivesBefore: nil, asks: true))
        // Start fresh archives up to this launch, not up to an older quit.
        #expect(LaunchPlan.plan(unclean: true, afterCrash: .fresh, quitStamp: stamp, now: now).archivesBefore == now)
    }

    // MARK: - what is saved

    @Test func withNothingSavedLaunchDoesWhatItAlwaysDid() {
        settings { store in
            #expect(AfterCrash.saved(in: store) == .resume)
            #expect(LaunchPlan.quitStamp(in: store) == nil)
            for unclean in [false, true] {
                #expect(LaunchPlan.decided(unclean: unclean, now: now, in: store)
                    == .init(reopensWindows: true, archivesBefore: nil, asks: false))
            }
        }
    }

    @Test func theSavedChoiceIsReadAndAnUnknownWordContinues() {
        settings { store in
            store.set("fresh", forKey: AfterCrash.key)
            #expect(AfterCrash.saved(in: store) == .fresh)
            store.set("ask", forKey: AfterCrash.key)
            #expect(AfterCrash.saved(in: store) == .ask)
            #expect(LaunchPlan.decided(unclean: true, now: now, in: store).asks)
            store.set("continue", forKey: AfterCrash.key)
            #expect(AfterCrash.saved(in: store) == .resume)
            store.set("something a later Opal wrote", forKey: AfterCrash.key)
            #expect(AfterCrash.saved(in: store) == .resume)
        }
    }

    @Test func aStampIsReadOnlyWhileTheSettingIsOn() {
        settings { store in
            store.set(stamp.timeIntervalSince1970, forKey: LaunchPlan.stampKey)
            #expect(LaunchPlan.quitStamp(in: store) == nil, "the stamp alone, with the setting off, archives nothing")
            store.set(true, forKey: LaunchPlan.atQuitKey)
            #expect(LaunchPlan.quitStamp(in: store) == stamp)
            #expect(LaunchPlan.decided(unclean: false, now: now, in: store)
                == .init(reopensWindows: false, archivesBefore: stamp, asks: false))
            #expect(LaunchPlan.decided(unclean: true, now: now, in: store).archivesBefore == nil,
                    "never after an unclean quit")
        }
    }

    /// A restore asked for before the relaunch put a backup's rows in
    /// place: those are what was asked for, not old tabs to archive.
    @Test func aBackupRestoredAtThisLaunchIsNotArchived() {
        settings { store in
            store.set(true, forKey: LaunchPlan.atQuitKey)
            store.set(stamp.timeIntervalSince1970, forKey: LaunchPlan.stampKey)
            #expect(LaunchPlan.decided(unclean: false, restored: true, now: now, in: store)
                == .init(reopensWindows: true, archivesBefore: nil, asks: false))
        }
    }

    // MARK: - the preferences

    @Test func thePreferencesKeepBothChoices() {
        let store = Store.settings
        let was = [LaunchPlan.atQuitKey, AfterCrash.key].map { ($0, store.object(forKey: $0)) }
        defer { for (key, value) in was { store.set(value, forKey: key) } }
        store.removeObject(forKey: LaunchPlan.atQuitKey)
        store.removeObject(forKey: AfterCrash.key)
        let prefs = Preferences()
        #expect(!prefs.archivesAtQuit && prefs.afterCrash == .resume, "today's behavior until chosen")

        prefs.archivesAtQuit = true
        prefs.afterCrash = .ask
        #expect(store.bool(forKey: LaunchPlan.atQuitKey))
        #expect(store.string(forKey: AfterCrash.key) == "ask")
        let read = Preferences()
        #expect(read.archivesAtQuit && read.afterCrash == .ask)
    }

    // MARK: - the ledger

    @Test func theLedgersAnswerIsKeptPastBegin() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("launch-plan-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func run(_ pid: Int32) -> CrashSessionLedger.Run {
            .init(started: now, observed: now, version: "0.13.0", build: 1, os: "26.0", pid: pid, processIDs: [pid])
        }
        // A first run that never quit.
        let first = CrashSessionLedger(folder: folder)
        try CrashSessions.begin(run(1), in: first)
        #expect(!CrashSessions.endedUncleanAtLaunch, "nothing ran before it")
        _ = try first.pending()

        // The next launch: the marker is this run's once begun, so the
        // ledger itself can no longer say how the last one ended.
        let second = CrashSessionLedger(folder: folder)
        try CrashSessions.begin(run(2), in: second)
        #expect(second.endedUnclean)
        #expect(CrashSessions.endedUncleanAtLaunch)
        try second.finish()

        // After a clean quit: no.
        let third = CrashSessionLedger(folder: folder)
        try CrashSessions.begin(run(3), in: third)
        #expect(!CrashSessions.endedUncleanAtLaunch)
        try third.finish()
    }
}
