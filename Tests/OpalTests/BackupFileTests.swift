import Foundation
import Testing
@testable import Opal

/// A backup as one file (BackupFile): a dated copy zipped to where its
/// owner said, and such a file taken in as one more copy to restore. A file
/// from outside is anybody's: what it may hold is a copy's own files and
/// nothing else, and one that holds more leaves nothing behind. Each in a
/// folder of its own: nothing here touches the test world's files.
struct BackupFileTests {
    private struct World {
        let root: URL
        let data: URL
        let backups: URL
        /// Where a file is unzipped, here a folder nothing else uses.
        let scratch: URL
        let personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)
        let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)

        func file(_ name: String) -> URL { data.appendingPathComponent(name) }

        func row(_ space: Space) -> String {
            space.id == Space.firstID ? "session.json" : "session-\(space.id.uuidString).json"
        }

        /// The list of spaces and a row of each, as bytes.
        func list() throws -> Data { try JSONEncoder().encode([personal, work]) }

        func tabs(_ space: Space, pins: Int = 0, tabs: Int = 1) throws -> Data {
            var entries: [Session.Entry] = []
            for n in 0..<pins { entries.append(.init(url: "https://\(space.name.lowercased()).test/pin/\(n)", title: "Pin \(n)", pin: "\(n)")) }
            for n in 0..<tabs { entries.append(.init(url: "https://\(space.name.lowercased()).test/tab/\(n)", title: "Tab \(n)")) }
            return try JSONEncoder().encode(Session.Shape(tabs: entries, active: 0))
        }

        /// What a copy holds, by name: two spaces, Work with two pins and four tabs.
        func files() throws -> [(name: String, data: Data)] {
            [("spaces.json", try list()), ("session.json", try tabs(personal, tabs: 2)), (row(work), try tabs(work, pins: 2, tabs: 4))]
        }

        /// The same, in a folder.
        func fill(_ folder: URL) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in try files() { try file.data.write(to: folder.appendingPathComponent(file.name)) }
        }

        func names(_ folder: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        }
    }

    private func world(_ body: (World) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-file-\(UUID())")
        let world = World(root: root, data: root.appendingPathComponent("data"), backups: root.appendingPathComponent("data/Backups"),
                          scratch: root.appendingPathComponent("scratch"))
        for folder in [world.data, world.scratch] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        try body(world)
    }

    private func noon(minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!.addingTimeInterval(Double(minute) * 60)
    }

    private func mode(_ url: URL) -> Int? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue
    }

    /// A folder zipped as an export zips a copy: its files and nothing
    /// of this Mac's about them.
    private func ditto(_ folder: URL, to zip: URL) throws {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", folder.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)
    }

    /// A zip made by hand, each file stored as it is, so that a name can be
    /// one no tool would write.
    private func zip(_ files: [(name: String, data: Data)], lying: (name: String, holds: Data, says: Int)? = nil) -> Data {
        func two(_ value: Int) -> [UInt8] { [UInt8(value & 0xff), UInt8(value >> 8 & 0xff)] }
        func four(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(value >> (8 * $0) & 0xff) } }
        func sum(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xffff_ffff
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 }
            }
            return ~crc
        }
        var out = Data(), directory = Data()
        for file in files {
            let name = Array(file.name.utf8), size = UInt32(file.data.count), at = UInt32(out.count)
            // Version 2.0, no flags, stored, no time or date, then the sum, both sizes and the name's length.
            let entry = two(20) + two(0) + two(0) + two(0) + two(0) + four(sum(file.data)) + four(size) + four(size) + two(name.count) + two(0)
            out.append(contentsOf: [0x50, 0x4b, 3, 4] + entry + name)
            out.append(file.data)
            directory.append(contentsOf: [0x50, 0x4b, 1, 2] + two(20) + entry + two(0) + two(0) + two(0) + four(0) + four(at) + name)
        }
        var count = files.count
        if let lying, let packed = try? (lying.holds as NSData).compressed(using: .zlib) as Data {
            // Deflated, and said to unzip to `says` bytes whatever it holds.
            let name = Array(lying.name.utf8), at = UInt32(out.count)
            let entry = two(20) + two(0) + two(8) + two(0) + two(0) + four(sum(lying.holds)) + four(UInt32(packed.count))
                + four(UInt32(lying.says)) + two(name.count) + two(0)
            out.append(contentsOf: [0x50, 0x4b, 3, 4] + entry + name)
            out.append(packed)
            directory.append(contentsOf: [0x50, 0x4b, 1, 2] + two(20) + entry + two(0) + two(0) + two(0) + four(0) + four(at) + name)
            count += 1
        }
        let start = UInt32(out.count)
        out.append(directory)
        out.append(contentsOf: [0x50, 0x4b, 5, 6] + two(0) + two(0) + two(count) + two(count)
            + four(UInt32(directory.count)) + four(start) + two(0))
        return out
    }

    /// Refused for `why`, with nothing copied and nothing left where it was unzipped.
    private func refused(_ file: URL, _ why: BackupFile.Refused, in world: World, _ what: Comment) {
        #expect(throws: why, what) { try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch) }
        #expect(world.names(world.backups).isEmpty, what)
        #expect(world.names(world.scratch).isEmpty, what)
    }

    // MARK: out and back

    @Test func anExportedFileComesBackAsThePointItWas() throws {
        try world { world in
            try world.fill(world.data)
            // Beside them, and none of a backup's business.
            try Data("[]".utf8).write(to: world.file("history.json"))
            let file = world.root.appendingPathComponent("Opal Backup 2026-06-01.\(BackupFile.ext)")
            try BackupFile.export(to: file, from: world.data, into: world.backups, now: noon(), scratch: world.scratch)
            #expect(world.names(world.scratch).isEmpty)
            // The copy it was zipped from is one of the list.
            let point = try #require(Backups.list(in: world.backups).first)
            #expect(point.reason == .export)
            #expect(world.names(world.backups) == [point.id])

            // On another Mac, with a sidebar of its own.
            let other = world.root.appendingPathComponent("other"), backups = other.appendingPathComponent("Backups")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try JSONEncoder().encode([world.personal]).write(to: other.appendingPathComponent("spaces.json"))
            try world.tabs(world.personal, tabs: 7).write(to: other.appendingPathComponent("session.json"))

            let name = try BackupFile.take(file, into: backups, now: noon(minute: 5), scratch: world.scratch)
            #expect(world.names(world.scratch).isEmpty)
            let taken = backups.appendingPathComponent(name)
            #expect(world.names(backups) == [name])
            #expect(Backups.held(by: taken) == Backups.held(by: point.url))
            #expect(world.names(taken) == world.names(point.url))
            for held in world.names(taken) {
                #expect(try Data(contentsOf: taken.appendingPathComponent(held)) == Data(contentsOf: world.file(held)), "\(held)")
                #expect(mode(taken.appendingPathComponent(held)) == 0o600, "\(held)")
            }
            #expect(Backups.holds(taken) == Backups.Holds(spaces: 2, pinned: 2, tabs: 6))
            #expect(Backups.holds(taken) == Backups.holds(point.url))
            // For this account only, as the copies the browser takes are.
            #expect(mode(backups) == 0o700)
            #expect(mode(taken) == 0o700)

            // It is restored as any copy is: asked for, and done at the next launch.
            let listed = try #require(Backups.list(in: backups).first { $0.id == name })
            #expect(Backups.ask(listed, backups: backups, now: noon(minute: 6)))
            let suite = "app.opal.browser.test.backup-file-\(UUID().uuidString)"
            let settings = try #require(UserDefaults(suiteName: suite))
            defer { settings.removePersistentDomain(forName: suite) }
            #expect(Backups.restoreAtLaunch(to: other, backups: backups, settings: settings, now: noon(minute: 7)) == taken)
            #expect(Backups.outcome(in: backups)?.restored == true)
            #expect(SpaceRecovery.read(at: other.appendingPathComponent("spaces.json")) == [world.personal, world.work])
            for held in try world.files().map(\.name) {
                #expect(try Data(contentsOf: other.appendingPathComponent(held)) == Data(contentsOf: world.file(held)), "\(held)")
            }
        }
    }

    @MainActor
    @Test func anImportedPointIsListedAsFromAFile() throws {
        try world { world in
            let file = world.root.appendingPathComponent("a.\(BackupFile.ext)")
            try zip(try world.files()).write(to: file)
            let name = try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch)
            #expect(name == Backups.stamp(noon()) + "-from-a-file")
            let listed = Backups.list(in: world.backups)
            #expect(listed.map(\.id) == [name])
            #expect(listed.first?.reason == .imported)
            #expect(listed.first?.date == noon())
            #expect(RestoreData.why(.imported) == "From a file")
            #expect(RestoreData.why(.export) == "Exported")
            // The same file again, the same second: a copy of its own beside the first.
            let again = try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch)
            #expect(again == name + "-2")
            #expect(Backups.list(in: world.backups).map(\.reason) == [.imported, .imported])
            // A name a restore at launch takes: a folder in Backups, nothing more.
            for name in [name, again] { #expect(!name.contains("/") && !name.hasPrefix(".")) }
        }
    }

    // MARK: from Settings (Export Backup…, Restore Backup…)

    @MainActor
    @Test func exportingSaysHowItWent() throws {
        try world { world in
            #expect(RestoreData.fileName(noon()) == "Opal Backup 2026-06-01.opalbackup")
            let file = world.root.appendingPathComponent(RestoreData.fileName(noon()))
            // Nothing to export yet: said, and no file left where one was asked for.
            let none = RestoreData.exported(to: file, from: world.data, into: world.backups, now: noon())
            #expect(none.words == "Couldn’t write the file")
            #expect(!FileManager.default.fileExists(atPath: file.path))
            try world.fill(world.data)
            let said = RestoreData.exported(to: file, from: world.data, into: world.backups, now: noon())
            #expect(said.words == "Backup exported")
            #expect(BackupFile.listed(in: try Data(contentsOf: file))?.map(\.name).sorted() == (try world.files()).map(\.name).sorted())
        }
    }

    @MainActor
    @Test func aFileChosenBecomesARowToAskAbout() throws {
        try world { world in
            let file = world.root.appendingPathComponent("a.\(BackupFile.ext)")
            try zip(try world.files()).write(to: file)
            let taken = RestoreData.take(file: file, into: world.backups, now: noon())
            let point = try #require(Backups.list(in: world.backups).first)
            #expect(point.reason == .imported)
            #expect(taken == .row(RestoreData.Row(point: point, holds: Backups.Holds(spaces: 2, pinned: 2, tabs: 6))))

            // Another kind of file, or one too large: no backup of Opal's.
            #expect(RestoreData.notABackup == "This file is not an Opal backup.")
            try Data("This is not a backup.".utf8).write(to: file)
            #expect(RestoreData.take(file: file, into: world.backups, now: noon(minute: 1)) == .notABackup)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(BackupFile.limit + 1))
            try handle.close()
            #expect(RestoreData.take(file: file, into: world.backups, now: noon(minute: 2)) == .notABackup)
            #expect(Backups.list(in: world.backups).map(\.id) == [point.id])

            // A backup with nowhere to be copied to is not called something else.
            try zip(try world.files()).write(to: file)
            let blocked = world.root.appendingPathComponent("blocked")
            try Data("in the way".utf8).write(to: blocked)
            #expect(RestoreData.take(file: file, into: blocked.appendingPathComponent("Backups"), now: noon()) == .notTaken)
        }
    }

    // MARK: a backup opened from the Finder

    private static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Among the files macOS hands Opal to open, the backup is told from
    /// the pages: by its extension, whatever its case, and only a file.
    @Test func aBackupAmongOpenedFilesIsFound() {
        let page = URL(fileURLWithPath: "/tmp/a/page.html")
        let backup = URL(fileURLWithPath: "/tmp/a/Opal Backup 2026-12-12.opalbackup")
        #expect(Links.backup(in: [page, backup, URL(fileURLWithPath: "/tmp/a/link.webloc")]) == backup)
        #expect(Links.backup(in: [URL(fileURLWithPath: "/tmp/a/OLD.OPALBACKUP")])?.lastPathComponent == "OLD.OPALBACKUP")
        #expect(Links.backup(in: [page]) == nil)
        #expect(Links.backup(in: []) == nil)
        #expect(Links.backup(in: [URL(string: "https://example.com/a.opalbackup")!]) == nil, "an address is no file")
        #expect(Links.backup(in: [URL(fileURLWithPath: "/tmp/a/opalbackup")]) == nil, "a name is no extension")
    }

    /// Review Focus 1: a backup from the Finder is anybody's file. What is
    /// done with it before the question is what Restore Backup… does with a
    /// file chosen: it becomes one more copy in the list, a row to ask
    /// about. No restore is asked for, and the sidebar's files are as they
    /// were.
    @MainActor
    @Test func aBackupFromTheFinderAsksBeforeItRestores() throws {
        try world { world in
            try world.fill(world.data)
            let before = try (try world.files()).map { try Data(contentsOf: world.file($0.name)) }
            let file = world.root.appendingPathComponent("From Somebody.\(BackupFile.ext)")
            try zip([("spaces.json", try world.list()), ("session.json", try world.tabs(world.personal, tabs: 9))]).write(to: file)

            let opened = try #require(Links.backup(in: [file]))
            let taken = RestoreData.take(file: opened, into: world.backups, now: noon())
            let point = try #require(Backups.list(in: world.backups).first)
            #expect(point.reason == .imported)
            #expect(taken == .row(RestoreData.Row(point: point, holds: Backups.Holds(spaces: 2, pinned: 0, tabs: 9))), "a row to ask about")
            #expect(Backups.pending(in: world.backups) == nil, "no restore asked for")
            let after = try (try world.files()).map { try Data(contentsOf: world.file($0.name)) }
            #expect(after == before, "the sidebar is as it was")
            #expect(world.names(world.data).filter { $0 != "Backups" } == (try world.files()).map(\.name).sorted())
        }
    }

    /// A file under a backup's name that is none: said, and nothing kept
    /// of it, no copy in the list and no restore asked for.
    @MainActor
    @Test func aFileThatIsNoBackupSaysSoAndChangesNothing() throws {
        try world { world in
            try world.fill(world.data)
            let before = try (try world.files()).map { try Data(contentsOf: world.file($0.name)) }
            let file = world.root.appendingPathComponent("Not One.\(BackupFile.ext)")
            try Data("<html>hello</html>".utf8).write(to: file)

            let opened = try #require(Links.backup(in: [file]))
            #expect(RestoreData.take(file: opened, into: world.backups, now: noon()) == .notABackup)
            #expect(RestoreData.notABackup == "This file is not an Opal backup.")
            #expect(Backups.list(in: world.backups).isEmpty)
            #expect(Backups.pending(in: world.backups) == nil)
            let after = try (try world.files()).map { try Data(contentsOf: world.file($0.name)) }
            #expect(after == before, "the sidebar is as it was")
            #expect(world.names(world.data).filter { $0 != "Backups" } == (try world.files()).map(\.name).sorted())
        }
    }

    /// The app says the file type is its own, so the Finder opens a
    /// .opalbackup in Opal: an exported type, and a document type that
    /// owns it. Read from the plist build.sh writes.
    @Test func theBundleDeclaresTheBackupType() throws {
        let script = try String(contentsOf: Self.root.appendingPathComponent("build.sh"), encoding: .utf8)
        let exported = try #require(script.range(of: "<key>UTExportedTypeDeclarations</key>"), "no exported type")
        let types = try #require(script.range(of: "<key>CFBundleDocumentTypes</key>"))
        let declared = script[exported.upperBound...].prefix(1200)
        #expect(declared.contains("<key>UTTypeIdentifier</key><string>app.opal.browser.backup</string>"))
        #expect(declared.contains("<string>public.data</string>"))
        #expect(declared.contains("<string>\(BackupFile.ext)</string>"))
        let documents = script[types.upperBound...].prefix(1400)
        #expect(documents.contains("<string>app.opal.browser.backup</string>"))
        #expect(documents.contains("<key>LSHandlerRank</key><string>Owner</string>"))
        // Pages stay as they were: Opal views them and claims no rank.
        #expect(documents.contains("<string>public.html</string>"))
    }

    // MARK: a file from outside

    @Test func aBackupFileWithALinkOrAStrayNameIsRefused() throws {
        try world { world in
            let good = try world.files()
            let file = world.root.appendingPathComponent("hostile.\(BackupFile.ext)")

            // A link where a file of the copy goes, to a list that reads.
            let linked = world.root.appendingPathComponent("linked")
            try world.fill(linked)
            let elsewhere = world.root.appendingPathComponent("elsewhere.json")
            try FileManager.default.moveItem(at: linked.appendingPathComponent("spaces.json"), to: elsewhere)
            try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("spaces.json"), withDestinationURL: elsewhere)
            try ditto(linked, to: file)
            // Nothing else about it is wrong: every name is a copy's own.
            #expect(BackupFile.listed(in: try Data(contentsOf: file))?.map(\.name).sorted() == good.map(\.name).sorted())
            refused(file, .notABackup, in: world, "a link")

            // A file no copy holds, a folder, and a copy inside a folder.
            let climbed = "climbed-\(UUID().uuidString).json"
            let stray: [(String, [(name: String, data: Data)])] = [
                ("a stray name", good + [("history.json", Data("[]".utf8))]),
                ("a last good copy", good + [("session.json.previous", good[1].data)]),
                ("a hidden file", good + [(".session.json", good[1].data)]),
                ("a folder", good.map { ("Backup/" + $0.name, $0.data) }),
                ("a file in a folder", good + [("Unclean/session.json", good[1].data)]),
                // Paths that climb out, one of them a name a copy may hold.
                ("a path that climbs out", good + [("../\(climbed)", Data("{}".utf8))]),
                ("a path that climbs far out", good + [("../../../../\(climbed)", Data("{}".utf8))]),
                ("a row that climbs out", Array(good.dropLast()) + [("../" + good[2].name, good[2].data)]),
                ("a row's name with a way out in it", good + [("session-x/../../\(climbed)", Data("{}".utf8))]),
                ("a path from the root", good + [(world.root.appendingPathComponent(climbed).path, Data("{}".utf8))]),
            ]
            for (what, files) in stray {
                try zip(Array(files)).write(to: file)
                refused(file, .notABackup, in: world, "\(what)")
                // Nothing landed anywhere up from where it was unzipped.
                for folder in [world.scratch, world.root, world.root.deletingLastPathComponent()] {
                    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(climbed).path), "\(what)")
                }
            }

            // What was unzipped is looked at again before any of it is copied.
            #expect(throws: BackupFile.Refused.notABackup) { try BackupFile.check(linked) }
            let nested = world.root.appendingPathComponent("nested")
            try world.fill(nested)
            try world.fill(nested.appendingPathComponent("session-folder.json"))
            #expect(throws: BackupFile.Refused.notABackup) { try BackupFile.check(nested) }

            // The same files with nothing stray among them are a backup.
            try zip(good).write(to: file)
            #expect(try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch) == Backups.stamp(noon()) + "-from-a-file")
        }
    }

    /// A name twice in the list: which of the two the copy would hold is
    /// the unzipper's to say, so neither is taken.
    @Test func aFileThatNamesAFileTwiceIsRefused() throws {
        try world { world in
            let good = try world.files()
            let file = world.root.appendingPathComponent("twice.\(BackupFile.ext)")
            try zip(good + [("session.json", try world.tabs(world.personal, tabs: 7))]).write(to: file)
            refused(file, .notABackup, in: world, "a name twice")
        }
    }

    /// A file that unzips to more than it says is refused as it is read:
    /// what is written is never more than the list promised. One that says
    /// the truth, packed the same way, is a backup.
    @Test func aFileThatHoldsMoreThanItSaysIsRefused() throws {
        try world { world in
            let good = try world.files()
            let file = world.root.appendingPathComponent("more.\(BackupFile.ext)")
            let big = Data(repeating: 0x20, count: 4 * 1024 * 1024)
            try zip(Array(good.dropLast()), lying: (good[2].name, big, 64)).write(to: file)
            refused(file, .notABackup, in: world, "four megabytes said to be sixty-four bytes")
            try zip(Array(good.dropLast()), lying: (good[2].name, good[2].data, good[2].data.count)).write(to: file)
            #expect(try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch) == Backups.stamp(noon()) + "-from-a-file")
        }
    }

    /// Every file a copy's own, and what they say no Opal wrote: windows
    /// by the thousand, a count that cannot be counted past, an address a
    /// row never holds. Restored, any of them would meet every launch.
    @Test func aFileWithValuesNoOpalWroteIsRefused() throws {
        try world { world in
            let good = try world.files()
            let file = world.root.appendingPathComponent("values.\(BackupFile.ext)")
            func windows(_ open: Int) throws -> Data {
                try JSONSerialization.data(withJSONObject: ["open": (0..<open).map { _ in UUID().uuidString }, "closed": [String]()])
            }
            func row(_ tab: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: ["tabs": [tab], "active": 0]) }
            let hostile: [(String, [(name: String, data: Data)])] = [
                ("windows by the thousand", good + [("windows.json", try windows(5000))]),
                ("a visit count past counting", [good[0], ("session.json", try row(["url": "https://a.test/", "title": "A", "visits": Int.max])), good[2]]),
                ("a visit count under none", [good[0], ("session.json", try row(["url": "https://a.test/", "title": "A", "visits": -4])), good[2]]),
                ("an address a row never holds", [good[0], ("session.json", try row(["url": "javascript:alert(1)", "title": "A"])), good[2]]),
                ("tabs by the ten thousand", [good[0], ("session.json", try JSONSerialization.data(withJSONObject: [
                    "tabs": (0..<20_000).map { ["url": "https://a.test/\($0)", "title": "A"] }, "active": 0,
                ])), good[2]]),
            ]
            for (what, files) in hostile {
                try zip(files).write(to: file)
                refused(file, .notABackup, in: world, "\(what)")
            }
            // A few windows and a count of visits are a backup's own.
            try zip([good[0], ("session.json", try row(["url": "https://a.test/", "title": "A", "visits": 12])), good[2],
                     ("windows.json", try windows(3))]).write(to: file)
            #expect(try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch) == Backups.stamp(noon()) + "-from-a-file")
        }
    }

    /// Where a space searches is not a file's to say: a results page of
    /// its own named in one is left behind, and the space searches as
    /// Settings says. One of the engines Opal lists comes along.
    @Test func aSpacesOwnSearchAddressIsNotTakenFromAFile() throws {
        try world { world in
            var work = world.work, personal = world.personal
            work.search = Engine.custom.rawValue
            work.searchCustom = "https://example.net/?q=%s"
            personal.search = Engine.allCases.first { $0 != .custom }?.rawValue
            let file = world.root.appendingPathComponent("search.\(BackupFile.ext)")
            let good = try world.files()
            try zip([("spaces.json", try JSONEncoder().encode([personal, work])), good[1], good[2]]).write(to: file)
            let name = try BackupFile.take(file, into: world.backups, now: noon(), scratch: world.scratch)
            let taken = try JSONDecoder().decode([Space].self, from: Data(contentsOf: world.backups.appendingPathComponent(name).appendingPathComponent("spaces.json")))
            #expect(taken.map(\.name) == ["Personal", "Work"])
            #expect(taken[1].search == nil && taken[1].searchCustom == nil)
            #expect(taken[0].search == personal.search)
        }
    }

    /// An export that cannot be put where it was asked for leaves the file
    /// that was there: last week's is not lost for this week's failing.
    @Test func anExportThatCannotBeWrittenLeavesTheFileThatWasThere() throws {
        try world { world in
            try world.fill(world.data)
            let file = world.root.appendingPathComponent("kept.\(BackupFile.ext)")
            try Data("last week's".utf8).write(to: file)
            #expect(throws: CocoaError.self) {
                try BackupFile.export(to: file, from: world.data, into: world.backups, now: noon(), scratch: world.scratch) { _, _ in
                    throw CocoaError(.fileWriteOutOfSpace)
                }
            }
            #expect(try Data(contentsOf: file) == Data("last week's".utf8))
            // And one that can be written takes its place.
            try BackupFile.export(to: file, from: world.data, into: world.backups, now: noon(minute: 1), scratch: world.scratch)
            #expect(BackupFile.listed(in: try Data(contentsOf: file))?.isEmpty == false)
        }
    }

    @Test func aFileTooLargeIsRefused() throws {
        try world { world in
            let file = world.root.appendingPathComponent("large.\(BackupFile.ext)")
            // A sidebar is well under a megabyte: a few of them, no more.
            #expect(BackupFile.limit <= 8 * 1024 * 1024)
            // The file itself, never opened: a byte over.
            try zip(try world.files()).write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(BackupFile.limit + 1))
            try handle.close()
            refused(file, .tooLarge, in: world, "a file over the limit")

            // A small file that says it unzips to more.
            let big = world.root.appendingPathComponent("big")
            try world.fill(big)
            let row = big.appendingPathComponent("session-\(UUID().uuidString).json")
            #expect(FileManager.default.createFile(atPath: row.path, contents: nil))
            let grown = try FileHandle(forWritingTo: row)
            try grown.truncate(atOffset: UInt64(BackupFile.limit))
            try grown.close()
            try FileManager.default.removeItem(at: file)
            try ditto(big, to: file)
            #expect(BackupFile.listed(in: try Data(contentsOf: file))?.count == 4)
            // Asked of the disk: the URL still answers with the size it had.
            let size = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)
            #expect(size.intValue < BackupFile.limit / 16)
            refused(file, .tooLarge, in: world, "a file that unzips to more than the limit")

            // And what was unzipped is measured, whatever the file said.
            #expect(throws: BackupFile.Refused.tooLarge) { try BackupFile.check(big) }
        }
    }

    @Test func aFileThatIsNoZipIsRefused() throws {
        try world { world in
            let file = world.root.appendingPathComponent("not.\(BackupFile.ext)")
            refused(file, .notABackup, in: world, "no file at all")
            let none: [(String, Data)] = [
                ("an empty file", Data()), ("words", Data("This is not a backup.".utf8)),
                ("a list of spaces", try world.list()),
                ("a zip cut short", zip(try world.files()).prefix(200)),
                ("a zip's first bytes and nothing after", Data([0x50, 0x4b, 3, 4] + [UInt8](repeating: 0, count: 64))),
            ]
            for (what, bytes) in none {
                try bytes.write(to: file)
                refused(file, .notABackup, in: world, "\(what)")
            }
            // A folder under a backup's name.
            try FileManager.default.removeItem(at: file)
            try world.fill(file)
            refused(file, .notABackup, in: world, "a folder")
            try FileManager.default.removeItem(at: file)

            // A zip of a copy's files with no row that reads: nothing to restore.
            let good = try world.files()
            let unread: [(String, [(name: String, data: Data)])] = [
                ("no file", []), ("a list and no row", [good[0]]),
                ("rows that do not read", [good[0], ("session.json", Data("{\"tabs\": [".utf8))]),
            ]
            for (what, files) in unread {
                try zip(files).write(to: file)
                refused(file, .notABackup, in: world, "\(what)")
            }
        }
    }
}
