import AppKit
import Foundation
import Testing
@testable import Opal

// Chapter 1's second beat, what landed: on the path once something was
// brought in this run, its words, the counts card's rows and ticks, and
// Undo Import for this run's batch only. Every ledger here is the test's
// own and never written to a file; nothing is really brought.
@MainActor
@Suite(.serialized)
struct WelcomeLandedTests {
    private func landed() -> WelcomeMoment { WelcomeMoment(beat: .landed) }
    private func move() -> WelcomeMoment { WelcomeMoment(beat: .move) }

    /// The bench's browsers, shown at rest.
    private func pretend(_ browsers: WelcomePretend.Browsers, _ bring: WelcomePretend.Bring? = .brought) -> WelcomePretend {
        var pretend = WelcomePretend()
        pretend.browsers = browsers
        pretend.bring = bring
        pretend.reduceMotion = true
        return pretend
    }

    /// A batch Undo Import can take back: one archived tab, nowhere.
    private func batch() -> ImportBatch {
        var batch = ImportBatch(source: "Arc")
        batch.archived = [UUID()]
        batch.arcArchive = ["landed-test-\(UUID().uuidString)"]
        return batch
    }

    /// Bring pressed on `move` with the bench's browser: on to `landed`.
    private func bring(_ stage: WelcomeStage) {
        stage.brought = false
        stage.bringFailure = nil
        stage.go(.move)
        stage.follow(WelcomeYours.press(.primary, move(), stage))
    }

    @Test func landedIsOnThePathOnlyOnceSomethingWasBroughtInThisRun() throws {
        try WelcomeStage.staged(pretend(.arc, nil)) { stage in
            stage.brought = false
            #expect(!stage.path.contains(.landed))
            stage.pretend.bring = .brought
            let path = stage.path
            let move = try #require(path.firstIndex(of: .move))
            #expect(path[move + 1] == .landed)
        }
        WelcomeStage.staged(pretend(.arc, nil)) { stage in
            let coming = stage.coming
            defer { stage.coming = coming }
            stage.coming = .replay
            stage.brought = false
            #expect(!stage.path.contains(.landed))
        }
    }

    @Test func theWordsNameArcOrTheOtherBrowser() {
        WelcomeStage.staged(pretend(.arc)) { stage in
            let words = WelcomeLanded.words(landed(), stage)
            #expect(words.title == "Everything where Arc had it.")
            #expect(words.sub == "Your spaces, favorites, pinned tabs and folders, in the same places.")
            #expect(words.primary == "Continue")
        }
        WelcomeStage.staged(pretend(.dia)) { stage in
            let words = WelcomeLanded.words(landed(), stage)
            #expect(words.title == "Everything from Dia is in.")
            #expect(words.sub == "Your pinned tabs and bookmarks, where you\u{2019}d look for them.")
            #expect(words.primary == "Continue")
        }
    }

    @Test func aRowIsTickedWhenItsPartsAreIn() throws {
        try WelcomeStage.staged(pretend(.dia)) { stage in
            let rows = WelcomeLanded.rows(stage)
            #expect(rows.map(\.parts) == [["tabs"], ["cookies"], ["passwords"], ["bookmarks", "history"], ["extensions"]])
            let tabs = Set(rows.indices.filter { rows[$0].parts == ["tabs"] })
            #expect(WelcomeLanded.ticked(rows, taken: ["tabs"]) == tabs)
            let both = try #require(rows.firstIndex { $0.parts == ["bookmarks", "history"] })
            #expect(!WelcomeLanded.ticked(rows, taken: ["tabs", "bookmarks"]).contains(both))
            #expect(WelcomeLanded.ticked(rows, taken: ["tabs", "bookmarks", "history"]).contains(both))
        }
    }

    @Test func theReportAddsItsThreeRows() {
        WelcomeStage.staged(pretend(.arc)) { stage in
            let found = WelcomeYours.found(stage)[0].rows
            let rows = WelcomeLanded.rows(stage)
            #expect(rows.count == found.count + 3)
            #expect(rows.suffix(3).map(\.words) == ["48 archived tabs", "2 boosts", "3 link rules"])
            #expect(rows.suffix(3).map(\.mark.symbol) == [LibrarySection.archive.symbol, "wand.and.stars", LibrarySection.routing.symbol])
            // In as soon as they are there.
            let added = Set(rows.indices.suffix(3))
            #expect(WelcomeLanded.ticked(rows, taken: []).isSuperset(of: added))
        }
        WelcomeStage.staged(pretend(.dia)) { stage in
            #expect(WelcomeLanded.rows(stage).count == WelcomeYours.found(stage)[0].rows.count)
        }
    }

    @Test func extensionsWearTheRingAndAreNeverTicked() throws {
        try WelcomeStage.staged(pretend(.arc)) { stage in
            let rows = WelcomeLanded.rows(stage)
            let index = try #require(rows.firstIndex { $0.words == "2 extensions on their way" })
            #expect(WelcomeLanded.waiting(stage) == index)
            let ticked = WelcomeLanded.ticked(stage)
            #expect(!ticked.contains(index))
            #expect(ticked == Set(rows.indices).subtracting([index]))
            let all: Set<String> = ["tabs", "cookies", "passwords", "wallet", "aside", "bookmarks", "history", "extensions"]
            #expect(!WelcomeLanded.ticked(rows, taken: all).contains(index))
        }
    }

    @Test func undoImportIsOfferedOnlyWhileThisRunsBatchIsTheLedgersNewest() {
        WelcomeStage.staged(pretend(.arc)) { stage in
            stage.bringing.forget()
            defer { stage.bringing.forget() }
            let ledger = stage.ledger
            #expect(!WelcomeLanded.undoOffered(stage))
            #expect(WelcomeLanded.words(landed(), stage).quiet == nil)

            let mine = batch()
            ledger.keep(mine)
            stage.bringing.pretendRun(taken: ["tabs"], batch: mine.id)
            #expect(WelcomeLanded.undoOffered(stage))
            #expect(WelcomeLanded.words(landed(), stage).quiet == "Undo Import")

            // Settings' Bring In, or another window, keeps a newer one.
            ledger.keep(batch())
            #expect(!WelcomeLanded.undoOffered(stage))
            #expect(WelcomeLanded.words(landed(), stage).quiet == nil)
        }
        var done = pretend(.arc)
        done.importDone = true
        WelcomeStage.staged(done) { stage in
            #expect(WelcomeLanded.words(landed(), stage).quiet == "Undo Import")
            stage.pretend.importDone = false
            #expect(WelcomeLanded.words(landed(), stage).quiet == nil)
        }
    }

    /// The words on screen follow the ledger: a newer batch kept while
    /// `landed` is up takes Undo Import away at once, with nothing pressed.
    @Test func theQuietWordGoesWhenTheLedgerKeepsANewerBatch() async throws {
        _ = NSApplication.shared
        // As `staged` sets it, by hand: the refresh comes on a later turn
        // of the main queue, which only an `await` lets run.
        let stage = WelcomeStage.shared
        let saved = (stage.pretend, stage.brought, stage.beat, stage.browser, stage.started)
        let browser = Browser(windowID: UUID())
        defer {
            browser.welcoming = false
            stage.bringing.forget()
            stage.use(nil)
            if saved.2 == .welcome { stage.reset() } else { stage.go(saved.2) }
            stage.standOver(saved.3)
            stage.pretendStarted(saved.4)
            (stage.pretend, stage.brought) = (saved.0, saved.1)
        }
        stage.pretend = pretend(.arc)
        stage.use(ImportLedger(persist: false))
        browser.welcoming = true
        stage.standOver(browser)
        stage.pretendStarted(true)
        let mine = batch()
        stage.ledger.keep(mine)
        stage.bringing.pretendRun(taken: ["tabs"], batch: mine.id)
        stage.go(.landed)
        #expect(stage.words.quiet == "Undo Import")

        stage.ledger.keep(batch())
        let end = Date().addingTimeInterval(2)
        while stage.words.quiet != nil, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        #expect(stage.words.quiet == nil)
    }

    @Test func aYesReturnsToMoveWithNothingBrought() {
        WelcomeStage.staged(pretend(.arc, nil)) { stage in
            defer { stage.bringing.forget() }
            bring(stage)
            #expect(stage.beat == .landed)
            stage.bringing.pretendRun(taken: ["tabs", "history"], batch: UUID())
            WelcomeLanded.undone(true, stage)
            #expect(stage.beat == .move)
            #expect(!stage.brought)
            #expect(stage.bringing.taken.isEmpty)
            #expect(stage.bringing.batch == nil)
            #expect(!stage.path.contains(.landed))
        }
    }

    @Test func aNoLeavesLandedAsItWas() {
        WelcomeStage.staged(pretend(.arc, nil)) { stage in
            defer { stage.bringing.forget() }
            bring(stage)
            let id = UUID()
            stage.bringing.pretendRun(taken: ["tabs", "history"], batch: id)
            WelcomeLanded.undone(false, stage)
            #expect(stage.beat == .landed)
            #expect(stage.brought)
            #expect(stage.bringing.taken == ["tabs", "history"])
            #expect(stage.bringing.batch == id)
            #expect(stage.path.contains(.landed))
        }
    }

    @Test func backToMoveAfterBringShowsContinueAndBringsNothing() {
        WelcomeStage.staged(pretend(.arc, nil)) { stage in
            defer { stage.bringing.forget() }
            bring(stage)
            #expect(stage.beat == .landed)
            stage.back()
            #expect(stage.beat == .move)
            let words = WelcomeYours.words(move(), stage)
            #expect(words.primary == "Continue")
            #expect(words.quiet == nil)
            #expect(WelcomeYours.press(.primary, move(), stage) == .next)
            #expect(!stage.bringing.busy)
        }
    }

    @Test func afterUndoASecondBringStartsFromNothingTaken() {
        WelcomeStage.staged(pretend(.arc, nil)) { stage in
            defer { stage.bringing.forget() }
            bring(stage)
            WelcomeLanded.undone(true, stage)
            #expect(WelcomeYours.words(move(), stage).primary == "Bring from Arc")
        }
    }

    @Test func theLargestCardStaysAboveTheFooter() {
        // A browser of this Mac's has ten kinds of row at most (pinned
        // tabs, open tabs, sign-ins, passwords, cards, addresses, memory,
        // chats, bookmarks and history, extensions), and the report adds
        // three; WelcomePickTests holds Bring's card to the same line.
        let card = WelcomeLanded.cardFrame(rows: 10 + 3)
        #expect(card.maxY + 16 + 16 < 716)
        #expect(WelcomeLanded.cardFrame(rows: 2) == CGRect(x: 824, y: 160, width: 300, height: 84))
    }

    @Test func theCountsCardKeepsItsKeyFromMoveToLanded() throws {
        try WelcomeStage.staged(pretend(.arc, nil)) { stage in
            stage.brought = false
            #expect(WelcomeYours.board(move(), stage).parts.contains { $0.key == "counts-arc" })
            stage.pretend.bring = .brought
            let card = try #require(WelcomeLanded.board(landed(), stage).parts.first { $0.key == "counts-arc" })
            #expect(card.frame == WelcomeLanded.cardFrame(rows: WelcomeLanded.rows(stage).count))
        }
    }
}
