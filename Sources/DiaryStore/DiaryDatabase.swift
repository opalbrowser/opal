import Foundation
internal import GRDB
import OpalStore
import os

// The diary's file through GRDB (groue/GRDB.swift, MIT). The diary keeps its
// own serial queue and its SQL; what GRDB adds is the schema kept by
// migrations, each run once and recorded, so a change of shape never drops
// what the file held (the diary used to drop every table whenever its
// version mark changed), and observation, so a list of visits can stay
// current while it is open.
//
// It answers in the shapes the diary has always read (OpalStore's
// SQLiteRow: Int64, Double, String, Data or nil, by place or by name).
//
// A module of its own so GRDB's SQL operators (==, &&, + on expressions)
// stay here: the browser's own code never imports GRDB, and its long
// expressions type-check as they did.

public final class DiaryDatabase: @unchecked Sendable {
    let queue: DatabaseQueue
    private static let log = Logger(subsystem: "app.opal.browser", category: "diary")

    public init?(path: String) {
        var config = Configuration()
        // Waited for while it opens, when a reader may be looking in as the
        // file is made: an error here cost a run its history. Once open, a
        // file another process holds is an error, not a wait (`migrate`).
        config.busyMode = .timeout(DiaryDatabase.waits)
        // The diary opens and closes its own transactions, a BEGIN and a
        // COMMIT each its own call on its one queue, as it always has.
        config.allowsUnsafeTransactions = true
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA journal_mode=WAL")
            try db.execute(sql: "PRAGMA synchronous=NORMAL")
        }
        do { queue = try DiaryDatabase.opened(path, config) } catch {
            Self.log.error("diary: could not open: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// How long opening waits for a file in use.
    private static let waits: TimeInterval = 3

    /// The file opened, and opened again when something reading it at that
    /// moment got in the way. One not in the write-ahead log yet, a new
    /// one, is refused the switch to it at once while anything reads it,
    /// whatever wait was asked for (SQLite calls no busy handler there);
    /// and a reader letting go takes the log's files from under an open,
    /// which then fails as a disk would: worth a few more tries, not the
    /// whole wait, since a disk that does fail goes on failing.
    private static func opened(_ path: String, _ config: Configuration) throws -> DatabaseQueue {
        let until = Date().addingTimeInterval(waits)
        var failures = 0
        while true {
            do { return try DatabaseQueue(path: path, configuration: config) } catch let error as DatabaseError {
                switch error.resultCode {
                case .SQLITE_BUSY where Date() < until: break
                case .SQLITE_IOERR where failures < 20, .SQLITE_CANTOPEN where failures < 20: failures += 1
                default: throw error
                }
                usleep(5_000)
            }
        }
    }

    // MARK: - the schema

    /// Every shape the diary has had, in order. A file made before GRDB
    /// already has the first two (made then by `CREATE … IF NOT EXISTS` and
    /// columns added by hand): those run as no-ops on it and are recorded,
    /// and it carries on from there with everything it held.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("diary") { db in
            try db.execute(sql: "CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT)")
            // A shape from before version 2 was never shipped: dropped, as
            // the diary always did. Version 2 is where migrations begin.
            if let version = try String.fetchOne(db, sql: "SELECT v FROM meta WHERE k = 'version'"), version != "2" {
                try db.execute(sql: """
                DROP TABLE IF EXISTS visits; DROP TABLE IF EXISTS trails; DROP TABLE IF EXISTS passages;
                DROP TABLE IF EXISTS chunks; DROP TABLE IF EXISTS pages; DROP TABLE IF EXISTS words;
                DELETE FROM meta;
                """)
            }
            try db.execute(sql: "INSERT OR REPLACE INTO meta(k, v) VALUES('version', '2')")
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS visits(id INTEGER PRIMARY KEY, key TEXT NOT NULL, at REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS visits_at ON visits(at);
            CREATE INDEX IF NOT EXISTS visits_key ON visits(key);
            CREATE TABLE IF NOT EXISTS pages(
              key TEXT PRIMARY KEY, url TEXT NOT NULL, title TEXT NOT NULL DEFAULT '', host TEXT NOT NULL,
              count INTEGER NOT NULL DEFAULT 0, last REAL NOT NULL, read REAL);
            CREATE INDEX IF NOT EXISTS pages_host ON pages(host);
            CREATE TABLE IF NOT EXISTS looks(key TEXT PRIMARY KEY, image TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS looks_image ON looks(image);
            CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(
              key UNINDEXED, kind UNINDEXED, title, body, tokenize='unicode61 remove_diacritics 2');
            """)
        }
        // Day threads (DiaryThreads.swift): each visit's space, whether an
        // agent made it, and its thread; the threads and what you did.
        migrator.registerMigration("threads") { db in
            let visits = Set(try db.columns(in: "visits").map(\.name))
            if !visits.contains("space") { try db.execute(sql: "ALTER TABLE visits ADD COLUMN space TEXT") }
            if !visits.contains("quiet") { try db.execute(sql: "ALTER TABLE visits ADD COLUMN quiet INTEGER NOT NULL DEFAULT 0") }
            if !visits.contains("thread") { try db.execute(sql: "ALTER TABLE visits ADD COLUMN thread INTEGER") }
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS visits_thread ON visits(thread);
            CREATE TABLE IF NOT EXISTS threads(
              id INTEGER PRIMARY KEY, day TEXT NOT NULL, space TEXT NOT NULL DEFAULT '', start REAL NOT NULL, end REAL NOT NULL,
              topic TEXT NOT NULL DEFAULT '', name TEXT NOT NULL DEFAULT '', done TEXT NOT NULL DEFAULT '',
              summary TEXT NOT NULL DEFAULT '', named INTEGER NOT NULL DEFAULT 0, hue INTEGER NOT NULL DEFAULT 0);
            CREATE INDEX IF NOT EXISTS threads_day ON threads(day);
            CREATE TABLE IF NOT EXISTS acts(id INTEGER PRIMARY KEY, key TEXT NOT NULL, at REAL NOT NULL, kind TEXT NOT NULL, words TEXT NOT NULL DEFAULT '');
            CREATE INDEX IF NOT EXISTS acts_key ON acts(key);
            """)
            if !Set(try db.columns(in: "threads").map(\.name)).contains("hue") {
                try db.execute(sql: "ALTER TABLE threads ADD COLUMN hue INTEGER NOT NULL DEFAULT 0")
            }
        }
        // History by profile (A10): a space's visits, newest first.
        migrator.registerMigration("visits by space") { db in
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS visits_space_at ON visits(space, at)")
        }
        return migrator
    }

    /// Brings the file to the newest shape. A file that held history before
    /// GRDB looked after it is copied whole beside it first, once
    /// (`<file>.pre-grdb`), through SQLite's own backup, so pages still in
    /// the write-ahead log come along.
    public func migrate(keepingCopyAt copy: String? = nil) throws {
        if let copy, !FileManager.default.fileExists(atPath: copy) {
            let before = try queue.read { db in
                try !db.tableExists("grdb_migrations") && db.tableExists("visits")
            }
            if before {
                let backup = try DatabaseQueue(path: copy)
                try queue.backup(to: backup)
                try backup.close()
            }
        }
        try Self.migrator.migrate(queue)
        try queue.inDatabase { try $0.execute(sql: "PRAGMA busy_timeout = 0") }
    }

    // MARK: - what the diary asks

    @discardableResult
    public func exec(_ sql: String) -> Bool {
        do {
            try queue.inDatabase { try $0.execute(sql: sql) }
            return true
        } catch {
            failed(sql, error)
            return false
        }
    }

    @discardableResult
    public func run(_ sql: String, _ args: [Any]) -> Bool {
        do {
            try queue.inDatabase { db in try db.cachedStatement(sql: sql).execute(arguments: Self.arguments(args)) }
            return true
        } catch {
            failed(sql, error)
            return false
        }
    }

    public func query(_ sql: String, _ args: [Any]) -> [SQLiteRow] {
        do {
            return try queue.inDatabase { db in
                let statement = try db.cachedStatement(sql: sql)
                let columns = SQLiteRow.Columns(statement.columnNames)
                return try Row.fetchAll(statement, arguments: Self.arguments(args)).map { row in
                    SQLiteRow(values: row.databaseValues.map(Self.value), columns: columns)
                }
            }
        } catch {
            failed(sql, error)
            return []
        }
    }

    /// The id the last INSERT on this connection made.
    public var lastInsertRowID: Int64 { queue.inDatabase { $0.lastInsertedRowID } }

    /// Changes to the visits, as they are committed: on the database's own
    /// queue, so the callback hands its work on. Stops when cancelled or let go.
    public func observeVisits(_ changed: @escaping @Sendable () -> Void) -> DiaryObservation? {
        guard let watching = try? DatabaseRegionObservation(tracking: Table("visits"))
            .start(in: queue, onError: { _ in }, onChange: { _ in changed() }) else { return nil }
        return DiaryObservation(watching)
    }

    // MARK: - values

    /// As OpalStore's SQLite binds them: text, whole numbers, Bool as 0 or
    /// 1, Double and Float, Data as a blob; anything else as NULL.
    static func arguments(_ args: [Any]) -> StatementArguments {
        StatementArguments(args.map { value -> (any DatabaseValueConvertible)? in
            switch value {
            case let value as String: return value
            case let value as Int64: return value
            case let value as Int: return Int64(value)
            case let value as Int32: return Int64(value)
            case let value as Bool: return value ? Int64(1) : Int64(0)
            case let value as Double: return value
            case let value as Float: return Double(value)
            case let value as Data: return value
            default: return nil
            }
        })
    }

    static func value(_ value: DatabaseValue) -> Any? {
        switch value.storage {
        case .null: return nil
        case .int64(let number): return number
        case .double(let number): return number
        case .string(let text): return text
        case .blob(let data): return data
        }
    }

    private func failed(_ sql: String, _ error: Error) {
        Self.log.error("diary: \(String(describing: error), privacy: .public) in \(String(sql.prefix(120)), privacy: .public)")
    }
}

/// An observation of the diary, held by whoever wants its news; ends when
/// cancelled or released. GRDB's own type stays inside this module.
public final class DiaryObservation: @unchecked Sendable {
    private let watching: AnyDatabaseCancellable

    init(_ watching: AnyDatabaseCancellable) { self.watching = watching }

    public func cancel() { watching.cancel() }
}
