import AppKit
import Testing
@testable import Opal

@MainActor
@Suite(.serialized)
struct WelcomeAgentTests {
    @Test func aFreshWelcomeStartsInTheDefaultBrowsersLayout() {
        for bundle in [TabImport.arc, TabImport.dia] {
            var look = WelcomeHeldLook(sidebar: false)
            look.adoptDefaultBrowser(bundle, welcomed: false)
            #expect(look.sidebar)
        }
        for bundle in ["com.google.Chrome", "com.google.Chrome.beta", "com.brave.Browser",
                       "com.brave.Browser.nightly", "com.apple.Safari", "org.mozilla.firefox", "com.microsoft.edgemac"] {
            var look = WelcomeHeldLook(sidebar: true)
            look.adoptDefaultBrowser(bundle, welcomed: false)
            #expect(!look.sidebar)
        }
    }

    @Test func anUnknownBrowserOrOpalKeepsThePreference() {
        let bundles: [String?] = [nil, "", "unknown", "app.opal.browser", "app.opal.browser.dev"]
        for saved in [false, true] {
            for bundle in bundles {
                var look = WelcomeHeldLook(sidebar: saved)
                look.adoptDefaultBrowser(bundle, welcomed: false)
                #expect(look.sidebar == saved)
            }
        }
    }

    @Test func reopeningWelcomeAndExplicitLookPicksWinOverDetection() {
        for saved in [false, true] {
            var look = WelcomeHeldLook(sidebar: saved)
            look.adoptDefaultBrowser(saved ? "com.apple.Safari" : TabImport.dia, welcomed: true)
            #expect(look.sidebar == saved)
            look.tabsChosen = true
            look.adoptDefaultBrowser(saved ? "com.apple.Safari" : TabImport.arc, welcomed: false)
            #expect(look.sidebar == saved)
        }
        // Picking the already selected tile still counts as an explicit choice.
        let stage = WelcomeStage.shared
        let held = stage.held
        defer { stage.held = held }
        stage.held = WelcomeHeldLook(sidebar: false)
        WelcomeYours.pickTabs(false, stage)
        stage.held.adoptDefaultBrowser(TabImport.dia, welcomed: false)
        #expect(!stage.held.sidebar && stage.held.tabsChosen)
    }
}
