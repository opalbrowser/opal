import AppKit
import Foundation
import Testing
@testable import Opal

/// A test window from the first space alone, everything it wrote put
/// back on `close`. Shared with WelcomeKeysTests.
@MainActor final class WelcomeTestWindow {
    let id = UUID()
    let browser: Browser
    private var made: [UUID] = []
    private var tabs: [Tab] = []
    private let spaces: Any?
    private let pins: Any?
    private let spacesList: Data?
    private let shared: Data?
    private let usesSpaces: Bool
    /// What the window wears: a switch wears the space's paint.
    private let paint: SpacePaint

    private static var spacesFile: URL { Store.file("spaces.json") }
    private static var sharedFile: URL { Store.file("session-\(Space.pinsID.uuidString).json") }

    init() {
        spaces = Store.settings.object(forKey: "spaces")
        pins = Store.settings.object(forKey: SharedPins.key)
        spacesList = try? Data(contentsOf: Self.spacesFile)
        shared = try? Data(contentsOf: Self.sharedFile)
        Store.settings.set(false, forKey: SharedPins.key)
        Spaces.write([Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)])
        browser = Browser(windowID: id)
        usesSpaces = browser.prefs.usesSpaces
        paint = SpacePaint(browser.prefs)
    }

    /// Pins In Every Space, for this window alone.
    func share() {
        browser.prefs.usesSpaces = true
        SharedPins.turn(true, in: [browser], spacesOn: true)
    }

    func space(_ name: String, color: NSColor, own: Bool = false) -> UUID {
        var space = Space(id: UUID(), name: name, icon: "🧪", ownSignIns: own)
        space.paint = SpacePaint(swatch: .custom, color: color, grain: 0)
        browser.spaces.append(space)
        Spaces.write(browser.spaces)
        made.append(space.id)
        return space.id
    }

    func page(_ title: String, _ address: String) -> Tab {
        let tab = Tab()
        tab.restore(url: URL(string: address)!, title: title)
        browser.prepare(tab)
        tabs.append(tab)
        return tab
    }

    func close() {
        browser.letGo()
        paint.wear(browser.prefs)
        browser.prefs.usesSpaces = usesSpaces
        if let shared { try? shared.write(to: Self.sharedFile) } else { try? FileManager.default.removeItem(at: Self.sharedFile) }
        Store.settings.set(spaces, forKey: "spaces")
        Store.settings.set(pins, forKey: SharedPins.key)
        if let spacesList { try? spacesList.write(to: Self.spacesFile, options: .atomic) } else { try? FileManager.default.removeItem(at: Self.spacesFile) }
        _ = Spaces.read()
        try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
        for space in made {
            Spaces.sharing.remove(space)
            Spaces.pageCounts[space] = nil
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString)-\(space.uuidString).json"))
        }
        Store.settings.removeObject(forKey: "window.\(id.uuidString).space")
    }
}

extension WelcomeStage {
    /// The board drawn over this window, nothing pretended, the stage put
    /// back after. Shared with WelcomeKeysTests.
    static func over(_ browser: Browser, pretend: WelcomePretend = WelcomePretend(), _ body: (WelcomeStage) throws -> Void) throws {
        try staged(pretend) { stage in
            let before = stage.browser
            stage.standOver(browser)
            defer { stage.standOver(before) }
            try body(stage)
        }
    }
}

/// After `landed` the window-to-be draws the real window as it is
/// (WelcomeWindowNow): its space, favorites, pins, folders and Today's
/// tabs, cut to what the window-to-be holds, and the sample only while the
/// window has no pin and no tab. Windows here are the test world's, made
/// as SharedPinsTests' World makes its own.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct WelcomeWindowNowTests {
    private typealias Window = WelcomeTestWindow

    /// The parts inside one, with their frames on the stage.
    private func parts(in part: StagePart, origin: CGPoint = .zero) -> [(key: String, frame: CGRect)] {
        let frame = part.frame.offsetBy(dx: origin.x, dy: origin.y)
        return [(part.key, frame)] + part.children.flatMap { parts(in: $0, origin: frame.origin) }
    }

    private func windowToBe(_ beat: WelcomeStage.Beat, _ stage: WelcomeStage) throws -> StagePart {
        try #require(WelcomeYours.board(WelcomeMoment(beat: beat), stage).parts.first { $0.key == "wtb" })
    }

    private func over(_ browser: Browser, _ body: (WelcomeStage) throws -> Void) throws {
        try WelcomeStage.over(browser, body)
    }

    @Test func anEmptyWindowShowsTheSample() throws {
        let window = Window()
        defer { window.close() }
        #expect(WelcomeWindowNow.read(window.browser).sample)
        try over(window.browser) { stage in
            let keys = parts(in: try windowToBe(.look, stage)).map(\.key)
            #expect(keys.contains("y-s-0"))
            #expect(!keys.contains("y-t-0"))
        }
    }

    @Test func aWindowWithOnePinAndNoTabIsNotTheSample() throws {
        let window = Window()
        defer { window.close() }
        let pin = window.page("Mail", "https://mail.window-now.test/")
        pin.pin = "M"
        window.browser.lay([pin])
        let now = WelcomeWindowNow.read(window.browser)
        #expect(!now.sample)
        #expect(now.pins.count == 1)
        try over(window.browser) { stage in
            let keys = parts(in: try windowToBe(.look, stage)).map(\.key)
            #expect(keys.filter { $0.hasPrefix("y-pin-") } == ["y-pin-0"])
            #expect(!keys.contains("y-s-0"))
        }
    }

    @Test func aCrowdedWindowIsCutToWhatTheWindowToBeHolds() throws {
        let window = Window()
        defer { window.close() }
        let long = String(repeating: "A very long page title ", count: 9).prefix(200)
        let pins = (0..<12).map { index in window.page("Pin \(index)", "https://pins.window-now.test/\(index)") }
        let kept = (0..<5).map { index in
            let tab = window.page("Kept \(index)", "https://kept.window-now.test/\(index)")
            tab.kept = true
            tab.nest = Nest(name: "Folder \(index)", open: false)
            return tab
        }
        let today = (0..<300).map { index in window.page("\(index) \(long)", "https://today.window-now.test/\(index)") }
        let favorites = (0..<9).map { index in window.page("Favorite \(index)", "https://favorites.window-now.test/\(index)") }
        window.browser.lay(favorites + pins + kept + today)
        window.share()
        for tab in favorites { window.browser.pin(tab) }
        // The space's own, after the shared ones: turning the shared pins
        // on takes the space's pins in among them.
        for tab in pins { tab.pin = "P" }
        let now = WelcomeWindowNow.read(window.browser)
        #expect(now.favorites.count == Browser.pinLimit)
        #expect(now.today.count == WelcomeWindowNow.most)
        #expect(now.today.count == 8)
        #expect(now.pins.count == Browser.pinLimit)
        #expect(now.folders.count == 3)
        #expect(!now.sample)
        try over(window.browser) { stage in
            for sidebar in [true, false] {
                stage.held.sidebar = sidebar
                let drawn = parts(in: try windowToBe(.look, stage))
                let keys = drawn.map(\.key)
                // Cut from the end: Today's tabs, then folders, then the
                // last pins; the favorites and the space's name stay.
                #expect(keys.contains("y-fav-0"), "sidebar \(sidebar)")
                #expect(keys.contains("y-space"), "sidebar \(sidebar)")
                if sidebar { #expect(keys.contains("y-t-0")) }
                let bounds = WelcomeYours.window.insetBy(dx: -0.5, dy: -0.5)
                for part in drawn {
                    #expect(bounds.contains(part.frame), "\(part.key) at \(part.frame) with sidebar \(sidebar)")
                }
            }
        }
    }

    @Test func theSpaceShownIsTheOneOnScreen() throws {
        let window = Window()
        defer { window.close() }
        window.browser.prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let work = window.space("Work", color: blue)
        #expect(WelcomeWindowNow.read(window.browser).space == "Personal")
        window.browser.switchSpace(to: work)
        let now = WelcomeWindowNow.read(window.browser)
        #expect(now.space == "Work")
        #expect(now.color?.hex == blue.hex)
        #expect(now.spaces == 2)
    }

    @Test func favoritesStayOffASpaceThatDoesNotShowThem() throws {
        let window = Window()
        defer { window.close() }
        let favorite = window.page("Mail", "https://favorite.window-now.test/")
        window.browser.lay([favorite])
        window.share()
        window.browser.pin(favorite)
        #expect(WelcomeWindowNow.read(window.browser).favorites.count == 1)
        try over(window.browser) { stage in
            let keys = parts(in: try windowToBe(.look, stage)).map(\.key)
            #expect(keys.contains("y-fav-0"))
        }
        // A space with sign-ins of its own: another profile, its column
        // without the shared pins.
        let own = window.space("Client", color: .systemTeal, own: true)
        window.browser.switchSpace(to: own)
        #expect(!window.browser.showsShared(window.browser.spaceID))
        #expect(WelcomeWindowNow.read(window.browser).favorites.isEmpty)
        try over(window.browser) { stage in
            let keys = parts(in: try windowToBe(.look, stage)).map(\.key)
            #expect(!keys.contains("y-fav-0"))
        }
    }

    /// The plate's color, as the window-to-be's part wears it.
    private func plate(_ stage: WelcomeStage) throws -> String? {
        try windowToBe(.look, stage).plate?.fill.withAlphaComponent(1).hex
    }

    private func dark(_ stage: WelcomeStage) -> Bool {
        stage.view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    @Test func thePlateWearsTheHeldPickOnTheSpaceItStartedOn() throws {
        let window = Window()
        defer { window.close() }
        // What the space keeps from before is stale while it is on screen:
        // the window wears prefs, which the held look is.
        window.browser.spaces[0].paint = SpacePaint(swatch: .custom, color: .systemGreen, grain: 0)
        let red = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)
        try over(window.browser) { stage in
            stage.held.backdrop = .color
            stage.held.swatch = .custom
            stage.held.color = red
            let worn = try plate(stage)
            #expect(worn == Swatch.custom.color(dark: dark(stage), custom: red).hex)
        }
    }

    @Test func thePlateFollowsASpaceSwitchedToDuringTheWelcome() throws {
        let window = Window()
        defer { window.close() }
        window.browser.prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let work = window.space("Work", color: blue)
        let red = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)
        try over(window.browser) { stage in
            stage.held.backdrop = .color
            stage.held.swatch = .custom
            stage.held.color = red
            window.browser.switchSpace(to: work)
            let worn = try plate(stage)
            #expect(worn == Swatch.custom.color(dark: dark(stage), custom: blue).hex)
        }
    }

    /// The held look at its defaults (the page on the site's color, as a
    /// replay takes it from a window that never chose): after `landed` the
    /// plate still wears what the real window wears for the space in
    /// front, which is that space's color on a page with none of its own.
    @Test func thePlateWearsTheSpaceInFrontWithTheHeldLookAtItsDefaults() throws {
        let window = Window()
        defer { window.close() }
        window.browser.prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let green = NSColor(srgbRed: 0.5, green: 0.8, blue: 0.6, alpha: 1)
        let work = window.space("Work", color: blue)
        let play = window.space("Play", color: green)
        try over(window.browser) { stage in
            stage.held = WelcomeHeldLook()
            #expect(stage.held.backdrop == .site)
            window.browser.switchSpace(to: work)
            let onWork = try plate(stage)
            #expect(onWork == Swatch.custom.color(dark: dark(stage), custom: blue).hex)
            window.browser.switchSpace(to: play)
            let onPlay = try plate(stage)
            #expect(onPlay == Swatch.custom.color(dark: dark(stage), custom: green).hex)
        }
    }

    /// The held look is the space it was taken on: Finish (or a replay's
    /// Skip) writes it there, never onto a space gone to since, which
    /// keeps its own, and the person stays on the space they are on.
    @Test func theHeldLookIsWrittenToTheSpaceItWasTakenOn() throws {
        let window = Window()
        let prefs = window.browser.prefs
        let before = (prefs.backdrop, prefs.sidebar, prefs.compactField)
        defer {
            (prefs.backdrop, prefs.sidebar, prefs.compactField) = before
            window.close()
        }
        prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let work = window.space("Work", color: blue)
        let red = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)
        try over(window.browser) { stage in
            #expect(stage.heldSpace == Space.firstID)
            stage.held.backdrop = .color
            stage.held.swatch = .custom
            stage.held.color = red
            stage.held.grain = 0
            window.browser.switchSpace(to: work)
            stage.writeHeld()
            // Still on Work, in Work's own color; the page's way is the window's.
            #expect(window.browser.spaceID == work)
            #expect(prefs.backdropColor.hex == blue.hex)
            #expect(prefs.backdrop == .color)
            let first = window.browser.spaces.first { $0.id == Space.firstID }?.paint
            #expect(first?.color == red.hex)
            #expect(first?.picked == .custom)
            #expect(window.browser.spaces.first { $0.id == work }?.paint?.color == blue.hex)
            window.browser.switchSpace(to: Space.firstID)
            #expect(prefs.backdropColor.hex == red.hex)
        }
    }

    /// A held space deleted during the welcome takes the color with it:
    /// the window's own choices are written, no color anywhere.
    @Test func aHeldSpaceDeletedSinceGetsNoColorAndNoOtherSpaceDoes() throws {
        let window = Window()
        let prefs = window.browser.prefs
        let before = (prefs.backdrop, prefs.sidebar, prefs.compactField)
        defer {
            (prefs.backdrop, prefs.sidebar, prefs.compactField) = before
            window.close()
        }
        prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let green = NSColor(srgbRed: 0.5, green: 0.8, blue: 0.6, alpha: 1)
        let work = window.space("Work", color: blue)
        let gone = window.space("Gone", color: green)
        window.browser.switchSpace(to: gone)
        let red = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)
        try over(window.browser) { stage in
            #expect(stage.heldSpace == gone)
            stage.held.backdrop = .color
            stage.held.swatch = .custom
            stage.held.color = red
            window.browser.switchSpace(to: work)
            window.browser.spaces.removeAll { $0.id == gone }
            let personal = window.browser.spaces.first { $0.id == Space.firstID }?.paint
            stage.writeHeld()
            #expect(window.browser.spaceID == work)
            #expect(prefs.backdropColor.hex == blue.hex)
            #expect(prefs.backdrop == .color)
            #expect(window.browser.spaces.first { $0.id == Space.firstID }?.paint == personal)
            #expect(window.browser.spaces.first { $0.id == work }?.paint?.color == blue.hex)
        }
    }

    /// The beats that draw the window as it is, the field's own included.
    private static let windowBeats: [WelcomeStage.Beat] = [.landed, .arcKeys, .arcKeysTry, .away, .library, .look, .color]

    /// The window-to-be's page area holds a page, as the approved picture
    /// has it: never ⌘T's field ("y-box") or a New Tab's ("y-field").
    private func expectAPage(_ stage: WelcomeStage, on beats: [WelcomeStage.Beat], _ label: String) throws {
        for sidebar in [true, false] {
            for compact in [true, false] {
                stage.held.sidebar = sidebar
                stage.held.compactField = compact
                for beat in beats {
                    let board = WelcomeStage.chapter(for: beat).board(WelcomeMoment(beat: beat), stage)
                    let wtb = try #require(board.parts.first { $0.key == "wtb" }, "\(label) \(beat)")
                    let keys = all(in: wtb).map(\.key)
                    let at = "\(label) \(beat) sidebar \(sidebar) compact \(compact)"
                    #expect(!keys.contains("y-box"), "\(at)")
                    #expect(!keys.contains("y-field"), "\(at)")
                    let page = all(in: wtb).first { $0.key == "y-page" }
                    #expect(page?.version.map { "\($0)" }?.hasPrefix("tracker ") == true, "\(at)")
                }
            }
        }
    }

    @Test func theWindowBeatsShowAPageAndNoField() throws {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        try WelcomeStage.staged(pretend) { stage in
            try expectAPage(stage, on: Self.windowBeats, "pretended")
        }
        let window = Window()
        defer { window.close() }
        let pin = window.page("Mail", "https://mail.window-now.test/")
        pin.pin = "M"
        window.browser.lay([pin, window.page("Today", "https://today.window-now.test/")])
        var brought = WelcomePretend()
        brought.bring = .brought
        try WelcomeStage.over(window.browser, pretend: brought) { stage in
            try expectAPage(stage, on: Self.windowBeats.filter { $0 != .landed }, "real")
        }
    }

    /// A space's pins outside its folders (kept tabs in no folder) are
    /// drawn, in the sidebar's order, ahead of Today's tabs.
    @Test func pinsOutsideFoldersAreDrawn() throws {
        let window = Window()
        defer { window.close() }
        let board = window.page("Studio Board", "https://board.window-now.test/")
        let specs = window.page("Studio Specs", "https://specs.window-now.test/")
        let inFolder = window.page("In a folder", "https://folder.window-now.test/")
        for tab in [board, specs, inFolder] { tab.kept = true }
        inFolder.nest = Nest(name: "Folder", open: false)
        let today = window.page("Today", "https://today-loose.window-now.test/")
        window.browser.lay([board, inFolder, specs, today])
        let now = WelcomeWindowNow.read(window.browser)
        #expect(now.kept.map(\.title) == ["Studio Board", "Studio Specs"])
        #expect(now.things.kept.map(\.title) == ["Studio Board", "Studio Specs"])
        #expect(now.folders.map(\.name) == ["Folder"])
        try over(window.browser) { stage in
            for sidebar in [true, false] {
                stage.held.sidebar = sidebar
                let keys = parts(in: try windowToBe(.look, stage)).map(\.key)
                #expect(keys.contains("y-k-0") && keys.contains("y-k-1"), "sidebar \(sidebar)")
                #expect(keys.contains("y-t-0"), "sidebar \(sidebar)")
            }
        }
    }

    /// After Undo Import, `move` is as it was before the first Bring: Keep
    /// its spaces is offered again though the run turned Spaces on.
    @Test func keepItsSpacesIsOfferedAgainAfterAnUndoneRun() throws {
        let window = Window()
        let prefs = window.browser.prefs
        defer { window.close() }
        prefs.usesSpaces = false
        let source = Chromium.Source(name: "Arc keep \(UUID().uuidString.prefix(6))", folder: "Opal missing import fixture",
                                     service: "", account: "", bundle: TabImport.arc)
        let entry = TabImport.Entry(url: URL(string: "https://keep.window-now.test/")!, title: "Arc")
        var counts = Bringing.Counts(withOpen: true)
        counts.tabPlaces = ["One", "Two"].enumerated().map { index, name in
            TabImport.Place(id: "Arc:keep-\(index)", name: name, color: nil, profile: "Default", shared: true, pinned: [entry], open: [])
        }
        let bringing = WelcomeStage.shared.bringing
        let found = (bringing.sources, bringing.counts)
        defer { bringing.pretendFound(found.0, counts: found.1) }
        bringing.pretendFound([source], counts: [source.id: counts])
        try over(window.browser) { stage in
            let picked = (stage.source, stage.sourceID)
            defer { (stage.source, stage.sourceID) = picked }
            stage.sourceID = source.id
            stage.brought = false
            let from = try #require(WelcomeYours.chosen(stage))
            #expect(WelcomeYours.offersKeep(stage, from))
            // The run made spaces and turned Spaces on; Undo Import took
            // the run back and left that setting as it was.
            prefs.usesSpaces = true
            stage.brought = false
            #expect(WelcomeYours.offersKeep(stage, from))
        }
    }

    /// A pretended `landed` (the bench's Arc, brought) draws what came from
    /// the sample, as it always has: never the window it stands over.
    @Test func aPretendedLandedDrawsTheSample() throws {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        try WelcomeStage.staged(pretend) { stage in
            stage.held.sidebar = true
            #expect(!WelcomeLanded.laid(stage))
            let board = WelcomeStage.chapter(for: .landed).board(WelcomeMoment(beat: .landed), stage)
            let wtb = try #require(board.parts.first { $0.key == "wtb" })
            let keys = all(in: wtb).map(\.key)
            let sample = WelcomeYours.poured(stage)
            #expect(keys.filter { $0.hasPrefix("y-pin-") }.count == sample.pins.count)
            #expect(keys.filter { $0.hasPrefix("y-f-") }.count == sample.folders.count)
            #expect(!keys.contains("y-space"))
            #expect(!keys.contains { $0.hasPrefix("y-t-") || $0.hasPrefix("y-k-") })
        }
    }

    /// The plate in light and in dark, tabs at the side and on top, is the
    /// color the real window wears for its space in that look.
    @Test func thePlateIsTheWindowsColorInLightAndDarkSideAndTop() throws {
        let window = Window()
        defer { window.close() }
        window.browser.prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.30, green: 0.45, blue: 0.85, alpha: 1)
        let work = window.space("Work", color: blue)
        let prefs = window.browser.prefs
        try over(window.browser) { stage in
            let before = stage.view.appearance
            defer { stage.view.appearance = before }
            window.browser.switchSpace(to: work)
            for dark in [false, true] {
                stage.view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let worn = prefs.swatch.color(dark: dark, custom: prefs.backdropColor).hex
                for sidebar in [true, false] {
                    stage.held.sidebar = sidebar
                    let drawn = try plate(stage)
                    #expect(drawn == worn, "dark \(dark) sidebar \(sidebar)")
                }
            }
        }
    }

    /// The stage hears light turn to dark and back, so the beat is drawn
    /// again in the colors of the look it is now in.
    @Test func theStageHearsTheLookChange() {
        let view = WelcomeStageView()
        var heard = 0
        view.lookChanged = { heard += 1 }
        view.appearance = NSAppearance(named: .aqua)
        heard = 0
        view.appearance = NSAppearance(named: .darkAqua)
        #expect(heard == 1)
        view.appearance = NSAppearance(named: .aqua)
        #expect(heard == 2)
        view.appearance = NSAppearance(named: .aqua)
        #expect(heard == 2)
        #expect(WelcomeStage.shared.view.lookChanged != nil)
    }

    @Test func thePretendedWindowFollowsTheSwitches() {
        var pretend = WelcomePretend()
        pretend.browsers = .arc
        pretend.bring = .brought
        WelcomeStage.staged(pretend) { stage in
            var now = WelcomeWindowNow.read(stage)
            #expect(!now.sample)
            #expect(now.pins.count == 9)
            #expect(now.folders.count == 3)
            #expect(now.today.map(\.title) == WelcomeParts.sampleTabs.map(\.title))
            #expect(now.space == "Work")
            #expect(now.spaces == 2)
            stage.pretend.spaces = 1
            #expect(WelcomeWindowNow.read(stage).spaces == 1)
            stage.pretend.emptyWindow = true
            now = WelcomeWindowNow.read(stage)
            #expect(now.sample)
            #expect(now.pins.isEmpty && now.today.isEmpty && now.folders.isEmpty)
        }
    }

    // MARK: - the window's space, after `landed`

    /// A part and every part inside it.
    private func all(in part: StagePart) -> [StagePart] {
        [part] + part.children.flatMap(all(in:))
    }

    /// Waits on the main actor, a little at a time, until `done` holds.
    private func until(_ seconds: Double = 2, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// A window of kept tabs in no folder draws none of them, and is not
    /// the sample either: the sample is for a window with no pin and no tab.
    @Test func aWindowOfKeptTabsAloneIsNotTheSample() throws {
        let window = Window()
        defer { window.close() }
        let kept = window.page("Kept", "https://kept-alone.window-now.test/")
        kept.kept = true
        window.browser.lay([kept])
        #expect(!WelcomeWindowNow.read(window.browser).sample)
        try over(window.browser) { stage in
            let keys = parts(in: try windowToBe(.look, stage)).map(\.key)
            #expect(!keys.contains("y-s-0"))
        }
    }

    /// A folder in a folder is not a folder at the top: its tabs count
    /// under the one it is in.
    @Test func aFolderInAFolderCountsUnderTheTopOne() {
        let window = Window()
        defer { window.close() }
        let top = Nest(name: "Top", open: false), inner = Nest(name: "Inner", open: false)
        inner.parent = top
        let first = window.page("First", "https://nested.window-now.test/1")
        first.kept = true
        first.nest = top
        let second = window.page("Second", "https://nested.window-now.test/2")
        second.kept = true
        second.nest = inner
        window.browser.lay([first, second])
        let now = WelcomeWindowNow.read(window.browser)
        #expect(now.folders.map(\.name) == ["Top"])
        #expect(now.folders.first?.count == 2)
    }

    /// Spaces that came with colors of their own: after `landed` the
    /// window-to-be wears what the window wears and its dots are the
    /// window's spaces, whatever Arc's first color and count were.
    @Test func afterLandedThePlateAndTheDotsAreTheWindowsOwn() throws {
        let window = Window()
        defer { window.close() }
        let browser = window.browser
        browser.prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let green = NSColor(srgbRed: 0.5, green: 0.8, blue: 0.6, alpha: 1)
        let work = window.space("Work", color: blue)
        _ = window.space("Play", color: green)
        // What Arc had: two spaces, each in a color that is no space's here.
        let entry = TabImport.Entry(url: URL(string: "https://arc-colors.window-now.test/")!, title: "Arc")
        let places = [("One", "D94C4C"), ("Two", "E0A030")].enumerated().map { index, place in
            TabImport.Place(id: "Arc:colors-\(index)", name: place.0, color: place.1, profile: "Default", shared: true, pinned: [entry], open: [])
        }
        let source = Chromium.Source(name: "Arc colors \(UUID().uuidString.prefix(6))", folder: "Opal missing import fixture",
                                     service: "", account: "", bundle: TabImport.arc)
        var counts = Bringing.Counts(withOpen: true)
        counts.tabPlaces = places
        let bringing = WelcomeStage.shared.bringing
        let found = (bringing.sources, bringing.counts)
        defer { bringing.pretendFound(found.0, counts: found.1) }
        bringing.pretendFound([source], counts: [source.id: counts])
        let purple = NSColor(srgbRed: 0.6, green: 0.4, blue: 0.8, alpha: 1)
        try over(browser) { stage in
            let picked = (stage.source, stage.sourceID)
            defer { (stage.source, stage.sourceID) = picked }
            stage.sourceID = source.id
            stage.brought = true
            stage.keepSpaces = true
            stage.held.sidebar = true
            stage.held.backdrop = .color
            stage.held.swatch = .custom
            stage.held.color = purple
            #expect(WelcomeYours.colorSource(stage) == .spaces)
            @MainActor func drawn() throws -> (plate: String?, dots: String) {
                let wtb = try windowToBe(.look, stage)
                let dots = all(in: wtb).first { $0.key.hasSuffix(".dots") }
                return (wtb.plate?.fill.withAlphaComponent(1).hex, dots.flatMap(\.version).map { "\($0)" } ?? "")
            }
            let count = browser.turnOrder.count
            #expect(count == 3)
            let first = try drawn()
            #expect(first.plate == Swatch.custom.color(dark: dark(stage), custom: purple).hex)
            #expect(first.dots.hasPrefix("dots \(count) 0 "))
            browser.stepSpace(1)
            #expect(browser.spaceID == work)
            let second = try drawn()
            #expect(second.plate == Swatch.custom.color(dark: dark(stage), custom: blue).hex)
            #expect(second.dots.hasPrefix("dots \(count) 1 "))
        }
    }

    /// The held color belongs to the space in front: gone to another space
    /// while the welcome is up, a color picked there shows on the
    /// window-to-be and is that space's at Finish, and the space left
    /// keeps its own.
    @Test func aColorPickedAfterASpaceChangeIsThatSpaces() async throws {
        _ = NSApplication.shared
        let window = Window()
        let stage = WelcomeStage.shared
        let browser = window.browser
        let prefs = browser.prefs
        let saved = (stage.pretend, stage.beat, stage.browser, stage.started, stage.held)
        let before = (prefs.backdrop, prefs.sidebar, prefs.compactField)
        defer {
            browser.welcoming = false
            if saved.1 == .welcome { stage.reset() } else { stage.go(saved.1) }
            stage.standOver(saved.2)
            stage.pretendStarted(saved.3)
            (stage.pretend, stage.held) = (saved.0, saved.4)
            (prefs.backdrop, prefs.sidebar, prefs.compactField) = before
            window.close()
        }
        prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let work = window.space("Work", color: blue)
        let own = SpacePaint(prefs)

        var pretend = WelcomePretend()
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        pretend.agents = .claude
        pretend.connect = .signedOut
        stage.pretend = pretend
        browser.welcoming = true
        stage.held = WelcomeHeldLook(prefs)
        stage.held.backdrop = .color
        stage.standOver(browser)
        stage.pretendStarted(true)
        stage.go(.color)
        #expect(stage.beat == .color)

        browser.stepSpace(1)
        #expect(browser.spaceID == work)
        // The stage hears of the space on a later turn of the main queue.
        try await until { stage.heldSpace == work }
        #expect(stage.heldSpace == work)

        let red = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)
        WelcomeYours.pickChip(red, stage)
        stage.refresh()
        let plate = try windowToBe(.color, stage).plate?.fill.withAlphaComponent(1).hex
        #expect(plate == Swatch.custom.color(dark: dark(stage), custom: red).hex)

        stage.writeHeld()
        #expect(browser.spaceID == work)
        #expect(prefs.swatch == .custom)
        #expect(prefs.backdropColor.hex == red.hex)
        #expect(browser.spaces.first { $0.id == Space.firstID }?.paint == own)
        browser.switchSpace(to: Space.firstID)
        #expect(SpacePaint(prefs) == own)
        #expect(browser.spaces.first { $0.id == work }?.paint?.color == red.hex)
    }

    /// The held color on a space's paint: within the bounds a paint keeps,
    /// and drawings only of a set there is.
    @Test func theHeldColorGoesOntoAPaintWithinItsBounds() {
        var held = WelcomeHeldLook(swatch: .custom, color: .systemRed)
        held.transparency = 5
        held.drawings = "no such drawings"
        held.strength = 3
        let paint = held.paint(over: SpacePaint(swatch: .gray, color: .gray, grain: 0))
        #expect(paint.transparency == BackdropTransparency.clamp(5))
        #expect(paint.drawings == "")
        #expect(paint.drawingsStrength == 1)
    }

    /// A held space with no paint kept takes the held color and nothing of
    /// the space on screen: not that space's site color.
    @Test func aSpaceWithNoPaintKeptTakesOnlyTheHeldColor() throws {
        let window = Window()
        let prefs = window.browser.prefs
        let before = (prefs.backdrop, prefs.sidebar, prefs.compactField)
        defer {
            (prefs.backdrop, prefs.sidebar, prefs.compactField) = before
            window.close()
        }
        prefs.usesSpaces = true
        let blue = NSColor(srgbRed: 0.66, green: 0.74, blue: 0.92, alpha: 1)
        let work = window.space("Work", color: blue)
        let red = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)
        // The bench's stage: its held look stays on the space it was taken on.
        var pretend = WelcomePretend()
        pretend.arcBefore = true
        try WelcomeStage.over(window.browser, pretend: pretend) { stage in
            stage.held.swatch = .custom
            stage.held.color = red
            window.browser.switchSpace(to: work)
            prefs.lookSite = true
            let first = try #require(window.browser.spaces.firstIndex { $0.id == Space.firstID })
            window.browser.spaces[first].paint = nil
            stage.writeHeld()
            let kept = window.browser.spaces[first].paint
            #expect(kept?.color == red.hex)
            #expect(kept?.site == false)
        }
    }

    /// A real run through the welcome whose first place landed in a space
    /// the window was not on: the window is taken there once, as the tabs
    /// land, so every beat after `landed` draws what came. Undo Import
    /// after it puts the window, the held look and `move` back.
    @Test func aRealRunShowsTheSpaceItsFirstPlaceLandedIn() async throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        _ = NSApplication.shared
        let settings = Store.settings
        let kept = (settings.object(forKey: Bringing.everKey), settings.object(forKey: Bringing.fromKey),
                    settings.object(forKey: Bringing.atKey))
        let tag = "w\(UUID().uuidString.prefix(6).lowercased())"
        let fixture = try ArcImportFixture.write(tag: tag)
        let window = Window()
        let browser = window.browser
        let prefs = browser.prefs
        let stage = WelcomeStage.shared
        let bringing = stage.bringing
        let saved = (stage.pretend, stage.beat, stage.browser, stage.started, stage.held)
        let chose = (stage.brought, stage.keepSpaces, stage.source, stage.sourceID)
        let found = (bringing.sources, bringing.counts, bringing.chosen, bringing.asSpaces)
        defer {
            if Questions.shared.current != nil { Questions.shared.answer(false) }
            browser.welcoming = false
            bringing.forget()
            bringing.pretendFound(found.0, counts: found.1)
            bringing.chosen = found.2
            bringing.asSpaces = found.3
            stage.use(nil)
            if saved.1 == .welcome { stage.reset() } else { stage.go(saved.1) }
            stage.standOver(saved.2)
            stage.pretendStarted(saved.3)
            (stage.pretend, stage.held) = (saved.0, saved.4)
            (stage.brought, stage.keepSpaces, stage.source, stage.sourceID) = chose
            for space in browser.spaces where space.origin?.hasPrefix("Arc:\(tag)") == true || space.name.hasSuffix(tag) {
                Session.erase(space: space.id)
            }
            settings.set(kept.0, forKey: Bringing.everKey)
            settings.set(kept.1, forKey: Bringing.fromKey)
            settings.set(kept.2, forKey: Bringing.atKey)
            try? FileManager.default.removeItem(at: fixture.folder)
            window.close()
        }
        // Arc's two spaces, read from the made-up folder; the run itself is
        // from a source with no leave to read sign-ins, cards or the rest.
        var source = Chromium.Source(name: "Arc \(tag)", folder: "Opal missing import fixture", service: "", account: "", bundle: TabImport.arc)
        source.dataRoot = fixture.source.dataRoot
        var counts = Bringing.Counts(withOpen: true)
        counts.tabPlaces = try TabImport.places(in: fixture.source)
        #expect(counts.holding.count == 2)
        bringing.pretendFound([source], counts: [source.id: counts])
        bringing.asSpaces = true

        var pretend = WelcomePretend()
        pretend.reduceMotion = true
        pretend.managers = []
        pretend.defaultBrowser = .already
        stage.pretend = pretend
        stage.use(ImportLedger(persist: false))
        browser.welcoming = true
        stage.held = WelcomeHeldLook(prefs)
        stage.standOver(browser)
        stage.pretendStarted(true)
        stage.sourceID = source.id
        stage.keepSpaces = true
        stage.brought = false
        /// Bring's beat as it stands: its parts, what the browser holds,
        /// its words and the held look. (Not whether "keep spaces" is
        /// offered: an import that made spaces turns Spaces on, and the
        /// undo leaves that setting as the importer set it.)
        @MainActor func move() -> (parts: [String], rows: [String], words: WelcomeWords, held: WelcomeHeldLook) {
            let moment = WelcomeMoment(beat: .move)
            let parts = WelcomeYours.board(moment, stage).parts.map(\.key)
            let rows = WelcomeYours.chosen(stage)?.rows.map(\.words) ?? []
            return (parts, rows, WelcomeYours.words(moment, stage), stage.held)
        }
        let before = move()
        #expect(!before.parts.isEmpty)
        #expect(browser.spaceID == Space.firstID)

        // Bring, as the press does it: on to `landed`, the run behind it.
        stage.brought = true
        stage.go(.landed)
        // Nothing laid yet: `landed` draws what is coming, from the counts.
        #expect(!WelcomeLanded.laid(stage))
        bringing.run(source, into: browser, passwords: nil, ledger: stage.ledger)
        try await until(10) { !bringing.busy }
        let alpha = try #require(browser.spaces.first { $0.name == "Alpha \(tag)" })
        try await until { browser.spaceID == alpha.id }
        #expect(browser.spaceID == alpha.id)
        #expect(stage.heldSpace == alpha.id)

        // What came is what `landed`, once the run has laid its tabs, and
        // the beats after it draw, keyed alike, so the rows glide on: the
        // space's name, its pins, and a dot for each of the window's spaces.
        #expect(WelcomeLanded.laid(stage))
        // Tabs at the side, where the dots are, for these boards only.
        let side = stage.held.sidebar
        stage.held.sidebar = true
        let now = WelcomeWindowNow.read(stage)
        #expect(!now.sample)
        #expect(now.space == alpha.name)
        for beat in [WelcomeStage.Beat.landed, .arcKeys, .away] {
            let board = WelcomeStage.chapter(for: beat).board(WelcomeMoment(beat: beat), stage)
            let wtb = try #require(board.parts.first { $0.key == "wtb" })
            let drawn = all(in: wtb)
            let named = drawn.first { $0.key == "y-space" }
            #expect(named.flatMap(\.version).map { "\($0)" }?.contains(alpha.name) == true, "\(beat)")
            let pins = drawn.map(\.key).filter { $0.hasPrefix("y-pin-") }
            #expect(!pins.isEmpty, "\(beat)")
            #expect(pins == pins.indices.map { "y-pin-\($0)" }, "\(beat)")
            #expect(!drawn.contains { $0.key.hasPrefix("y-s-") }, "\(beat)")
            let dots = drawn.first { $0.key.hasSuffix(".dots") }.flatMap(\.version).map { "\($0)" } ?? ""
            #expect(dots.hasPrefix("dots \(browser.turnOrder.count) "), "\(beat): \(dots)")
        }
        stage.held.sidebar = side

        // Back and forward again: the window stays where the person has it.
        browser.switchSpace(to: Space.firstID)
        stage.go(.arcKeys)
        stage.back()
        stage.go(.arcKeys)
        try await until(0.3) { browser.spaceID != Space.firstID }
        #expect(browser.spaceID == Space.firstID)
        browser.switchSpace(to: alpha.id)
        stage.back()
        #expect(stage.beat == .landed)
        try await until { stage.heldSpace == alpha.id }
        stage.held.swatch = .custom
        stage.held.color = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.3, alpha: 1)

        // Undo Import: the window on a space that is still there, the one
        // it came from, the held look that space's, `move` as it was.
        let batch = try #require(bringing.batch)
        var heard: Bool?
        WelcomeLanded.askUndo(batch, stage, in: browser) { yes in
            WelcomeLanded.undone(yes, stage)
            heard = yes
        }
        try await until(5) { Questions.shared.current != nil }
        Questions.shared.answer(true)
        try await until(5) { heard != nil }
        #expect(heard == true)
        #expect(stage.beat == .move)
        #expect(browser.spaces.contains { $0.id == browser.spaceID })
        #expect(browser.spaceID == Space.firstID)
        #expect(stage.heldSpace == browser.spaceID)
        // On no space of the run's, the undo took back the spaces it made.
        #expect(!browser.spaces.contains { $0.name.hasSuffix(tag) })
        let after = move()
        #expect(after.parts == before.parts)
        #expect(after.rows == before.rows)
        #expect(after.words == before.words)
        #expect(after.held == before.held)
    }
}
