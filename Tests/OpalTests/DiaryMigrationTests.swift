import DiaryStore
import Foundation
import OpalStore
import Testing
@testable import Opal

/// History's file moved to GRDB's migrations: a diary written before them
/// keeps everything it held, is copied aside once, and reports new visits.
@Suite(.serialized)
struct DiaryMigrationTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diary-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A diary as the code before GRDB left it: version 2, the threads'
    /// columns added by hand, a visit with its space, a page, its words.
    private func oldDiary(at file: URL) throws {
        let old = try #require(SQLiteConnection(path: file.path, busyTimeout: 0))
        #expect(old.exec("PRAGMA journal_mode=WAL"))
        #expect(old.exec("""
        CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT);
        INSERT INTO meta(k, v) VALUES('version', '2'), ('seeded', '1');
        CREATE TABLE visits(id INTEGER PRIMARY KEY, key TEXT NOT NULL, at REAL NOT NULL);
        CREATE INDEX visits_at ON visits(at);
        CREATE INDEX visits_key ON visits(key);
        CREATE TABLE pages(
          key TEXT PRIMARY KEY, url TEXT NOT NULL, title TEXT NOT NULL DEFAULT '', host TEXT NOT NULL,
          count INTEGER NOT NULL DEFAULT 0, last REAL NOT NULL, read REAL);
        CREATE INDEX pages_host ON pages(host);
        CREATE TABLE looks(key TEXT PRIMARY KEY, image TEXT NOT NULL);
        CREATE INDEX looks_image ON looks(image);
        CREATE VIRTUAL TABLE words USING fts5(key UNINDEXED, kind UNINDEXED, title, body, tokenize='unicode61 remove_diacritics 2');
        ALTER TABLE visits ADD COLUMN space TEXT;
        ALTER TABLE visits ADD COLUMN quiet INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE visits ADD COLUMN thread INTEGER;
        CREATE TABLE threads(
          id INTEGER PRIMARY KEY, day TEXT NOT NULL, space TEXT NOT NULL DEFAULT '', start REAL NOT NULL, end REAL NOT NULL,
          topic TEXT NOT NULL DEFAULT '', name TEXT NOT NULL DEFAULT '', done TEXT NOT NULL DEFAULT '',
          summary TEXT NOT NULL DEFAULT '', named INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE acts(id INTEGER PRIMARY KEY, key TEXT NOT NULL, at REAL NOT NULL, kind TEXT NOT NULL, words TEXT NOT NULL DEFAULT '');
        INSERT INTO pages(key, url, title, host, count, last) VALUES('example.test/sourdough', 'https://example.test/sourdough', 'Sourdough starter', 'example.test', 2, 1800000000);
        INSERT INTO visits(id, key, at, space, quiet, thread) VALUES(1, 'example.test/sourdough', 1799990000, NULL, 0, NULL);
        INSERT INTO visits(id, key, at, space, quiet, thread) VALUES(2, 'example.test/sourdough', 1800000000, '00000000-0000-0000-0000-000000000001', 0, 7);
        INSERT INTO threads(id, day, space, start, end, topic, name) VALUES(7, '2027-01-15', '', 1799990000, 1800000000, 'bread', 'Baking');
        INSERT INTO words(key, kind, title, body) VALUES('example.test/sourdough', 'page', 'Sourdough starter', 'feed the levain twice a day');
        """))
    }

    @Test func historyWrittenBeforeGRDBIsKeptAndCopiedAsideOnce() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("diary.sqlite")
        try oldDiary(at: file)

        let diary = Diary.scratch(file)
        diary.flushAtQuit()
        let copy = file.path + ".pre-grdb"
        #expect(FileManager.default.fileExists(atPath: copy))
        diary.queue.sync {
            #expect(diary.int("SELECT COUNT(*) FROM visits", []) == 2)
            #expect(diary.string("SELECT space FROM visits WHERE id = 2", []) == "00000000-0000-0000-0000-000000000001")
            #expect(diary.query("SELECT space FROM visits WHERE id = 1", []).first.map { $0[0] == nil } == true)
            #expect(diary.string("SELECT title FROM pages WHERE key = 'example.test/sourdough'", []) == "Sourdough starter")
            #expect(diary.string("SELECT key FROM words WHERE words MATCH 'levain'", []) == "example.test/sourdough")
            #expect(diary.string("SELECT name FROM threads WHERE id = 7", []) == "Baking")
            // The column the hand-made threads table lacked was added.
            #expect(diary.int("SELECT hue FROM threads WHERE id = 7", []) == 0)
            #expect(diary.meta("version") == "2" && diary.meta("seeded") == "1")
            #expect(diary.strings("SELECT identifier FROM grdb_migrations ORDER BY rowid", []) == ["diary", "threads", "visits by space"])
            #expect(diary.int("SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = 'visits_space_at'", []) == 1)
        }
        // The copy is the file as it was: both visits, no migrations table.
        let before = try #require(SQLiteConnection(path: copy, busyTimeout: 0))
        #expect(before.int("SELECT COUNT(*) FROM visits") == 2)
        #expect(before.int("SELECT COUNT(*) FROM sqlite_master WHERE name = 'grdb_migrations'") == 0)

        // Opened again, nothing is copied over the first copy or dropped.
        try FileManager.default.removeItem(atPath: copy)
        let again = Diary.scratch(file)
        again.flushAtQuit()
        #expect(!FileManager.default.fileExists(atPath: copy))
        again.queue.sync { #expect(again.int("SELECT COUNT(*) FROM visits", []) == 2) }
    }

    @Test func aNewDiaryGetsTheWholeShapeAndNoCopy() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("diary.sqlite")
        let diary = Diary.scratch(file)
        diary.flushAtQuit()
        #expect(!FileManager.default.fileExists(atPath: file.path + ".pre-grdb"))
        diary.queue.sync {
            let columns = Set(diary.query("PRAGMA table_info(visits)", []).compactMap { $0[1] as? String })
            #expect(columns == ["id", "key", "at", "space", "quiet", "thread"])
            #expect(diary.meta("version") == "2")
            #expect(diary.int("SELECT COUNT(*) FROM grdb_migrations", []) == 3)
        }
    }

    @Test func anUnshippedShapeFromBeforeVersionTwoIsStillDropped() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("diary.sqlite")
        let old = try #require(SQLiteConnection(path: file.path, busyTimeout: 0))
        #expect(old.exec("""
        CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT); INSERT INTO meta VALUES('version', '1');
        CREATE TABLE visits(id INTEGER PRIMARY KEY, url TEXT); INSERT INTO visits VALUES(1, 'https://old.test');
        """))
        let diary = Diary.scratch(file)
        diary.flushAtQuit()
        diary.queue.sync {
            #expect(diary.int("SELECT COUNT(*) FROM visits", []) == 0)
            #expect(Set(diary.query("PRAGMA table_info(visits)", []).compactMap { $0[1] as? String }).contains("key"))
        }
    }

    @Test func newVisitsAreReportedAsTheyAreCommitted() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try #require(DiaryDatabase(path: folder.appendingPathComponent("diary.sqlite").path))
        try database.migrate()
        let heard = Heard()
        let watching = try #require(database.observeVisits { heard.add() })
        defer { watching.cancel() }
        #expect(database.run("INSERT INTO visits(key, at) VALUES(?, ?)", ["a.test", 1.0]))
        #expect(database.run("INSERT INTO pages(key, url, host, last) VALUES(?, ?, ?, ?)", ["a.test", "https://a.test", "a.test", 1.0]))
        let end = Date().addingTimeInterval(2)
        while heard.count == 0 && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        #expect(heard.count == 1)
        #expect(database.lastInsertRowID > 0)
    }

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.lock(); n += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    }
}
