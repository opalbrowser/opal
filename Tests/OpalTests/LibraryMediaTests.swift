import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Opal

// The window's side of the Library's Media (LibraryMedia.swift): off until
// it is turned on, and until then no folder is read, whoever asks; on, it
// lists what lies in the folders, which in a test world are never the
// Mac's own Downloads and Pictures; turned off, what was read is forgotten;
// the words typed narrow it; a picture is opened, shown in the Finder and
// copied; and what the bench reads and presses (Bench.libraryMedia,
// media.* verbs).
//
// The folders here are made for each test and removed after it; what opens
// a file and shows it in the Finder is the test's own, so nothing is opened.
@Suite(.serialized)
@MainActor
struct LibraryMediaTests {
    /// Counts the readings of the folders, and which were read.
    private final class Looked: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: [[String]] = []
        func note(_ paths: [String]) { lock.lock(); folders.append(paths); lock.unlock() }
        var all: [[String]] { lock.lock(); defer { lock.unlock() }; return folders }
    }

    /// A window with its Library open on Media, Media off, a folder of
    /// stand-in files named as the one to read, and everything put back
    /// after it.
    private func world(_ body: (Browser, URL, Looked) async throws -> Void) async throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let saved = (library: Store.settings.object(forKey: LibraryState.key),
                     on: Store.settings.object(forKey: LibraryMediaSwitch.key),
                     folders: Store.settings.object(forKey: LibraryMediaSwitch.foldersKey))
        let held = (look: LibraryMedia.look, open: LibraryMedia.open, reveal: LibraryMedia.reveal)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LibraryMediaSwitch.shared.on = false
        Store.settings.set([folder.path], forKey: LibraryMediaSwitch.foldersKey)
        let looked = Looked()
        let real = held.look
        LibraryMedia.look = { places in
            looked.note(places.map(\.url.path))
            return real(places)
        }
        let window = UUID()
        let browser = Browser(windowID: window)
        defer {
            LibraryMediaSwitch.shared.on = false
            LibraryMedia.look = held.look; LibraryMedia.open = held.open; LibraryMedia.reveal = held.reveal
            func put(_ value: Any?, _ key: String) {
                if let value { Store.settings.set(value, forKey: key) } else { Store.settings.removeObject(forKey: key) }
            }
            put(saved.on, LibraryMediaSwitch.key)
            LibraryMediaSwitch.shared.on = Store.settings.bool(forKey: LibraryMediaSwitch.key)
            put(saved.folders, LibraryMediaSwitch.foldersKey)
            put(saved.library, LibraryState.key)
            browser.closeLibrary()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
            try? FileManager.default.removeItem(at: folder)
        }
        browser.openLibrary(at: .media)
        try await body(browser, folder, looked)
    }

    /// A stand-in file: its name is what makes it media, not what is in it.
    /// When it came into its folder is the Mac's to say (`ago` is not
    /// used), so these tests ask which are listed, and
    /// LibraryMediaModelTests in what order.
    @discardableResult
    private func put(_ name: String, in folder: URL, ago: TimeInterval = 0) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("stand-in".utf8).write(to: url)
        return url
    }

    @MainActor private func press(_ browser: Browser, _ what: String, _ value: String = "") -> String? {
        Bench.libraryDo(browser, ["what": what, "value": value])
    }

    // MARK: - off until it is turned on

    @Test func offItReadsNoFolderWhoeverAsks() async throws {
        try await world { browser, folder, looked in
            try put("shot.png", in: folder)
            #expect(!LibraryMediaSwitch.shared.on)
            // The section coming up asks, the bench asks: nothing is read.
            #expect(browser.readMedia() == nil)
            #expect(press(browser, "media.read") == nil)
            #expect(LibraryMediaShelf.shared.read(browser.libraryMediaPlaces) == nil)
            try await Task.sleep(for: .milliseconds(120))
            #expect(looked.all.isEmpty, "no folder is read while Media is off")
            let state = Bench.libraryMedia(browser)
            #expect(state["on"] as? Bool == false)
            #expect(state["read"] as? Bool == false)
            #expect((state["rows"] as? [[String: Any]])?.isEmpty == true)
        }
    }

    @Test func turnedOnItListsWhatLiesInTheFoldersNamed() async throws {
        try await world { browser, folder, looked in
            try put("old.png", in: folder, ago: 300)
            try put("clip.mov", in: folder, ago: 200)
            try put("notes.pdf", in: folder, ago: 100)
            try put("new.jpg", in: folder, ago: 10)
            // Inside a folder, it is not walked into.
            let inner = folder.appendingPathComponent("Album", isDirectory: true)
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
            try put("deep.png", in: inner)

            browser.showMedia()
            #expect(LibraryMediaSwitch.shared.on)
            #expect(Store.settings.bool(forKey: LibraryMediaSwitch.key), "kept for the next launch")
            await browser.readMedia()?.value
            let shelf = LibraryMediaShelf.shared.shown
            #expect(shelf.read && !shelf.reading)
            #expect(shelf.items.map(\.name).sorted() == ["clip.mov", "new.jpg", "old.png"])
            #expect(shelf.items.first { $0.name == "clip.mov" }?.kind == .video)
            #expect(shelf.items.first { $0.name == "new.jpg" }?.kind == .image)
            // Only the folder named was read, never the Mac's own.
            let here = folder.standardizedFileURL.path
            #expect(!looked.all.isEmpty)
            #expect(looked.all.allSatisfy { $0 == [here] })
            let files = FileManager.default
            for real in [files.urls(for: .downloadsDirectory, in: .userDomainMask).first,
                         files.urls(for: .picturesDirectory, in: .userDomainMask).first].compactMap({ $0?.standardizedFileURL.path }) {
                #expect(!looked.all.joined().contains { $0 == real || $0.hasPrefix(real + "/") })
            }
        }
    }

    @Test func aTestWorldPointedAtTheRealFoldersReadsNothingOfThem() async throws {
        try await world { browser, _, looked in
            let files = FileManager.default
            let real = [files.urls(for: .downloadsDirectory, in: .userDomainMask).first,
                        files.urls(for: .picturesDirectory, in: .userDomainMask).first].compactMap { $0?.path }
            try #require(!real.isEmpty)
            Store.settings.set(real, forKey: LibraryMediaSwitch.foldersKey)
            #expect(browser.libraryMediaPlaces.isEmpty)
            browser.showMedia()
            await browser.readMedia()?.value
            #expect(looked.all.isEmpty, "the real folders are never handed to the reader")
            #expect(LibraryMediaShelf.shared.shown.read)
            #expect(LibraryMediaShelf.shared.shown.items.isEmpty)
        }
    }

    @Test func turnedOffWhatWasReadIsForgotten() async throws {
        try await world { browser, folder, looked in
            try put("shot.png", in: folder)
            browser.showMedia()
            await browser.readMedia()?.value
            #expect(LibraryMediaShelf.shared.shown.items.count == 1)
            browser.hideMedia()
            #expect(!LibraryMediaSwitch.shared.on)
            #expect(!Store.settings.bool(forKey: LibraryMediaSwitch.key))
            #expect(LibraryMediaShelf.shared.shown == LibraryMediaShelf.Shown())
            let before = looked.all.count
            #expect(browser.readMedia() == nil)
            try await Task.sleep(for: .milliseconds(120))
            #expect(looked.all.count == before)
        }
    }

    @Test func aReadingThatComesBackAfterItWasTurnedOffIsDropped() async throws {
        try await world { browser, folder, _ in
            try put("shot.png", in: folder)
            browser.showMedia()
            let reading = browser.readMedia()
            browser.hideMedia()
            await reading?.value
            #expect(LibraryMediaShelf.shared.shown == LibraryMediaShelf.Shown())
        }
    }

    // MARK: - the search

    @Test func theWordsTypedNarrowWhatIsListed() async throws {
        try await world { browser, folder, _ in
            try put("Lisbon tram.jpg", in: folder, ago: 10)
            try put("Kitchen plan.png", in: folder, ago: 20)
            try put("clip.mov", in: folder, ago: 30)
            browser.showMedia()
            await browser.readMedia()?.value
            #expect(browser.libraryMediaRows.items.count == 3)
            #expect(!browser.libraryMediaRows.searching)
            browser.library.queries[.media] = "  lisbon "
            #expect(browser.libraryMediaRows.items.map(\.name) == ["Lisbon tram.jpg"])
            #expect(browser.libraryMediaRows.searching)
            browser.library.queries[.media] = "video"
            #expect(browser.libraryMediaRows.items.map(\.name) == ["clip.mov"])
            browser.library.queries[.media] = "nothing like it"
            #expect(browser.libraryMediaRows.items.isEmpty)
            #expect(LibraryMedia.empty(searching: true).title == LibrarySectionView.empty(.media, searching: true).title)
            #expect(LibraryMedia.empty(searching: false).title == "No media yet")
        }
    }

    // MARK: - a picture's click and menu

    @Test func aPictureIsOpenedShownAndCopied() async throws {
        try await world { browser, folder, _ in
            let shot = try put("shot.png", in: folder, ago: 10)
            try put("gone.png", in: folder, ago: 20)
            var opened: [URL] = [], revealed: [URL] = []
            LibraryMedia.open = { opened.append($0) }
            LibraryMedia.reveal = { revealed.append($0) }
            browser.showMedia()
            await browser.readMedia()?.value
            let items = browser.libraryMediaRows.items
            #expect(items.map(\.name).sorted() == ["gone.png", "shot.png"])
            let at = try #require(items.firstIndex { $0.name == "shot.png" })
            let other = try #require(items.firstIndex { $0.name == "gone.png" })

            #expect(press(browser, "media.open", "\(at)") == nil)
            #expect(opened.map(\.path) == [shot.standardizedFileURL.path])
            #expect(press(browser, "media.reveal", "\(at)") == nil)
            #expect(revealed.map(\.path) == [shot.standardizedFileURL.path])

            // Copy: the file itself, on a clipboard of the test's own.
            let board = NSPasteboard(name: NSPasteboard.Name("opal-media-test-\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            browser.copyMedia(items[at], to: board)
            let copied = board.readObjects(forClasses: [NSURL.self]) as? [URL]
            #expect(copied?.map { $0.standardizedFileURL.path } == [shot.standardizedFileURL.path])

            // One that has gone since it was read is not opened.
            try FileManager.default.removeItem(at: items[other].url)
            browser.openMedia(items[other])
            #expect(opened.count == 1)

            #expect(press(browser, "media.open", "9") == "no such picture in Media: 9")
            #expect(press(browser, "media.nonsense")?.hasPrefix("library do media.on") == true)
        }
    }

    // MARK: - the bench, and Settings

    @Test func theBenchReadsWhatTheSectionDraws() async throws {
        try await world { browser, folder, _ in
            try put("CleanShot 2026-12-07 at 10.00.00.png", in: folder, ago: 10)
            try put("clip.mov", in: folder, ago: 20)
            #expect(press(browser, "media.on") == nil)
            await browser.readMedia()?.value
            let state = Bench.libraryMedia(browser)
            #expect(state["on"] as? Bool == true)
            #expect(state["folders"] as? [String] == [folder.standardizedFileURL.path])
            #expect(state["found"] as? Int == 2)
            let rows = try #require(state["rows"] as? [[String: Any]])
            #expect(Set(rows.compactMap { $0["name"] as? String }) == ["CleanShot 2026-12-07 at 10.00.00.png", "clip.mov"])
            #expect(rows.first { $0["name"] as? String == "clip.mov" }?["kind"] as? String == "video")
            #expect(rows.first { $0["name"] as? String != "clip.mov" }?["detail"] as? String == "Screenshot in \(folder.lastPathComponent)")
            // And through the Library's own state, under its own name.
            #expect((Bench.library(browser)["media"] as? [String: Any])?["found"] as? Int == 2)
            #expect(press(browser, "media.off") == nil)
            #expect(Bench.libraryMedia(browser)["on"] as? Bool == false)
            #expect(Bench.libraryMedia(browser)["found"] as? Int == 0)
        }
    }

    @Test func settingsHasItsRowAndItIsThePersonsOwn() throws {
        let row = try #require(SettingsItem.all.first { $0.id == LibraryMediaSetting.anchor })
        #expect(row.title == "Media in the Library")
        #expect(row.page == .general)
        // Turning it on lets the browser read the person's folders: theirs
        // to turn on, never an agent's.
        #expect(NativeActions.classification(row) == "user_only")
    }
}
