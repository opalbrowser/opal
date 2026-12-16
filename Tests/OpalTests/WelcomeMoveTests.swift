import Testing
@testable import Opal

@MainActor
@Suite(.serialized)
struct WelcomeMoveTests {
    private func move() -> WelcomeMoment { WelcomeMoment(beat: .move) }

    @Test func theTitleNamesTheBrowserFound() {
        for (browsers, title) in [(WelcomePretend.Browsers.arc, "Bring Arc with you."),
                                  (.dia, "Bring Dia with you."),
                                  (.three, "Bring your browser with you.")] {
            var pretend = WelcomePretend()
            pretend.browsers = browsers
            WelcomeStage.staged(pretend) { stage in
                let words = WelcomeYours.words(move(), stage)
                #expect(WelcomeYours.bringTitle(stage) == title)
                #expect(words.title == title)
                #expect(words.primary == "Bring from \(WelcomeYours.chosen(stage)?.name ?? "")")
                #expect(words.quiet == "Start Fresh")
            }
        }
    }

    @Test func keepItsSpacesStartsOnForArcOnly() {
        var arc = WelcomePretend()
        arc.browsers = .arc
        WelcomeStage.staged(arc) { stage in
            WelcomeYours.reset()
            stage.keepSpaces = false
            WelcomeYours.arrive(move(), stage)
            #expect(stage.keepSpaces)
            // Turned off by hand, it stays off when the beat is shown again.
            WelcomeYours.keep(false, stage)
            WelcomeYours.arrive(move(), stage)
            #expect(!stage.keepSpaces)
        }
        var dia = WelcomePretend()
        dia.browsers = .dia
        WelcomeStage.staged(dia) { stage in
            WelcomeYours.reset()
            stage.keepSpaces = true
            WelcomeYours.arrive(move(), stage)
            #expect(!stage.keepSpaces)
        }
    }

    @Test func pickingArcAgainAfterAnotherBrowserTurnsItBackOn() {
        var three = WelcomePretend()
        three.browsers = .three
        WelcomeStage.staged(three) { stage in
            WelcomeYours.reset()
            stage.source = 0
            WelcomeYours.arrive(move(), stage)
            #expect(!stage.keepSpaces)
            WelcomeYours.pick(2, stage)
            #expect(WelcomeYours.chosen(stage)?.isArc == true)
            #expect(stage.keepSpaces)
            WelcomeYours.pick(0, stage)
            #expect(!stage.keepSpaces)
        }
    }

    @Test func fromArcIsThisRunOrTheStoredName() {
        var arc = WelcomePretend()
        arc.browsers = .arc
        arc.bring = .brought
        WelcomeStage.staged(arc) { stage in #expect(WelcomeYours.fromArc(stage)) }
        var dia = WelcomePretend()
        dia.browsers = .dia
        dia.bring = .brought
        dia.arcBefore = false
        WelcomeStage.staged(dia) { stage in #expect(!WelcomeYours.fromArc(stage)) }
        for before in [true, false] {
            var earlier = WelcomePretend()
            earlier.browsers = .dia
            earlier.arcBefore = before
            WelcomeStage.staged(earlier) { stage in
                stage.brought = false
                #expect(WelcomeYours.fromArc(stage) == before)
            }
        }
    }

    /// Keep its spaces' line: with the number of places not yet known
    /// (a real browser before the press), no numbers at all.
    @Test func keepItsSpacesSaysNoNumbersItDoesNotKnow() {
        #expect(WelcomeYours.keepLine(places: 0, placeWord: "spaces") == "Its spaces come as spaces. Off, it all comes into one list.")
        #expect(WelcomeYours.keepLine(places: 2, placeWord: "spaces") == "Its 2 spaces come as 2 spaces. Off, it all comes into one list.")
        #expect(WelcomeYours.keepLine(places: 3, placeWord: "profiles") == "Its 3 profiles come as 3 spaces. Off, it all comes into one list.")
    }

    /// The keychain line under the card stands only while Bring can still
    /// be pressed.
    @Test func theKeychainLineGoesOnceEverythingIsBrought() {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        WelcomeStage.staged(pretend) { stage in
            #expect(WelcomeYours.board(move(), stage).parts.contains { $0.key == "kc" })
            stage.pretend.bring = .brought
            #expect(!WelcomeYours.board(move(), stage).parts.contains { $0.key == "kc" })
        }
    }

    @Test func theLedeSaysWhatTheSpecSays() {
        #expect(WelcomeLede.text == "Everything Arc had, where Arc had it. And fast.")
    }
}
