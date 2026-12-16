import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Opal

// The Library's button at the column's foot, alone there (LibraryDoor.swift):
// the downloads button that stood beside it and its cards are retired, the
// Library's Downloads has their place. What is checked: the foot mounts no
// downloads button and files in the air land on the Library's; a click opens
// the Library at Downloads while a download is coming, has just come in or
// failed unseen, and where it was last left otherwise; what waited by the
// button is seen once Downloads is looked at; the chip and the strip's
// button lead to the same place, with no list of their own.
//
// Pretended downloads only (Hoard.pretend): nothing is fetched, nothing is
// written outside the test's own store.
@Suite(.serialized)
@MainActor
struct LibraryDoorTests {
    /// A window's browser with nothing downloading, the Library last left
    /// at History, and the one setting the Library keeps put back after.
    private func world(_ body: (Browser) async throws -> Void) async throws {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: LibraryState.key)
        let id = UUID()
        let browser = Browser(windowID: id, purpose: .normal)
        defer {
            browser.hoard.openAt = nil
            browser.hoard.listWindow?.close()
            browser.hoard.stackWindow?.close()
            browser.hoard.forgetPretended()
            browser.hoard.seen()
            browser.closeLibrary()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            if let saved { Store.settings.set(saved, forKey: LibraryState.key) }
            else { Store.settings.removeObject(forKey: LibraryState.key) }
        }
        browser.openLibrary(at: .history)
        browser.closeLibrary()
        try #require(browser.library.last == .history)
        try await body(browser)
    }

    @Test func withNothingDownloadingTheDoorOpensWhereTheLibraryWasLeft() async throws {
        try await world { browser in
            #expect(!browser.hoard.fresh)
            browser.pressLibraryDoor()
            #expect(browser.library.section == .history)
            browser.pressLibraryDoor()
            #expect(browser.library.section == nil, "a second click puts it away")
        }
    }

    @Test func aDownloadUnderWayOpensTheDoorAtDownloads() async throws {
        try await world { browser in
            browser.hoard.pretend(name: "door-under-way.zip", from: "files.test", got: 1, total: 4)
            #expect(browser.hoard.fresh)
            browser.pressLibraryDoor()
            #expect(browser.library.section == .downloads)
            #expect(browser.libraryDownloadRows.fetches.map(\.name) == ["door-under-way.zip"])
            browser.closeLibrary()
            // Over, and looked at: back to where the Library was left.
            browser.hoard.forgetPretended()
            #expect(!browser.hoard.fresh)
            browser.openLibrary(at: .history)
            browser.closeLibrary()
            browser.pressLibraryDoor()
            #expect(browser.library.section == .history)
        }
    }

    @Test func aDownloadJustInOpensTheDoorAtDownloadsUntilItIsLookedAt() async throws {
        try await world { browser in
            let hoard = browser.hoard
            hoard.pretend(name: "door-just-in.zip", from: "files.test", got: 4, total: 4)
            hoard.pretendLanded("door-just-in.zip")
            // The ring full, then the file by the button (Hoard.full).
            try await Task.sleep(for: .milliseconds(500))
            try #require(hoard.landed)
            #expect(hoard.going.isEmpty)
            #expect(hoard.fresh)
            browser.pressLibraryDoor()
            #expect(browser.library.section == .downloads)
            #expect(!hoard.landed, "seen: nothing waits by the button")
            #expect(!hoard.fresh)
            // Looked at once, the door is the Library's own again: it opens
            // where the Library is left.
            browser.openLibrary(at: .history)
            browser.closeLibrary()
            browser.pressLibraryDoor()
            #expect(browser.library.section == .history)
        }
    }

    @Test func aFailureNobodyHasSeenOpensTheDoorAtDownloadsWithItsWayOn() async throws {
        try await world { browser in
            let hoard = browser.hoard
            hoard.pretend(name: "door-failed.zip", from: "files.test", got: 1, total: 4)
            hoard.pretendFailed()
            try #require(hoard.unseen)
            #expect(hoard.fresh)
            browser.pressLibraryDoor()
            #expect(browser.library.section == .downloads)
            #expect(!hoard.unseen)
            #expect(browser.libraryDownloadRows.fetches.first?.failed == true, "listed there, with Try Again and Remove")
        }
    }

    @Test func theChipAndTheStripsButtonLeadToTheLibrarysDownloadsWithNoList() async throws {
        try await world { browser in
            let hoard = browser.hoard
            hoard.pretend(name: "door-chip.zip", from: "files.test", got: 1, total: 4)
            for place in [Hoard.Place.chip, .strip] {
                hoard.frames[place] = CGRect(x: 10, y: 600, width: 28, height: 28)
                hoard.press(place)
                #expect(browser.library.section == .downloads)
                #expect(hoard.openAt == nil)
                #expect(hoard.listWindow == nil)
                browser.closeLibrary()
            }
        }
    }

    @Test func whatTheCardsOfferedIsInTheLibrarysDownloads() async throws {
        try await world { browser in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-door-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("report.pdf")
            try Data(repeating: 7, count: 12).write(to: file)
            var keep = Keep(name: "report.pdf", from: "docs.test", path: file.path, date: Date())
            // Copy Path: the path as words on a clipboard of the test's own.
            let board = NSPasteboard(name: NSPasteboard.Name("library-door-" + UUID().uuidString))
            defer { board.releaseGlobally() }
            browser.copyDownloadPath(keep, to: board)
            #expect(board.string(forType: .string) == file.path)
            // Tidy Downloads' name of today: said under the file's own, and offered back.
            let plain = LibraryDownloads.detail(keep, there: true)
            #expect(!LibraryDownloads.renamed(keep))
            keep.was = "d41d8cd9.pdf"
            keep.renamed = Date()
            #expect(LibraryDownloads.renamed(keep))
            #expect(LibraryDownloads.detail(keep, there: true) == plain + ", renamed from d41d8cd9.pdf")
            #expect(LibraryDownloads.detail(keep, there: false) == plain + ", moved or deleted")
            keep.renamed = Date().addingTimeInterval(-3 * 86_400)
            #expect(!LibraryDownloads.renamed(keep), "an older name is the file's own by now")
            #expect(LibraryDownloads.detail(keep, there: true) == plain)
        }
    }

    @Test func theFootHasOneButtonAndFilesLandOnIt() async throws {
        let screen = try #require(TestScreen.screen)
        try await world { browser in
            let prefs = browser.prefs
            let hoard = browser.hoard
            let host = NSHostingView(rootView: SideFoot(browser: browser, prefs: prefs, hoard: hoard)
                .frame(width: 260, height: 40))
            let window = NSWindow(contentRect: CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 260, height: 40),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            #expect(hoard.buttonFrames.isEmpty, "no downloads button is mounted in the foot")
            let home = try #require(hoard.home, "the Library's button is where files land")
            #expect(home.width == Door.side)
            #expect(home.height == Door.side)
            // The latest downloads come up out of the same button under the
            // pointer (owner, 2026-12-10; in a whole window,
            // LibraryMotionTests.thePointerOnTheFootsButtonBringsTheLatestDownloadsUp).
            #expect(hoard.frames[.side] == home, "where the cards come up from")
        }
    }
}
