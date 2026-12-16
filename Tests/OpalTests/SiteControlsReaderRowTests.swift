import OpalDesign
import Testing
@testable import Opal

/// Reading Mode's row under This site in Site Controls (owner, 2026-12-10):
/// there on every page, saying whether the reader is on, and pressed it
/// asks for the reader or the page again. It was a tile in Translate's
/// place, only on a page found to hold an article.
@MainActor
struct SiteControlsReaderRowTests {
    @Test func theRowSaysWhetherTheReaderIsOnAndAsksForTheOther() {
        var asked = 0
        let off = SiteControlsView.readerRow(reading: false) { asked += 1 }
        #expect(off.title == "Reading Mode")
        #expect(off.said == "Off")
        #expect(!off.on)
        off.act?()
        #expect(asked == 1)

        let on = SiteControlsView.readerRow(reading: true) { asked += 1 }
        #expect(on.said == "On")
        #expect(on.on)
        on.act?()
        #expect(asked == 2)
    }

    /// Its symbol draws: a name the app has no art for drew a blank (E17).
    @Test func itsSymbolDraws() {
        #expect(Glyphs.mark(SiteControlsView.readerRow(reading: false) {}.symbol) != nil)
    }

    /// A microphone in use on a site that was also told yes for good: the
    /// row for the use and the row for the yes are two rows. With one id
    /// between them the menu drew the first one twice, and the saved yes,
    /// with its button to forget it, could not be reached.
    @Test func aRowInUseAndASavedRowOfTheSameNameAreTwoRows() {
        let live = SiteControlsView.Setting(symbol: "mic", title: "Microphone", said: "In use now", live: true)
        let saved = SiteControlsView.Setting(symbol: "mic", title: "Microphone", said: "Allowed")
        #expect(live.id != saved.id)
        #expect(saved.id == "Microphone")
    }
}
