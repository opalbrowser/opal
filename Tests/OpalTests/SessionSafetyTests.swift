import Foundation
import Testing
@testable import Opal

/// One bad write must not cost a sidebar (docs/opal-roadmap.md, B2): a row
/// that stops reading comes back from its last good copy with the damaged
/// file kept, one bad tab loses that tab alone, and a write that fails is
/// tried again.
@MainActor
@Suite(.serialized)
struct SessionSafetyTests {
    private func shape(_ n: Int, tabs: Int = 3) -> Session.Shape {
        Session.Shape(tabs: (0..<tabs).map { Session.Entry(url: "https://safety.test/\(n)/\($0)", title: "Row \(n) tab \($0)") }, active: 0)
    }

    /// A space's row in the test world, and every copy beside it gone after.
    private func space(_ body: (UUID, URL) throws -> Void) rethrows {
        let id = UUID()
        let file = Store.file("session-\(id.uuidString).json")
        defer {
            Session.settle()
            for copy in copies(of: id) { try? FileManager.default.removeItem(at: copy) }
        }
        try body(id, file)
    }

    private func copies(of id: UUID) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: Store.folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.contains(id.uuidString) }
    }

    private func setAside(of id: UUID) -> [URL] {
        copies(of: id).filter { $0.lastPathComponent.contains(".unreadable-") }
    }

    private func bytes(_ file: URL?) -> Data? { file.flatMap { try? Data(contentsOf: $0) } }

    private func onDisk(_ file: URL) -> Session.Shape? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Session.Shape.self, from: $0) }
    }

    // MARK: a row that stops reading

    @Test func aTruncatedRowComesBackFromItsLastGoodCopy() throws {
        try space { id, file in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, shape(2)) }
            let whole = try Data(contentsOf: file)
            let cut = whole.prefix(whole.count / 2)
            try cut.write(to: file)

            let read = Session.read(space: id)
            // Not an empty window: the row as it was one write before.
            #expect(read.tabs.map(\.url) == shape(1).tabs.map(\.url))
            // The damaged file is kept, byte for byte, under a name of its own.
            let aside = setAside(of: id)
            #expect(aside.count == 1)
            #expect(bytes(aside.first) == cut)
            // And the row is whole on disk again, for whatever reads the file itself.
            #expect(onDisk(file)?.tabs.map(\.url) == shape(1).tabs.map(\.url))
        }
    }

    @Test func aDamagedRowWithNoCopyStillReadsEmptyAndIsKept() throws {
        try space { id, file in
            let junk = Data("{\"tabs\": [".utf8)
            try junk.write(to: file)
            #expect(Session.read(space: id).tabs.isEmpty)
            #expect(bytes(setAside(of: id).first) == junk)
        }
    }

    @Test func aRowThatWasNeverThereReadsEmptyWhateverIsBesideIt() throws {
        try space { id, file in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, shape(2)) }
            // Taken away whole, as a deleted space's is: its last good copy
            // must not bring it back.
            try FileManager.default.removeItem(at: file)
            #expect(Session.read(space: id).tabs.isEmpty)
        }
    }

    // MARK: one bad tab

    @Test func oneBadTabLosesThatTabNotTheRow() throws {
        try space { id, file in
            var row = shape(5, tabs: 4)
            row.active = 3
            row.pairs = [Session.Pair(first: 0, second: 1, share: 0.5), Session.Pair(first: 2, second: 3, share: 0.4)]
            var raw = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
            var tabs = try #require(raw["tabs"] as? [[String: Any]])
            // A title of a kind this build cannot read.
            tabs[1]["title"] = ["not": "a string"]
            raw["tabs"] = tabs
            let damaged = try JSONSerialization.data(withJSONObject: raw)
            try damaged.write(to: file)

            let read = Session.read(space: id)
            #expect(read.tabs.map(\.url) == [0, 2, 3].map { "https://safety.test/5/\($0)" })
            // The tab in front is still the one that was, a place down.
            #expect(read.active == 2)
            // A pair that lost a half is no pair; the other keeps its tabs.
            #expect(read.pairs?.count == 1)
            #expect(read.pairs?.first?.first == 1)
            #expect(read.pairs?.first?.second == 2)

            // What could not be read is still on disk once the row is written again.
            Session.land { Session.write(now: true, space: id, read) }
            #expect(bytes(setAside(of: id).first) == damaged)
            #expect(onDisk(file)?.tabs.count == 3)
        }
    }

    // MARK: the last good copy

    @Test func anEmptyRowNeverReplacesTheLastGoodCopy() throws {
        try space { id, file in
            let previous = file.appendingPathExtension("previous")
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, Session.Shape(tabs: [], active: 0)) }
            // The full row is the copy now, the empty one the row.
            #expect(onDisk(previous)?.tabs.count == 3)
            Session.land { Session.write(now: true, space: id, Session.Shape(tabs: [], active: 0)) }
            Session.land { Session.write(now: true, space: id, shape(2, tabs: 1)) }
            // An empty row was about to take the copy's place twice: it never did.
            #expect(onDisk(previous)?.tabs.map(\.url) == shape(1).tabs.map(\.url))
            Session.land { Session.write(now: true, space: id, shape(3, tabs: 2)) }
            // A row with something in it does.
            #expect(onDisk(previous)?.tabs.map(\.url) == shape(2, tabs: 1).tabs.map(\.url))
        }
    }

    @Test func aDeletedSpaceLeavesNoCopyBehind() throws {
        try space { id, _ in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, shape(2)) }
            Session.erase(space: id)
            #expect(copies(of: id).isEmpty)
        }
    }

    // MARK: a write that fails

    /// A disk that refuses a file until told to take it, asked from the
    /// queue the writes are on and told from the test.
    private final class Disk: @unchecked Sendable {
        private let lock = NSLock()
        private var refusing = true
        private var count = 0
        /// How many times it has been asked.
        var tries: Int { lock.withLock { count } }
        func refuses() -> Bool {
            lock.withLock {
                count += 1
                return refusing
            }
        }
        func accept() { lock.withLock { refusing = false } }
    }

    /// The waits a retry asked of the queue, in order.
    private final class Waits: @unchecked Sendable {
        private let lock = NSLock()
        private var waits: [TimeInterval] = []
        var all: [TimeInterval] { lock.withLock { waits } }
        func add(_ wait: TimeInterval) { lock.withLock { waits.append(wait) } }
    }

    /// Writes of the files `refused` picks fail while `disk` refuses, for
    /// as long as `body` runs.
    private func refusing(_ disk: Disk, _ refused: @escaping (URL) -> Bool, _ body: () throws -> Void) rethrows {
        let real = Session.put
        defer { Session.put = real }
        Session.put = { data, to in
            if refused(to), disk.refuses() { throw CocoaError(.fileWriteOutOfSpace) }
            try real(data, to)
        }
        try body()
    }

    @Test func aWriteThatFailsIsTriedAgain() throws {
        try space { id, file in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            let disk = Disk()
            try refusing(disk, { $0 == file }) {
                Session.land { Session.write(now: true, space: id, shape(2)) }
                // Tried, and once more as the way out settles: both failed.
                // The disk still has the row before; a read has the one
                // asked for.
                #expect(disk.tries >= 2)
                #expect(onDisk(file)?.tabs.first?.url == "https://safety.test/1/0")
                #expect(Session.read(space: id).tabs.first?.url == "https://safety.test/2/0")
                // Each time the writes are settled it is tried once more.
                disk.accept()
                Session.settle()
                #expect(onDisk(file)?.tabs.first?.url == "https://safety.test/2/0")
                #expect(Session.read(space: id).tabs.first?.url == "https://safety.test/2/0")
            }
        }
    }

    /// The disk refuses until the test says so, so nothing but the test
    /// decides when the row lands: another suite settling the writes in the
    /// middle is refused like the rest. The waits are the retry's own,
    /// written down as it asks for them, and cut short.
    @Test func aFailedWriteIsTriedAgainByItself() async throws {
        let id = UUID()
        let file = Store.file("session-\(id.uuidString).json")
        let disk = Disk()
        let waits = Waits()
        let real = Session.put, later = Session.later
        defer {
            Session.put = real
            Session.later = later
            Session.settle()
            for copy in copies(of: id) { try? FileManager.default.removeItem(at: copy) }
        }
        Session.put = { data, to in
            if to == file, disk.refuses() { throw CocoaError(.fileWriteOutOfSpace) }
            try real(data, to)
        }
        Session.later = { wait, work in
            waits.add(wait)
            later(0.02, work)
        }
        // Not on the way out: nothing tries it again but its own retry.
        Session.write(now: true, space: id, shape(4))
        for _ in 0..<400 where waits.all.count < 4 { try await Task.sleep(for: .milliseconds(25)) }
        // After a second, then twice as long each time it fails again.
        #expect(Array(waits.all.prefix(4)) == [1, 2, 4, 8])
        #expect(Session.retries.first == 1)
        #expect(disk.tries >= 4)
        #expect(onDisk(file) == nil)
        #expect(Session.read(space: id).tabs.first?.url == "https://safety.test/4/0")
        disk.accept()
        for _ in 0..<400 where onDisk(file) == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(onDisk(file)?.tabs.first?.url == "https://safety.test/4/0")
    }

    @Test func aLastGoodCopyThatCannotBeKeptDoesNotStopTheRow() throws {
        try space { id, file in
            let previous = file.appendingPathExtension("previous")
            Session.land { Session.write(now: true, space: id, shape(1)) }
            let disk = Disk()
            try refusing(disk, { $0 == previous }) {
                Session.land { Session.write(now: true, space: id, shape(2)) }
                // The row before it reads, so losing its copy loses nothing
                // yet: the row asked for is written all the same.
                #expect(disk.tries >= 1)
                #expect(onDisk(file)?.tabs.first?.url == "https://safety.test/2/0")
                #expect(!FileManager.default.fileExists(atPath: previous.path))
            }
        }
    }

    @Test func aDamagedRowThatCannotBeKeptIsNotWrittenOver() throws {
        try space { id, file in
            let junk = Data("{\"tabs\": [{\"url\": 7}], \"active\": 0}".utf8)
            try junk.write(to: file)
            let disk = Disk()
            try refusing(disk, { $0.lastPathComponent.contains(".unreadable-") }) {
                Session.land { Session.write(now: true, space: id, shape(2)) }
                // Nothing else has what the damaged file holds: until it is
                // kept under a name of its own, it stays.
                #expect(bytes(file) == junk)
                #expect(Session.read(space: id).tabs.first?.url == "https://safety.test/2/0")
                disk.accept()
                Session.settle()
                #expect(onDisk(file)?.tabs.first?.url == "https://safety.test/2/0")
                #expect(bytes(setAside(of: id).first) == junk)
            }
        }
    }

    @Test func theLastGoodCopyIsForThisAccountOnly() throws {
        try space { id, file in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, shape(2)) }
            let previous = file.appendingPathExtension("previous")
            let mode = (try FileManager.default.attributesOfItem(atPath: previous.path)[.posixPermissions] as? NSNumber)?.intValue
            #expect(mode == 0o600)
        }
    }

    // MARK: a damaged row, mended in the queue

    @Test func aRowThatReadsByTheTimeItIsMendedIsLeftAlone() throws {
        try space { id, file in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, shape(2)) }
            // A read saw bytes that did not decode, and a write landed
            // before it reached the queue: the row there now is good.
            let read = Session.mend(file)
            #expect(read.tabs.map(\.url) == shape(2).tabs.map(\.url))
            #expect(setAside(of: id).isEmpty)
            #expect(onDisk(file)?.tabs.map(\.url) == shape(2).tabs.map(\.url))
        }
    }

    @Test func aCopyThatCannotGoBackLeavesTheRowWhereItIs() throws {
        try space { id, file in
            let previous = file.appendingPathExtension("previous")
            Session.land { Session.write(now: true, space: id, shape(1)) }
            Session.land { Session.write(now: true, space: id, shape(2)) }
            let whole = try Data(contentsOf: file)
            let cut = whole.prefix(whole.count / 2)
            try cut.write(to: file)
            let disk = Disk()
            try refusing(disk, { $0 == file }) {
                // The last good copy answers, though it could not be put
                // in the row's place.
                #expect(Session.read(space: id).tabs.map(\.url) == shape(1).tabs.map(\.url))
                #expect(disk.tries == 1)
                // The row is not gone for the next launch to find missing:
                // the damaged bytes are still there, and kept under a name
                // of their own, and the last good copy still reads.
                #expect(bytes(file) == cut)
                #expect(bytes(setAside(of: id).first) == cut)
                #expect(onDisk(previous)?.tabs.map(\.url) == shape(1).tabs.map(\.url))
                // The next read does it again, and the disk takes it.
                disk.accept()
                #expect(Session.read(space: id).tabs.map(\.url) == shape(1).tabs.map(\.url))
                #expect(onDisk(file)?.tabs.map(\.url) == shape(1).tabs.map(\.url))
            }
        }
    }

    @Test func aRowThatWouldNotReadBackIsNeverWritten() throws {
        try space { id, file in
            Session.land { Session.write(now: true, space: id, shape(1)) }
            // A number JSON has no word for: the row cannot be encoded.
            var bad = shape(2)
            bad.tabs[0].seen = .infinity
            Session.land { Session.write(now: true, space: id, bad) }
            #expect(onDisk(file)?.tabs.first?.url == "https://safety.test/1/0")
            #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("previous").path))
        }
    }
}
