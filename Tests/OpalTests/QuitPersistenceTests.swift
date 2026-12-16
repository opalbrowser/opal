import AppKit
import Foundation
import SQLite3
import Testing
import WebKit
@testable import Opal

@Suite(.serialized) @MainActor
struct QuitPersistenceTests {
    @Test func quitWritesTheLastVisitTitleAndDeletionInEveryLoadedProfile() throws {
        let first = UUID(), second = UUID()
        let url = URL(string: "https://quit-fixture.test/last-page")!
        let removed = URL(string: "https://quit-fixture.test/removed")!
        for history in [History.shared, History.profile(first), History.profile(second)] {
            history.record(url, title: "Before")
            history.retitle(url, title: "Latest title")
            history.record(removed, title: "Removed")
            history.forget(History.key(for: removed))
        }

        Links().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))

        for name in ["history.json", "history-" + first.uuidString + ".json", "history-" + second.uuidString + ".json"] {
            let reopened = History(file: Store.file(name))
            #expect(reopened.title(of: url) == "Latest title", "Quit lost the latest visit in \(name)")
            #expect(!reopened.everything().contains { $0.url == removed })
        }
    }

    @Test func quitKeepsAVisitStillWaitingForThePageToSettle() async throws {
        let diary = Diary.shared
        let url = URL(string: "https://settling-quit-fixture.test/" + UUID().uuidString)!
        let tab = UUID()
        SettledVisits.shared.schedule(tab) {
            diary.visit(url, title: "Settling visit", tab: tab)
        }
        Links().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        let connection = try #require(SQLiteConnection(path: Store.file("diary.sqlite").path))
        var statement: OpaquePointer?
        #expect(sqlite3_prepare_v2(connection.handle, "SELECT count FROM pages WHERE url = ?", -1, &statement, nil) == SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, url.absoluteString, -1, SQLiteConnection.transient)
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 1)
        try await Task.sleep(for: .milliseconds(1600))
        diary.flushAtQuit()
        sqlite3_reset(statement)
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 1, "The old settling callback must not duplicate the visit")
    }

    @Test func aNewArrivalReplacesTheSameTabsPendingVisit() {
        let visits = SettledVisits(), tab = UUID()
        var seen: [String] = []
        visits.schedule(tab) { seen.append("redirect") }
        visits.schedule(tab) { seen.append("destination") }
        visits.flushAtQuit()
        #expect(seen == ["destination"])
    }

    @Test func quitAdmitsPendingNavigationThenCommitThenTheVisit() {
        let visits = SettledVisits(), tab = UUID()
        var seen: [String] = []
        visits.schedule(tab, stage: .navigation) {
            seen.append("navigation")
            visits.schedule(tab, stage: .commit) {
                seen.append("commit")
                visits.schedule(tab) { seen.append("visit") }
            }
        }
        visits.flushAtQuit()
        #expect(seen == ["navigation", "commit", "visit"])
        visits.flushAtQuit()
        #expect(seen == ["navigation", "commit", "visit"])
    }

    @Test func aProductionPageVisitReachesTheDiaryAtImmediateQuit() async throws {
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        let tab = Tab(later: .nonPersistent())
        let url = URL(string: "https://production-quit-fixture.test/" + UUID().uuidString)!
        tab.restore(url: url, title: "Production quit visit")
        browser.lay([tab])
        defer {
            tab.close()
            browser.letGo()
            if let id = browser.windowID {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            }
        }
        browser.remember(tab, at: url)
        Links().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        let connection = try #require(SQLiteConnection(path: Store.file("diary.sqlite").path))
        var statement: OpaquePointer?
        #expect(sqlite3_prepare_v2(connection.handle, "SELECT count FROM pages WHERE url = ?", -1, &statement, nil) == SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, url.absoluteString, -1, SQLiteConnection.transient)
        #expect(sqlite3_step(statement) == SQLITE_ROW, "The production Browser.remember callback must enter SQLite before quit returns")
        #expect(sqlite3_column_int(statement, 0) == 1)
        try await Task.sleep(for: .milliseconds(1600))
        Diary.shared.flushAtQuit()
        sqlite3_reset(statement)
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 1, "A delayed callback must not duplicate the quit-time visit")
    }

    @Test func quitWaitsForQueuedDiaryVisitsToReachTheDatabase() async throws {
        let diary = Diary.shared
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        diary.queue.async {
            entered.signal()
            release.wait()
        }
        await Task.detached { entered.wait() }.value
        let url = URL(string: "https://diary-quit-fixture.test/" + UUID().uuidString)!
        diary.visit(url, title: "Last-second visit", tab: UUID())
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { release.signal() }

        Links().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))

        let connection = try #require(SQLiteConnection(path: Store.file("diary.sqlite").path))
        var statement: OpaquePointer?
        let sql = "SELECT COUNT(*) FROM pages WHERE url = ? AND title = 'Last-second visit'"
        #expect(sqlite3_prepare_v2(connection.handle, sql, -1, &statement, nil) == SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, url.absoluteString, -1, SQLiteConnection.transient)
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 1, "Quit returned before the diary committed its visit")
        await withCheckedContinuation { done in diary.queue.async { done.resume() } }
    }
}
