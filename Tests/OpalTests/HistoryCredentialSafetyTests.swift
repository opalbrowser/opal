import Foundation
import Testing
@testable import Opal

@MainActor @Suite(.serialized)
struct HistoryCredentialSafetyTests {
    private static let raw = URL(string: "https://fixture-user:fixture-secret@history.invalid:8443/A%2FB?q=x%2Fy#Frag")!
    private static let clean = "https://history.invalid:8443/A%2FB?q=x%2Fy#Frag"

    @Test(arguments: [
        ("https://user:password@example.invalid:8443/A%2FB?q=a%2Fb#Frag", "https://example.invalid:8443/A%2FB?q=a%2Fb#Frag"),
        ("http://user%40name:p%3Ass@[::1]:8080/path?x=%40#%2F", "http://[::1]:8080/path?x=%40#%2F"),
        ("https://:password@example.invalid/", "https://example.invalid/"),
        ("https://user@example.invalid/", "https://example.invalid/"),
        ("https://%FF:%80@example.invalid/", "https://example.invalid/"),
        ("https://example.invalid/A%2FB?q=x%2Fy#Frag", "https://example.invalid/A%2FB?q=x%2Fy#Frag")
    ])
    func redactionPreservesEverythingExceptUserInformation(_ address: String, _ expected: String) {
        #expect(History.kept(URL(string: address)!)?.absoluteString == expected)
    }

    @Test func everyIngressAndSerializationOmitsCredentials() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-credentials-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history.json"), history = History(file: file)
        history.record(Self.raw, title: "Recorded")
        history.typedIn(Self.raw)
        history.take(Self.raw, title: "Imported", count: 3, typed: 1, last: Date())
        history.adoptSynced([(Self.raw, "Synced", Date().addingTimeInterval(1), true)])
        let key = History.key(for: Self.raw)
        let gone = history.take([key])
        history.putBack(gone)
        await history.flush()
        let rows = try JSONDecoder().decode([Visit].self, from: Data(contentsOf: file))
        #expect(rows.contains { $0.url == Self.clean })
        #expect(rows.allSatisfy { !$0.url.contains("fixture-user") && !$0.url.contains("fixture-secret") })
        #expect(History(file: file).everything().allSatisfy { URLComponents(url: $0.url, resolvingAgainstBaseURL: true)?.percentEncodedUser == nil && URLComponents(url: $0.url, resolvingAgainstBaseURL: true)?.percentEncodedPassword == nil })
    }

    @Test func legacyRowsAndUndoAreRedactedWithoutChangingTheirData() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-legacy-credentials-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history.json"), now = Date(timeIntervalSince1970: 123)
        let key = History.key(for: Self.raw)
        let row = Visit(url: Self.raw.absoluteString, key: key, title: "Keep title", count: 17, last: now, typed: 3)
        let other = Visit(url: "https://other.invalid/path?keep=%2F#same", key: "other.invalid/path", title: "Other", count: 5, last: now, typed: nil)
        try JSONEncoder().encode([row, other]).write(to: file)
        let history = History(file: file)
        #expect(history.places[key]?.url == Self.clean)
        #expect(history.places[key]?.count == 17 && history.places[key]?.last == now && history.places[key]?.typed == 3)
        history.putBack(["undo.invalid": Visit(url: "https://name:secret@undo.invalid/", key: "undo.invalid", title: "Undo", count: 2, last: now, typed: nil)])
        await history.flush()
        let rows = try JSONDecoder().decode([Visit].self, from: Data(contentsOf: file))
        #expect(rows.first { $0.key == other.key }?.url == other.url)
        #expect(rows.allSatisfy { URLComponents(string: $0.url)?.percentEncodedUser == nil && URLComponents(string: $0.url)?.percentEncodedPassword == nil })
    }

    @Test func diaryWritesAndLegacyReadsKeepOnlyRedactedURLs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diary-credentials-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("diary.sqlite"), diary = Diary.scratch(file)
        let raw = Self.raw, clean = Self.clean
        diary.flushAtQuit()
        diary.queue.sync { _ = diary.write(raw, title: "Diary", at: Date(), count: 4) }
        #expect(diary.queue.sync { diary.string("SELECT url FROM pages WHERE key = ?", [Diary.key(raw)]) } == clean)
        diary.queue.sync { diary.run("UPDATE pages SET url = ? WHERE key = ?", [raw.absoluteString, Diary.key(raw)]) }
        let reopened = Diary.scratch(file)
        reopened.flushAtQuit()
        #expect(reopened.queue.sync { reopened.string("SELECT url FROM pages WHERE key = ?", [Diary.key(raw)]) } == clean)
        #expect(reopened.queue.sync { reopened.int("SELECT count FROM pages WHERE key = ?", [Diary.key(raw)]) } == 4)
    }
    @Test(arguments: ["encoded", "relative"])
    func encodedAndInheritedCredentialsCannotReenterHistory(kind: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("history-exotic-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let raw = kind == "encoded"
            ? URL(string: "https://%FF:%80@history.invalid:8443/A%2FB?q=x%2Fy#Frag")!
            : URL(string: "A%2FB?q=x%2Fy#Frag", relativeTo: URL(string: "https://name:secret@history.invalid:8443/")!)!
        let clean = Self.clean, key = History.key(for: raw), file = folder.appendingPathComponent("history.json")
        let history = History(file: file)
        history.record(raw, title: "Recorded")
        history.typedIn(raw)
        history.take(raw, title: "Imported", count: 3, last: Date())
        history.adoptSynced([(raw, "Synced", Date().addingTimeInterval(1), true)])
        #expect(history.places[key]?.url == clean)
        let legacy = Visit(url: raw.absoluteString, key: key, title: "Legacy", count: 7, last: Date(), typed: 2)
        history.forget(key)
        history.putBack([key: legacy])
        #expect(history.places[key]?.url == clean)
        await history.flush()
        try JSONEncoder().encode([legacy]).write(to: file)
        #expect(History(file: file).places[key]?.url == clean)
        let diary = Diary.scratch(folder.appendingPathComponent("diary.sqlite"))
        diary.flushAtQuit()
        diary.queue.sync { _ = diary.write(raw, title: "Diary", at: Date(), count: 1) }
        // A relative address becomes absolute at ingestion, including the
        // leading path separator. Query the canonical expected page key.
        #expect(diary.queue.sync { diary.string("SELECT url FROM pages WHERE key = ?", [Diary.key(URL(string: clean)!)]) } == clean)
    }

    @Test func diaryImageURLsAreRedactedDuringMigrationAndUndo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diary-images-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("diary.sqlite"), diary = Diary.scratch(file)
        diary.flushAtQuit()
        let raw = "https://%FF:%80@images.invalid/image%2Fname.jpg?size=%2F#part"
        let clean = "https://images.invalid/image%2Fname.jpg?size=%2F#part"
        diary.queue.sync { diary.run("INSERT INTO looks(key, image) VALUES(?, ?)", ["legacy", raw]) }
        let reopened = Diary.scratch(file)
        reopened.flushAtQuit()
        #expect(reopened.queue.sync { reopened.string("SELECT image FROM looks WHERE key = ?", ["legacy"]) } == clean)
        var taken = Diary.Taken()
        taken.looks = [["undo", raw]]
        await withCheckedContinuation { done in reopened.giveBack(taken) { done.resume() } }
        #expect(reopened.queue.sync { reopened.string("SELECT image FROM looks WHERE key = ?", ["undo"]) } == clean)
        #expect(Diary.sharingImage(in: "<meta property='og:image' content='\(raw)'>", of: URL(string: "https://images.invalid/")!)?.absoluteString == clean)
    }

}
