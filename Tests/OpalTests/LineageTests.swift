import Foundation
import Testing
@testable import Opal
@testable import OpalStore

/// The folder Opal takes for its own: the earlier Opal's never, the one the
/// fork had under its former name once, moved and marked.
@MainActor @Suite(.serialized)
struct LineageTests {
    private static let formerFolder = "Gem Browser" // brand: keep

    private func scratch(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-rename-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aFolderCalledOpalWithoutTheMarkerStopsTheBrowser() throws {
        let support = try scratch("lineage")
        defer { try? FileManager.default.removeItem(at: support) }
        #expect(!Lineage.refuses(support: support, name: "Opal", production: true))
        let folder = support.appendingPathComponent("Opal", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("session.json"))
        #expect(Lineage.refuses(support: support, name: "Opal", production: true))
        // A test world, a development copy: never the earlier Opal's folder.
        #expect(!Lineage.refuses(support: support, name: "Opal", production: false))
        Lineage.mark(folder)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(Lineage.marker).path))
        #expect(!Lineage.refuses(support: support, name: "Opal", production: true))
        // What was there is left as it was.
        #expect(try Data(contentsOf: folder.appendingPathComponent("session.json")) == Data("{}".utf8))
    }

    @Test func theFormerFolderMovesToOpalAndIsMarked() throws {
        let support = try scratch("move")
        defer { try? FileManager.default.removeItem(at: support) }
        let old = support.appendingPathComponent(Self.formerFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("tabs".utf8).write(to: old.appendingPathComponent("session.json"))
        // Not by the command, which uses it where it is.
        #expect(Store.folder(in: support, name: "Opal", oldName: Self.formerFolder, moves: false) == old)
        let moved = Store.folder(in: support, name: "Opal", oldName: Self.formerFolder, moves: true)
        #expect(moved.lastPathComponent == "Opal")
        #expect(try Data(contentsOf: moved.appendingPathComponent("session.json")) == Data("tabs".utf8))
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent(Lineage.marker).path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(!Lineage.refuses(support: support, name: "Opal", production: true))
    }

    @Test func theFormerBuildStillOpenKeepsItsFolder() throws {
        let support = try scratch("held")
        defer { try? FileManager.default.removeItem(at: support) }
        let old = support.appendingPathComponent(Self.formerFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let lock = old.appendingPathComponent(Store.formerLock)
        FileManager.default.createFile(atPath: lock.path, contents: nil)
        let fd = open(lock.path, O_RDWR)
        #expect(fd >= 0)
        defer { close(fd) }
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(Store.folder(in: support, name: "Opal", oldName: Self.formerFolder, moves: true) == old)
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("Opal").path))
    }

    @Test func theContextJournalComesWithTheFormerFolder() {
        let root = URL(fileURLWithPath: "/fixture/Application Support/Opal")
        let carried = ContextPrivacy.carriedWorld(root: root, name: "Opal", oldName: Self.formerFolder)
        #expect(carried == "/fixture/Application Support/\(Self.formerFolder)|\(Self.formerFolder)")
        #expect(ContextPrivacy.carriedWorld(root: root, name: "Opal", oldName: "Opal") == nil)
        let suite = "app.opal.browser.test.journal-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let storage = MemoryContextJournal()
        storage.data = Data(#"{"world":"/fixture/Application Support/\#(Self.formerFolder)|\#(Self.formerFolder)","fields":{},"created":[],"tombstones":{},"syncConflicts":{},"syncImages":{},"acceptedSync":{}}"#.utf8)
        let opal = ContextPrivacy(root: root, settings: settings, storage: storage, stores: ContextPrivacyTests.Fixture().stores,
                                  name: "Opal", oldName: Self.formerFolder)
        #expect(opal.journalReadable)
        // Another world's journal is still not this one's.
        let elsewhere = ContextPrivacy(root: root, settings: settings, storage: storage, stores: ContextPrivacyTests.Fixture().stores,
                                       name: "Opal", oldName: "Opal")
        #expect(!elsewhere.journalReadable)
    }
}
