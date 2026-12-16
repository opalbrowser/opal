import AppKit
import Foundation
import Testing
@testable import Opal

// What one Bring publishes for the welcome's `landed` beat (its parts
// taken, its report, its batch), and Undo Import asked about one batch
// only. Every ledger here is the test's own and never written to a file;
// every source is a made-up folder that is not there.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct WelcomeRunTests {
    /// A batch Undo Import can take back: one archived tab, nowhere.
    private func batch() -> ImportBatch {
        var batch = ImportBatch(source: "Arc")
        batch.archived = [UUID()]
        batch.arcArchive = ["run-test-\(UUID().uuidString)"]
        return batch
    }

    /// Waits on the main actor, a little at a time, until `done` holds.
    private func until(_ seconds: Double = 5, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Answers whatever is up, so nothing is left waiting for the next test.
    private func clear() { if Questions.shared.current != nil { Questions.shared.answer(false) } }

    @Test func askUndoImportTakesBackOnlyTheBatchNamed() async throws {
        _ = NSApplication.shared
        defer { clear() }
        let ledger = ImportLedger(persist: false)
        let a = batch(), b = batch()
        ledger.keep(a)
        ledger.keep(b)
        let browser = Browser(windowID: UUID())

        var heard: Bool?
        browser.askUndoImport(ledger: ledger, batch: a.id) { heard = $0 }
        #expect(Questions.shared.current == nil)
        #expect(heard == false)
        #expect(ledger.batches.map(\.id) == [a.id, b.id])

        heard = nil
        browser.askUndoImport(ledger: ledger, batch: b.id) { heard = $0 }
        try await until { Questions.shared.current != nil }
        #expect(Questions.shared.current?.title == "Undo the import from Arc?")
        #expect(heard == nil)
        Questions.shared.answer(true)
        try await until { heard != nil }
        #expect(heard == true)
        #expect(ledger.batches.map(\.id) == [a.id])
    }

    @Test func aNoLeavesTheBatchAndSaysSo() async throws {
        _ = NSApplication.shared
        defer { clear() }
        let ledger = ImportLedger(persist: false)
        let a = batch(), b = batch()
        ledger.keep(a)
        ledger.keep(b)
        let browser = Browser(windowID: UUID())

        var heard: Bool?
        browser.askUndoImport(ledger: ledger, batch: b.id) { heard = $0 }
        try await until { Questions.shared.current != nil }
        Questions.shared.answer(false)
        try await until { heard != nil }
        #expect(heard == false)
        #expect(ledger.batches.map(\.id) == [a.id, b.id])
    }

    // MARK: - "Brought in from Arc" at the hand-over

    /// The app's own toast, with Undo Import beside it.
    private func saidBroughtIn(_ browser: Browser) -> Bool {
        browser.toaster.shown && browser.toaster.words == "Brought in from Arc" && browser.toaster.act == "Undo Import"
    }

    @Test func aRunAllInUnderTheWelcomeIsSaidOnceAtTheHandOver() {
        _ = NSApplication.shared
        let ledger = ImportLedger(persist: false)
        let run = batch()
        ledger.keep(run)
        let browser = Browser(windowID: UUID())
        let bringing = Bringing()
        browser.welcoming = true
        bringing.broughtIn(from: "Arc", batch: run, ledger: ledger, in: browser)
        #expect(!browser.toaster.shown)
        browser.welcoming = false
        bringing.handedOver(browser)
        #expect(saidBroughtIn(browser))
        let nods = browser.toaster.nods
        bringing.handedOver(browser)
        #expect(browser.toaster.nods == nods)
    }

    @Test func aRunTakenBackBeforeTheHandOverIsNotSaid() {
        _ = NSApplication.shared
        let ledger = ImportLedger(persist: false)
        let run = batch()
        ledger.keep(run)
        let browser = Browser(windowID: UUID())
        let bringing = Bringing()
        browser.welcoming = true
        bringing.broughtIn(from: "Arc", batch: run, ledger: ledger, in: browser)
        ledger.took(back: run, said: "Removed")
        browser.welcoming = false
        bringing.handedOver(browser)
        #expect(!browser.toaster.shown)

        // Undo Import from the welcome forgets the run too.
        let again = batch()
        ledger.keep(again)
        browser.welcoming = true
        bringing.broughtIn(from: "Arc", batch: again, ledger: ledger, in: browser)
        bringing.forget()
        browser.welcoming = false
        bringing.handedOver(browser)
        #expect(!browser.toaster.shown)
    }

    /// A replay closed from its window (`dismissReplay`) gives the window
    /// back too: a run all in under it is said then, once, and a later
    /// replay's Finish or Skip says nothing of it.
    @Test func aRunUnderADismissedReplayIsSaidThenAndNotAtALaterReplay() {
        _ = NSApplication.shared
        let stage = WelcomeStage.shared
        let saved = (stage.coming, stage.started, stage.browser)
        let ledger = ImportLedger(persist: false)
        let run = batch()
        ledger.keep(run)
        let browser = Browser(windowID: UUID())
        let welcomed = browser.prefs.welcomed
        defer {
            browser.welcoming = false
            stage.bringing.handedOver(browser)
            browser.prefs.welcomed = welcomed
            stage.coming = saved.0
            stage.pretendStarted(saved.1)
            stage.standOver(saved.2)
        }
        stage.coming = .replay
        stage.pretendStarted(true)
        stage.standOver(browser)
        browser.prefs.welcomed = true
        browser.welcoming = true
        stage.bringing.broughtIn(from: "Arc", batch: run, ledger: ledger, in: browser)
        #expect(!browser.toaster.shown)

        stage.dismissReplay(in: browser)
        #expect(!browser.welcoming)
        #expect(saidBroughtIn(browser))
        let said = (browser.toaster.shown, browser.toaster.nods)

        // A later replay, up and handed over by its Finish or Skip.
        browser.welcoming = true
        browser.welcoming = false
        stage.bringing.handedOver(browser)
        #expect(browser.toaster.shown == said.0 && browser.toaster.nods == said.1)
    }

    @Test func aRunWithNothingToUndoIsNotSaidAtTheHandOver() {
        _ = NSApplication.shared
        let ledger = ImportLedger(persist: false)
        let run = ImportBatch(source: "Arc")
        #expect(!run.undoable)
        ledger.keep(run)
        let browser = Browser(windowID: UUID())
        let bringing = Bringing()
        browser.welcoming = true
        bringing.broughtIn(from: "Arc", batch: run, ledger: ledger, in: browser)
        browser.welcoming = false
        bringing.handedOver(browser)
        #expect(!browser.toaster.shown)
    }

    @Test func aRunAllInWithNoWelcomeUpIsSaidAtOnceAndOnlyThen() {
        _ = NSApplication.shared
        let ledger = ImportLedger(persist: false)
        let run = batch()
        ledger.keep(run)
        let browser = Browser(windowID: UUID())
        let bringing = Bringing()
        bringing.broughtIn(from: "Arc", batch: run, ledger: ledger, in: browser)
        #expect(saidBroughtIn(browser))
        let nods = browser.toaster.nods
        bringing.handedOver(browser)
        #expect(browser.toaster.nods == nods)
    }

    // MARK: - a stand-in given before launch

    @Test func aTestWorldsStandInKeysAreTheBrowsersAtLaunch() throws {
        let name = "opal-standin-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        settings.set("Arc", forKey: "standIn")
        settings.set("/nowhere/Opal missing import fixture", forKey: "standInPath")
        let standing = Chromium.launchStandIns(testing: true, settings: settings)
        #expect(standing.map(\.name) == ["Arc"])
        #expect(standing.first?.dataRoot?.path == "/nowhere/Opal missing import fixture")
        #expect(standing.first?.bundle == TabImport.arc)
        // Outside a test world the keys are not read.
        #expect(Chromium.launchStandIns(testing: false, settings: settings).isEmpty)
        // No path: nothing stands in.
        settings.set("", forKey: "standInPath")
        #expect(Chromium.launchStandIns(testing: true, settings: settings).isEmpty)
    }

    @Test func forgetLetsASecondBringStartFromNothing() async throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        let settings = Store.settings
        let kept = (settings.object(forKey: Bringing.everKey), settings.object(forKey: Bringing.fromKey),
                    settings.object(forKey: Bringing.atKey))
        let previous = Spaces.read()
        defer {
            Spaces.write(previous)
            settings.set(kept.0, forKey: Bringing.everKey)
            settings.set(kept.1, forKey: Bringing.fromKey)
            settings.set(kept.2, forKey: Bringing.atKey)
        }
        // The fixture WelcomeImportTests brings from: a folder that is not
        // there, named afresh so nothing kept of an earlier run is found.
        let source = Chromium.Source(name: "Run fixture \(UUID().uuidString.prefix(6))", folder: "Opal missing import fixture",
                                     service: "", account: "", bundle: "")
        let ledger = ImportLedger(persist: false)
        let browser = Browser(windowID: UUID())
        browser.welcoming = true
        defer { browser.welcoming = false }
        let bringing = Bringing()
        bringing.chosen = source

        #expect(bringing.taken.isEmpty)
        #expect(bringing.report == nil)
        bringing.run(source, into: browser, passwords: nil, ledger: ledger)
        try await until(10) { !bringing.busy }
        #expect(!bringing.busy)
        #expect(bringing.taken.contains("tabs"))
        #expect(bringing.taken.contains("history"))
        #expect(bringing.report != nil)
        #expect(ledger.last != nil)

        bringing.forget()
        #expect(bringing.taken.isEmpty)
        #expect(bringing.report == nil)
        #expect(bringing.batch == nil)
        #expect(bringing.allIn == false)
        #expect(bringing.state == .idle)
        #expect(!bringing.brought.contains(source.id))
    }

    /// A run's report and batch are its own: a second run, or another
    /// browser picked, never shows the last one's, so Undo Import can
    /// never be offered for an import this run did not make.
    @Test func aNewRunStartsWithNoBatchOrReport() async throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        let settings = Store.settings
        let kept = (settings.object(forKey: Bringing.everKey), settings.object(forKey: Bringing.fromKey),
                    settings.object(forKey: Bringing.atKey))
        let previous = Spaces.read()
        defer {
            Spaces.write(previous)
            settings.set(kept.0, forKey: Bringing.everKey)
            settings.set(kept.1, forKey: Bringing.fromKey)
            settings.set(kept.2, forKey: Bringing.atKey)
        }
        func fixture() -> Chromium.Source {
            Chromium.Source(name: "Run fixture \(UUID().uuidString.prefix(6))", folder: "Opal missing import fixture",
                            service: "", account: "", bundle: "")
        }
        let source = fixture()
        let ledger = ImportLedger(persist: false)
        let browser = Browser(windowID: UUID())
        browser.welcoming = true
        defer { browser.welcoming = false }
        let bringing = Bringing()
        bringing.chosen = source

        bringing.run(source, into: browser, passwords: nil, ledger: ledger)
        try await until(10) { !bringing.busy }
        #expect(bringing.report != nil)
        // As if that run had kept a batch Undo Import could take back.
        bringing.pretendRun(taken: bringing.taken, batch: UUID())

        bringing.run(source, into: browser, passwords: nil, ledger: ledger)
        #expect(bringing.report == nil)
        #expect(bringing.batch == nil)
        try await until(10) { !bringing.busy }
        #expect(bringing.report != nil)

        bringing.pretendRun(taken: bringing.taken, batch: UUID())
        bringing.chosen = fixture()
        #expect(bringing.report == nil)
        #expect(bringing.batch == nil)
    }

    /// A run still in flight when another browser is picked is not that
    /// browser's: it stays busy until it ends, keeps its own batch in the
    /// ledger, and writes nothing of its own onto what the welcome shows.
    @Test func aRunThatEndsLateWritesNothingOntoTheBrowserChosenSince() async throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        let settings = Store.settings
        let kept = (settings.object(forKey: Bringing.everKey), settings.object(forKey: Bringing.fromKey),
                    settings.object(forKey: Bringing.atKey))
        let previous = Spaces.read()
        defer {
            Spaces.write(previous)
            settings.set(kept.0, forKey: Bringing.everKey)
            settings.set(kept.1, forKey: Bringing.fromKey)
            settings.set(kept.2, forKey: Bringing.atKey)
        }
        func fixture() -> Chromium.Source {
            Chromium.Source(name: "Run fixture \(UUID().uuidString.prefix(6))", folder: "Opal missing import fixture",
                            service: "", account: "", bundle: "")
        }
        let first = fixture(), second = fixture()
        let ledger = ImportLedger(persist: false)
        let browser = Browser(windowID: UUID())
        browser.welcoming = true
        defer { browser.welcoming = false }
        let bringing = Bringing()
        bringing.chosen = first

        bringing.run(first, into: browser, passwords: nil, ledger: ledger)
        #expect(bringing.busy)
        bringing.chosen = second
        // Still in flight, whoever is chosen now.
        #expect(bringing.busy)
        try await until(10) { ledger.last != nil }
        try await until(2) { !bringing.busy }
        #expect(ledger.last != nil)
        #expect(!bringing.busy)
        #expect(bringing.taken.isEmpty)
        #expect(bringing.report == nil)
        #expect(bringing.batch == nil)
        #expect(bringing.state == .idle)
    }

    /// While a run is in flight, Bring's list picks no other browser.
    @Test func noOtherBrowserIsPickedWhileARunIsInFlight() async throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        let settings = Store.settings
        let kept = (settings.object(forKey: Bringing.everKey), settings.object(forKey: Bringing.fromKey),
                    settings.object(forKey: Bringing.atKey))
        let previous = Spaces.read()
        let stage = WelcomeStage.shared
        let bringing = stage.bringing
        let saved = (stage.pretend, stage.source, stage.sourceID, stage.brought, stage.keepSpaces)
        let found = (bringing.sources, bringing.counts, bringing.chosen)
        let browser = Browser(windowID: UUID())
        browser.welcoming = true
        defer {
            browser.welcoming = false
            bringing.pretendFound(found.0, counts: found.1)
            bringing.chosen = found.2
            (stage.pretend, stage.source, stage.sourceID, stage.brought, stage.keepSpaces) = saved
            WelcomeYours.reset()
            Spaces.write(previous)
            settings.set(kept.0, forKey: Bringing.everKey)
            settings.set(kept.1, forKey: Bringing.fromKey)
            settings.set(kept.2, forKey: Bringing.atKey)
        }
        func fixture() -> Chromium.Source {
            Chromium.Source(name: "Run fixture \(UUID().uuidString.prefix(6))", folder: "Opal missing import fixture",
                            service: "", account: "", bundle: "")
        }
        let first = fixture(), second = fixture()
        stage.pretend = WelcomePretend()
        bringing.pretendFound([first, second], counts: [:])
        stage.source = 0
        stage.sourceID = first.id
        bringing.chosen = first
        #expect(WelcomeYours.chosen(stage)?.id == first.id)

        bringing.run(first, into: browser, passwords: nil, ledger: ImportLedger(persist: false))
        WelcomeYours.pick(1, stage)
        #expect(stage.sourceID == first.id)
        #expect(bringing.chosen == first)

        try await until(10) { !bringing.busy }
        WelcomeYours.pick(1, stage)
        #expect(stage.sourceID == second.id)
        #expect(bringing.chosen == second)
    }
}
