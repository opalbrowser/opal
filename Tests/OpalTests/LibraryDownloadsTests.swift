import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Opal

// The window's side of the Library's Downloads (LibraryDownloads.swift, and
// how many the list remembers, Loot.most): what the section lists of the
// files kept and the ones still coming, by kind and by the words typed;
// what a row's line says; a file copied, moved to the Trash and brought
// back, and one that has gone taken off the list. A file's kind and the
// sizes as values are LibraryDownloadsModelTests'.
//
// Fixture files only, in a temporary folder; nothing is opened, nothing
// goes to the Finder's Trash (LibraryDownloads.trash is the test's own
// here), and the clipboard written is one made for the test.
@Suite(.serialized)
@MainActor
struct LibraryDownloadsTests {
    private static let now = Date()

    /// A kept download, its file written when it has a size.
    private func keep(_ name: String, from: String = "files.test", in folder: URL, ago: TimeInterval, bytes: Int? = 12) -> Keep {
        let file = folder.appendingPathComponent(name)
        if let bytes { try? Data(repeating: 7, count: bytes).write(to: file) }
        return Keep(name: name, from: from, path: file.path, date: Self.now.addingTimeInterval(-ago))
    }

    /// A window with no tabs, its Library open on Downloads, and a folder
    /// for the files; the window's list as it was put back after.
    private func world(_ body: (Browser, URL) throws -> Void) throws {
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: LibraryState.key)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-downloads-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let window = UUID()
        let browser = Browser(windowID: window, purpose: .normal)
        let had = browser.loot.kept
        _ = browser.loot.forget(had)
        let trash = LibraryDownloads.trash
        defer {
            LibraryDownloads.trash = trash
            browser.hoard.forgetPretended()
            browser.loot.forgetAll()
            browser.loot.putBack(had)
            browser.closeLibrary()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
            try? FileManager.default.removeItem(at: folder)
            if let saved { Store.settings.set(saved, forKey: LibraryState.key) }
            else { Store.settings.removeObject(forKey: LibraryState.key) }
        }
        browser.openLibrary(at: .downloads)
        try body(browser, folder)
    }

    // MARK: - how many are remembered

    @Test func theListRemembersFiveHundredAndTheNewestFiftyAreTheRecentOnes() {
        #expect(Loot.most == 500)
        #expect(Loot.recent == 50)
        let loot = Loot(persist: false)
        for index in 0..<520 {
            loot.add(Keep(name: "file-\(index).zip", from: "files.test", path: "/nowhere/library-downloads/file-\(index).zip",
                          date: Self.now.addingTimeInterval(Double(index))))
        }
        #expect(loot.kept.count == 500)
        #expect(loot.kept.first?.name == "file-519.zip", "newest first")
        #expect(loot.kept.last?.name == "file-20.zip", "the oldest twenty let go")
        // The same file again is its one row, at the top.
        loot.add(Keep(name: "file-100.zip", from: "files.test", path: "/nowhere/library-downloads/file-100.zip", date: Self.now.addingTimeInterval(900)))
        #expect(loot.kept.count == 500)
        #expect(loot.kept.first?.name == "file-100.zip")
        #expect(loot.kept.filter { $0.name == "file-100.zip" }.count == 1)
    }

    // MARK: - what is listed

    @Test func theSectionListsEveryFileNewestFirstAndNarrowsByKind() throws {
        try #require(Store.testing)
        try world { browser, folder in
            #expect(browser.libraryDownloadRows.kept.isEmpty)
            browser.loot.add(keep("Studio brief.pdf", from: "docs.test", in: folder, ago: 3 * 86_400))
            browser.loot.add(keep("fonts.zip", from: "type.test", in: folder, ago: 86_400))
            browser.loot.add(keep("grain.png", from: "www.pictures.test", in: folder, ago: 3_600))
            browser.loot.add(keep("notes.txt", from: "docs.test", in: folder, ago: 60))
            var listed = browser.libraryDownloadRows
            #expect(listed.kept.map(\.name) == ["notes.txt", "grain.png", "fonts.zip", "Studio brief.pdf"])
            #expect(!listed.searching)
            #expect(listed.fetches.isEmpty)

            #expect(LibraryDownloads.chips.map(\.title) == ["All", "Images", "Documents"])
            browser.library.downloadKind = .images
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["grain.png"])
            browser.library.downloadKind = .documents
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["notes.txt", "Studio brief.pdf"])

            // Words look in all of them, whatever the chip: a name, a site.
            browser.library.queries[.downloads] = "  FONTS "
            listed = browser.libraryDownloadRows
            #expect(listed.searching)
            #expect(listed.kept.map(\.name) == ["fonts.zip"])
            browser.library.queries[.downloads] = "pictures.test"
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["grain.png"])
            browser.library.queries[.downloads] = "nothing like it"
            #expect(browser.libraryDownloadRows.kept.isEmpty)
            browser.library.queries[.downloads] = ""
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["notes.txt", "Studio brief.pdf"], "the chip again")

            // Under their days, as the Archive's rows are.
            browser.library.downloadKind = .all
            let days = LibraryBuckets.grouped(browser.libraryDownloadRows.kept, by: \.date, now: Self.now)
            #expect(days.flatMap(\.items).count == 4)
            #expect(days.count >= 2)
        }
    }

    @Test func theOnesStillComingAreListedFirstAndSayHowFar() throws {
        try #require(Store.testing)
        try world { browser, folder in
            browser.loot.add(keep("grain.png", in: folder, ago: 60))
            browser.hoard.pretend(name: "Opal.dmg", from: "downloads.test", got: 214_300_000, total: 345_000_000)
            var listed = browser.libraryDownloadRows
            #expect(listed.fetches.map(\.name) == ["Opal.dmg"])
            #expect(listed.kept.map(\.name) == ["grain.png"])
            let fetch = try #require(listed.fetches.first)
            let step = try #require(browser.hoard.meter.steps[fetch.id])
            #expect(LibraryDownloads.said(fetch, step: step, now: fetch.started) == "214 of 345 MB", "no speed before a second has gone")
            #expect(LibraryDownloads.said(fetch, step: step, now: fetch.started.addingTimeInterval(10)) == "214 of 345 MB, 21.4 MB a second")
            #expect(LibraryDownloads.said(fetch, step: Hoard.Step(), now: fetch.started) == "Starting…")
            #expect(LibraryDownloads.said(fetch, step: Hoard.Step(fraction: nil, got: 40_000, total: 0), now: fetch.started.addingTimeInterval(4))
                    == "40 KB, 10 KB a second", "how much has come, when nobody knows how big it is")

            // The chips and the words narrow them too.
            browser.library.downloadKind = .images
            listed = browser.libraryDownloadRows
            #expect(listed.fetches.isEmpty)
            #expect(listed.kept.count == 1)
            browser.library.queries[.downloads] = "downloads.test"
            listed = browser.libraryDownloadRows
            #expect(listed.fetches.map(\.name) == ["Opal.dmg"])
            #expect(listed.kept.isEmpty)

            browser.hoard.pretendFailed()
            let failed = try #require(browser.hoard.fetches.first)
            #expect(LibraryDownloads.said(failed, step: step) == "Couldn’t download")
        }
    }

    @Test func aRowSaysItsKindItsSiteAndThatItHasGone() throws {
        try #require(Store.testing)
        try world { _, folder in
            let pdf = keep("Studio brief.pdf", from: "www.docs.test", in: folder, ago: 60, bytes: 2_400)
            let kind = LibraryDownloadsModel.kindName(ofExtension: "pdf")
            #expect(LibraryDownloads.detail(pdf, there: true) == "\(kind) from docs.test")
            #expect(LibraryDownloads.detail(pdf, there: false) == "\(kind) from docs.test, moved or deleted")
            #expect(LibraryDownloads.facts(pdf.path) == .init(there: true, size: 2_400))
            let gone = keep("lost.pdf", in: folder, ago: 60, bytes: nil)
            #expect(LibraryDownloads.facts(gone.path) == .init(there: false, size: nil))
            // With no address it came from, the page it was downloaded on.
            var paged = keep("paged.pdf", from: "", in: folder, ago: 60)
            paged.page = URL(string: "https://reader.test/article")
            #expect(LibraryDownloads.host(paged) == "reader.test")
            #expect(LibraryDownloads.detail(paged, there: true) == "\(kind) from reader.test")
        }
        let none = LibraryDownloads.empty(kind: .all, searching: false, barren: true)
        #expect(none.title == "No downloads yet")
        #expect(none.detail == "Files you download are kept here.")
        #expect(LibraryDownloads.empty(kind: .images, searching: false, barren: false).title == "No images")
        #expect(LibraryDownloads.empty(kind: .documents, searching: false, barren: false).title == "No documents")
        #expect(LibraryDownloads.empty(kind: .images, searching: true, barren: false).title == "No matches")
    }

    // MARK: - what a row does

    @Test func moveToTrashTakesTheFileAndItsRowAndUndoBringsBothBack() throws {
        try #require(Store.testing)
        try world { browser, folder in
            let bin = folder.appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            var trashed: [URL] = []
            LibraryDownloads.trash = { file in
                let landed = bin.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: landed)
                trashed.append(file)
                return landed
            }
            let kept = keep("fonts.zip", in: folder, ago: 3_600)
            let newer = keep("grain.png", in: folder, ago: 60)
            browser.loot.add(kept)
            browser.loot.add(newer)

            browser.trashDownload(kept)
            #expect(trashed == [kept.url])
            #expect(!kept.stillThere)
            #expect(FileManager.default.fileExists(atPath: bin.appendingPathComponent("fonts.zip").path))
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["grain.png"])
            #expect(browser.toaster.shown)
            #expect(browser.toaster.undo != nil, "with an Undo in the corner")

            #expect(browser.undoWindow())
            #expect(kept.stillThere, "the file where it was")
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["grain.png", "fonts.zip"], "and its row, by its date")
        }
    }

    @Test func aFileThatWillNotGoToTheTrashKeepsItsRow() throws {
        try #require(Store.testing)
        try world { browser, folder in
            LibraryDownloads.trash = { _ in throw CocoaError(.fileWriteNoPermission) }
            let kept = keep("fonts.zip", in: folder, ago: 60)
            browser.loot.add(kept)
            browser.trashDownload(kept)
            #expect(kept.stillThere)
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["fonts.zip"])
            #expect(browser.toaster.undo == nil, "nothing to take back")
        }
    }

    @Test func aFileThatHasGoneIsOnlyTakenOffTheListAndComesBack() throws {
        try #require(Store.testing)
        try world { browser, folder in
            let gone = keep("lost.pdf", in: folder, ago: 60, bytes: nil)
            browser.loot.add(gone)
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["lost.pdf"], "listed still, faint")
            // Nothing to open.
            browser.openDownload(gone)
            browser.forgetDownload(gone)
            #expect(browser.libraryDownloadRows.kept.isEmpty)
            #expect(browser.undoWindow())
            #expect(browser.libraryDownloadRows.kept.map(\.name) == ["lost.pdf"])
        }
    }

    @Test func copyPutsTheFileItselfOnTheClipboard() throws {
        try #require(Store.testing)
        try world { browser, folder in
            let kept = keep("grain.png", in: folder, ago: 60)
            let board = NSPasteboard(name: NSPasteboard.Name("library-downloads-test-" + UUID().uuidString))
            defer { board.releaseGlobally() }
            browser.copyDownload(kept, to: board)
            let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            #expect(files?.map(\.lastPathComponent) == ["grain.png"])
        }
    }

    // MARK: - a line

    @Test func aLineUnderThePointerOffersWhatCanBeDoneAndAGoneFileIsFaint() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-downloads-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = keep("Studio brief.pdf", from: "docs.test", in: folder, ago: 60, bytes: 2_400)
        func picture(hot: Bool, there: Bool = true) throws -> NSBitmapImageRep {
            let line = DownloadLine(keep: kept, time: "15:20", hot: hot, facts: .init(there: there, size: there ? 2_400 : nil),
                                    open: {}, reveal: {}, copy: {}, trash: {}, forget: {})
            let host = NSHostingView(rootView: line.frame(width: 760).background(Palette.ground).environment(\.colorScheme, .dark))
            host.frame = NSRect(x: 0, y: 0, width: 760, height: DownloadLine.height)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        let cold = try picture(hot: false)
        let hot = try picture(hot: true)
        let gone = try picture(hot: false, there: false)
        let goneHot = try picture(hot: true, there: false)
        #expect(cold.tiffRepresentation != hot.tiffRepresentation, "under the pointer it is drawn another way")
        #expect(cold.tiffRepresentation != gone.tiffRepresentation, "one whose file has gone is faint")
        #expect(hot.tiffRepresentation != goneHot.tiffRepresentation, "and offers only to leave the list")
        if let shots = ProcessInfo.processInfo.environment["OPAL_SHOTS"] {
            for (name, rep) in [("download-line-cold", cold), ("download-line-hot", hot), ("download-line-gone", gone), ("download-line-gone-hot", goneHot)] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name + ".png"))
            }
        }
    }
}
