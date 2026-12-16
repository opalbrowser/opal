import AppKit
import Foundation
import Testing
@testable import Opal

// Chapter 2, Arc's keys: on the path when Arc was brought from, its words
// as the keys stand, the preset's rows, and trying Next Space on the
// window's own spaces. Nothing here applies a preset to the keymap: every
// press goes through `use(_:apply:)`'s closure or the bench's pretended
// keys, and the live keymap is only read.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct WelcomeKeysTests {
    typealias Beat = WelcomeStage.Beat

    private func moment(_ beat: Beat) -> WelcomeMoment { WelcomeMoment(beat: beat) }

    /// The bench's Arc, brought, its keys as `keys` says, shown at rest.
    private func arc(_ keys: WelcomePretend.ArcKeys? = .off) -> WelcomePretend {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        pretend.arcKeys = keys
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        return pretend
    }

    /// The stage as `staged` sets it, and the chapter's own state put back.
    private func staged(_ pretend: WelcomePretend, _ body: (WelcomeStage) throws -> Void) rethrows {
        defer { WelcomeKeys.reset() }
        WelcomeKeys.reset()
        try WelcomeStage.staged(pretend, body)
    }

    // MARK: - the path

    @Test func keysAreOnThePathOnlyWhenArcWasBroughtFrom() throws {
        try staged(arc()) { stage in
            let path = stage.path
            let landed = try #require(path.firstIndex(of: .landed))
            #expect(path[landed + 1] == .arcKeys)
        }
        var dia = WelcomePretend()
        dia.browsers = .dia
        dia.bring = .brought
        dia.arcBefore = false
        staged(dia) { stage in #expect(!stage.path.contains(.arcKeys)) }
        dia.bring = .fresh
        staged(dia) { stage in #expect(!stage.path.contains(.arcKeys)) }
        dia.bring = nil
        dia.browsers = WelcomePretend.Browsers.none
        staged(dia) { stage in #expect(!stage.path.contains(.arcKeys)) }

        // A replay: Arc brought in an earlier run, nothing this one.
        var replay = WelcomePretend()
        replay.browsers = .dia
        replay.arcBefore = true
        staged(replay) { stage in
            let coming = stage.coming
            defer { stage.coming = coming }
            stage.coming = .replay
            stage.brought = false
            #expect(stage.path.contains(.arcKeys))
            #expect(!stage.path.contains(.landed))
            stage.pretend.arcBefore = false
            #expect(!stage.path.contains(.arcKeys))
        }
    }

    @Test func tryIsOnThePathOnlyAfterUseArcKeysWithTwoSpaces() {
        staged(arc()) { stage in
            stage.usedArcKeys = false
            stage.pretend.spaces = 2
            #expect(stage.path.contains(.arcKeys))
            #expect(!stage.path.contains(.arcKeysTry))
            stage.usedArcKeys = true
            let path = stage.path
            #expect(path.firstIndex(of: .arcKeysTry) == path.firstIndex(of: .arcKeys).map { $0 + 1 })
            stage.pretend.spaces = 1
            #expect(!stage.path.contains(.arcKeysTry))
            #expect(stage.path.contains(.arcKeys))
        }
    }

    // MARK: - the rows

    @Test func theRowsAreThePresetsInTheSpecsOrder() {
        let rows = WelcomeKeys.rows()
        #expect(rows.count == KeyPreset.arc.actions.count + KeyPreset.arc.commands.count)
        #expect(rows.count == 7)
        #expect(rows.count == WelcomeKeys.order.count)
        #expect(rows[0].caps == ["⌥", "⌘", "→"])
        #expect(rows[5].caps == ["⇧", "⌘", "K"])
        #expect(rows.map(\.name) == ["Next space", "Previous space", "Next tab", "Previous tab", "Paste and go",
                                     "Clear Today", "New blank window"])
        for (row, slot) in zip(rows, WelcomeKeys.order) {
            let key: Hotkey?? = switch slot {
            case .action(let action): KeyPreset.arc.actions[action]
            case .command(let command): KeyPreset.arc.commands[command]
            }
            #expect(row.caps == key??.caps, "\(slot)")
            #expect(!row.lit)
        }
    }

    // MARK: - the words

    @Test func theWordsFollowTheKeysState() {
        staged(arc(.off)) { stage in
            #expect(!WelcomeKeys.on(stage))
            let words = WelcomeKeys.words(moment(.arcKeys), stage)
            #expect(words.title == "The keys you know.")
            #expect(WelcomeKeys.title == "The keys you know.")
            #expect(words.sub == "Arc\u{2019}s keys for spaces and tabs, in one press.")
            #expect(words.primary == "Use Arc Keys")
            #expect(words.quiet == "Keep Opal\u{2019}s Keys")
            #expect(words.failure == nil)
        }
        staged(arc(.on)) { stage in
            #expect(WelcomeKeys.on(stage))
            let words = WelcomeKeys.words(moment(.arcKeys), stage)
            #expect(words.title == "The keys you know.")
            #expect(words.sub == "Arc Keys are on.")
            #expect(words.primary == "Continue")
            #expect(words.quiet == nil)
        }
    }

    @Test func useArcKeysAppliesThePresetAndGoesOn() {
        staged(arc()) { stage in
            stage.usedArcKeys = false
            var given: [String] = []
            #expect(WelcomeKeys.use(stage) { given.append($0.name); return true } == .next)
            #expect(given == ["Arc"])
            #expect(stage.usedArcKeys)
        }
    }

    @Test func aRefusedPresetChangesNothingSaysWhyAndOffersContinue() {
        staged(arc(.off)) { stage in
            stage.usedArcKeys = false
            #expect(WelcomeKeys.use(stage) { _ in false } == .stay)
            #expect(!stage.usedArcKeys)
            let words = WelcomeKeys.words(moment(.arcKeys), stage)
            #expect(words.failure == "macOS already uses one of these keys")
            #expect(words.primary == "Continue")
            #expect(WelcomeKeys.press(.primary, moment(.arcKeys), stage) == .chapter(3))
            #expect(!stage.usedArcKeys)
            #expect(!stage.path.contains(.arcKeysTry))
        }
        staged(arc(.refused)) { stage in
            stage.usedArcKeys = false
            let words = WelcomeKeys.words(moment(.arcKeys), stage)
            #expect(words.failure == "macOS already uses one of these keys")
            #expect(words.primary == "Continue")
            #expect(WelcomeKeys.press(.primary, moment(.arcKeys), stage) == .chapter(3))
            #expect(!stage.usedArcKeys)
        }
        // Pretended off, Use Arc Keys never reaches the keymap: on, and on.
        staged(arc(.off)) { stage in
            stage.usedArcKeys = false
            #expect(WelcomeKeys.press(.primary, moment(.arcKeys), stage) == .next)
            #expect(stage.usedArcKeys)
            #expect(stage.pretend.arcKeys == .on)
            #expect(WelcomeKeys.words(moment(.arcKeys), stage).sub == "Arc Keys are on.")
        }
    }

    /// The bench reaches the beat by pretending Arc's browser alone
    /// (`place(onPath:)`), the keys not pretended: still pretended, the
    /// keys read as off and a press never reaches the keymap.
    @Test func aPretendedBrowserNeverReachesTheKeymap() {
        staged(arc(nil)) { stage in
            stage.usedArcKeys = false
            #expect(!WelcomeKeys.on(stage))
            var applied = false
            let turn = WelcomeKeys.press(.primary, moment(.arcKeys), stage) { _ in applied = true; return true }
            #expect(!applied)
            #expect(turn == .next)
            #expect(stage.usedArcKeys)
        }
    }

    /// The bench's `bring=` or `arcBefore=` alone pretends the stage too:
    /// no browser pretended, and still a press never reaches the keymap.
    @Test func aPretendedBringOrEarlierArcNeverReachesTheKeymap() {
        var bring = WelcomePretend()
        bring.bring = .brought
        var before = WelcomePretend()
        before.arcBefore = true
        for pretend in [bring, before] {
            staged(pretend) { stage in
                stage.usedArcKeys = false
                #expect(!WelcomeKeys.on(stage))
                var applied = false
                let turn = WelcomeKeys.press(.primary, moment(.arcKeys), stage) { _ in applied = true; return true }
                #expect(!applied)
                #expect(turn == .next)
                #expect(stage.usedArcKeys)
            }
        }
    }

    @Test func keepOpalsKeysGoesToChapterThree() {
        let held = Keymap.shared.holds(.arc)
        staged(arc(.off)) { stage in
            stage.usedArcKeys = false
            #expect(WelcomeKeys.press(.quiet, moment(.arcKeys), stage) == .chapter(3))
            #expect(!stage.usedArcKeys)
            #expect(stage.pretend.arcKeys == .off)
            #expect(WelcomeKeys.words(moment(.arcKeys), stage).failure == nil)
        }
        #expect(Keymap.shared.holds(.arc) == held)
    }

    // MARK: - trying them

    @Test func tryNamesTheSpaceAndLightsNextSpace() throws {
        try staged(arc(.on)) { stage in
            stage.usedArcKeys = true
            let words = WelcomeKeys.words(moment(.arcKeysTry), stage)
            #expect(words.title == "The keys you know.")
            #expect(words.sub == "Press ⌥ ⌘ → to go to your next space.")
            #expect(words.primary == "Continue")
            #expect(words.quiet == nil)
            #expect(WelcomeKeys.head(stage) == "Now in Work")
            #expect(WelcomeKeys.rows(lit: .action(.nextSpace))[0].lit)
            #expect(WelcomeKeys.rows(lit: .action(.nextSpace)).filter(\.lit).count == 1)
            #expect(WelcomeKeys.press(.primary, moment(.arcKeysTry), stage) == .next)

            // The card keeps its key from the offer to the try, and grows.
            let offer = try #require(WelcomeKeys.board(moment(.arcKeys), stage).parts.first { $0.key == "keys-card" })
            let tried = try #require(WelcomeKeys.board(moment(.arcKeysTry), stage).parts.first { $0.key == "keys-card" })
            #expect(offer.frame.origin == CGPoint(x: 824, y: 160))
            #expect(offer.frame.width == 300)
            #expect(tried.frame.origin == offer.frame.origin)
            #expect(tried.frame.height > offer.frame.height)
            #expect(tried.frame.maxY + 16 + 16 < 716)
            for beat in [Beat.arcKeys, .arcKeysTry] {
                let wtb = try #require(WelcomeKeys.board(moment(beat), stage).parts.first { $0.key == "wtb" })
                #expect(wtb.frame == WelcomeYours.window)
            }
        }
    }

    /// On the space the welcome began on, the window-to-be's rows keep
    /// their keys from `landed` through chapter 2, so they glide.
    @Test func theRowsCarryFromLandedOnTheStartingSpace() throws {
        try staged(arc(.off)) { stage in
            @MainActor func rows(_ board: WelcomeBoard) throws -> Set<String> {
                let wtb = try #require(board.parts.first { $0.key == "wtb" })
                return Set(parts(in: wtb).map(\.key).filter { $0.hasPrefix("y-pin-") || $0.hasPrefix("y-f-") })
            }
            // In the column, where nothing is cut for room (across the top
            // the space's name takes room landed's row doesn't give it).
            stage.held.sidebar = true
            let landed = try rows(WelcomeLanded.board(moment(.landed), stage))
            #expect(!landed.isEmpty)
            #expect(try rows(WelcomeKeys.board(moment(.arcKeys), stage)) == landed)
            #expect(try rows(WelcomeKeys.board(moment(.arcKeysTry), stage)) == landed)
            stage.held.sidebar = false
            #expect(try rows(WelcomeKeys.board(moment(.arcKeys), stage)).isSubset(of: rows(WelcomeLanded.board(moment(.landed), stage))))
        }
    }

    /// A part and every part inside it.
    private func parts(in part: StagePart) -> [StagePart] {
        [part] + part.children.flatMap(parts(in:))
    }

    private func spaceName(_ stage: WelcomeStage) throws -> String {
        let wtb = try #require(WelcomeKeys.board(moment(.arcKeysTry), stage).parts.first { $0.key == "wtb" })
        let named = try #require(parts(in: wtb).first { $0.key == "y-space" })
        return "\(named.version.map { "\($0)" } ?? "")"
    }

    @Test func theWindowToBeFollowsTheSpace() throws {
        let window = WelcomeTestWindow()
        defer { window.close() }
        window.browser.prefs.usesSpaces = true
        _ = window.space("Work", color: .systemBlue)
        var pretend = WelcomePretend()
        pretend.arcBefore = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        try WelcomeStage.over(window.browser, pretend: pretend) { stage in
            stage.usedArcKeys = true
            #expect(stage.path.contains(.arcKeysTry))
            let before = try spaceName(stage)
            #expect(before.contains("Personal"))
            #expect(WelcomeKeys.head(stage) == "Now in Personal")
            window.browser.stepSpace(1)
            let after = try spaceName(stage)
            #expect(after.contains("Work"))
            #expect(!after.contains("Personal"))
            #expect(WelcomeKeys.head(stage) == "Now in Work")
        }
    }

    /// On the try beat the stage is drawn again when the window changes
    /// space, the space's rows keyed anew so they come in 30 ms apart. The
    /// watch is the stage's own, over a window on every beat (the held
    /// color belongs to the space in front), so leaving the beat keeps it.
    @Test func theTryBeatFollowsTheWindowThroughTheStagesWatch() async throws {
        _ = NSApplication.shared
        let window = WelcomeTestWindow()
        let stage = WelcomeStage.shared
        let saved = (stage.pretend, stage.usedArcKeys, stage.beat, stage.browser, stage.started)
        defer {
            window.browser.welcoming = false
            if saved.2 == .welcome { stage.reset() } else { stage.go(saved.2) }
            stage.standOver(saved.3)
            stage.pretendStarted(saved.4)
            (stage.pretend, stage.usedArcKeys) = (saved.0, saved.1)
            WelcomeKeys.reset()
            window.close()
        }
        let browser = window.browser
        browser.prefs.usesSpaces = true
        let work = window.space("Work", color: .systemBlue)
        // A tab of Work's own, so its row is drawn when Work is on screen.
        browser.switchSpace(to: work)
        browser.lay([window.page("Tracker", "https://keys-try.welcome.test/")])
        browser.switchSpace(to: Space.firstID)

        var pretend = WelcomePretend()
        pretend.arcBefore = true
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        stage.pretend = pretend
        stage.usedArcKeys = true
        browser.welcoming = true
        stage.standOver(browser)
        stage.pretendStarted(true)
        stage.go(.arcKeysTry)
        #expect(stage.beat == .arcKeysTry)
        #expect(stage.followsSpace)
        #expect(!stage.view.keys.contains { $0.hasPrefix("y-t-0") })

        browser.stepSpace(1)
        let end = Date().addingTimeInterval(2)
        while !stage.view.keys.contains(where: { $0.hasPrefix("y-t-0") }), Date() < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        let row = try #require(stage.view.keys.first { $0.hasPrefix("y-t-0") })
        #expect(row != "y-t-0")

        stage.go(.arcKeys)
        #expect(stage.followsSpace)
    }
}
