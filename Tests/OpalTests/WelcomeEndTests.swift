import AppKit
import Foundation
import Testing
@testable import Opal

// The welcome's last words: the agent beat's title, the corner toast once
// the import is all in after `landed`, and the Library's hint after the
// welcome has handed the window over. No tip is shown here: `due` is a
// rule, and `offer` is given its own "show" and its own defaults.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct WelcomeEndTests {
    typealias Beat = WelcomeStage.Beat

    private func moment(_ beat: Beat) -> WelcomeMoment { WelcomeMoment(beat: beat) }

    // MARK: - the agent

    @Test func connectsTitleIsTheAgentsLine() {
        #expect(WelcomeConnect.title == "Your agent, in tabs you can see.")
        var pretend = WelcomePretend()
        pretend.agents = .claude
        pretend.connect = .signedOut
        WelcomeStage.staged(pretend) { stage in
            let agent = stage.agent
            defer { stage.agent = agent }
            stage.agent = "claude"
            let words = WelcomeConnect.words(moment(.connect), stage)
            #expect(words.title == "Your agent, in tabs you can see.")
            #expect(words.sub == "Choose Claude, ChatGPT, Cursor or Gemini, on your own plan.")
            #expect(words.primary == "Connect Claude")
            #expect(words.quiet == "Later")
            stage.pretend.connect = .connected
            let connected = WelcomeConnect.words(moment(.connect), stage)
            #expect(connected.title == "Your agent, in tabs you can see.")
            #expect(connected.sub == "Claude is connected.")
        }
    }

    // MARK: - the toast

    @Test func theToastSaysAllInOnAnyBeatAfterLanded() {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        pretend.importDone = true
        pretend.arcKeys = .off
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .not
        pretend.agents = .claude
        pretend.connect = .signedOut
        WelcomeStage.staged(pretend) { stage in
            let before = stage.browser
            stage.standOver(nil)
            defer { stage.standOver(before) }
            for beat in [Beat.move, .landed] {
                stage.go(beat)
                WelcomeYours.sayToast(stage)
                #expect(!WelcomeYours.saysAllIn(stage), "\(beat)")
                #expect(stage.toast == nil, "\(beat)")
            }
            // `connect` is reached below: with its agents and its state
            // pretended, arriving there looks for no agent on this Mac.
            #expect(stage.pretend.agents != nil && stage.pretend.connect != nil)
            for beat in [Beat.arcKeys, .away, .look, .connect, .links] {
                stage.go(beat)
                WelcomeYours.sayToast(stage)
                #expect(WelcomeYours.saysAllIn(stage), "\(beat)")
                #expect(stage.toast == "Everything from Arc is in", "\(beat)")
            }
            stage.pretend.importDone = false
            WelcomeYours.sayToast(stage)
            #expect(!WelcomeYours.saysAllIn(stage))
            #expect(stage.toast == nil)
        }
    }

    // MARK: - the Library's hint

    @Test func theLibraryTipIsDueOnceOnAFirstRunThroughLibraryWithTabsAtTheSide() {
        let through: [Beat] = [.welcome, .move, .landed, .arcKeys, .away, .library, .look, .color, .connect, .links]
        for coming in [WelcomeStage.Coming.launch, .disk] {
            #expect(WelcomeLibraryTip.due(coming: coming, history: through, sidebar: true, shown: false), "\(coming)")
        }
        #expect(!WelcomeLibraryTip.due(coming: .replay, history: through, sidebar: true, shown: false))
        #expect(!WelcomeLibraryTip.due(coming: .launch, history: through.filter { $0 != .library }, sidebar: true, shown: false))
        #expect(!WelcomeLibraryTip.due(coming: .launch, history: through, sidebar: false, shown: false))
        #expect(!WelcomeLibraryTip.due(coming: .launch, history: through, sidebar: true, shown: true))
        #expect(WelcomeLibraryTip.words == "Closed tabs wait here for 30 days")
        #expect(WelcomeLibraryTip.stays == 8)
    }

    /// Defaults of the test's own, gone after it.
    private func defaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "welcome-end-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    /// The decision and the flag: offered once when due, and the flag set
    /// only once the tip is up, never when it is merely on its way. The
    /// "show" is the test's own: nothing reaches the screen.
    @Test func theTipIsOfferedOnceAndMarkedOnlyWhenItIsUp() {
        let window = WelcomeTestWindow()
        defer { window.close() }
        var pretend = WelcomePretend()
        pretend.browsers = WelcomePretend.Browsers.none
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        WelcomeStage.staged(pretend) { stage in
            let before = (stage.browser, stage.coming)
            stage.standOver(nil)
            defer {
                stage.standOver(before.0)
                stage.coming = before.1
            }
            stage.coming = .launch
            stage.held.sidebar = true
            stage.go(.away)
            stage.go(.library)
            stage.go(.look)
            defaults { settings in
                var asked = 0
                // Asked, and never put up: it stays due.
                WelcomeLibraryTip.offer(stage, in: window.browser, settings: settings) { _, _ in asked += 1 }
                #expect(asked == 1)
                #expect(!settings.bool(forKey: WelcomeLibraryTip.shownKey))
                // Put up: marked then, and not offered again.
                WelcomeLibraryTip.offer(stage, in: window.browser, settings: settings) { _, shown in asked += 1; shown() }
                #expect(asked == 2)
                #expect(settings.bool(forKey: WelcomeLibraryTip.shownKey))
                WelcomeLibraryTip.offer(stage, in: window.browser, settings: settings) { _, shown in asked += 1; shown() }
                #expect(asked == 2)
            }
            defaults { settings in
                stage.coming = .replay
                var asked = 0
                WelcomeLibraryTip.offer(stage, in: window.browser, settings: settings) { _, shown in asked += 1; shown() }
                #expect(asked == 0)
                #expect(!settings.bool(forKey: WelcomeLibraryTip.shownKey))
            }
        }
    }

    /// The tip itself, its door, its clock, Opal in front and the plate
    /// all the test's own: it is put up only where the door still stands
    /// when its moment comes and Opal is in front, and only then is it
    /// said to be shown.
    @Test func theTipIsPutUpOnlyInFrontAndWhereTheDoorStillStands() {
        let window = WelcomeTestWindow()
        defer { window.close() }
        let door = NSRect(x: 12, y: 30, width: 28, height: 28)
        /// One go at the tip: the door now and at its moment, Opal in
        /// front or not. What was put up, whether it was said shown, and
        /// how long it waited.
        @MainActor func tip(now: NSRect?, then: NSRect?, active: Bool) -> (put: [NSRect], shown: Int, waited: [TimeInterval]) {
            var put: [NSRect] = [], shown = 0, waited: [TimeInterval] = [], later: [@MainActor () -> Void] = []
            var asked = 0
            WelcomeLibraryTip.show(window.browser, shown: { shown += 1 },
                                   door: { _ in asked += 1; return asked == 1 ? now : then },
                                   active: { active },
                                   wait: { delay, block in waited.append(delay); later.append(block) },
                                   put: { put.append($0) })
            // Nothing before its moment.
            #expect(put.isEmpty)
            #expect(shown == 0)
            later.forEach { $0() }
            return (put, shown, waited)
        }
        let up = tip(now: door, then: door.offsetBy(dx: 4, dy: 0), active: true)
        #expect(up.put == [door.offsetBy(dx: 4, dy: 0)])
        #expect(up.shown == 1)
        #expect(up.waited == [WelcomeLibraryTip.after])
        // Opal behind another app at its moment: nothing, and it stays due.
        let behind = tip(now: door, then: door, active: false)
        #expect(behind.put.isEmpty)
        #expect(behind.shown == 0)
        // The door gone by its moment (the sidebar shut meanwhile).
        let gone = tip(now: door, then: nil, active: true)
        #expect(gone.put.isEmpty)
        #expect(gone.shown == 0)
        // No door laid out to begin with: not even waited for.
        let none = tip(now: nil, then: door, active: true)
        #expect(none.put.isEmpty)
        #expect(none.shown == 0)
        #expect(none.waited.isEmpty)
    }

    /// Where the door stands in the window, turned as the Library's own
    /// stack turns it: nowhere with the sidebar shut, and nowhere when the
    /// place it last said is outside the window's content.
    @Test func theDoorIsNowhereWithTheSidebarShutOrOffTheWindow() {
        let content = CGSize(width: 1180, height: 780)
        let home = CGRect(x: 12, y: 740, width: 28, height: 28)
        #expect(WelcomeLibraryTip.door(home: home, shut: false, content: content) == CGRect(x: 12, y: 12, width: 28, height: 28))
        #expect(WelcomeLibraryTip.door(home: home, shut: true, content: content) == nil)
        #expect(WelcomeLibraryTip.door(home: nil, shut: false, content: content) == nil)
        // Said from past the window's edge, as a column put away says it.
        #expect(WelcomeLibraryTip.door(home: home.offsetBy(dx: -263, dy: 0), shut: false, content: content) == nil)
        #expect(WelcomeLibraryTip.door(home: home.offsetBy(dx: 0, dy: 400), shut: false, content: content) == nil)
    }
}
