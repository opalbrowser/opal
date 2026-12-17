import Foundation
import SQLite3
import Testing
@testable import Opal

/// Zen's spaces, pinned tabs, folders and Essentials, read from files made
/// here in each shape Zen has kept them. Never a real profile. The fixtures
/// and what they check are adapted from Search's
/// Tests/SearchTests/ZenImportTests.swift, Copyright (c) 2026 Office
/// Commun, MIT (THIRD_PARTY_NOTICES.md).
struct ZenImportTests {
    // MARK: - mozLz4

    /// A .jsonlz4 the simplest valid way: one LZ4 block of literals only.
    static func mozlz4(_ plain: Data) -> Data {
        var out = Data(MozLz4.magic)
        let n = plain.count
        out.append(contentsOf: [UInt8(n & 255), UInt8(n >> 8 & 255), UInt8(n >> 16 & 255), UInt8(n >> 24 & 255)])
        if n < 15 {
            out.append(UInt8(n << 4))
        } else {
            out.append(0xF0)
            var rest = n - 15
            while rest >= 255 { out.append(255); rest -= 255 }
            out.append(UInt8(rest))
        }
        out.append(plain)
        return out
    }

    static func mozlz4(json: Any) throws -> Data { mozlz4(try JSONSerialization.data(withJSONObject: json)) }

    @Test func mozLz4UnpacksLiteralsAndMatches() {
        let text = Data(String(repeating: "zen spaces ", count: 100).utf8)
        #expect(MozLz4.decode(Self.mozlz4(text)) == text)
        // "abcd", then eight bytes copied from four back, then five literals.
        var packed = Data(MozLz4.magic) + Data([17, 0, 0, 0])
        packed += Data([0x44]) + Data("abcd".utf8) + Data([4, 0])
        packed += Data([0x50]) + Data("XYZWV".utf8)
        #expect(MozLz4.decode(packed) == Data("abcdabcdabcdXYZWV".utf8))
    }

    @Test func mozLz4RefusesWhatIsNotOne() {
        let good = Self.mozlz4(Data("{\"spaces\":[]}".utf8))
        #expect(MozLz4.decode(Data("not a session".utf8)) == nil)
        #expect(MozLz4.decode(Data("mozLz40\0".utf8)) == nil)
        #expect(MozLz4.decode(good.prefix(good.count - 3)) == nil)
        var lying = good
        lying.replaceSubrange(8..<12, with: [0xFF, 0xFF, 0xFF, 0x7F])
        #expect(MozLz4.decode(lying) == nil)
        var short = good
        short[8] = short[8] &+ 4
        #expect(MozLz4.decode(short) == nil)
    }

    // MARK: - since window sync

    static func tab(_ url: String, _ title: String, space: String? = nil, pinned: Bool = true, essential: Bool = false,
                    group: String? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        var out: [String: Any] = ["entries": [["url": url, "title": title]], "index": 1, "pinned": pinned, "zenEssential": essential]
        if let space { out["zenWorkspace"] = space }
        if let group { out["groupId"] = group }
        return out.merging(extra) { _, new in new }
    }

    static func session() -> [String: Any] {
        [
            "spaces": [
                ["uuid": "{work}", "name": "Work", "icon": "💼",
                 "theme": ["type": "gradient", "texture": 0.5,
                           "gradientColors": [["c": [240, 160, 60], "isPrimary": false], ["c": [66, 133, 244], "isPrimary": true]]]],
                ["uuid": "{play}", "name": "Weekend", "icon": "chrome://browser/skin/zen-icons/selectable/game-controller.svg",
                 "theme": ["type": "gradient", "gradientColors": [["c": "#D04050", "isPrimary": true]]]],
                ["uuid": "{bare}", "name": "  ", "icon": ""],
            ],
            "folders": [
                ["id": "f-outer", "name": "Research", "parentId": NSNull()],
                ["id": "f-inner", "name": "Papers", "parentId": "f-outer"],
                ["id": "f-split", "name": "", "splitViewGroup": true, "parentId": "f-outer"],
                ["id": "f-live", "name": "Feed", "isLiveFolder": true],
                ["id": "loop", "splitViewGroup": true, "parentId": "loop"],
            ],
            "groups": [["id": "g-open", "name": "Reading"]],
            "tabs": [
                tab("https://mail.example/", "Mail", essential: true),
                tab("https://calendar.example/", "Calendar", essential: true),
                // The pin's own page, not wherever the tab went since; a name
                // the person gave it; a password in the address dropped.
                tab("https://docs.example/now/elsewhere", "Elsewhere", space: "{work}",
                    extra: ["_zenPinnedInitialState": ["entry": ["url": "https://user:secret@docs.example/home", "title": "Docs"]],
                            "zenStaticLabel": "My docs"]),
                tab("https://paper-one.example/", "Paper one", space: "{work}", group: "f-inner"),
                tab("https://notes.example/", "Notes", space: "{work}", group: "f-outer"),
                tab("https://left.example/", "Left", space: "{work}", group: "f-split"),
                tab("https://loop.example/", "Loop", space: "{work}", group: "loop"),
                tab("https://feed-item.example/", "Feed item", space: "{work}", group: "f-live", extra: ["zenLiveFolderItemId": "item-1"]),
                tab("https://game.example/", "Game", space: "{play}"),
                tab("javascript:alert(1)", "Script", space: "{play}"),
                tab("https://glance.example/", "Glance", space: "{play}", extra: ["zenIsGlance": true]),
                tab("https://nowhere.example/", "Lost", space: "{gone}"),
                tab("https://open.example/", "Open", space: "{work}", pinned: false, group: "g-open"),
            ],
        ]
    }

    static func source(_ fixture: ImportFixture) -> Firefox.Source {
        FirefoxImportTests.zen(fixture)
    }

    /// A Zen folder with one profile, its session file as given.
    static func profile(_ fixture: ImportFixture, _ name: String = "main.default", session: Data? = nil) throws {
        sqlite3_close(try fixture.database("Profiles/\(name)/places.sqlite", FirefoxImportTests.schema))
        if let session { try fixture.write("Profiles/\(name)/zen-sessions.jsonlz4", session) }
    }

    @Test func aSessionFileBringsSpacesPinsFoldersAndEssentials() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try Self.profile(fixture, session: Self.mozlz4(json: Self.session()))
        let places = try Zen.places(in: Self.source(fixture))
        #expect(places.map(\.name) == ["Work", "Weekend"])
        #expect(places.map(\.id) == ["Zen:{work}", "Zen:{play}"])
        #expect(places.allSatisfy { $0.shared && !$0.isProfile })

        let work = places[0]
        #expect(work.emoji == "💼")
        #expect(work.color == "4285F4")
        #expect(work.colors == ["F0A03C"])
        #expect((work.grain ?? 0) > 0)
        // The Essentials are above every space in Zen: pins of the first here.
        #expect(work.pinned.map(\.url.absoluteString) == ["https://mail.example/", "https://calendar.example/"])
        #expect(work.kept.map(\.url.absoluteString) == ["https://docs.example/home", "https://paper-one.example/", "https://notes.example/",
                                                         "https://left.example/", "https://loop.example/", "https://nowhere.example/"])
        #expect(work.kept[0].name == "My docs")
        #expect(work.kept[0].title == "Docs")
        #expect(work.kept.map(\.folder) == [nil, "Research › Papers", "Research", "Research", nil, nil])
        #expect(work.kept[1].path == ["Research", "Papers"])
        #expect(work.open.map(\.url.absoluteString) == ["https://open.example/"])
        #expect(work.open[0].folder == "Reading")

        let weekend = places[1]
        #expect(weekend.emoji == nil)
        #expect(weekend.color == "D04050")
        #expect(weekend.grain == 0)
        #expect(weekend.pinned.isEmpty)
        #expect(weekend.kept.map(\.title) == ["Game"])
    }

    /// A second profile's spaces stay apart from the first's, sign-ins and all.
    @Test func anotherProfilesSpacesKeepSignInsOfTheirOwn() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try fixture.write("profiles.ini", Data(FirefoxImportTests.ini.utf8))
        try Self.profile(fixture, "main.default-release", session: Self.mozlz4(json: Self.session()))
        var other = Self.session()
        other["spaces"] = [["uuid": "{old}", "name": "Old"]]
        try Self.profile(fixture, "old.default", session: Self.mozlz4(json: other))
        let places = try Zen.places(in: Self.source(fixture))
        #expect(places.map(\.name) == ["Work", "Weekend", "Old"])
        #expect(places.map(\.shared) == [true, true, false])
        #expect(places[2].profile == "old.default")
    }

    @Test func aTornFileIsReadFromItsCleanCopy() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try Self.profile(fixture, session: Data("mozLz40\0garbage".utf8))
        try fixture.write("Profiles/main.default/zen-sessions-backup/clean.jsonlz4", Self.mozlz4(json: Self.session()))
        #expect(try Zen.places(in: Self.source(fixture)).count == 2)
    }

    @Test func aTornFileWithNoCopySaysItIsDamaged() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try Self.profile(fixture, session: Data("mozLz40\0garbage".utf8))
        #expect(throws: TabImport.Trouble.damaged) { try Zen.places(in: Self.source(fixture)) }
    }

    @Test func noSessionAtAllSaysItIsMissing() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try Self.profile(fixture)
        #expect(throws: TabImport.Trouble.missing) { try Zen.places(in: Self.source(fixture)) }
    }

    @Test func aSessionFileThatIsALinkIsNeverFollowed() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try Self.profile(fixture)
        try fixture.write("elsewhere.jsonlz4", Self.mozlz4(json: Self.session()))
        try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("Profiles/main.default/zen-sessions.jsonlz4"),
                                                   withDestinationURL: fixture.root.appendingPathComponent("elsewhere.jsonlz4"))
        #expect(throws: TabImport.Trouble.self) { try Zen.places(in: Self.source(fixture)) }
    }

    // MARK: - before window sync

    @Test func theTablesBesideTheBookmarksAreRead() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        let db = try fixture.database("Profiles/main.default/places.sqlite", """
        CREATE TABLE zen_workspaces (id INTEGER PRIMARY KEY, uuid TEXT UNIQUE NOT NULL, name TEXT NOT NULL, icon TEXT,
          container_id INTEGER, position INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
          theme_type TEXT, theme_colors TEXT, theme_opacity REAL, theme_rotation INTEGER, theme_texture REAL);
        CREATE TABLE zen_pins (id INTEGER PRIMARY KEY, uuid TEXT UNIQUE NOT NULL, title TEXT NOT NULL, url TEXT,
          container_id INTEGER, workspace_uuid TEXT, position INTEGER NOT NULL DEFAULT 0, is_essential BOOLEAN NOT NULL DEFAULT 0,
          is_group BOOLEAN NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
          edited_title BOOLEAN NOT NULL DEFAULT 0, is_folder_collapsed BOOLEAN NOT NULL DEFAULT 0,
          folder_icon TEXT DEFAULT NULL, folder_parent_uuid TEXT DEFAULT NULL);
        INSERT INTO zen_workspaces VALUES (1, '{b}', 'Studies', '🎓', 0, 1, 2, 2, 'gradient', '[{"c":[60,180,110],"isPrimary":true}]', 0.5, 45, 0);
        INSERT INTO zen_workspaces VALUES (2, '{a}', 'Home', '🏠', 0, 0, 1, 1, NULL, NULL, NULL, NULL, NULL);
        INSERT INTO zen_pins VALUES (1, 'e1', 'Mail', 'https://mail.example/', 0, NULL, 0, 1, 0, 1, 1, 0, 0, NULL, NULL);
        INSERT INTO zen_pins VALUES (2, 'f1', 'Courses', NULL, 0, '{b}', 1, 0, 1, 1, 1, 0, 0, NULL, NULL);
        INSERT INTO zen_pins VALUES (3, 'p1', 'Lecture', 'https://lecture.example/', 0, '{b}', 2, 0, 0, 1, 1, 0, 0, NULL, 'f1');
        INSERT INTO zen_pins VALUES (4, 'p2', 'Recipes', 'https://recipes.example/', 0, '{a}', 3, 0, 0, 1, 1, 0, 0, NULL, NULL);
        INSERT INTO zen_pins VALUES (5, 'p3', 'Bad', 'file:///etc/passwd', 0, '{a}', 4, 0, 0, 1, 1, 0, 0, NULL, NULL);
        """)
        defer { sqlite3_close(db) }
        let places = try Zen.places(in: Self.source(fixture))
        #expect(places.map(\.name) == ["Home", "Studies"])
        #expect(places[0].pinned.map(\.title) == ["Mail"])
        #expect(places[0].kept.map(\.title) == ["Recipes"])
        #expect(places[1].color == "3CB46E")
        #expect(places[1].kept.map(\.folder) == ["Courses"])
    }

    @Test func theOldestKeptSpacesInAFileOfTheirOwn() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try Self.profile(fixture)
        try fixture.json("Profiles/main.default/zen-workspaces.json", ["workspaces": [["uuid": "{w}", "name": "Code", "icon": "🛠"]]])
        try fixture.write("Profiles/main.default/sessionstore.jsonlz4", Self.mozlz4(json: ["windows": [
            ["isPopup": true, "tabs": []],
            ["tabs": [Self.tab("https://github.example/", "GitHub", space: "{w}"),
                      Self.tab("https://chat.example/", "Chat", extra: ["zenEssential": "true"])]],
        ]]))
        let places = try Zen.places(in: Self.source(fixture))
        #expect(places.map(\.name) == ["Code"])
        #expect(places[0].kept.map(\.title) == ["GitHub"])
        #expect(places[0].pinned.map(\.title) == ["Chat"])
    }

    @Test func colorsAreReadInEachWayZenWritesThem() {
        #expect(Zen.hex([66, 133, 244]) == "4285F4")
        #expect(Zen.hex("#d04050") == "D04050")
        #expect(Zen.hex("rgb(255, 0, 0)") == "FF0000")
        #expect(Zen.hex([300, 1, 2]) == nil)
        #expect(Zen.hex("#12") == nil)
        #expect(Zen.hex(nil) == nil)
    }
}

/// Zen's spaces brought into a test's world: the report, a second time
/// adding nothing, and Undo Import.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct ZenBringTests {
    @Test func zenComesWithAReportAndCanBeTakenBack() throws {
        #expect(Store.testing)
        guard Store.testing else { return }
        let fixture = ImportFixture()
        try ZenImportTests.profile(fixture, session: ZenImportTests.mozlz4(json: ZenImportTests.session()))
        let source = ZenImportTests.source(fixture)
        let previous = Spaces.read(), pins = Session.read(space: Space.pinsID)
        let browser = Browser()
        let spacesWere = browser.prefs.usesSpaces
        defer {
            for space in browser.spaces where space.origin?.hasPrefix("Zen:") == true { Session.erase(space: space.id) }
            browser.prefs.usesSpaces = spacesWere
            Spaces.write(previous)
            Session.write(now: true, space: Space.pinsID, pins)
            fixture.remove()
        }
        let ledger = ImportLedger(persist: false), archive = TabArchive(persist: false)
        let places = try Zen.places(in: source)
        func bring() -> ImportBatch {
            TabBringer.run(places, withOpen: true, asSpaces: true, from: source, into: browser, ledger: ledger, archive: archive, offer: false)
        }
        let before = browser.spaces.count
        let batch = bring()
        #expect(batch.source == "Zen")
        #expect(batch.report[.spaces].added == 2)
        #expect(batch.report[.pins].added == 2)
        // Research, and Papers in it; an open tab's group is no folder kept.
        #expect(batch.report[.folders].added == 2)
        #expect(batch.report[.tabs].added == 8)
        #expect(browser.spaces.count == before + 2)
        #expect(browser.spaces.filter { $0.origin?.hasPrefix("Zen:") == true }.allSatisfy { !$0.ownSignIns })
        #expect(!bring().undoable)
        let first = try #require(ledger.undoable)
        #expect(first.id == batch.id)
        _ = browser.undoImport(first, archive: archive)
        #expect(browser.spaces.count == before)
    }
}
