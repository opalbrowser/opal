import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Opal

// The Library's Downloads as values (LibraryDownloadsModel.swift): a file's
// kind, the line under its name, how far a download has got in words, what
// the words typed find, and one row per file.
//
// Adapted from Cra's Packages/CraCore/Tests/CraCoreTests/DownloadListTests.swift
// (aFileDownloadedAgainToTheSamePathIsOneRow,
// librarySearchMatchesRunningAndFinishedNames; (c) 2026 Victor Kildahl,
// MIT) and the earlier Opal's search-browser/Tests/OpalTests/LibraryTests.swift
// (testAFilesKindIsItsExtensions, testDownloadsNarrowByKindAndByNameOrSite,
// testProgressSaysHowMuchOfHowMuch; (c) 2026 Office Commun, MIT).
struct LibraryDownloadsModelTests {
    /// A finished download, as `Keep` is one (Loot.swift).
    struct File: LibraryDownload, Equatable {
        var name: String
        var from = ""
        var path: String
        var date: Date
    }

    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - kinds

    /// The earlier Opal testAFilesKindIsItsExtensions, in the four kinds of this Library.
    @Test func aFilesKindIsItsExtensions() {
        for name in ["grain-texture.png", "Moodboard 03.JPG", "photo.heic", "logo.svg", "animation.gif", "scan.tiff"] {
            #expect(LibraryDownloadKind.of(name: name) == .images, "\(name)")
        }
        for name in ["Studio brief v4.pdf", "notes.docx", "budget.xlsx", "deck.pptx", "readme.txt", "data.CSV", "book.epub"] {
            #expect(LibraryDownloadKind.of(name: name) == .documents, "\(name)")
        }
        for name in ["space-wallpapers.ZIP", "Opal.dmg", "Space swipe.mov", "Field recording, rain.m4a", "archive.tar.gz",
                     "README", "no extension.", ".hidden"] {
            #expect(LibraryDownloadKind.of(name: name) == .other, "\(name)")
        }
    }

    @Test func aKindByItsExtensionOrItsTypesIdentifier() {
        #expect(LibraryDownloadKind.of(fileExtension: "png") == .images)
        #expect(LibraryDownloadKind.of(fileExtension: ".PNG") == .images, "with its dot, in any case")
        #expect(LibraryDownloadKind.of(fileExtension: "pdf") == .documents)
        #expect(LibraryDownloadKind.of(fileExtension: "zip") == .other)
        #expect(LibraryDownloadKind.of(fileExtension: "") == .other)

        #expect(LibraryDownloadKind.of(typeIdentifier: "public.png") == .images)
        #expect(LibraryDownloadKind.of(typeIdentifier: "public.jpeg") == .images)
        #expect(LibraryDownloadKind.of(typeIdentifier: "com.adobe.pdf") == .documents)
        #expect(LibraryDownloadKind.of(typeIdentifier: "public.plain-text") == .documents)
        #expect(LibraryDownloadKind.of(typeIdentifier: "public.zip-archive") == .other)
        #expect(LibraryDownloadKind.of(typeIdentifier: "not a type") == .other)
    }

    @Test func aChipKeepsItsKindAndAllKeepsEverything() {
        #expect(LibraryDownloadKind.allCases.map(\.title) == ["All", "Images", "Documents", "Other"])
        for name in ["grain.png", "brief.pdf", "fonts.zip", "README"] {
            #expect(LibraryDownloadKind.all.keeps(name: name), "\(name)")
        }
        #expect(LibraryDownloadKind.images.keeps(name: "grain.png"))
        #expect(!LibraryDownloadKind.images.keeps(name: "brief.pdf"))
        #expect(LibraryDownloadKind.documents.keeps(name: "brief.pdf"))
        #expect(!LibraryDownloadKind.documents.keeps(name: "fonts.zip"))
        #expect(LibraryDownloadKind.other.keeps(name: "fonts.zip"))
        #expect(!LibraryDownloadKind.other.keeps(name: "grain.png"))
    }

    // MARK: - the line under a name

    /// Vane's `Library.describe`: the kind as the Mac names it, and the
    /// site. The Mac's own words are asked of it here, not written down:
    /// they follow its language.
    @Test func aFileIsDescribedByItsKindAndWhereItCameFrom() throws {
        let diskImage = try #require(UTType(filenameExtension: "dmg")?.localizedDescription)
        #expect(LibraryDownloadsModel.describe(name: "Opal.dmg", host: "github.com") == "\(diskImage) from github.com")
        #expect(LibraryDownloadsModel.describe(name: "Opal.dmg", host: "") == diskImage, "the kind alone when nobody knows the site")

        let pdf = try #require(UTType.pdf.localizedDescription)
        #expect(LibraryDownloadsModel.describe(name: "Studio brief.PDF", host: "www.Mail.Example.com")
                == "\(pdf) from mail.example.com", "the site without its www., in small letters")

        // The Mac says "text" for a .txt: the kind starts the line, so it
        // is given its capital.
        let text = try #require(UTType.plainText.localizedDescription)
        let said = LibraryDownloadsModel.kindName(ofExtension: "txt")
        #expect(said.lowercased() == text.lowercased())
        #expect(said.first?.isUppercase == true)
    }

    @Test func aKindNobodyDeclaredHasAPlainName() {
        #expect(LibraryDownloadsModel.describe(name: "bundle.xyzzyq", host: "example.com") == "XYZZYQ File from example.com")
        #expect(LibraryDownloadsModel.describe(name: "bundle.xyzzyq", host: "  ") == "XYZZYQ File")
        #expect(LibraryDownloadsModel.describe(name: "README", host: "example.com") == "File from example.com")
        #expect(LibraryDownloadsModel.describe(name: "README", host: "") == "File")
        #expect(LibraryDownloadsModel.kindName(ofExtension: "") == "File")
        #expect(LibraryDownloadsModel.bare("WWW.Example.com") == "example.com")
        #expect(LibraryDownloadsModel.bare("downloads.example.com") == "downloads.example.com")
    }

    // MARK: - sizes

    @Test func sizesReadAsTheFinderWritesThem() {
        #expect(LibraryDownloadsModel.bytes(0) == "0 bytes")
        #expect(LibraryDownloadsModel.bytes(1) == "1 byte")
        #expect(LibraryDownloadsModel.bytes(980) == "980 bytes")
        #expect(LibraryDownloadsModel.bytes(12_300) == "12 KB")
        #expect(LibraryDownloadsModel.bytes(3_000_000) == "3 MB")
        #expect(LibraryDownloadsModel.bytes(214_300_000) == "214.3 MB")
        #expect(LibraryDownloadsModel.bytes(1_500_000_000) == "1.5 GB")
        #expect(LibraryDownloadsModel.bytes(999_600) == "1 MB", "never 1000 KB")
        #expect(LibraryDownloadsModel.bytes(999_960_000) == "1 GB", "never 1000 MB")
        #expect(LibraryDownloadsModel.bytes(-5) == "0 bytes")
    }

    /// The earlier Opal testProgressSaysHowMuchOfHowMuch, with the unit written once.
    @Test func progressSaysHowMuchOfHowMuch() {
        #expect(LibraryDownloadsModel.progress(received: 214_300_000, total: 345_000_000) == "214 of 345 MB")
        #expect(LibraryDownloadsModel.progress(received: 0, total: 345_000_000) == "0 of 345 MB")
        #expect(LibraryDownloadsModel.progress(received: 345_000_000, total: 345_000_000) == "345 of 345 MB")
        #expect(LibraryDownloadsModel.progress(received: 40_000, total: 120_000) == "40 of 120 KB")
        #expect(LibraryDownloadsModel.progress(received: 512, total: 900) == "512 of 900 bytes")
        #expect(LibraryDownloadsModel.progress(received: 1_230_000_000, total: 4_700_000_000) == "1.2 of 4.7 GB",
                "to a tenth from a gigabyte up")
        #expect(LibraryDownloadsModel.progress(received: 499_850_000, total: 999_700_000) == "0.5 of 1.0 GB", "never 1000 MB")
        #expect(LibraryDownloadsModel.progress(received: 400_000_000, total: 345_000_000) == "345 of 345 MB",
                "never more than there is")
        #expect(LibraryDownloadsModel.progress(received: -1, total: 345_000_000) == "0 of 345 MB")
    }

    @Test func aDownloadOfNoKnownSizeSaysWhatHasCome() {
        #expect(LibraryDownloadsModel.progress(received: 0, total: 0) == "0 bytes")
        #expect(LibraryDownloadsModel.progress(received: 500, total: 0) == "500 bytes")
        #expect(LibraryDownloadsModel.progress(received: 2_000_000, total: -1) == "2 MB")
        #expect(LibraryDownloadsModel.fraction(received: 500, total: 0) == nil)
        #expect(LibraryDownloadsModel.fraction(received: 50, total: 200) == 0.25)
        #expect(LibraryDownloadsModel.fraction(received: 300, total: 200) == 1)
        #expect(LibraryDownloadsModel.fraction(received: -5, total: 200) == 0)
    }

    // MARK: - the list

    /// Cra librarySearchMatchesRunningAndFinishedNames, and the site a file
    /// came from as the earlier Opal's `LibraryDownloads.matches` looks there too.
    @Test func theWordsFindANameOrASite() {
        #expect(LibraryDownloadsModel.matches(name: "Invoice-March.pdf", query: " INVOICE "))
        #expect(LibraryDownloadsModel.matches(name: "invoice-april.pdf", query: " INVOICE "))
        #expect(!LibraryDownloadsModel.matches(name: "cat.png", query: " INVOICE "))
        #expect(LibraryDownloadsModel.matches(name: "fonts.zip", host: "www.typecraft.io", query: "TYPECRAFT"), "by the site it came from")
        #expect(LibraryDownloadsModel.matches(name: "fonts.zip", host: "typecraft.io", query: "fonts typecraft"),
                "one word in the name, one in the site")
        #expect(!LibraryDownloadsModel.matches(name: "fonts.zip", host: "typecraft.io", query: "fonts example"), "every word")
        #expect(LibraryDownloadsModel.matches(name: "Résumé.pdf", query: "resume"), "whatever the accents")
        #expect(LibraryDownloadsModel.matches(name: "anything", query: ""))
        #expect(LibraryDownloadsModel.matches(name: "anything", query: "   "))
    }

    /// Cra aFileDownloadedAgainToTheSamePathIsOneRow.
    @Test func aFileDownloadedAgainToTheSamePathIsOneRow() {
        let old = File(name: "384550_medium.mp4", path: "/D/384550_medium.mp4", date: t0)
        let other = File(name: "rex.dmg", path: "/D/rex.dmg", date: t0.addingTimeInterval(10))
        let again = File(name: "384550_medium.mp4", path: "/D/384550_medium.mp4", date: t0.addingTimeInterval(300))
        #expect(LibraryDownloadsModel.newestPerPath([old, other, again]) == [other, again], "the others keep their order")
        #expect(LibraryDownloadsModel.newestPerPath([again, other, old]) == [again, other], "whichever came first in the list")
        #expect(LibraryDownloadsModel.kept([old, other, again]) == [again, other], "newest first")
        #expect(LibraryDownloadsModel.newestPerPath([File]()).isEmpty)

        // Two of the same instant: the later one in the list is the file there now.
        let first = File(name: "a.pdf", from: "first.example", path: "/D/a.pdf", date: t0)
        let second = File(name: "a.pdf", from: "second.example", path: "/D/a.pdf", date: t0)
        #expect(LibraryDownloadsModel.newestPerPath([first, second]) == [second])

        // Any rows with a path and a date, not only downloads.
        let pairs = [("/x", 1.0), ("/y", 2.0), ("/x", 3.0)]
        let newest = LibraryDownloadsModel.newestPerPath(pairs, path: { $0.0 }, date: { Date(timeIntervalSince1970: $0.1) })
        #expect(newest.map(\.1) == [2.0, 3.0])
    }

    /// The earlier Opal testDownloadsNarrowByKindAndByNameOrSite.
    @Test func downloadsNarrowByKindAndByNameOrSite() {
        let files = [
            File(name: "notes.docx", from: "mail.example.com", path: "/tmp/notes.docx", date: t0.addingTimeInterval(-3 * 3600)),
            File(name: "grain.png", from: "textures.place", path: "/tmp/grain.png", date: t0),
            File(name: "fonts.zip", from: "typecraft.io", path: "/tmp/fonts.zip", date: t0.addingTimeInterval(-86_400)),
        ]
        #expect(LibraryDownloadsModel.kept(files).map(\.name) == ["grain.png", "notes.docx", "fonts.zip"])
        #expect(LibraryDownloadsModel.kept(files, kind: .images).map(\.name) == ["grain.png"])
        #expect(LibraryDownloadsModel.kept(files, kind: .documents).map(\.name) == ["notes.docx"])
        #expect(LibraryDownloadsModel.kept(files, kind: .other).map(\.name) == ["fonts.zip"])
        #expect(LibraryDownloadsModel.kept(files, query: "TYPECRAFT").map(\.name) == ["fonts.zip"], "by the site it came from")
        #expect(LibraryDownloadsModel.kept(files, kind: .images, query: "typecraft").isEmpty, "the kind and the words both")
        #expect(LibraryDownloadsModel.kept(files, fileExists: { $0 != "/tmp/grain.png" }).map(\.name) == ["notes.docx", "fonts.zip"],
                "without the ones moved or deleted, when asked")
    }
}
