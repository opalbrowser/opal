import AppKit

// The real window, read for the window-to-be on every beat after `landed`:
// the space on screen with its name and color, the pins every space shares,
// the space's own pins, its folders and Today's tabs, each cut to what the
// window-to-be holds. A window with no pin and no tab reads as the sample,
// so the window-to-be draws its three sample tabs. The bench's pretended
// browsers read as their sample's window, never this Mac's.

struct WelcomeWindowNow {
    /// The space on screen's name.
    var space: String
    /// The color the window wears on it, as a light window wears it: the
    /// window's own look, which a switch puts on from the space's paint
    /// (the space's stored paint is stale while it is on screen).
    var color: NSColor?
    var favorites: [WelcomeMark]
    var pins: [WelcomeMark]
    /// The space's pins outside its folders, the column's kept tabs in no
    /// folder, in the sidebar's order.
    var kept: [(title: String, mark: WelcomeMark)] = []
    /// The folders among what is kept, each with how many tabs it holds.
    var folders: [(name: String, count: Int)]
    var today: [(title: String, mark: WelcomeMark)]
    /// How many spaces the window goes between.
    var spaces: Int
    /// No pin and no tab: the window-to-be draws the sample.
    var sample: Bool

    /// Today's tabs drawn, the first ones.
    static let most = 8
    /// Folders drawn, the first ones.
    static let mostFolders = 3

    /// What the window-to-be draws of it: with nothing of it to draw, the
    /// sample only when the window is one (`sample`).
    var things: WelcomeYoursThings {
        var things = WelcomeYoursThings(space: space.isEmpty ? nil : space, favorites: favorites, pins: pins, folders: folders, tabs: today)
        things.kept = kept
        things.holdsMore = things.bare && !sample
        return things
    }

    /// The window as it is now.
    @MainActor static func read(_ browser: Browser) -> WelcomeWindowNow {
        let tabs = browser.tabs
        // Only where the column shows them: never over Mail, nor a space
        // of another profile, which keep the shared pins aside.
        let favorites = browser.showsShared(browser.spaceID) ? browser.sharedPins ?? [] : []
        let pins = tabs.filter { $0.pin != nil && $0.everywhere == nil }
        // A folder at the top of the kept, with every tab under it: one
        // in a folder inside it counts there, not as a folder of its own.
        var nests: [Nest] = []
        var counts: [ObjectIdentifier: Int] = [:]
        for tab in tabs where tab.kept && tab.pin == nil {
            guard let nest = tab.nest?.chain.first else { continue }
            if counts[ObjectIdentifier(nest)] == nil { nests.append(nest) }
            counts[ObjectIdentifier(nest), default: 0] += 1
        }
        let loose = tabs.filter { $0.kept && $0.pin == nil && $0.nest == nil && $0.everywhere == nil }
        let today = tabs.filter { $0.pin == nil && !$0.kept && $0.everywhere == nil && !$0.isBlank }
        let space = browser.space
        var now = WelcomeWindowNow(
            space: space.name,
            color: SpacePaint(browser.prefs).color(dark: false),
            favorites: favorites.prefix(Browser.pinLimit).map(mark),
            pins: pins.prefix(Browser.pinLimit).map(mark),
            kept: loose.prefix(most).map { (title: $0.label, mark: mark($0)) },
            folders: nests.prefix(mostFolders).map { (name: $0.name, count: counts[ObjectIdentifier($0)] ?? 0) },
            today: today.prefix(most).map { (title: $0.label, mark: mark($0)) },
            spaces: browser.turnsSpaces ? browser.turnOrder.count : 1,
            sample: false)
        // No pin and no tab: a tab kept in no folder is drawn nowhere
        // here, and is still the person's own.
        now.sample = now.favorites.isEmpty && pins.isEmpty && !tabs.contains { $0.everywhere == nil && !$0.isBlank }
        return now
    }

    /// The window the welcome is over; pretended (the bench's browsers),
    /// the sample's pins and folders with its tabs as Today's, in the space
    /// "Work", or the empty window when the bench says so.
    @MainActor static func read(_ stage: WelcomeStage) -> WelcomeWindowNow {
        let spaces = stage.pretend.spaces ?? 2
        if stage.pretend.emptyWindow == true {
            return WelcomeWindowNow(space: "Work", color: nil, favorites: [], pins: [], folders: [], today: [], spaces: spaces, sample: true)
        }
        if WelcomeYours.pretending(stage) {
            let sample = WelcomeYours.chosen(stage)?.sample
            return WelcomeWindowNow(space: "Work", color: nil, favorites: [],
                                    pins: (sample?.pins ?? []).prefix(Browser.pinLimit).map { .site($0) },
                                    folders: Array((sample?.folders ?? []).prefix(mostFolders)),
                                    today: WelcomeParts.sampleTabs.prefix(most).map { (title: $0.title, mark: .site($0.site)) },
                                    spaces: spaces, sample: false)
        }
        guard let browser = stage.browser else {
            return WelcomeWindowNow(space: "", color: nil, favorites: [], pins: [], folders: [], today: [], spaces: 1, sample: true)
        }
        return read(browser)
    }

    /// A tab's own picture, or the globe while it has none.
    @MainActor private static func mark(_ tab: Tab) -> WelcomeMark {
        tab.displayIcon.map { .picture($0) } ?? .site(.globe)
    }
}
