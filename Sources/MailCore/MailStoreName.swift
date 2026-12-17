import Foundation
import OpalStore
import os
import SQLite3

// What an account's files are called, and an older Opal's brought to it.
//
// The name was the address with "_" for whatever was no letter, number, "."
// or "@", so a-b@, a_b@ and a+b@ had one file between them: one account's
// drafts, mail and journal were the other's too. Each such character is
// spelled out now ("=2d" for "-"), which no two addresses share, and an
// address with none keeps the name it had.

extension MailStore {
    /// The address as its files are named.
    static func name(of account: String) -> String {
        account.lowercased().map { one in
            plain(one) ? String(one) : String(one).utf8.map { String(format: "=%02x", $0) }.joined()
        }.joined()
    }

    /// As an Opal before 0.20.1 named them.
    static func oldName(of account: String) -> String {
        account.lowercased().map { plain($0) ? String($0) : "_" }.joined()
    }

    private static func plain(_ one: Character) -> Bool { one.isLetter || one.isNumber || one == "." || one == "@" }

    /// What the account's files are called in this run: their name now,
    /// those an older Opal left moved to it the first time they are asked
    /// for, before anything here opens them. When its own can't be moved
    /// whole they stay in use under the old name, never left behind for an
    /// empty store, and the next launch tries again. Another account's, and
    /// one that says nobody's while two could claim it, are never opened.
    static func settled(_ account: String, in folder: URL) -> String {
        let name = name(of: account), old = oldName(of: account)
        guard name != old else { return name }
        naming.lock()
        defer { naming.unlock() }
        let key = folder.appendingPathComponent(name).path
        if let known = named[key] { return known }
        let used = moved(account, from: old, to: name, in: folder) ? name : old
        named[key] = used
        return used
    }

    /// Whether the account goes on under `name`: its old files moved there
    /// if need be, or not its own. False only for its own, left where they
    /// were.
    private static func moved(_ account: String, from old: String, to name: String, in folder: URL) -> Bool {
        let fm = FileManager.default
        let from = folder.appendingPathComponent(old).path, to = folder.appendingPathComponent(name).path
        func there(_ path: String) -> Bool { fm.fileExists(atPath: path + ".sqlite") }
        guard there(from) else { return true }
        // Whose it is comes before anything that can fail: only its own
        // account ever goes on with the old file.
        let claims = claims(on: old, for: account)
        // Two accounts' until what waited in it is dropped, said beside it:
        // the list says so only while both are on it, and one disconnected
        // before then left its mail to be sent by the other.
        if claims.count > 1 { markShared(from) }
        let shared = claims.count > 1 || isShared(from)
        func own() -> Bool {
            // A store started here while the old one couldn't be read gives
            // way to it as long as nothing was written in it, and only where
            // the old one says by name that it is this account's.
            let owner = owner(of: from + ".sqlite", old: old, among: claims, shared: shared)
            return owner?.account == account.lowercased() && (!there(to) || owner?.said == true && untouched(to + ".sqlite"))
        }
        guard own() else { return true }
        // Whatever happens next, nothing another account asked for is done.
        if shared, !unshared(from) {
            NSLog("Opal: what waited in a mail store two accounts shared could not be dropped; nothing in it is sent in this run")
            if there(from), !there(to) { held.withLock { _ = $0.insert(from + ".sqlite") } }
            return !there(from) || there(to)
        }
        // `opal mail flush` may be moving them at the same moment: what it
        // waits for in a store is 5 seconds at most, a few times over.
        let lock = MailLock(folder.appendingPathComponent("names.lock"))
        let until = Date().addingTimeInterval(wait)
        while !lock.take() {
            guard Date() < until else { return !there(from) || there(to) }
            usleep(50_000)
        }
        defer { lock.letGo() }
        guard there(from), own() else { return true }

        // Out of the write-ahead log: everything in the one file, and
        // refused while any other process has the store open.
        func alone(_ path: String) -> Bool {
            SQLiteConnection(path: path + ".sqlite", flags: SQLITE_OPEN_READWRITE)?.string("PRAGMA journal_mode=DELETE") == "delete"
        }
        guard alone(from), !there(to) || alone(to) else {
            NSLog("Opal: a mail store is in use under its old name; it is moved at a later launch")
            return there(to)
        }
        if there(to) { remove(to) }
        // The store last: cut short, the rest is moved next time.
        var done: [String] = []
        for suffix in [".memory.sqlite-wal", ".memory.sqlite-shm", ".memory.sqlite", ".sqlite.imap", ".noindex", "", ".sqlite"]
            where fm.fileExists(atPath: from + suffix) {
            do { try fm.moveItem(atPath: from + suffix, toPath: to + suffix) } catch {
                NSLog("Opal: a mail store could not be moved to its new name: %@", String(describing: error))
                for back in done.reversed() { try? fm.moveItem(atPath: to + back, toPath: from + back) }
                return false
            }
            done.append(suffix)
        }
        // The log's index, of no use to a store out of the log.
        try? fm.removeItem(atPath: from + ".sqlite-shm")
        return true
    }

    /// A store two accounts had, made its owner's alone, once: what the
    /// person wrote stays; the mail, and what was made from it, is fetched
    /// again. Nothing in it says which account a thing waiting to be done
    /// was for, a mail to send or one to delete: none of it is done, and a
    /// mail is a draft again. What waits in it from then on is the owner's.
    private static func unshared(_ path: String) -> Bool {
        guard let store = SQLiteConnection(path: path + ".sqlite", flags: SQLITE_OPEN_READWRITE) else { return false }
        if store.string(unsharedQuery) != nil {
            clearShared(path)
            return true
        }
        guard store.exec("""
        BEGIN IMMEDIATE; INSERT OR REPLACE INTO meta(k, v) VALUES('reset', 'shared'), ('unshared', '1'); DELETE FROM ops; COMMIT
        """) else {
            store.exec("ROLLBACK")
            return false
        }
        for suffix in [".memory.sqlite-wal", ".memory.sqlite-shm", ".memory.sqlite", ".sqlite.imap"] {
            try? FileManager.default.removeItem(atPath: path + suffix)
        }
        clearShared(path)
        return true
    }

    private static let unsharedQuery = "SELECT v FROM meta WHERE k = 'unshared'"

    /// Beside a store under an old name, for as long as what waits in it may
    /// be another account's: a file, not a row in the store, which may be
    /// locked, and not this run's memory, which the next launch and `opal
    /// mail flush` don't have.
    private static let sharedSuffix = ".sqlite.shared"

    private static func isShared(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path + sharedSuffix) }

    /// Marked unless it says it was made its owner's alone: one that can't
    /// be read is marked too.
    private static func markShared(_ path: String) {
        guard FileManager.default.fileExists(atPath: path + ".sqlite"), !isShared(path),
              SQLiteConnection(path: path + ".sqlite", flags: SQLITE_OPEN_READWRITE)?.string(unsharedQuery) == nil else { return }
        do { try Data().write(to: URL(fileURLWithPath: path + sharedSuffix)) } catch {
            NSLog("Opal: a mail store two accounts shared could not be marked: %@", String(describing: error))
            held.withLock { _ = $0.insert(path + ".sqlite") }
        }
    }

    private static func clearShared(_ path: String) {
        try? FileManager.default.removeItem(atPath: path + sharedSuffix)
        held.withLock { _ = $0.remove(path + ".sqlite") }
    }

    /// Nothing of the person's in it: no draft, snooze or waiting thing.
    private static func untouched(_ file: String) -> Bool {
        SQLiteConnection(path: file, flags: SQLITE_OPEN_READWRITE)?
            .int("SELECT (SELECT count(*) FROM drafts) + (SELECT count(*) FROM ops) + (SELECT count(*) FROM snoozes)") == 0
    }

    private static func remove(_ path: String) {
        for suffix in [".sqlite", ".sqlite-wal", ".sqlite-shm", sharedSuffix, ".sqlite.imap", ".memory.sqlite", ".memory.sqlite-wal", ".memory.sqlite-shm", ".noindex", ""] {
            try? FileManager.default.removeItem(atPath: path + suffix)
        }
    }

    /// Whether what waits in the store may be another account's still.
    static func isHeld(_ file: URL) -> Bool {
        held.withLock { $0.contains(file.path) } || isShared(String(file.path.dropLast(".sqlite".count)))
    }

    /// The account was disconnected, and is off the list: what is still
    /// under its old name goes too, unless another account here could claim
    /// it.
    public static func forgetOld(_ account: String, in folder: URL = Store.folder.appendingPathComponent("mail", isDirectory: true)) {
        let old = oldName(of: account)
        guard old != name(of: account) else { return }
        let path = folder.appendingPathComponent(old).path
        guard claimants(on: old).isEmpty else { return markShared(path) }
        remove(path)
    }

    /// The accounts on the list whose files had this one old name.
    private static func claimants(on old: String) -> [String] {
        (Store.settings.stringArray(forKey: "mail.accounts") ?? []).map { $0.lowercased() }.filter { oldName(of: $0) == old }
    }

    /// The same, with the one asking, on the list yet or not.
    private static func claims(on old: String, for account: String) -> [String] {
        let all = claimants(on: old)
        return all.contains(account.lowercased()) ? all : all + [account.lowercased()]
    }

    /// Whose a store under an old name is: the account it says it is. One
    /// that says nothing (a first sync that never came), says an address
    /// not here (a Workspace one renamed since) or can't be read is its
    /// only claimant's; with two, or with one left of two (`shared`), it is
    /// nobody's, and stays where it is.
    /// `said`: by its own word.
    private static func owner(of file: String, old: String, among claims: [String], shared: Bool) -> (account: String, said: Bool)? {
        let me = SQLiteConnection(path: file, flags: SQLITE_OPEN_READWRITE)?
            .string("SELECT v FROM meta WHERE k = 'me'")?.lowercased() ?? ""
        if claims.contains(me) { return (me, true) }
        // Another account's all the same, gone from the list since.
        if !me.isEmpty, oldName(of: me) == old { return nil }
        guard claims.count == 1, !shared else {
            NSLog("Opal: an old mail store could be any of several accounts', and none is given it")
            return nil
        }
        return claims.first.map { ($0, false) }
    }

    /// How long another process's move is waited for. The tests wait less.
    nonisolated(unsafe) static var wait: TimeInterval = 15
    private static let naming = NSLock()
    nonisolated(unsafe) private static var named: [String: String] = [:]
    private static let held = OSAllocatedUnfairLock(initialState: Set<String>())

    /// The tests: the next ask is another launch's.
    static func launchAgainForTesting() {
        precondition(Store.testing)
        naming.withLock { named = [:] }
        held.withLock { $0 = [] }
    }
}
