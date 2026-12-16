import Testing
@testable import Opal

@MainActor
@Suite(.serialized)
struct WelcomeSyncTests {
    @Test func syncIsOnNoPathWhileTheGateIsClosed() {
        for sync in [WelcomePretend.Sync.ready, .on, .notReady, nil] {
            var pretend = WelcomePretend()
            pretend.sync = sync
            WelcomeStage.staged(pretend) { stage in
                #expect(!stage.path.contains(.sync))
            }
        }
    }

    @Test func withTheGateOpenSyncFollowsCloudReady() {
        for (sync, expected) in [(WelcomePretend.Sync.ready, [WelcomeStage.Beat.sync]), (.on, [.sync]), (.notReady, [])] {
            var pretend = WelcomePretend()
            pretend.sync = sync
            WelcomeStage.staged(pretend) { stage in
                #expect(WelcomeSync.beats(stage, gate: true) == expected)
            }
        }
    }

    @Test func theGateIsClosedForNow() {
        #expect(!WelcomeSync.gatePassed)
    }

    @Test func theDashesSkipChapterFive() {
        var pretend = WelcomePretend()
        pretend.sync = .ready
        WelcomeStage.staged(pretend) { stage in
            #expect(!stage.chapters.contains(5))
        }
    }
}
