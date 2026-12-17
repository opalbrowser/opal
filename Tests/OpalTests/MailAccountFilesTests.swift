import Foundation
import MailCoreFakes
import OpalStore
import Testing
@testable import MailCore
@testable import Opal

/// Every account's mail is in files of its own, named by its address. The
/// name used to write "_" for whatever was no letter, number, "." or "@",
/// so a-b@, a_b@ and a+b@ shared one: the second one's drafts, mail and
/// journal were the first's.
@MainActor
@Suite(.serialized)
struct MailAccountFilesTests {
    private let mark = "zz\(UUID().uuidString.prefix(6).lowercased())"
    private var mail: URL { Store.folder.appendingPathComponent("mail", isDirectory: true) }

    private func tidy(_ accounts: [String]? = nil) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: mail.path)) ?? [] where name.contains(mark) {
            try? FileManager.default.removeItem(at: mail.appendingPathComponent(name))
        }
        Store.settings.set(accounts, forKey: "mail.accounts")
    }

    /// What an older Opal left for an account: its store, with a draft, and
    /// what stands beside it.
    private func old(_ name: String, me: String?) throws {
        try FileManager.default.createDirectory(at: mail, withIntermediateDirectories: true)
        do {
            let store = MailStore(file: mail.appendingPathComponent(name + ".sqlite"))
            if let me { store.set("me", me) }
            store.set("history", "4242")
            var draft = MailDraft()
            draft.id = "new:kept"
            draft.body = "The words"
            store.save(draft)
            store.queueOp(.send, thread: draft.id)
            store.queueOp(.trash, thread: "t1")
        }
        for suffix in [".sqlite.imap", ".memory.sqlite"] { try Data("beside".utf8).write(to: mail.appendingPathComponent(name + suffix)) }
        let files = mail.appendingPathComponent(name + ".noindex/files", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("a file".utf8).write(to: files.appendingPathComponent("a.pdf"))
    }

    private func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    @Test func noTwoAddressesShareAFile() {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let addresses = ["-", "_", "+", "=", "'", "=2d", "", "."].map { "\(mark)a\($0)b@mail.test" }
        let files = addresses.map { MailStore.file(for: $0) }
        #expect(Set(files.map { $0.path.lowercased() }).count == addresses.count)
        #expect(files.allSatisfy { $0.deletingLastPathComponent().path == mail.path && $0.pathExtension == "sqlite" })
        // As Gmail and the sign-in write one address.
        #expect(MailStore.file(for: "\(mark.uppercased())A-B@Mail.Test") == files[0])
        // One with nothing to spell keeps the name it always had.
        #expect(MailStore.file(for: "\(mark).anna@mail.test").lastPathComponent == "\(mark).anna@mail.test.sqlite")
    }

    @Test func anAccountsOldFilesComeAlong() throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let account = "\(mark)-anna@mail.test", name = "\(mark)_anna@mail.test"
        Store.settings.set([account], forKey: "mail.accounts")
        try old(name, me: account)
        let file = MailStore.file(for: account)
        let store = MailStore(file: file)
        #expect(store.draft("new:kept")?.body == "The words")
        #expect(store.value("history") == "4242", "not synced again for a new name")
        #expect(store.dueOps().map(\.kind) == [.send, .trash], "what was to go still goes")
        #expect(there(file.path + ".imap"))
        #expect(there(MailMemory.file(for: account).path))
        #expect(there(MailStore.beside(file).appendingPathComponent("files/a.pdf").path))
        let left = try FileManager.default.contentsOfDirectory(atPath: mail.path).filter { $0.hasPrefix(name) }
        #expect(left.isEmpty, "\(left)")
    }

    /// Two accounts that shared one: it is whose mail it says it is, and
    /// the other starts with its own, whichever is asked for first.
    @Test(arguments: [true, false]) func aSharedFileGoesToWhoseItIs(ownerFirst: Bool) throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let owner = "\(mark)-b@mail.test", other = "\(mark)_b@mail.test"
        Store.settings.set([owner, other], forKey: "mail.accounts")
        try old("\(mark)_b@mail.test", me: owner)
        for account in ownerFirst ? [owner, other] : [other, owner] {
            let store = MailStore(file: MailStore.file(for: account))
            #expect((store.draft("new:kept") != nil) == (account == owner), "\(account)")
            // The other's mail was in it too: all of it is fetched again.
            #expect(store.value("history") == nil)
            // Nothing says which of the two a waiting mail was to go from,
            // nor whose mail was to be deleted.
            #expect(store.dueOps().isEmpty)
        }
    }

    /// A file that can't be moved, one of them or the store in use by
    /// `opal mail flush`: the account goes on with the ones it has, never
    /// an empty store with its drafts left behind.
    @Test(arguments: ["in use", "in the way"]) func whatCannotBeMovedStaysInUse(why: String) throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let account = "\(mark)-d@mail.test", name = "\(mark)_d@mail.test"
        Store.settings.set([account], forKey: "mail.accounts")
        try old(name, me: account)
        var other: MailStore?
        if why == "in use" {
            other = MailStore(file: mail.appendingPathComponent(name + ".sqlite"))
        } else {
            try FileManager.default.createDirectory(at: mail.appendingPathComponent(MailStore.name(of: account) + ".noindex"), withIntermediateDirectories: true)
        }
        let file = MailStore.file(for: account)
        #expect(file.lastPathComponent == name + ".sqlite")
        #expect(MailStore(file: file).draft("new:kept")?.body == "The words")
        for suffix in [".sqlite.imap", ".memory.sqlite", ".noindex/files/a.pdf"] {
            #expect(there(mail.appendingPathComponent(name + suffix).path), "\(suffix)")
        }
        #expect(!there(mail.appendingPathComponent(MailStore.name(of: account) + ".sqlite").path))
        withExtendedLifetime(other) {}
    }

    /// Moving it can fail in every way, and still only its own account is
    /// ever on the old file: the others start with their own.
    @Test(arguments: ["held", "in use"]) func anotherAccountsFileIsNeverOpened(why: String) throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts"), waited = MailStore.wait
        defer { tidy(was); MailStore.wait = waited }
        MailStore.wait = 0.2
        let owner = "\(mark)-e@mail.test", other = "\(mark)_e@mail.test", third = "\(mark)+e@mail.test", name = "\(mark)_e@mail.test"
        Store.settings.set([third, other, owner], forKey: "mail.accounts")
        try old(name, me: owner)
        let lock = MailLock(mail.appendingPathComponent("names.lock"))
        var open: MailStore?
        if why == "held" { try #require(lock.take()) } else { open = MailStore(file: mail.appendingPathComponent(name + ".sqlite")) }
        let thirds = MailStore.file(for: third), others = MailStore.file(for: other), owners = MailStore.file(for: owner)
        lock.letGo()
        #expect(owners.lastPathComponent == name + ".sqlite", "its own goes on with it")
        #expect(MailStore(file: thirds).draft("new:kept") == nil && MailStore(file: others).draft("new:kept") == nil)
        #expect(Set([thirds, others, owners].map(\.path)).count == 3)
        #expect(MailStore(file: owners).draft("new:kept")?.body == "The words")
        // Not moved, what waited in it is dropped all the same, and what
        // was made from both accounts' mail.
        #expect(MailStore(file: owners).allOps().isEmpty)
        #expect(!there(mail.appendingPathComponent(name + ".memory.sqlite").path))
        withExtendedLifetime(open) {}
        open = nil

        // What the owner asks for from then on is its own, and is kept when
        // the next launch moves it.
        MailStore(file: owners).queueOp(.trash, thread: "t2")
        MailStore.launchAgainForTesting()
        let moved = MailStore.file(for: owner)
        #expect(moved.lastPathComponent == MailStore.name(of: owner) + ".sqlite")
        #expect(MailStore(file: moved).allOps().map(\.thread) == ["t2"])
        #expect(MailStore(file: moved).draft("new:kept")?.body == "The words")
    }

    /// What waited can't be dropped, the file being written by another
    /// process all along: none of it is done.
    @Test func whatCannotBeDroppedIsNotDone() throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts"), waited = MailStore.wait
        defer { tidy(was); MailStore.wait = waited; MailStore.launchAgainForTesting() }
        MailStore.wait = 0.2
        let owner = "\(mark)-g@mail.test", other = "\(mark)_g@mail.test", name = "\(mark)_g@mail.test"
        Store.settings.set([owner, other], forKey: "mail.accounts")
        try old(name, me: owner)
        let busy = try #require(SQLiteConnection(path: mail.appendingPathComponent(name + ".sqlite").path))
        try #require(busy.exec("BEGIN IMMEDIATE"))
        let file = MailStore.file(for: owner)
        busy.exec("ROLLBACK")
        #expect(file.lastPathComponent == name + ".sqlite")
        let store = MailStore(file: file)
        #expect(store.draft("new:kept")?.body == "The words")
        #expect(store.allOps().count == 2 && store.dueOps().isEmpty)
        #expect(store.allOps().allSatisfy { !store.take($0.seq) })
    }

    /// The accounts whose server was asked for when `opal mail flush` ran
    /// over these: one with nothing it may do never gets that far.
    private func flushed(_ accounts: [String]) async -> [String] {
        let asked = Asked()
        await MailLater.flush(accounts.map { ($0, MailStore(file: MailStore.file(for: $0))) }, waking: false, provider: { asked.add($0); return nil })
        return asked.names
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        var names: [String] { lock.withLock { list } }
        func add(_ name: String) { lock.withLock { list.append(name) } }
    }

    /// The other account disconnected before what waited could be dropped:
    /// its mail is not sent by the one left, at the next launch or any
    /// later one, in Opal or in the flush that runs with Opal closed.
    @Test(arguments: ["still busy", "free"]) func anotherAccountsMailWaitsForGoodOnceItIsGone(then: String) async throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts"), waited = MailStore.wait
        defer { tidy(was); MailStore.wait = waited; MailStore.launchAgainForTesting() }
        MailStore.wait = 0.2
        let owner = "\(mark)-i@mail.test", other = "\(mark)_i@mail.test", name = "\(mark)_i@mail.test"
        Store.settings.set([owner, other], forKey: "mail.accounts")
        try old(name, me: owner)
        var busy = SQLiteConnection(path: mail.appendingPathComponent(name + ".sqlite").path)
        try #require(busy?.exec("BEGIN IMMEDIATE") == true)
        _ = MailStore.file(for: owner)
        _ = MailStore.file(for: other)
        // Disconnected, as MailCenter does it, and Opal opened again.
        Store.settings.set([owner], forKey: "mail.accounts")
        MailStore.forgetOld(other)
        MailStore.launchAgainForTesting()
        if then == "free" { busy?.exec("ROLLBACK") }
        #expect(await flushed([owner]).isEmpty, "nothing reaches a server")
        do {
            let store = MailStore(file: MailStore.file(for: owner))
            #expect(store.draft("new:kept")?.body == "The words", "what was written stays")
            #expect(store.dueOps().isEmpty && store.allOps().allSatisfy { !store.take($0.seq) })
        }
        busy?.exec("ROLLBACK")
        busy = nil
        // Free at last: dropped, moved, and the owner's own go out again.
        MailStore.launchAgainForTesting()
        let moved = MailStore.file(for: owner)
        #expect(moved.lastPathComponent == MailStore.name(of: owner) + ".sqlite")
        let store = MailStore(file: moved)
        #expect(store.allOps().isEmpty && store.draft("new:kept")?.body == "The words")
        store.queueOp(.trash, thread: "t2")
        #expect(store.dueOps().map(\.thread) == ["t2"])
        #expect(await flushed([owner]) == [owner])
        let left = try FileManager.default.contentsOfDirectory(atPath: mail.path).filter { $0.hasPrefix(name) }
        #expect(left.isEmpty, "\(left)")
    }

    /// Only the one being disconnected ever asked for its files, and the
    /// owner opens them at the next launch, alone on the list.
    @Test func theOwnerOpeningLaterStillSendsNothing() async throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was); MailStore.launchAgainForTesting() }
        let owner = "\(mark)-j@mail.test", other = "\(mark)_j@mail.test", name = "\(mark)_j@mail.test"
        Store.settings.set([owner, other], forKey: "mail.accounts")
        try old(name, me: owner)
        _ = MailStore.file(for: other)
        Store.settings.set([owner], forKey: "mail.accounts")
        MailStore.forgetOld(other)
        MailStore.launchAgainForTesting()
        #expect(await flushed([owner]).isEmpty)
        let store = MailStore(file: MailStore.file(for: owner))
        #expect(store.allOps().isEmpty && store.draft("new:kept")?.body == "The words")
    }

    /// Two had it and it doesn't say whose it is: the one left alone on the
    /// list is not given it for that.
    @Test func aSharedFileOfNobodysIsNotTheLastOnesEither() throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was); MailStore.launchAgainForTesting() }
        let one = "\(mark)-k@mail.test", other = "\(mark)_k@mail.test", name = "\(mark)_k@mail.test"
        Store.settings.set([one, other], forKey: "mail.accounts")
        try old(name, me: nil)
        _ = MailStore.file(for: other)
        Store.settings.set([one], forKey: "mail.accounts")
        MailStore.forgetOld(other)
        MailStore.launchAgainForTesting()
        #expect(MailStore(file: MailStore.file(for: one)).draft("new:kept") == nil)
        #expect(there(mail.appendingPathComponent(name + ".sqlite").path), "never thrown away")
    }

    /// The old file couldn't be read once, and its owner started with an
    /// empty one: the next launch gives it its own, unless it wrote in the
    /// new one since.
    @Test(arguments: [false, true]) func aFileThatCouldNotBeReadIsFoundLater(wrote: Bool) throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let owner = "\(mark)-h@mail.test", other = "\(mark)_h@mail.test", name = "\(mark)_h@mail.test"
        Store.settings.set([owner, other], forKey: "mail.accounts")
        try old(name, me: owner)
        let path = mail.appendingPathComponent(name + ".sqlite").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        do {
            let store = MailStore(file: MailStore.file(for: owner))
            #expect(store.draft("new:kept") == nil)
            if wrote {
                var draft = MailDraft()
                draft.id = "new:since"
                draft.body = "Since"
                store.save(draft)
            }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        MailStore.launchAgainForTesting()
        #expect(MailStore(file: MailStore.file(for: other)).draft("new:kept") == nil)
        let store = MailStore(file: MailStore.file(for: owner))
        #expect((store.draft("new:kept") != nil) == !wrote)
        #expect((store.draft("new:since") != nil) == wrote)
        #expect(there(path) == wrote, "never thrown away")
    }

    /// Two could claim it and it doesn't say whose it is: neither is given
    /// it, and it stays until both are gone.
    @Test func aFileOfNobodysIsGivenToNobody() throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let one = "\(mark)-f@mail.test", two = "\(mark)+f@mail.test", name = "\(mark)_f@mail.test"
        Store.settings.set([one, two], forKey: "mail.accounts")
        try old(name, me: nil)
        for account in [one, two] { #expect(MailStore(file: MailStore.file(for: account)).draft("new:kept") == nil, "\(account)") }
        let kept = mail.appendingPathComponent(name + ".sqlite").path
        Store.settings.set([two], forKey: "mail.accounts")
        MailStore.forgetOld(one)
        #expect(there(kept), "the other one's, for all this Mac knows")
        Store.settings.set([String](), forKey: "mail.accounts")
        MailStore.forgetOld(two)
        #expect(try FileManager.default.contentsOfDirectory(atPath: mail.path).filter { $0.hasPrefix(name) }.isEmpty)
    }

    /// The only account the old name could be for has it, though the
    /// address its mail says is another by now (a Workspace one renamed).
    @Test func anOnlyAccountKeepsItsMailWhateverAddressItSays() throws {
        let was = Store.settings.stringArray(forKey: "mail.accounts")
        defer { tidy(was) }
        let account = "\(mark)-c@mail.test"
        Store.settings.set([account], forKey: "mail.accounts")
        try old("\(mark)_c@mail.test", me: "new.name@mail.test")
        #expect(MailStore(file: MailStore.file(for: account)).draft("new:kept") != nil)
    }

    // MARK: - a draft named by its account

    @Test func aDraftNamedForOneAccountIsNeverAnothers() {
        func engine(_ account: String) -> MailCenter.Engine {
            let (store, gmail, _) = MailWorld.make(host: "drafts-\(UUID().uuidString.prefix(8).lowercased()).test")
            return .init(account: account, store: store, gmail: gmail, sync: MailSync(store: store, gmail: gmail))
        }
        let a = engine("a@mail.test"), b = engine("b@mail.test")
        var draft = MailDraft()
        draft.id = "reply:same"
        draft.body = "B's words"
        b.store.save(draft)
        #expect(MailAgent.kept([a, b], "a@mail.test|reply:same") == nil)
        #expect(MailAgent.kept([a, b], "gone@mail.test|reply:same") == nil)
        #expect(MailAgent.kept([a, b], "B@Mail.test|reply:same")?.engine.account == "b@mail.test")
        // Named by its id alone, as before.
        #expect(MailAgent.kept([a, b], "reply:same")?.draft.body == "B's words")
    }
}
