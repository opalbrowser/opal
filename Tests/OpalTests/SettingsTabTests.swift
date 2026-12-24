import AppKit
import Foundation
import Testing
@testable import Opal

/// Settings in nine tabs (SettingsTab.swift): which tab and sheet each page
/// lives in, and how the window moves between tabs, sections and sheets.
extension LibraryTests {
    @MainActor @Suite(.serialized)
    struct SettingsTabTests {
        private func withBrowsers(_ body: ([Browser]) throws -> Void) rethrows {
            _ = NSApplication.shared
            let kept = [LibraryState.key, "settings.page", "settings.row"].map { ($0, Store.settings.object(forKey: $0)) }
            kept.forEach { Store.settings.removeObject(forKey: $0.0) }
            let id = UUID()
            let browser = Browser(windowID: id, purpose: .normal)
            defer {
                browser.tuning = false
                browser.closeLibrary()
                browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
                browser.letGo(); browser.dropSpare()
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
                for (key, value) in kept {
                    if let value { Store.settings.set(value, forKey: key) } else { Store.settings.removeObject(forKey: key) }
                }
            }
            try body([browser])
        }

        @Test func everyPageHasOneTab() {
            for page in SettingsPage.allCases {
                let tabs = SettingsTab.allCases.filter { $0.pages.contains(page) }
                #expect(tabs.count == 1, "\(page)")
                #expect(tabs.first == page.tab, "\(page)")
            }
        }

        @Test func tabsInOrder() {
            #expect(SettingsTab.allCases.map(\.englishTitle) == ["General", "Appearance", "Browsing", "AI", "Privacy", "Sync", "Shortcuts", "Extensions", "About"])
            #expect(SettingsTab.ai.pages.first == .ai)
        }

        @Test func sheetPages() {
            let sheets: Set<SettingsPage> = [.bringIn, .backups, .appIcon, .searchSites, .notificationSites, .spaces, .profiles, .liveFolders, .boosts,
                                             .snippets, .commands, .agentRoutines, .agentMemory, .agentSkills, .extensions, .engine, .credits,
                                             .bestFriend, .fieldShows, .reading]
            #expect(Set(SettingsPage.allCases.filter(\.inSheet)) == sheets)
        }

        @Test func hiddenPagesHideTheirSection() {
            #expect(!Brand.upstreamServices)
            #expect(!SettingsTab.ai.shownPages.contains(.assistants))
            #expect(SettingsTab.ai.shownPages.contains(.models))
        }

        @Test func listRowsMoved() {
            #expect(SettingsItem.all.first { $0.id == "site-search" }?.page == .searchSites)
            #expect(SettingsItem.all.first { $0.id == "site-search-space" }?.page == .searchSites)
            #expect(SettingsItem.all.first { $0.id == "site-notifications" }?.page == .notificationSites)
            for id in ["search-suggest", "quick-action:new-document", "quick-action:new-meeting", "page-kept", "field-fallbacks",
                       "field-sections", "frequent-reach", "suggestions"] {
                #expect(SettingsItem.all.first { $0.id == id }?.page == .fieldShows, "\(id)")
            }
            for id in ["search-engine", "field-rows"] {
                #expect(SettingsItem.all.first { $0.id == id }?.page == .search, "\(id) stays on the tab")
            }
        }

        // MARK: Moving between tabs, sections and sheets

        @Test func goToSectionKeepsHistory() {
            let model = SettingsModel()
            model.start(at: .appearance)
            model.go(.tabs)
            #expect(!model.canGoBack)
            #expect(model.tab == .appearance)
            #expect(model.section == .tabs)
            model.sectionShown()
            #expect(model.section == nil)
        }

        @Test func goToOtherTabPushes() {
            let model = SettingsModel()
            model.go(.privacy)
            #expect(model.tab == .privacy && model.canGoBack)
            model.travel(-1)
            #expect(model.tab == .general)
        }

        @Test func sheetPageOpensOverItsTab() {
            let model = SettingsModel()
            model.go(.agentMemory)
            #expect(model.tab == .ai)
            #expect(model.sheet == .agentMemory)
            #expect(!model.page.inSheet)
        }

        @Test func itemOpensInsideSheet() {
            let model = SettingsModel()
            model.open(extension: "x")
            #expect(model.tab == .extensions)
            #expect(model.sheet == .extensions && model.opened == "x")
            #expect(model.canSheetBack)
            model.sheetBack()
            #expect(model.sheet == .extensions && model.opened == nil)
            #expect(!model.canSheetBack)
            model.closeSheet()
            #expect(model.sheet == nil)
        }

        /// A page that is a section, not a list, opens its own steps (Sync's
        /// Add a Mac) in a sheet with nothing behind them to go back to.
        @Test func sectionItemOpensInSheetWithNoWayBack() {
            let model = SettingsModel()
            model.open(.sync, item: SyncPlace.add)
            #expect(model.tab == .sync && model.sheet == .sync && model.opened == SyncPlace.add)
            #expect(!model.canSheetBack)
            model.leave(SyncPlace.add, to: .sync)
            #expect(model.sheet == nil && model.opened == nil && model.tab == .sync)
        }

        @Test func leavingAnItemComesBackToTheListInItsSheet() {
            let model = SettingsModel()
            model.open(boost: "boost:a")
            model.leave("boost:a", to: .boosts)
            #expect(model.sheet == .boosts && model.opened == nil && !model.canSheetBack)
        }

        @Test func addingDropsItsStepsOutOfTheSheet() {
            let model = SettingsModel()
            model.open(extension: "+add")
            model.open(extension: "+add/pick")
            model.leaveAdding(to: "made")
            #expect(model.sheet == .extensions && model.opened == "made")
            model.sheetBack()
            #expect(model.opened == nil && !model.canSheetBack)
        }

        @Test func backNeverReopensSheet() {
            let model = SettingsModel()
            model.go(.privacy)
            model.go(.agentSkills)
            #expect(model.sheet == .agentSkills)
            model.closeSheet()
            model.travel(-1)
            #expect(model.tab == .privacy)
            #expect(model.sheet == nil)
            model.travel(1)
            #expect(model.tab == .ai && model.sheet == nil)
        }

        @Test func askedSheetPageOpensSheet() {
            let model = SettingsModel()
            model.start(at: .agentMemory)
            #expect(model.sheet == .agentMemory && model.tab == .ai && !model.canGoBack)
        }

        @Test func rowOnSheetPageWashes() throws {
            let model = SettingsModel()
            let item = try #require(SettingsItem.all.first { $0.page == .agentMemory })
            model.take(.item(item))
            #expect(model.sheet == .agentMemory)
            #expect(model.spot?.page == .agentMemory)
        }

        /// While the search is still being typed nothing opens over it: the
        /// tab comes to the list's row, and Return opens the sheet.
        @Test func typingASearchNeverOpensASheet() throws {
            let model = SettingsModel()
            let item = try #require(SettingsItem.all.first { $0.page == .agentMemory })
            model.search = "memory"
            model.pick(.item(item))
            #expect(model.tab == .ai && model.sheet == nil)
            #expect(model.section == .agentMemory && model.spot == item && model.search == "memory")
        }

        /// A page this build does not show, asked for by name: the window
        /// opens on one it does.
        @Test func aGonePageFallsBack() {
            #expect(!SettingsPage.assistants.available)
            let model = SettingsModel()
            model.start(at: .assistants)
            #expect(SettingsTab.shown.contains(model.tab))
            #expect(model.page.available)
        }

        // MARK: The list and its search

        @Test func emptySearchListsTabs() {
            #expect(SettingsResult.search("").rows == SettingsTab.shown.map(SettingsResult.tab))
            #expect(SettingsModel().sidebarChosen == .tab(.general))
        }

        @Test func searchPlaceNamesTab() throws {
            let rows = SettingsResult.search("link previews").rows
            let first = try #require(rows.first { if case .item = $0 { return true } else { return false } })
            #expect(first.place == "AI ▸ While You Browse")
            #expect(SettingsResult.page(.general).place == nil)
            #expect(SettingsResult.page(.tabs).place == "Appearance ▸ Tabs")
            #expect(SettingsResult.tab(.browsing).place == nil)
        }

        /// A tab no page is named for is found by its own name.
        @Test func aTabIsFoundByItsName() {
            #expect(SettingsResult.search("browsing").rows.first == .tab(.browsing))
            #expect(!SettingsResult.search("appearance").rows.contains(.tab(.appearance)))
        }

        @Test func narrowMenuListsTabs() {
            #expect(LibrarySettings.menuTabs() == SettingsTab.shown)
        }

        @Test func theRowPickedInASearchStaysLit() throws {
            let model = SettingsModel()
            model.search = "memory"
            model.pick(.page(.agentMemory))
            #expect(model.sidebarChosen == .page(.agentMemory))
            model.go(.general)
            #expect(model.sidebarChosen == .tab(.general))
        }

        // MARK: A tab's page and its sheets

        /// General is its own rows, then Small Window under its name; Bring
        /// In and Backups are rows General already draws, so the tab adds none.
        @Test func tabDrawsEachSection() {
            let general = SettingsTab.general.blocks(SettingsTab.general.pages)
            #expect(general.map(\.section) == [.general, .smallWindow])
            #expect(general.map(\.titled) == [false, true])
            #expect(general.allSatisfy { $0.lists.isEmpty })

            let browsing = SettingsTab.browsing.blocks(SettingsTab.browsing.pages)
            #expect(browsing.map(\.section) == [nil, .search, .websites])
            #expect(browsing[0].lists == [.spaces, .profiles, .liveFolders, .boosts, .snippets], "what is yours comes first")
            #expect(browsing[1].titled, "Field is named on Browsing")
            #expect(Set(browsing.map(\.id)).count == browsing.count)
        }

        /// Every page of a tab is drawn once: as a section, as a row of the
        /// tab's own, or as a row on the page it is reached from.
        @Test func everyPageOfATabIsReachable() {
            for tab in SettingsTab.allCases {
                let blocks = tab.blocks(tab.pages)
                let drawn = blocks.compactMap(\.section) + blocks.flatMap(\.lists)
                for page in tab.pages where !drawn.contains(page) {
                    #expect(page.inSheet && page.rowOnParent, "\(page)")
                    #expect(page.parent.map { drawn.contains($0) } == true, "\(page) has a row on a section of \(tab)")
                }
                #expect(Set(drawn).count == drawn.count)
            }
        }

        @Test func aiArrivalKeepsReachableSections() {
            let all = SettingsTab.ai.pages
            let arriving = SettingsTab.aiPages(all, arriving: true, shows: false, testing: false)
            #expect(arriving == [.models, .whileYouBrowse, .agentMemory])
            // AI's own rows are gone, and Memory's row with them: the tab draws it.
            let blocks = SettingsTab.ai.blocks(arriving)
            #expect(blocks.map(\.section) == [.models, .whileYouBrowse, nil])
            #expect(blocks.last?.lists == [.agentMemory])
            #expect(SettingsTab.aiPages(all, arriving: true, shows: true, testing: false).first == .ai)
            #expect(SettingsTab.aiPages(all, arriving: true, shows: false, testing: true).contains(.siteButtons))
            #expect(SettingsTab.aiPages(all, arriving: false, shows: true, testing: false) == all)
        }

        @Test func sheetDrawsItsPage() throws {
            try withBrowsers { browsers in
                let browser = browsers[0]
                browser.openSettings(.agentMemory)
                let model = try #require(SettingsWindow.shared.model)
                #expect(model.tab == .ai && model.sheet == .agentMemory)
                #expect(model.front == .agentMemory && model.page == .ai)
                // Escape puts the sheet away before the Library.
                #expect(SettingsWindow.shared.escape())
                #expect(model.sheet == nil && SettingsWindow.shared.shown)
                #expect(!SettingsWindow.shared.escape())
            }
        }


        // MARK: Links and the bench

        @Test func settingsURLOpensSheetPage() throws {
            let url = try #require(URL(string: "opal://settings/agentSkills"))
            #expect(ChromePages.place(of: url) == .settings(.agentSkills))
            #expect(ChromePages.place(of: try #require(URL(string: "opal://settings/browsing"))) == .settings(SettingsTab.browsing.first))
            #expect(ChromePages.place(of: try #require(URL(string: "opal://settings/nowhere"))) == .settings(.general))
            // Chrome's names keep their places.
            #expect(ChromePages.place(of: try #require(URL(string: "chrome://settings/fonts"))) == .settings(.websites))
            try withBrowsers { browsers in
                browsers[0].openSettings(.agentSkills)
                let model = try #require(SettingsWindow.shared.model)
                #expect(model.tab == .ai && model.sheet == .agentSkills)
                let where_ = SettingsWindow.shared.benchWhere
                #expect(where_["page"] as? String == "agentSkills")
                #expect(where_["tab"] as? String == "ai")
                #expect(where_["sheet"] as? String == "agentSkills")
                #expect(where_["section"] as? String == SettingsTab.ai.first.rawValue)
                model.closeSheet()
                #expect(SettingsWindow.shared.benchWhere["sheet"] as? String == "")
                #expect(SettingsWindow.shared.front == model.page)
            }
        }

        // MARK: Pictures

        @Test func everyPictureIsARow() {
            let ids = Set(SettingsItem.all.map(\.id))
            for picture in SettingsPicture.allCases {
                #expect(ids.contains(picture.rawValue), "\(picture.rawValue)")
                #expect(!picture.marks.isEmpty)
            }
        }

        @Test func twentyPictures() {
            #expect(SettingsPicture.allCases.count == 20)
            #expect(SettingsPicture(list: .boosts) == .boosts && SettingsPicture(list: .liveFolders) == .liveFolders)
            #expect(SettingsPicture(list: .spaces) == nil)
            // Each fills its whole frame first, so no row shows through.
            for picture in SettingsPicture.allCases {
                guard case .rect(let rect, _) = picture.marks[0].shape else { Issue.record("\(picture)"); continue }
                #expect(rect.size == SettingsPicture.size)
            }
        }

        // MARK: Review fixes

        /// Back, from an item open in a sheet, is back to its list: after
        /// Remove… on an extension's page, Cancel on Add's review, ⌘[.
        @Test func backInsideASheetStepsBackInIt() {
            let model = SettingsModel()
            model.go(.extensions)
            model.openSheet(.extensions, item: "an-extension")
            #expect(model.canSheetBack && model.canGoBack, "Back is lit though Extensions is the first tab seen")
            model.travel(-1)
            #expect(model.sheet == .extensions && model.opened == nil)
            #expect(model.tab == .extensions)
            // On the list, Back is between tabs again.
            model.travel(-1)
            #expect(model.tab == .general && model.sheet == nil)
        }

        /// With no plan the way in leads the AI tab and its open sections
        /// follow; it is the whole tab only while Connect is in flight.
        @Test func aiIntroLeadsAndTheSectionsFollow() {
            let shown: [SettingsPage] = [.ai, .models, .whileYouBrowse, .agentMemory]
            #expect(SettingsTab.aiWay(page: .agents, arriving: true, connecting: false, aiShows: true, shown: shown) == .leads)
            #expect(SettingsTab.aiWay(page: .ai, arriving: true, connecting: false, aiShows: true, shown: shown) == .none)
            #expect(SettingsTab.aiWay(page: .ai, arriving: true, connecting: false, aiShows: false, shown: shown) == .leads)
            #expect(SettingsTab.aiWay(page: .models, arriving: true, connecting: true, aiShows: true, shown: shown) == .whole)
            #expect(SettingsTab.aiWay(page: .agents, arriving: false, connecting: false, aiShows: true, shown: SettingsTab.ai.pages) == .none)
        }

        /// The key form is Models' own: leaving the AI tab puts it away.
        @Test func leavingAIPutsTheKeyFormAway() {
            let keys = APIKeys.shared
            let was = keys.page
            defer { keys.page = was }
            let model = SettingsModel()
            model.go(.models)
            keys.open(.openrouter)
            model.go(.whileYouBrowse)
            #expect(keys.page != nil, "still on AI")
            model.go(.general)
            #expect(keys.page == nil)
            model.go(.models)
            keys.open(.openrouter)
            model.travel(-1)
            #expect(keys.page == nil)
        }

        /// A row inside a list not yet open lights the row that opens it.
        @Test func aRowInAClosedListShowsAsItsWayIn() throws {
            try withBrowsers { browsers in
                let prefs = browsers[0].prefs
                let model = SettingsModel()
                let skill = try #require(SettingsItem.all.first { $0.id == "skills-new" })
                model.search = "new skill"
                model.pick(.item(skill))
                #expect(model.sheet == nil)
                #expect(model.shownSpot(prefs) == "agents-skills", "Skills' own row on AI")
                let site = try #require(SettingsItem.all.first { $0.id == "site-search" })
                model.pick(.item(site))
                #expect(model.shownSpot(prefs) == SettingsPage.searchSites.sectionAnchor)
                model.take(.item(site))
                #expect(model.sheet == .searchSites)
                #expect(model.shownSpot(prefs) == site.anchor(prefs))
            }
        }

        @Test func everyWayInRowIsDrawn() {
            for page in SettingsPage.allCases where page.inSheet && page.rowOnParent {
                guard let anchor = page.rowAnchor else { continue }
                #expect(SettingsItem.all.contains { $0.id == anchor } || anchor.hasPrefix("ai-"), "\(page)")
            }
            #expect(SettingsPage.agentRoutines.rowAnchor == "agents-routines")
            #expect(SettingsPage.spaces.rowAnchor == nil)
            #expect(SettingsPage.reading.openAnchor == "reading-mode")
            #expect(SettingsPage.fieldShows.openAnchor == SettingsPage.fieldShows.sectionAnchor)
            #expect(SettingsPage.spaces.openAnchor == SettingsPage.spaces.sectionAnchor)
        }

        // MARK: The shorter Browsing tab

        /// Browsing opens at its top, where the lists are, though its first
        /// section is the Field; Settings › Field comes to the Field.
        @Test func aTabOpensAtItsTop() {
            let model = SettingsModel()
            model.take(.tab(.browsing))
            #expect(model.tab == .browsing && model.sheet == nil)
            #expect(model.section == SettingsTab.browsing.top)
            #expect(SettingsTab.browsing.top == .spaces && SettingsTab.browsing.first == .search)
            model.go(.search)
            #expect(model.section == .search)
            model.start(at: .search)
            #expect(model.section == .search, "a link to the Field is not left at the top")
            model.start(at: .general)
            #expect(model.section == nil)
        }

        /// A click on a tab in the list is the tab at its top too, and again
        /// on the tab it is on: the list picks the row, then presses it.
        @Test func aClickedTabOpensAtItsTop() {
            let model = SettingsModel()
            model.pick(.tab(.browsing))
            model.press(.tab(.browsing))
            #expect(model.tab == .browsing && model.section == .spaces)
            model.go(.websites)
            model.pick(.tab(.browsing))
            model.press(.tab(.browsing))
            #expect(model.section == .spaces)
            model.pick(.tab(.extensions))
            model.press(.tab(.extensions))
            #expect(model.section == .extensions && model.sheet == nil, "Extensions' list row, not Developers")
            // A page in a search, pressed, is its section as before.
            model.search = "dark"
            model.press(.page(.websites))
            #expect(model.section == .websites)
        }

        /// Reading Mode and the Field's lists are sheets now: their links
        /// and the rows in them still land, through the row that opens them.
        @Test func theFieldsListsAndReadingModeOpenInSheets() throws {
            try withBrowsers { browsers in
                let prefs = browsers[0].prefs
                let model = SettingsModel()
                model.go(.reading)
                #expect(model.tab == .browsing && model.sheet == .reading && !model.page.inSheet)
                model.go(.fieldShows)
                #expect(model.sheet == .fieldShows)
                model.closeSheet()
                let font = try #require(SettingsItem.all.first { $0.id == "reader-font" })
                model.pick(.item(font))
                #expect(model.sheet == nil && model.shownSpot(prefs) == "reading-mode")
                model.take(.item(font))
                #expect(model.sheet == .reading && model.shownSpot(prefs) == font.anchor(prefs))
            }
        }

        /// What the row says is switched off inside, and nothing while all is on.
        @Test func theFieldsRowCountsWhatIsOff() {
            #expect(SettingsSheetRow.offWords(0) == nil)
            #expect(SettingsSheetRow.offWords(1) == "1 off")
            #expect(SettingsSheetRow.offWords(3) == "3 off")
            let under = FieldUnder.shared
            let (tabs, ask) = (under.tabs, !under.off.contains(FieldUnder.ask))
            defer { under.tabs = tabs; under.set(FieldUnder.ask, on: ask) }
            withBrowsers { browsers in
                under.tabs = true; under.set(FieldUnder.ask, on: true)
                let before = SettingsSheetRow.fieldOff(browsers[0].prefs)
                under.tabs = false; under.set(FieldUnder.ask, on: false)
                #expect(SettingsSheetRow.fieldOff(browsers[0].prefs) == before + 2)
                // The Keys too: Guess from Your Words and Tab Asks.
                let (first, asks) = (under.firstRow, under.tabAsks)
                defer { under.firstRow = first; under.tabAsks = asks }
                under.firstRow = false; under.tabAsks = true
                let keysOn = SettingsSheetRow.fieldOff(browsers[0].prefs)
                under.firstRow = true; under.tabAsks = false
                #expect(SettingsSheetRow.fieldOff(browsers[0].prefs) == keysOn + 2)
            }
        }

        @Test func everyListSaysHowManyItHolds() {
            withBrowsers { browsers in
                let browser = browsers[0]
                let profiles = browser.profiles.count
                #expect(SettingsSheetRow.summary(.profiles, browser: browser) == (profiles == 0 ? nil : profiles == 1 ? "1 profile" : "\(profiles) profiles"))
                let snippets = MailSnippets.shared.all.count
                #expect(SettingsSheetRow.summary(.snippets, browser: browser) == (snippets == 0 ? nil : snippets == 1 ? "1 snippet" : "\(snippets) snippets"))
                #expect(SettingsSheetRow.summary(.reading, browser: browser) == ReaderStyle.shared.prefs.spec.name)
                #expect(SettingsSheetRow.summary(.credits, browser: browser) == nil, "nothing to count")
                let remember = browser.prefs.agentsRemember
                defer { browser.prefs.agentsRemember = remember }
                browser.prefs.agentsRemember = false
                #expect(SettingsSheetRow.summary(.agentMemory, browser: browser) == "Off")
            }
        }

        /// A place too long for the list is the page's name, never cut short.
        @Test func aSearchPlaceThatDoesNotFitIsItsPage() {
            let page = SettingsResult.page(.whileYouBrowse)
            #expect(page.place(fitting: 400) == "AI ▸ While You Browse")
            #expect(page.place(fitting: 120) == "While You Browse")
            #expect(SettingsResult.page(.general).place(fitting: 20) == "General")
        }

        /// ⌃Tab is one key, not ⌃T and "ab".
        @Test func aNamedKeyIsDrawnWhole() {
            #expect(SettingsText.keys(in: "⌃Tab shows your recent tabs") == ["⌃Tab"])
            #expect(SettingsText.keys(in: "in ⌘T and Actions") == ["⌘T"])
            #expect(SettingsText.keys(in: "⌘Table") == ["⌘T"])
            #expect(SettingsText.keys(in: "⌥Space or ⌥⌘-click") == ["⌥Space", "⌥⌘"])
        }
    }
}
