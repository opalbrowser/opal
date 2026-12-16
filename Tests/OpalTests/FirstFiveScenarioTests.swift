import AppKit
import Testing
import WebKit
@testable import Opal

/// Qualification of the two reporter scenarios through their actual model
/// and download owner. Passing these controls is not reporter acceptance.
@MainActor @Suite(.serialized, .alone(.tidy))
struct FirstFiveScenarioTests {
    @Test func tidyFoldersRemainAfterTheReportedTenSecondDelay() async throws {
        try #require(Store.testing)
        let browser = Browser(windowID: UUID())
        // Folders of its own, as any window's but the first, unless it is
        // the first: taking the first window's (Folders.shared) for these
        // eleven seconds took them from another suite's window that had
        // them, and FolderOpenTabsTests' window found none of its rows.
        browser.takeOwnFolders()
        let oldAnswer = TidyTabs.benchAnswer
        let previous = Store.settings.object(forKey: "tidy.tabs")
        browser.prefs.tidyTabs = true
        TidyTabs.benchAnswer = #"{"groups":[{"name":"Trading Platform","tabs":[0,1]},{"name":"Workout Settings","tabs":[2,3]},{"name":"Web Browsers","tabs":[4,5]}]}"#
        defer {
            TidyTabs.benchAnswer = oldAnswer
            Store.settings.set(previous, forKey: "tidy.tabs")
            browser.letGo()
            if let id = browser.windowID {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id).json"))
                Store.settings.removeObject(forKey: "window.\(id).space")
            }
        }
        let tabs = (0..<6).map { index in
            let tab = Tab()
            tab.restore(url: URL(string: "https://tidy-fixture.invalid/\(index)")!, title: "Page \(index)")
            browser.prepare(tab)
            return tab
        }
        browser.lay(tabs)
        try #require(browser.canTidyTabs)
        browser.tidyTabs()
        // The request's own task run to its end, not a guess at how long it takes.
        await browser.tidyTabsTask?.value
        try #require(!browser.tabsTidying)
        try #require(tabs.allSatisfy { $0.nest?.today == true })
        let folderIDs = tabs.map { $0.nest?.id }
        for _ in 0..<11 {
            try await Task.sleep(for: .seconds(1))
            browser.folderBook.refresh()
            #expect(browser.tabs.map(\.id) == tabs.map(\.id))
            #expect(tabs.map { $0.nest?.id } == folderIDs)
        }
        browser.flushSession()
        let saved = Session.read(space: browser.spaceID, window: browser.windowID)
        #expect(saved.tabs.count == 6)
        #expect(saved.tabs.allSatisfy { $0.folderToday == true && $0.folder != nil })
        #expect(Set(saved.tabs.compactMap(\.folder)).count == 3)
    }

    @Test func browserDownloadActuallySavesAndLeavesInProgress() async throws {
        try #require(Store.testing)
        let server = try DownloadPartTests.SlowServer(), browser = Browser(windowID: UUID())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("download-owner-\(UUID())")
        let keys = ["downloads", "downloads.ask", "tidy.downloads"]
        let old = keys.map { Store.settings.object(forKey: $0) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        browser.prefs.downloads = folder
        browser.prefs.asksWhereToSave = false
        browser.prefs.tidyDownloads = false
        let web = PageView(frame: .zero, configuration: WKWebViewConfiguration())
        defer {
            server.stop(); web.stopLoading(); browser.letGo()
            for (key, value) in zip(keys, old) { Store.settings.set(value, forKey: key) }
            try? FileManager.default.removeItem(at: folder)
        }
        // Handed over in WebKit's own callback, as Opal hands over its own
        // (ImageMenu, Userscripts): its delegate is set before the response
        // can come. Awaited first, a network process warm from the suites
        // before answered sooner, found no delegate to ask where the file
        // goes, and cancelled it (-999), in 0.05 s, with nothing written.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            web.startDownload(using: URLRequest(url: server.url("/slow"))) { download in
                MainActor.assumeIsolated { browser.keep(download) }
                done.resume()
            }
        }
        let deadline = Date().addingTimeInterval(45)
        while !browser.downloading.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
        #expect(browser.downloading.isEmpty, "The real Browser download owner must receive terminal lifecycle")
        #expect(browser.hoard.going.isEmpty, "Files must not stay In Progress after completion")
        let file = folder.appendingPathComponent("part.bin")
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: file).count == DownloadPartTests.SlowServer.total)
        #expect(browser.loot.kept.contains { $0.path == file.path })
    }
}
