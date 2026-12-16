import Foundation
import Testing
@testable import Opal

@MainActor
@Suite(.serialized, .alone(.tidy))
struct TidyWorkflowTests {
    private func fixture(_ count: Int, _ body: (Browser, [Tab]) async throws -> Void) async throws {
        let browser = Browser(windowID: UUID())
        let previous = TidyTabs.benchAnswer
        let enabled = browser.prefs.tidyTabs
        browser.prefs.tidyTabs = true
        let tabs = (0..<count).map { index in
            let tab = Tab()
            tab.restore(url: URL(string: "https://research.test/topic/\(index)")!, title: "Research \(index)")
            browser.prepare(tab)
            return tab
        }
        browser.lay(tabs)
        defer {
            TidyTabs.benchAnswer = previous
            browser.prefs.tidyTabs = enabled
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            tabs.forEach { $0.close() }
            browser.lay([])
            try? FileManager.default.removeItem(at: Store.file("session-window-\(browser.windowID!.uuidString).json"))
        }
        try await body(browser, tabs)
    }

    /// The request's own task run to its end, its answer laid out or
    /// refused: on a busy Mac that can take longer than any fixed wait.
    private func settled(_ browser: Browser) async throws {
        await browser.tidyTabsTask?.value
        #expect(!browser.tabsTidying)
    }

    @Test func lateTabsAreOrganizedAndNoticeUndoRestoresTheRow() async throws {
        try await fixture(125) { browser, tabs in
            TidyTabs.benchAnswer = #"{"groups":[{"name":"Research","tabs":[0,61,124]}]}"#
            let before = RowShape(browser)
            browser.tidyTabs()
            try await settled(browser)
            #expect(tabs[0].nest === tabs[61].nest)
            #expect(tabs[0].nest === tabs[124].nest)
            #expect(tabs[0].nest != nil)
            #expect(browser.toaster.undo != nil)
            browser.toaster.undone()
            #expect(before.same(as: RowShape(browser)))
            #expect(!browser.canUndoWindow)
        }
    }

    @Test func navigationDuringTheRequestRejectsTheWholeAnswer() async throws {
        try await fixture(6) { browser, tabs in
            TidyTabs.benchAnswer = #"{"groups":[{"name":"Research","tabs":[0,1,2,3]}]}"#
            browser.tidyTabs()
            tabs[1].restore(url: URL(string: "https://different.test/new")!, title: "Different task")
            try await settled(browser)
            #expect(tabs.allSatisfy { $0.nest == nil })
            #expect(browser.toaster.words == "Tabs changed. Run Tidy again.")
            #expect(!browser.canUndoWindow)
        }
    }

    @Test func backgroundChangesToExcludedTabsDoNotCancelTidy() async throws {
        try await fixture(9) { browser, tabs in
            browser.takeOwnFolders()
            defer { browser.folderBook.browser = nil }
            tabs[0].kept = true
            tabs[1].pin = "https://research.test"
            let existing = Nest(name: "Already organized")
            existing.ordinaryToday = true
            tabs[2].nest = existing
            browser.folderBook.refresh()
            try #require(tabs[2].nest === existing)
            try #require(existing.today && existing.staysAlone)
            let eligible = Array(tabs.dropFirst(3))
            try #require(browser.tidyTabsLoose.map(\.id) == eligible.map(\.id))
            TidyTabs.benchAnswer = #"{"groups":[{"name":"Research","tabs":[0,1,2]}]}"#
            browser.tidyTabs()
            try await Task.sleep(for: .milliseconds(20))
            try #require(browser.tabsTidying)
            for tab in tabs.prefix(3) {
                let started = tab.loadStarted
                tab.restore(url: URL(string: "https://background.test/updated")!, title: "Updated background page")
                tab.navigationStarted(nil)
                #expect(tab.loadStarted != started)
            }
            #expect(browser.tidyTabsLoose.map(\.id) == eligible.map(\.id))
            try await settled(browser)
            let organized = try #require(eligible[0].nest)
            #expect(eligible[1].nest === organized)
            #expect(eligible[2].nest === organized)
            #expect(eligible.dropFirst(3).allSatisfy { $0.nest == nil })
            #expect(tabs[0].kept && tabs[0].nest == nil)
            #expect(tabs[1].pin == "https://research.test" && tabs[1].nest == nil)
            #expect(tabs[2].nest === existing)
            #expect(browser.toaster.undo != nil)
        }
    }

    @Test(arguments: ["folder", "pin", "unpin"])
    func arrangementChangesDuringTheRequestRejectTheWholeAnswer(_ change: String) async throws {
        try await fixture(7) { browser, tabs in
            browser.takeOwnFolders()
            defer { browser.folderBook.browser = nil }
            if change == "unpin" { tabs[6].pin = "https://research.test" }
            browser.folderBook.refresh()
            TidyTabs.benchAnswer = #"{"groups":[{"name":"Research","tabs":[0,1,2]}]}"#
            browser.tidyTabs()
            try await Task.sleep(for: .milliseconds(20))
            try #require(browser.tabsTidying)
            switch change {
            case "folder":
                let folder = Nest(name: "Filed during Tidy")
                folder.ordinaryToday = true
                tabs[6].nest = folder
            case "pin": tabs[6].pin = "https://research.test"
            default: tabs[6].pin = nil
            }
            try await settled(browser)
            #expect(tabs.prefix(6).allSatisfy { $0.nest == nil })
            #expect(browser.toaster.words == "Tabs changed. Run Tidy again.")
            #expect(!browser.canUndoWindow)
        }
    }

    @Test func snapshotsRejectReorderingAndRelationshipChanges() async throws {
        try await fixture(6) { browser, tabs in
            let snapshot = TidyRequest(browser)
            #expect(snapshot.matches(browser))
            tabs[1].linkedFrom = tabs[0].id
            #expect(!snapshot.matches(browser))
            tabs[1].linkedFrom = nil
            let ordered = TidyRequest(browser)
            browser.lay(Array(tabs.reversed()))
            #expect(!ordered.matches(browser))
        }
    }

    @Test func keptPinnedAndAlreadyFolderedTabsStayOutsideTidy() async throws {
        try await fixture(8) { browser, tabs in
            tabs[0].kept = true
            tabs[1].pin = "https://research.test"
            tabs[2].nest = Nest(name: "Already organized")
            #expect(browser.tidyTabsLoose.map(\.id) == Array(tabs.dropFirst(3)).map(\.id))
        }
    }
    @Test func newerEditsGetTheFirstUndoWithoutBeingOverwrittenByTheTidyNotice() async throws {
        try await fixture(6) { browser, tabs in
            browser.applyTidy([TidyTabs.Group(name: "Research", tabs: [0, 1, 2])], of: tabs)
            let organized = tabs[0].nest
            let oldName = tabs[0].name
            tabs[0].name = "My later edit"
            browser.did { tabs[0].name = oldName }
            #expect(browser.undoWindow())
            #expect(tabs[0].name == oldName)
            #expect(tabs[0].nest === organized)
            #expect(browser.undoWindow())
            #expect(tabs.allSatisfy { $0.nest == nil })
        }
    }

    @Test func windowTeardownCancelsAnOutstandingRequest() async throws {
        try await fixture(6) { browser, tabs in
            TidyTabs.benchAnswer = #"{"groups":[{"name":"Research","tabs":[0,1,2]}]}"#
            browser.tidyTabs()
            let request = try #require(browser.tidyTabsTask)
            browser.letGo()
            // The cancelled request run to its end: nothing of it can come later.
            await request.value
            #expect(!browser.tabsTidying)
            #expect(browser.tidyTabsRequest == nil)
            #expect(tabs.allSatisfy { $0.nest == nil })
            #expect(!browser.canUndoWindow)
        }
    }

    @Test func dismissingAnUndoNoticeReleasesItsValidationSnapshot() {
        final class Marker { var valid = true }
        let toaster = Toaster()
        var marker: Marker? = Marker()
        weak var weakMarker = marker
        toaster.pop("Organized tabs", undo: {}, undoValid: { [held = marker!] in
            held.valid
        })
        marker = nil
        #expect(weakMarker != nil)
        toaster.dismiss()
        #expect(weakMarker == nil)
    }

}
