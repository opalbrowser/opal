import AppKit
import Foundation
import Testing
@testable import Opal

/// The list of spaces keeps the one before it (docs/opal-roadmap.md, B2): a
/// list that stops reading comes back whole from that copy, names and looks
/// included, before anything is rebuilt from the rows alone.
struct SpacesLastGoodTests {
    private func profile(_ body: (URL, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spaces-last-good-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder, folder.appendingPathComponent("spaces.json"))
    }

    private func row(_ id: UUID, in folder: URL) throws {
        let name = id == Space.firstID ? "session.json" : "session-\(id.uuidString).json"
        try JSONEncoder().encode(Session.Shape(tabs: [.init(url: "https://saved.test/", title: "Saved")], active: 0))
            .write(to: folder.appendingPathComponent(name))
    }

    private func three() -> [Space] {
        [Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false),
         Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true,
               paint: SpacePaint(swatch: .custom, color: NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1), grain: 0.3)),
         Space(id: UUID(), name: "Reading", icon: "📚", ownSignIns: false)]
    }

    private func previous(_ file: URL) -> URL { file.appendingPathExtension("previous") }

    private func setAside(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("spaces.unreadable-") }
    }

    @Test func aTruncatedListComesBackFromItsLastGoodCopy() throws {
        try profile { folder, file in
            let spaces = three()
            for space in spaces { try row(space.id, in: folder) }
            // A space made by the very write that was cut short: only its row says so.
            let late = UUID()
            try row(late, in: folder)
            try JSONEncoder().encode(spaces).write(to: previous(file))
            let whole = try JSONEncoder().encode(spaces)
            let cut = whole.prefix(whole.count / 2)
            try cut.write(to: file)

            let read = try #require(SpaceRecovery.read(at: file))
            // Names, icons, looks and sign-ins as they were, in their order.
            #expect(Array(read.prefix(3)) == spaces)
            // And the row nothing listed is not lost either.
            #expect(read.count == 4)
            #expect(read.last?.id == late)
            #expect(try setAside(in: folder).first.flatMap { try? Data(contentsOf: $0) } == cut)
            #expect(try JSONDecoder().decode([Space].self, from: Data(contentsOf: file)) == read)
        }
    }

    @Test func aRowThatLostItsLookTakesItFromTheLastGoodCopy() throws {
        try profile { folder, file in
            let spaces = three()
            try JSONEncoder().encode(spaces).write(to: previous(file))
            var newer = spaces
            newer[1].name = "Work, renamed since"
            var raw = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(newer)) as? [[String: Any]])
            raw[1]["paint"] = ["grain": "not a boolean"]
            try JSONSerialization.data(withJSONObject: raw).write(to: file)

            let read = try #require(SpaceRecovery.read(at: file))
            // What the damaged list still says wins; only what it lost is the copy's.
            #expect(read.map(\.name) == newer.map(\.name))
            #expect(read[1].paint == spaces[1].paint)
        }
    }

    @Test func aListThatReadsIsNeverSecondGuessed() throws {
        try profile { folder, file in
            let spaces = three()
            try JSONEncoder().encode(spaces).write(to: previous(file))
            try JSONEncoder().encode([spaces[0]]).write(to: file)
            #expect(SpaceRecovery.read(at: file) == [spaces[0]])
        }
    }

    // MARK: writing

    private func saved(_ file: URL) -> [Space]? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Space].self, from: $0) }
    }

    @discardableResult
    private func save(_ spaces: [Space], at file: URL, going: (() -> Void)? = nil) throws -> Bool {
        try SpaceRecovery.save(spaces, JSONEncoder().encode(spaces), at: file, going: going)
    }

    @Test func aSavedListKeepsTheOneBeforeBesideIt() throws {
        try profile { _, file in
            let spaces = three()
            try save(spaces, at: file)
            #expect(saved(previous(file)) == nil)
            var renamed = spaces
            renamed[1].name = "Work, renamed"
            try save(renamed, at: file)
            #expect(saved(file) == renamed)
            #expect(saved(previous(file)) == spaces)
            // As private as the list it is a copy of.
            let mode = (try FileManager.default.attributesOfItem(atPath: previous(file).path)[.posixPermissions] as? NSNumber)?.intValue
            #expect(mode == 0o600)
        }
    }

    @Test func aDeletedSpaceDoesNotComeBackFromTheLastGoodCopy() throws {
        try profile { folder, file in
            let spaces = three()
            // Work's row went with it; the others have theirs.
            for space in [spaces[0], spaces[2]] { try row(space.id, in: folder) }
            try save(spaces, at: file)
            try save([spaces[0], spaces[2]], at: file)
            // The copy beside the list has the others as they were, and
            // not the one deleted.
            #expect(saved(previous(file)) == [spaces[0], spaces[2]])
            // Later the list stops reading altogether.
            try Data("not a list".utf8).write(to: file)
            let read = try #require(SpaceRecovery.read(at: file))
            #expect(read.map(\.id) == [spaces[0].id, spaces[2].id])
            #expect(read.map(\.name) == ["Personal", "Reading"])
        }
    }

    @Test func aListStillOwedIsWrittenWhenAskedFor() throws {
        try profile { _, file in
            let spaces = three()
            let failures = Failures(1)
            let wrote = try SpaceRecovery.save(spaces, JSONEncoder().encode(spaces), at: file, put: { data, to in
                if to == file, failures.take() { throw CocoaError(.fileWriteOutOfSpace) }
                try data.write(to: to, options: .atomic)
            })
            #expect(!wrote)
            #expect(saved(file) == nil)
            // As the browser quits: not left for a retry a second away.
            SpaceRecovery.flush(file)
            #expect(saved(file) == spaces)
            // Nothing owed, nothing written.
            try FileManager.default.removeItem(at: file)
            SpaceRecovery.flush(file)
            #expect(saved(file) == nil)
        }
    }

    @Test func anEmptyListNeverReplacesTheLastGoodCopy() throws {
        try profile { _, file in
            let spaces = three()
            try save(spaces, at: file)
            try save([], at: file)
            #expect(saved(previous(file)) == spaces)
            // The empty list was about to take the copy's place: it does not.
            try save([spaces[0]], at: file)
            #expect(saved(previous(file)) == spaces)
            try save(Array(spaces.prefix(2)), at: file)
            #expect(saved(previous(file)) == [spaces[0]])
        }
    }

    @Test func aSpaceAboutToGoIsToldWhileItIsStillListed() throws {
        try profile { _, file in
            let spaces = three()
            var told: [Int] = []
            let going = { told.append(saved(file)?.count ?? 0) }
            try save(spaces, at: file, going: going)
            // Renamed, moved about: nothing is going.
            var renamed = spaces
            renamed[1].name = "Work, renamed"
            try save(Array(renamed.reversed()), at: file, going: going)
            #expect(told.isEmpty)
            // One removed: told first, the list on disk still naming it.
            try save([renamed[0], renamed[2]], at: file, going: going)
            #expect(told == [3])
            // The same again, and one added back: nothing is going.
            try save([renamed[0], renamed[2]], at: file, going: going)
            try save(renamed, at: file, going: going)
            #expect(told == [3])
        }
    }

    @Test func aListTheDiskRefusedIsTriedAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spaces-last-good-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("spaces.json")
        let spaces = three()
        let failures = Failures(2)
        let wrote = try SpaceRecovery.save(spaces, JSONEncoder().encode(spaces), at: file, put: { data, to in
            if failures.take() { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: to, options: .atomic)
        })
        #expect(!wrote)
        #expect(saved(file) == nil)
        // After a second, and two more: no later than that.
        for _ in 0..<100 where saved(file) == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(saved(file) == spaces)
        #expect(failures.left == 0)
    }

    /// A count of writes still to fail, read from the retry's own thread.
    private final class Failures: @unchecked Sendable {
        private let lock = NSLock()
        private var count: Int
        init(_ count: Int) { self.count = count }
        var left: Int { lock.withLock { count } }
        func take() -> Bool {
            lock.withLock {
                guard count > 0 else { return false }
                count -= 1
                return true
            }
        }
    }
}
