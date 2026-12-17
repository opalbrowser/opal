import Foundation
import Testing
@testable import Opal

@MainActor
@Suite(.serialized)
struct TidyCoverageTests {
    private func fixture(_ body: (Browser, [Tab], [Tab]) throws -> Void) throws {
        try #require(Store.testing)
        let window = UUID(), browser = Browser(windowID: window)
        browser.takeOwnFolders()
        let tabs = (0..<9).map { index in
            let tab = Tab()
            tab.restore(url: URL(string: "https://tidy-coverage.test/\(index)")!, title: "Research \(index)")
            browser.prepare(tab)
            return tab
        }
        tabs[0].kept = true
        tabs[1].pin = "https://tidy-coverage.test"
        let existing = Nest(name: "Already filed")
        existing.ordinaryToday = true
        tabs[2].nest = existing
        browser.lay(tabs)
        defer {
            browser.folderBook.browser = nil
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            tabs.forEach { $0.close() }
            browser.lay([])
            Store.settings.removeObject(forKey: "window.\(window.uuidString).space")
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
        }
        browser.folderBook.refresh()
        try #require(tabs[2].nest === existing)
        try #require(existing.today && existing.staysAlone)
        let loose = Array(tabs.dropFirst(3))
        try #require(browser.tidyTabsLoose.map(\.id) == loose.map(\.id))
        try body(browser, tabs, loose)
    }

    @Test func familiesNoLongerHoldBackTheirFiledMembers() throws {
        try fixture { browser, tabs, loose in
            loose[1].from = loose[0].id
            loose[2].from = loose[0].id
            let existing = tabs[2].nest
            browser.applyTidy([.init(name: "Incomplete family", tabs: [0, 1]),
                               .init(name: "Research", tabs: [3, 4])], of: loose)
            let family = try #require(loose[0].nest)
            #expect(loose[1].nest === family)
            let group = try #require(loose[3].nest)
            #expect(loose[4].nest === group && group !== family)
            #expect(loose[2].nest == nil && loose[5].nest == nil)
            #expect(browser.tidyTabsLoose.count == 2)
            #expect(tabs[0].kept && tabs[0].nest == nil)
            #expect(tabs[1].pin == "https://tidy-coverage.test" && tabs[1].nest == nil)
            #expect(tabs[2].nest === existing)
            #expect(browser.tabs.count == 9)
            #expect(browser.toaster.words == "4 tabs in 2 groups. 2 left loose.")
            #expect(browser.toaster.undo != nil)
            let value = try #require(browser.tidyDiagnostics).snapshot
            #expect(value["status"] as? String == "completed")
            #expect(value["eligibleTabs"] as? Int == 6)
            #expect(value["proposedGroups"] as? Int == 2)
            #expect(value["proposedTabs"] as? Int == 4)
            #expect(value["appliedGroups"] as? Int == 2)
            #expect(value["appliedTabs"] as? Int == 4)
            #expect(value["joinedFolders"] as? Int == 0)
            #expect(value["modelUnassignedTabs"] as? Int == 2)
            #expect(value["notAppliedTabs"] as? Int == 0)
        }
    }

    @Test func aLooseTabJoinsAFolderOfTodaysAfterItsLastTabAndUndoTakesItOut() throws {
        try fixture { browser, tabs, loose in
            let existing = try #require(tabs[2].nest)
            #expect(browser.tidyTabFolders.count == 1 && browser.tidyTabFolders[0] === existing)
            let hints = browser.tidyFolderHints(browser.tidyTabFolders)
            #expect(hints == [TidyTabs.Folder(name: "Already filed", examples: [TidyTabs.line(tabs[2])], count: 1)])
            // A row as the browser keeps one, pins first, for Undo to put back.
            browser.lay(browser.tabs.filter { $0.pin != nil } + browser.tabs.filter { $0.pin == nil })
            let before = RowShape(browser)
            browser.applyTidy([.init(name: " already FILED. ", tabs: [5]),
                               .init(name: "Research", tabs: [1, 2]),
                               .init(name: "Already filed", tabs: [0])], of: loose, into: [existing])
            #expect(loose[5].nest === existing && loose[0].nest === existing)
            #expect(!loose[5].kept && !loose[0].kept)
            let row = browser.tabs.map(\.id)
            let anchor = try #require(row.firstIndex(of: tabs[2].id))
            #expect(Array(row[(anchor + 1)...(anchor + 2)]) == [loose[0].id, loose[5].id])
            let research = try #require(loose[1].nest)
            #expect(loose[2].nest === research && research !== existing && research.fleeting)
            #expect(browser.toaster.words == "4 tabs in 2 groups. 2 left loose.")
            let value = try #require(browser.tidyDiagnostics).snapshot
            #expect(value["targetFolders"] as? Int == 1)
            #expect(value["joinedFolders"] as? Int == 1)
            #expect(value["joinedTabs"] as? Int == 2)
            #expect(value["appliedGroups"] as? Int == 2)
            browser.toaster.undone()
            let back = RowShape(browser)
            #expect(before.same(as: back))
            #expect(loose.allSatisfy { $0.nest == nil })
            #expect(tabs[2].nest === existing)
        }
    }

    /// A folder's examples follow the loose tabs' rule: a private tab
    /// beside an ordinary one is neither told of nor counted.
    @Test func aFoldersExamplesLeaveOutWhatALooseTabWouldBe() throws {
        try fixture { browser, tabs, loose in
            let existing = try #require(tabs[2].nest)
            let hidden = Tab(shy: true)
            hidden.restore(url: URL(string: "https://tidy-coverage.test/private")!, title: "Private")
            browser.prepare(hidden)
            defer { hidden.close() }
            hidden.nest = existing
            loose[0].nest = existing
            browser.lay([tabs[0], tabs[1], hidden, tabs[2], loose[0]] + loose.dropFirst())
            let hints = browser.tidyFolderHints([existing])
            #expect(hints == [TidyTabs.Folder(name: "Already filed",
                                              examples: [TidyTabs.line(tabs[2]), TidyTabs.line(loose[0])], count: 2)])
        }
    }

    @Test func keptSearchExtensionAndMeetingFoldersTakeNoTabs() throws {
        try fixture { browser, tabs, loose in
            let existing = try #require(tabs[2].nest)
            let kept = Nest(name: "Kept folder")
            tabs[0].nest = kept
            let search = Nest(name: "Search folder", open: true, search: "rust")
            let extensionGroup = Nest(name: "Extension group")
            extensionGroup.ordinaryToday = true
            extensionGroup.byExtension = true
            let meeting = Nest(name: "Meeting folder")
            meeting.ordinaryToday = true
            meeting.meeting = "event"
            loose[0].nest = search
            loose[1].nest = extensionGroup
            loose[2].nest = meeting
            #expect(browser.tidyTabFolders.count == 1 && browser.tidyTabFolders[0] === existing)
            let free = browser.tidyTabsLoose
            #expect(free.map(\.id) == loose.dropFirst(3).map(\.id))
            let before = RowShape(browser)
            browser.applyTidy([.init(name: "Kept folder", tabs: [0]), .init(name: "Search folder", tabs: [1]),
                               .init(name: "Extension group", tabs: [2])], of: free,
                              into: [kept, search, extensionGroup, meeting])
            #expect(before.same(as: RowShape(browser)))
            #expect(free.allSatisfy { $0.nest == nil })
            #expect(browser.toaster.words == "No tabs moved. 3 tabs left loose.")
        }
    }

    @Test func aFolderThatLeftTodayIsNotJoined() throws {
        try fixture { browser, tabs, loose in
            let existing = try #require(tabs[2].nest)
            let snapshot = TidyRequest(browser)
            existing.name = "Renamed"
            #expect(!snapshot.matches(browser))
            existing.name = "Already filed"
            #expect(snapshot.matches(browser))
            tabs[2].nest = nil
            browser.applyTidy([.init(name: "Already filed", tabs: [0])], of: loose, into: [existing])
            #expect(loose[0].nest == nil)
            #expect(browser.toaster.words == "No tabs moved. 7 tabs left loose.")
        }
    }

    @Test func anEmptyPlanLeavesEveryExistingRowUntouchedAndReportsNoMove() throws {
        try fixture { browser, _, loose in
            let before = RowShape(browser)
            browser.applyTidy([], of: loose)
            #expect(before.same(as: RowShape(browser)))
            #expect(browser.tidyTabsLoose.count == 6)
            #expect(browser.toaster.words == "No tabs moved. 6 tabs left loose.")
            #expect(browser.toaster.undo == nil)
            #expect(!browser.canUndoWindow)
            let value = try #require(browser.tidyDiagnostics).snapshot
            #expect(value["status"] as? String == "no-applicable-groups")
            #expect(value["eligibleTabs"] as? Int == 6)
            #expect(value["proposedGroups"] as? Int == 0)
            #expect(value["proposedTabs"] as? Int == 0)
            #expect(value["appliedGroups"] as? Int == 0)
            #expect(value["appliedTabs"] as? Int == 0)
            #expect(value["modelUnassignedTabs"] as? Int == 6)
            #expect(value["notAppliedTabs"] as? Int == 0)
        }
    }
}
