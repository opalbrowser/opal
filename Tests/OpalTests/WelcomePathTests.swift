import AppKit
import Testing
@testable import Opal

extension WelcomeStage {
    /// The shared stage with `pretend` set and a ledger of the test's own
    /// (never the app's), the rest of what a test may change (`brought`,
    /// `fresh`, `keepSpaces`, `held`, the beat) put back as it was once
    /// `body` is done.
    static func staged(_ pretend: WelcomePretend, _ body: (WelcomeStage) throws -> Void) rethrows {
        let stage = WelcomeStage.shared
        let saved = (stage.pretend, stage.brought, stage.fresh, stage.keepSpaces, stage.held, stage.beat)
        let savedFlags = (stage.usedArcKeys, stage.heldSync)
        defer {
            stage.use(nil)
            if stage.beat != saved.5 {
                if saved.5 == .welcome {
                    stage.reset()
                } else {
                    stage.pretend.reduceMotion = true
                    stage.go(saved.5)
                }
            }
            (stage.pretend, stage.brought, stage.fresh, stage.keepSpaces, stage.held) =
                (saved.0, saved.1, saved.2, saved.3, saved.4)
            (stage.usedArcKeys, stage.heldSync) = savedFlags
            // Keep its spaces' default for Arc is the chapter's own, not
            // the stage's: put back too, so no suite leans on another's order.
            WelcomeYours.reset()
        }
        stage.pretend = pretend
        stage.use(ImportLedger(persist: false))
        try body(stage)
    }
}

@MainActor
@Suite(.serialized)
struct WelcomePathTests {
    typealias Beat = WelcomeStage.Beat

    @Test func beatsAreDeclaredInPathOrder() {
        let beats = Beat.allCases
        #expect(beats.map(\.rawValue) == ["welcome", "move", "landed", "arc-keys", "arc-keys-try", "away", "library",
                                         "look", "color", "vault", "sync", "connect", "links", "finish"])
        for (a, b) in zip(beats, beats.dropFirst()) { #expect(a < b) }
    }

    @Test func chaptersAreNumberedAsTheSpecHasThem() {
        let chapters: [Beat: Int?] = [
            .welcome: nil, .move: 1, .landed: 1, .arcKeys: 2, .arcKeysTry: 2, .away: 3, .library: 3,
            .look: 4, .color: 4, .vault: 4, .sync: 5, .connect: 6, .links: 7, .finish: nil,
        ]
        for beat in Beat.allCases {
            #expect(beat.chapter == chapters[beat] ?? nil, "\(beat)")
        }
        #expect(Set(chapters.keys) == Set(Beat.allCases))
    }

    @Test func theBeatsThatLeftAreGone() {
        for name in ["pins", "peek", "find", "task", "watch", "results", "howto", "access", "access-b"] {
            #expect(Beat(rawValue: name) == nil, "\(name)")
        }
        #expect(Beat.allCases.count == 14)
        #expect(Beat.named("calendar") == nil)
        #expect(Beat.named("keys") == .links)
        #expect(Beat.named("passwords") == .vault)
        #expect(Beat.named("arc-keys") == .arcKeys)
        #expect(Beat.named("arcKeys") == .arcKeys)
        #expect(Beat.named("arcKeysTry") == .arcKeysTry)
    }

    @Test func moveIsFirstWhenABrowserIsFoundAndAbsentWhenNoneIs() {
        var pretend = WelcomePretend()
        pretend.browsers = .dia
        pretend.managers = []
        pretend.defaultBrowser = .already
        WelcomeStage.staged(pretend) { stage in
            stage.held.backdrop = .color
            #expect(stage.path == [.welcome, .move, .away, .library, .look, .color, .connect, .finish])
        }
        pretend.browsers = WelcomePretend.Browsers.none
        WelcomeStage.staged(pretend) { stage in
            stage.held.backdrop = .color
            #expect(stage.path == [.welcome, .away, .library, .look, .color, .connect, .finish])
        }
    }

    @Test func connectIsOneBeatWhateverTheAgent() {
        for agents in [WelcomePretend.Agents.claudeConnected, .codexConnected] {
            var pretend = WelcomePretend()
            pretend.browsers = .dia
            pretend.agents = agents
            pretend.connect = .connected
            WelcomeStage.staged(pretend) { stage in
                #expect(stage.path.filter { $0 == .connect }.count == 1)
            }
        }
    }

    @Test func startFreshAndLaterLandOnTheNextChapterOnThePath() {
        var pretend = WelcomePretend()
        pretend.browsers = .dia
        WelcomeStage.staged(pretend) { stage in
            stage.fresh = false
            #expect(WelcomeYours.press(.quiet, WelcomeMoment(beat: .move), stage) == .chapter(3))
            #expect(stage.fresh)
        }
        pretend.agents = .claude
        pretend.connect = .signedOut
        WelcomeStage.staged(pretend) { stage in
            #expect(WelcomeConnect.press(.quiet, WelcomeMoment(beat: .connect), stage) == .chapter(7))
        }
    }

    @Test func placingABeatPretendsTheBranchThatShowsIt() {
        for beat in [Beat.landed, .arcKeys, .arcKeysTry] {
            WelcomeStage.staged(WelcomePretend()) { stage in
                stage.place(onPath: beat)
                #expect(stage.pretend.browsers == .arc, "\(beat)")
                #expect(stage.pretend.bring == .brought, "\(beat)")
            }
        }
        WelcomeStage.staged(WelcomePretend()) { stage in
            stage.place(onPath: .arcKeysTry)
            #expect(stage.usedArcKeys)
            #expect((stage.pretend.spaces ?? 0) >= 2)
        }
        WelcomeStage.staged(WelcomePretend()) { stage in
            stage.place(onPath: .sync)
            #expect(stage.pretend.sync == .ready)
        }
        for beat in [Beat.away, .library] {
            let before = WelcomePretend()
            WelcomeStage.staged(before) { stage in
                stage.place(onPath: beat)
                #expect(stage.pretend == before, "\(beat)")
            }
        }
    }

    @Test func aPretendedBranchAlreadySetIsKept() {
        var pretend = WelcomePretend()
        pretend.browsers = .dia
        pretend.spaces = 5
        WelcomeStage.staged(pretend) { stage in
            stage.place(onPath: .landed)
            #expect(stage.pretend.browsers == .dia)
            #expect(stage.pretend.bring == .brought)
            stage.place(onPath: .arcKeysTry)
            #expect(stage.pretend.spaces == 5)
        }
    }

    // MARK: - the whole path

    /// One row of the path table: no password manager, a color backdrop
    /// held, Opal not the default, nothing brought and no Arc stored from
    /// an earlier run, a first run, unless the row says otherwise.
    private func path(coming: WelcomeStage.Coming = .launch, usedArcKeys: Bool = false, backdrop: Backdrop = .color,
                      _ row: (inout WelcomePretend) -> Void = { _ in }) -> [String] {
        var pretend = WelcomePretend()
        pretend.managers = []
        pretend.defaultBrowser = .not
        pretend.arcBefore = false
        row(&pretend)
        var beats: [Beat] = []
        WelcomeStage.staged(pretend) { stage in
            let before = stage.coming
            defer { stage.coming = before }
            stage.coming = coming
            stage.brought = false
            stage.fresh = false
            stage.usedArcKeys = usedArcKeys
            stage.held.backdrop = backdrop
            beats = stage.path
        }
        return beats.map(\.rawValue)
    }

    @Test func thePathByCondition() {
        let tail = ["away", "library", "look", "color", "connect", "links", "finish"]

        // Arc brought, its keys used, two spaces, Opal not the default.
        let arc = path(usedArcKeys: true) {
            $0.browsers = .arc
            $0.bring = .brought
            $0.spaces = 2
        }
        #expect(arc == ["welcome", "move", "landed", "arc-keys", "arc-keys-try"] + tail)
        // The same with one space: nothing to try the keys on.
        let one = path(usedArcKeys: true) {
            $0.browsers = .arc
            $0.bring = .brought
            $0.spaces = 1
        }
        #expect(one == ["welcome", "move", "landed", "arc-keys"] + tail)
        // Arc found, nothing brought yet.
        #expect(path { $0.browsers = .arc } == ["welcome", "move"] + tail)
        // Another browser brought.
        let dia = path {
            $0.browsers = .dia
            $0.bring = .brought
        }
        #expect(dia == ["welcome", "move", "landed"] + tail)
        // Started fresh.
        let fresh = path {
            $0.browsers = .dia
            $0.bring = .fresh
        }
        #expect(fresh == ["welcome", "move"] + tail)
        // No browser found, Opal already the default.
        let none = path {
            $0.browsers = WelcomePretend.Browsers.none
            $0.defaultBrowser = .already
        }
        #expect(none == ["welcome", "away", "library", "look", "color", "connect", "finish"])
        // Other Mac, ready or not: off the path while its gate is closed.
        for sync in [WelcomePretend.Sync.notReady, .ready] {
            #expect(!path { $0.sync = sync }.contains("sync"), "\(sync)")
        }
        // A replay, Arc brought in an earlier run.
        let replay = path(coming: .replay) {
            $0.browsers = .arc
            $0.arcBefore = true
        }
        #expect(replay == ["welcome", "move", "arc-keys"] + tail)
        let replayNoArc = path(coming: .replay) {
            $0.browsers = .arc
            $0.arcBefore = false
        }
        #expect(replayNoArc == ["welcome", "move"] + tail)
        // A password manager found: Passwords after Color.
        let vault = path { $0.managers = ["1password"] }
        let color = vault.firstIndex(of: "color")
        #expect(color != nil && vault.firstIndex(of: "vault") == color.map { $0 + 1 }, "\(vault)")
        // The site's own backdrop: no Color.
        #expect(!path(backdrop: .site).contains("color"))
    }

    /// The bench's Arc, brought, shown at rest, over no window.
    private func arcBrought() -> WelcomePretend {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        pretend.arcKeys = .off
        pretend.spaces = 2
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .not
        pretend.arcBefore = false
        return pretend
    }

    /// The stage as `staged` sets it, standing over no window, so nothing a
    /// beat writes (Finish's held look) reaches a window.
    private func moving(_ pretend: WelcomePretend, _ body: (WelcomeStage) throws -> Void) rethrows {
        try WelcomeStage.staged(pretend) { stage in
            let before = stage.browser
            stage.standOver(nil)
            defer {
                stage.standOver(before)
                WelcomeKeys.reset()
            }
            stage.brought = false
            stage.fresh = false
            stage.usedArcKeys = false
            try body(stage)
        }
    }

    @Test func backNeverLandsOnABeatThatWasPassedOver() {
        moving(arcBrought()) { stage in
            stage.go(.landed)
            stage.next()
            #expect(stage.beat == .arcKeys)
            stage.follow(WelcomeKeys.press(.quiet, WelcomeMoment(beat: .arcKeys), stage))
            #expect(stage.beat == .away)
            stage.follow(WelcomeLost.press(.primary, WelcomeMoment(beat: .away), stage))
            #expect(stage.beat == .library)
            stage.back()
            #expect(stage.beat == .away)
            stage.back()
            #expect(stage.beat == .arcKeys)
        }
        var fresh = arcBrought()
        fresh.bring = nil
        moving(fresh) { stage in
            stage.go(.move)
            stage.follow(WelcomeYours.press(.quiet, WelcomeMoment(beat: .move), stage))
            #expect(stage.beat == .away)
            stage.back()
            #expect(stage.beat == .move)
        }
    }

    @Test func everyWayPastLandsWhereTheSpecSays() {
        // Start Fresh.
        var fresh = arcBrought()
        fresh.bring = nil
        moving(fresh) { stage in
            stage.go(.move)
            stage.follow(WelcomeYours.press(.quiet, WelcomeMoment(beat: .move), stage))
            #expect(stage.beat == .away)
        }
        // Keep Opal's Keys.
        moving(arcBrought()) { stage in
            stage.go(.arcKeys)
            stage.follow(WelcomeKeys.press(.quiet, WelcomeMoment(beat: .arcKeys), stage))
            #expect(stage.beat == .away)
        }
        // Later on the agent: Links when Opal is not the default, else Finish.
        for (answer, landing) in [(WelcomePretend.Default.not, Beat.links), (.already, .finish)] {
            var later = arcBrought()
            later.agents = .claude
            later.connect = .signedOut
            later.defaultBrowser = answer
            moving(later) { stage in
                stage.go(.connect)
                stage.follow(WelcomeConnect.press(.quiet, WelcomeMoment(beat: .connect), stage))
                #expect(stage.beat == landing, "\(answer)")
            }
        }
        // Not Now on Links.
        moving(arcBrought()) { stage in
            stage.go(.links)
            stage.follow(WelcomeEnd.press(.quiet, WelcomeMoment(beat: .links), stage))
            #expect(stage.beat == .finish)
        }
    }

    /// A part and every part inside it, with their frames on the stage.
    private func parts(in part: StagePart, origin: CGPoint = .zero) -> [(key: String, frame: CGRect)] {
        let frame = part.frame.offsetBy(dx: origin.x, dy: origin.y)
        return [(part.key, frame)] + part.children.flatMap { parts(in: $0, origin: frame.origin) }
    }

    @Test func everyNewBoardKeepsItsPartsOnTheStageInBothLayouts() throws {
        let room = CGRect(origin: .zero, size: StageSpace.size)
        for sidebar in [true, false] {
            try moving(arcBrought()) { stage in
                stage.usedArcKeys = true
                stage.held.sidebar = sidebar
                for beat in [Beat.landed, .arcKeys, .arcKeysTry, .away, .library] {
                    let board = WelcomeStage.chapter(for: beat).board(WelcomeMoment(beat: beat), stage)
                    for (key, frame) in board.parts.flatMap({ parts(in: $0) }) {
                        #expect(room.contains(frame), "\(beat) \(sidebar ? "side" : "top"): \(key) at \(frame)")
                    }
                    let window = try #require(board.parts.first { $0.key == "wtb" }, "\(beat)")
                    let card = try #require(board.parts.first { $0.key.hasSuffix("-card") || $0.key.hasPrefix("counts-") }, "\(beat)")
                    #expect(!card.frame.intersects(window.frame), "\(beat) \(sidebar ? "side" : "top"): \(card.key)")
                }
            }
        }
    }

    @Test func theBenchSpellsTheNewPretendsAndRefusesSyncWhileItsGateIsClosed() {
        #expect(WelcomePretend.ArcKeys(rawValue: "refused") == .refused)
        #expect(WelcomePretend.Sync(rawValue: "off") == .notReady)
        #expect(WelcomePretend.Sync(rawValue: "ready") == .ready)
        #expect(WelcomeStage.benchRefusal(for: .sync) == "sync is off the path: the sync gate has not passed")
        #expect(WelcomeStage.benchRefusal(for: .landed) == nil)
    }
}
