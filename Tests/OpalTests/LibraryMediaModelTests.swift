import Foundation
import Testing
@testable import Opal

// The Library's Media as values (LibraryMediaModel.swift): which files are
// media, which folders are read (Downloads and Pictures, and in a test
// world never those), what is listed of the files found there, what the
// words typed find, and what the section says before it is turned on and
// with nothing to list.
//
// Adapted from the earlier Opal's search-browser/Tests/OpalTests/LibraryTests.swift
// (testMediaIsImagesAndVideosByType,
// testMediaReadsEachFolderOneLevelDownNewestFirstAndOnce,
// testAVideosLengthReadsAsAClock,
// testMediaIsOffUntilAskedForAndLooksOnlyInsideATestWorld;
// (c) 2026 Office Commun, MIT).
struct LibraryMediaModelTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func file(_ path: String, ago: TimeInterval = 0, place: String = "Downloads", capture: Bool = false, size: Int = 10) -> RecentFile {
        RecentFile(url: URL(fileURLWithPath: path), added: t0.addingTimeInterval(-ago), size: size, place: place, capture: capture)
    }

    // MARK: - what is media

    @Test func mediaIsImagesAndVideosByTheirNames() {
        for name in ["a.png", "B.JPG", "c.heic", "d.gif", "e.webp", "f.tiff"] {
            #expect(LibraryMediaKind.of(name: name) == .image, "\(name)")
        }
        for name in ["g.mov", "h.MP4", "i.m4v"] {
            #expect(LibraryMediaKind.of(name: name) == .video, "\(name)")
        }
        for name in ["j.pdf", "k.zip", "l.txt", "m.mp3", "noextension", ".hidden"] {
            #expect(LibraryMediaKind.of(name: name) == nil, "\(name)")
        }
    }

    // MARK: - the folders

    private let downloads = URL(fileURLWithPath: "/Users/someone/Downloads", isDirectory: true)
    private let pictures = URL(fileURLWithPath: "/Users/someone/Pictures", isDirectory: true)
    private let world = URL(fileURLWithPath: "/worlds/test", isDirectory: true)

    @Test func theFoldersAreDownloadsAndPictures() {
        let places = LibraryMediaModel.places(testing: false, named: nil, downloads: downloads, saveTo: downloads,
                                              pictures: pictures, world: world)
        #expect(places.map(\.url.path) == ["/Users/someone/Downloads", "/Users/someone/Pictures"])
        #expect(places.map(\.title) == ["Downloads", "Pictures"])
        // Downloads saved somewhere else are read where they are saved, too.
        let elsewhere = URL(fileURLWithPath: "/Volumes/Big/Incoming", isDirectory: true)
        let moved = LibraryMediaModel.places(testing: false, named: nil, downloads: downloads, saveTo: elsewhere,
                                             pictures: pictures, world: world)
        #expect(moved.map(\.url.path) == ["/Users/someone/Downloads", "/Volumes/Big/Incoming", "/Users/someone/Pictures"])
        #expect(moved.map(\.title) == ["Downloads", "Incoming", "Pictures"])
    }

    @Test func theSettingThatNamesFoldersIsATestWorldsOnly() {
        // The browser somebody uses reads Downloads and Pictures whatever
        // the setting says: it is not a way to point Media anywhere.
        let real = LibraryMediaModel.places(testing: false, named: ["/somewhere/else"], downloads: downloads, saveTo: downloads,
                                            pictures: pictures, world: world)
        #expect(real.map(\.url.path) == ["/Users/someone/Downloads", "/Users/someone/Pictures"])
    }

    @Test func aTestWorldNeverReadsTheRealFolders() {
        // Told nothing, a test world reads folders of its own.
        let own = LibraryMediaModel.places(testing: true, named: nil, downloads: downloads, saveTo: downloads,
                                           pictures: pictures, world: world)
        #expect(own.map(\.url.path) == ["/worlds/test/Downloads", "/worlds/test/Media/Pictures"])
        #expect(own.map(\.title) == ["Downloads", "Pictures"])
        // Told which, it reads those and no others.
        let told = LibraryMediaModel.places(testing: true, named: ["/scratch/stand-ins/Downloads", "", "/scratch/stand-ins/Pictures"],
                                            downloads: downloads, saveTo: downloads, pictures: pictures, world: world)
        #expect(told.map(\.url.path) == ["/scratch/stand-ins/Downloads", "/scratch/stand-ins/Pictures"])
        #expect(told.map(\.title) == ["Downloads", "Pictures"])
        // An empty list is an answer too: nothing is read.
        let none = LibraryMediaModel.places(testing: true, named: [], downloads: downloads, saveTo: downloads,
                                            pictures: pictures, world: world)
        #expect(none.isEmpty)
        // Pointed at the Mac's real folders, or inside them, it reads none
        // of those: no test run looks at somebody's own files.
        let aimed = LibraryMediaModel.places(
            testing: true,
            named: ["/Users/someone/Downloads", "/Users/someone/Pictures/Holiday", "/Users/someone/Pictures/../Pictures",
                    "relative/path", "/scratch/ok"],
            downloads: downloads, saveTo: downloads, pictures: pictures, world: world)
        #expect(aimed.map(\.url.path) == ["/scratch/ok"])
        for places in [own, told, none, aimed] {
            #expect(!places.contains { $0.url.path.hasPrefix("/Users/someone") })
        }
    }

    // MARK: - what is listed

    @Test func whatIsListedIsMediaNewestFirstOncePerFile() {
        let found = [
            file("/d/old.png", ago: 300),
            file("/d/notes.pdf", ago: 10),
            file("/d/clip.mov", ago: 100),
            file("/d/new.jpg", ago: 5),
            // Found through two folders, it is one file.
            file("/d/new.jpg", ago: 5, place: "Incoming"),
            file("/d/archive.zip", ago: 1),
        ]
        let items = LibraryMediaModel.items(found)
        #expect(items.map(\.name) == ["new.jpg", "clip.mov", "old.png"])
        #expect(items.map(\.kind) == [.image, .video, .image])
        #expect(items.first?.place == "Downloads", "the folder it was found in first")
        #expect(items.first?.id == "/d/new.jpg")
        // Two that came at once: by name, so the order holds still.
        let twins = LibraryMediaModel.items([file("/d/b.png"), file("/d/a.png")])
        #expect(twins.map(\.name) == ["a.png", "b.png"])
    }

    @Test func onlyTheNewestAreKept() {
        let many = (0..<(LibraryMediaModel.most + 25)).map { file("/d/shot-\($0).png", ago: TimeInterval($0)) }
        let items = LibraryMediaModel.items(many)
        #expect(items.count == LibraryMediaModel.most)
        #expect(items.first?.name == "shot-0.png")
        #expect(items.last?.name == "shot-\(LibraryMediaModel.most - 1).png")
    }

    @Test func anItemSaysWhatItIsAndWhereItLies() {
        let shot = LibraryMediaModel.items([file("/d/CleanShot 2026-12-07.png", capture: true)])[0]
        #expect(shot.screenshot)
        #expect(shot.detail == "Screenshot in Downloads")
        let recording = LibraryMediaModel.items([file("/p/Screen Recording.mov", place: "Pictures", capture: true)])[0]
        #expect(recording.detail == "Screen recording in Pictures")
        let picture = LibraryMediaModel.items([file("/p/Lisbon tram.jpg", place: "Pictures")])[0]
        #expect(!picture.screenshot)
        #expect(picture.detail == "Image in Pictures")
        #expect(LibraryMediaModel.items([file("/d/clip.mov")])[0].detail == "Video in Downloads")
    }

    // MARK: - the search

    @Test func wordsFindByNameKindAndFolder() {
        let items = LibraryMediaModel.items([
            file("/d/Lisbon tram.jpg", ago: 1),
            file("/d/CleanShot 14.02.png", ago: 2, capture: true),
            file("/p/Kitchen plan.png", ago: 3, place: "Pictures"),
            file("/p/Screen Recording.mov", ago: 4, place: "Pictures", capture: true),
        ])
        func found(_ query: String) -> [String] { LibraryMediaModel.shown(items, query: query).map(\.name) }
        #expect(found("") == items.map(\.name), "no words, everything")
        #expect(found("   ") == items.map(\.name))
        #expect(found("LISBON") == ["Lisbon tram.jpg"])
        #expect(found("tram lisbon") == ["Lisbon tram.jpg"], "every word, in any order")
        #expect(found("screenshot") == ["CleanShot 14.02.png"], "a screenshot by what it is, whatever its name")
        #expect(found("recording") == ["Screen Recording.mov"])
        #expect(found("video") == ["Screen Recording.mov"])
        #expect(found("pictures") == ["Kitchen plan.png", "Screen Recording.mov"])
        #expect(found("png pictures") == ["Kitchen plan.png"])
        #expect(found("nothing like it").isEmpty)
    }

    // MARK: - what the section says

    @Test func beforeItIsOnTheSectionOffersIt() {
        let offer = LibraryMediaModel.offer
        #expect(offer.title == "Your media in the Library")
        #expect(offer.detail == "Show screenshots, images and videos from Downloads and Pictures here. Media never leaves this Mac.")
        #expect(offer.action == "Show Media")
    }

    @Test func withNothingToListItSaysSo() {
        #expect(LibraryMediaModel.empty.title == "No media yet")
        #expect(LibraryMediaModel.empty.detail == "Screenshots, images and videos in Downloads and Pictures show up here.")
    }

    @Test func aVideosLengthReadsAsAClock() {
        #expect(LibraryMediaModel.length(42) == "0:42")
        #expect(LibraryMediaModel.length(180) == "3:00")
        #expect(LibraryMediaModel.length(3725) == "1:02:05")
        #expect(LibraryMediaModel.length(-3) == "0:00")
        #expect(LibraryMediaModel.length(59.6) == "1:00")
        #expect(LibraryMediaModel.length(.infinity) == "0:00")
        #expect(LibraryMediaModel.length(.nan) == "0:00")
    }
}
