import Foundation
import Testing
@testable import Opal

// The Library's Archive (TabArchive.swift): how long a tab is kept and how
// many, what the list shows for the words typed, where a tab goes back, what
// is never kept, and the file: read once, merged with what left before the
// read landed, and set aside when it cannot be read.
//
// Adapted from the tests of the projects the archive was ported from, all
// MIT: the earlier Opal's search-browser/Tests/OpalTests/TabArchiveTests.swift and LibraryTests.swift
// ((c) 2026 Office Commun), Search's Tests/SearchTests/ArchiveTests.swift
// ((c) 2026 Office Commun), Lilo's LiloTests/Tabs/TabArchiveTests.swift
// ((c) 2026 Alexis Rouillard) and the checks in Vane's
// Sources/Vane/Archive.swift ((c) 2026 Nuh Naci Kusculu). Each test says
// which one it follows.

private func archived(_ title: String, _ url: String = "https://example.com/", secondsAgo: TimeInterval = 0,
                      from now: Date, space: UUID? = nil, index: Int? = nil, batch: UUID? = nil,
                      reason: ArchivedTab.Reason = .closed) -> ArchivedTab {
    ArchivedTab(url: URL(string: url)!, title: title, at: now.addingTimeInterval(-secondsAgo), reason: reason,
                space: space, index: index, batch: batch)
}

/// The rules, as functions of plain values.
struct TabArchiveRulesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - a month

    /// The earlier Opal testAMonthAndNoLonger, Search testAMonthOldTabGoes; the edge is
    /// this archive's: exactly a month old is not older than a month.
    @Test func aMonthAndNoLonger() {
        let month = TabArchive.keeps
        let kept = TabArchive.pruned([
            archived("An hour", secondsAgo: 3600, from: now),
            archived("A second short of a month", secondsAgo: month - 1, from: now),
            archived("A month to the second", secondsAgo: month, from: now),
            archived("A second past a month", secondsAgo: month + 1, from: now),
            archived("Last year", secondsAgo: 365 * 86_400, from: now),
        ], now: now)
        #expect(kept.map(\.title) == ["An hour", "A second short of a month", "A month to the second"])
    }

    // MARK: - a thousand

    /// Search testKeepsNoMoreThanTheCapAndTheNewest, the earlier Opal
    /// testTwoHundredASpaceNewestFirst.
    @Test func keepsTheNewestThousandNewestFirst() {
        let many = (0..<(TabArchive.cap + 40)).map { archived("Tab \($0)", secondsAgo: Double($0), from: now) }
        let kept = TabArchive.pruned(Array(many.reversed()), now: now)
        #expect(kept.count == TabArchive.cap)
        #expect(kept.first?.title == "Tab 0")
        #expect(kept.last?.title == "Tab \(TabArchive.cap - 1)", "the oldest forty went")
    }

    @Test func exactlyTheCapIsKeptWhole() {
        let full = (0..<TabArchive.cap).map { archived("Tab \($0)", secondsAgo: Double($0), from: now) }
        #expect(TabArchive.pruned(full, now: now) == full)
        #expect(TabArchive.pruned([], now: now).isEmpty)
    }

    /// The rule of Recently Closed (Browser.keepGhosts), applied to the file.
    @Test func theNewestBatchIsNeverSplit() {
        let batch = UUID()
        // More tabs closed at once than the archive holds: all of them stay.
        let together = (0..<(TabArchive.cap + 50)).map { (row: Int) in archived("Tab \(row)", from: now, index: row, batch: batch) }
        #expect(TabArchive.pruned(together, now: now).count == TabArchive.cap + 50)

        // Thirty closed together after 990 on their own: the oldest twenty
        // of those make room, and the thirty stay in the order of their rows.
        let singles = (0..<990).map { archived("Single \($0)", secondsAgo: 60 + Double($0), from: now) }
        let thirty = (0..<30).map { (row: Int) in archived("Batch \(row)", from: now, index: row, batch: batch) }
        let kept = TabArchive.pruned(singles + Array(thirty.reversed()), now: now)
        #expect(kept.count == TabArchive.cap)
        #expect(kept.prefix(30).map(\.title) == (0..<30).map { "Batch \($0)" })
        #expect(kept.last?.title == "Single 969")

        // One of the newest batch far down the list, past the cut: kept all the same.
        let old = archived("Batch, a day before", secondsAgo: 86_400, from: now, batch: batch)
        let newest = archived("Batch, just now", from: now, batch: batch)
        let between = (0..<TabArchive.cap).map { archived("Single \($0)", secondsAgo: 60 + Double($0), from: now) }
        let straddled = TabArchive.pruned([old] + between + [newest], now: now)
        #expect(straddled.count == TabArchive.cap + 1)
        #expect(straddled.first == newest)
        #expect(straddled.last == old)
        #expect(!straddled.contains { $0.title == "Single \(TabArchive.cap - 1)" }, "a tab on its own made room")
    }

    /// Only the newest batch is held whole: an older one at the cut is cut.
    @Test func anOlderBatchAtTheCutIsCut() {
        let batch = UUID()
        let singles = (0..<990).map { archived("Single \($0)", secondsAgo: Double($0), from: now) }
        let twenty = (0..<20).map { (row: Int) in archived("Batch \(row)", secondsAgo: 5_000, from: now, index: row, batch: batch) }
        let kept = TabArchive.pruned(singles + twenty, now: now)
        #expect(kept.count == TabArchive.cap)
        #expect(kept.filter { $0.batch == batch }.map(\.title) == (0..<10).map { "Batch \($0)" })
    }

    @Test func tabsThatLeftAtTheSameInstantKeepTheOrderOfTheirRows() {
        let batch = UUID()
        let kept = TabArchive.pruned([
            archived("Third", from: now, index: 7, batch: batch),
            archived("First", from: now, index: 2, batch: batch),
            archived("Second", from: now, index: 4, batch: batch),
        ], now: now)
        #expect(kept.map(\.title) == ["First", "Second", "Third"])
    }

    // MARK: - the list

    /// Search testSearchMatchesTitleAndAddress; the accents are Vane's
    /// `Library.matches` ("cafe" finds "Café"). Here the words are looked
    /// for in the title and the site, not the rest of the address.
    @Test func everyWordMustBeInTheTitleOrTheSite() {
        let all = [
            archived("Café society", "https://www.lemonde.fr/culture/article", secondsAgo: 10, from: now),
            archived("Swift Guide", "https://docs.example.com/swift/language", secondsAgo: 20, from: now),
            archived("", "https://news.example.org/today", secondsAgo: 30, from: now),
        ]
        func titles(_ query: String) -> [String] { TabArchive.listed(all, matching: query, now: now).map(\.title) }
        #expect(titles("") == ["Café society", "Swift Guide", ""])
        #expect(titles("   ") == ["Café society", "Swift Guide", ""], "spaces alone are no words")
        #expect(titles("cafe") == ["Café society"], "whatever the accents")
        #expect(titles("SOCIETY") == ["Café society"], "whatever the case")
        #expect(titles("lemonde") == ["Café society"], "by its site")
        #expect(titles("swift DOCS") == ["Swift Guide"], "one word in the title, the other in the site")
        #expect(titles("news.example") == [""], "a tab with no title is found by its site")
        #expect(titles("swift news").isEmpty, "every word, not any")
        #expect(titles("language").isEmpty, "not the rest of the address")
        #expect(titles("www").isEmpty, "the site is the host without its www.")
        #expect(titles("nothing").isEmpty)
    }

    /// The earlier Opal testTheArchiveIsOneSpacesOrEveryOnesNewestFirst.
    @Test func oneSpacesOrEveryOnesNewestFirst() {
        let studio = UUID(), work = UUID()
        let all = [
            archived("Dispersion and fire", "https://gemology.net/fire", secondsAgo: 5 * 3600, from: now, space: studio),
            archived("Issue 12", "https://linear.app/issue", secondsAgo: 3600, from: now, space: work),
            archived("Kerning pairs", "https://typecraft.io/kerning", secondsAgo: 2 * 3600, from: now, space: studio),
            archived("From no space", "https://example.org/", secondsAgo: 6 * 3600, from: now),
        ]
        #expect(TabArchive.listed(all, space: studio, now: now).map(\.title) == ["Kerning pairs", "Dispersion and fire"])
        #expect(TabArchive.listed(all, now: now).map(\.title)
                == ["Issue 12", "Kerning pairs", "Dispersion and fire", "From no space"])
        #expect(TabArchive.listed(all, matching: "kerning", space: work, now: now).isEmpty, "the words and the space both")
        #expect(TabArchive.listed(all, space: UUID(), now: now).isEmpty)
    }

    /// Search testAMonthOldTabGoes: not listed past its month, even before
    /// anything else is added.
    @Test func nothingIsListedPastItsMonth() {
        let all = [archived("Recent", secondsAgo: 86_400, from: now)]
        #expect(TabArchive.listed(all, now: now).count == 1)
        #expect(TabArchive.listed(all, now: now.addingTimeInterval(TabArchive.keeps)).isEmpty)
    }

    // MARK: - going back

    /// Vane's `Library.restoreTarget`.
    @Test func aTabGoesBackToItsSpaceIfItIsStillThere() {
        let studio = UUID(), work = UUID(), onScreen = UUID()
        let entry = archived("Kerning pairs", from: now, space: studio)
        #expect(TabArchive.restoreTarget(entry, spaces: [work, studio, onScreen], current: onScreen) == studio)
        #expect(TabArchive.restoreTarget(entry, spaces: [work, onScreen], current: onScreen) == onScreen,
                "its space was deleted since")
        #expect(TabArchive.restoreTarget(archived("No space", from: now), spaces: [work, studio], current: work) == work)
        #expect(TabArchive.restoreTarget(entry, spaces: [], current: onScreen) == onScreen)
    }

    // MARK: - never kept

    /// Search testNoNameOrPasswordIsKept (there the name is cut off; here
    /// the tab is not kept at all) and the guard of the earlier Opal's `TabArchive.add`.
    @Test func whatIsNeverKept() throws {
        let page = try #require(URL(string: "https://example.com/a?b=c#d"))
        #expect(TabArchive.eligible(url: page, private: false))
        #expect(TabArchive.eligible(url: try #require(URL(string: "http://localhost:8080/")), private: false))
        #expect(TabArchive.eligible(url: try #require(URL(string: "HTTPS://Example.com/")), private: false))
        #expect(!TabArchive.eligible(url: page, private: true), "a private tab leaves nothing")
        for bad in ["file:///Users/me/notes.txt", "about:blank", "opal://settings", "data:text/html,hi",
                    "ftp://example.com/file", "javascript:void(0)", "blob:https://example.com/1234",
                    "https://me:secret@site.example/x", "https://me@site.example/x", "https://:secret@site.example/x"] {
            let url = try #require(URL(string: bad))
            #expect(!TabArchive.eligible(url: url, private: false), "\(bad)")
        }
        #expect(TabArchive.entry(url: page, title: "A", reason: .closed, space: nil, spaceName: nil, index: 3,
                                 private: true) == nil)
        let made = try #require(TabArchive.entry(url: page, title: "A", reason: .auto, space: nil, spaceName: "Work",
                                                 index: 3, folder: "Reading", private: false, at: now))
        #expect(made.reason == .auto)
        #expect(made.index == 3)
        #expect(made.spaceName == "Work")
        #expect(made.folder == "Reading")
        #expect(made.at == now)
    }

    // MARK: - the file's shape

    /// Vane's check "an entry written before Spaces and Little Arc existed
    /// still decodes".
    @Test func anOlderFileStillDecodes() throws {
        let old = Data(#"[{"url":"https://a.example/","at":0}]"#.utf8)
        let decoded = try JSONDecoder().decode([ArchivedTab].self, from: old)
        #expect(decoded.count == 1)
        let entry = try #require(decoded.first)
        #expect(entry.url.absoluteString == "https://a.example/")
        #expect(entry.at == Date(timeIntervalSinceReferenceDate: 0))
        #expect(entry.title == "")
        #expect(entry.reason == .closed)
        #expect(entry.space == nil && entry.spaceName == nil && entry.index == nil && entry.batch == nil && entry.folder == nil)
        #expect(entry.label == "a.example")
    }

    @Test func anEntryRoundTripsWholeAndAReasonFromLaterReadsAsClosed() throws {
        let entry = ArchivedTab(url: try #require(URL(string: "https://www.typecraft.io/kerning")), title: "Kerning pairs",
                                at: now, reason: .auto, space: UUID(), spaceName: "Studio", index: 4, batch: UUID(),
                                folder: "Type")
        let back = try JSONDecoder().decode([ArchivedTab].self, from: JSONEncoder().encode([entry]))
        #expect(back == [entry])
        #expect(entry.host == "typecraft.io")
        #expect(entry.label == "Kerning pairs")

        let later = Data(#"[{"url":"https://a.example/","at":0,"reason":"moved"}]"#.utf8)
        #expect(try JSONDecoder().decode([ArchivedTab].self, from: later).first?.reason == .closed)
    }

    @Test func whatLeftMeanwhileGoesOverWhatWasKept() {
        let kept = archived("Kept", secondsAgo: 60, from: now)
        var again = kept
        again.reason = .auto
        let new = archived("New", from: now)
        let merged = TabArchive.merged([kept], [new, again])
        #expect(merged.count == 2, "one entry per id")
        #expect(merged.first { $0.id == kept.id }?.reason == .auto, "the newer one's")
    }
}

/// The store and its file, each test on a file of its own.
@MainActor @Suite(.serialized)
final class TabArchiveStoreTests {
    let folder: URL
    let file: URL
    /// To the second, and recent: the store prunes by the clock.
    let now = Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down))

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("opal-archive-tests-\(UUID().uuidString)", isDirectory: true)
        file = folder.appendingPathComponent("archive.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func onDisk() throws -> [ArchivedTab] {
        try JSONDecoder().decode([ArchivedTab].self, from: Data(contentsOf: file))
    }

    private func write(_ entries: [ArchivedTab]) throws {
        try JSONEncoder().encode(entries).write(to: file)
    }

    /// Search testSurvivesARelaunch.
    @Test func survivesARelaunch() throws {
        let archive = TabArchive(file: file, loading: .now)
        #expect(archive.loaded)
        #expect(archive.entries.isEmpty)
        archive.add(archived("One", "https://site1.example/page", secondsAgo: 1, from: now))
        archive.add(archived("Two", "https://site2.example/page", from: now, space: UUID(), index: 2))
        #expect(archive.entries.map(\.title) == ["Two", "One"], "newest first")
        archive.flush()

        let again = TabArchive(file: file, loading: .now)
        #expect(again.entries == archive.entries)
        #expect(again.entries.first?.at == now)

        again.clear()
        again.flush()
        #expect(TabArchive(file: file, loading: .now).entries.isEmpty)
    }

    /// Lilo testTheArchiveOutlivesTheLaunchForThirtyDays.
    @Test func whatIsPastItsMonthGoesAtLaunchAndTheFileFollows() throws {
        try write([
            archived("Old", secondsAgo: 31 * 86_400, from: now),
            archived("Recent", secondsAgo: 3600, from: now),
        ])
        let archive = TabArchive(file: file, loading: .now)
        #expect(archive.entries.map(\.title) == ["Recent"])
        archive.flush()
        #expect(try onDisk().map(\.title) == ["Recent"])
    }

    /// Lilo testRestoringAnUnchangedArchiveLeavesTheFileAlone.
    @Test func anUnchangedArchiveLeavesTheFileAlone() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let saved = try encoder.encode([archived("Recent", secondsAgo: 3600, from: now)])
        try saved.write(to: file)
        let archive = TabArchive(file: file, loading: .now)
        archive.flush()
        #expect(archive.entries.map(\.title) == ["Recent"])
        #expect(try Data(contentsOf: file) == saved)
    }

    /// Lilo testAnUnreadableArchiveIsSetAsideNotOverwritten; set aside the
    /// way this repo does it (Store.quarantine).
    @Test func anUnreadableFileIsSetAsideNotOverwritten() throws {
        let broken = Data("not json".utf8)
        try broken.write(to: file)

        let archive = TabArchive(file: file, loading: .now)
        #expect(archive.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("archive.unreadable-") }
        #expect(aside.count == 1)
        let kept = folder.appendingPathComponent(try #require(aside.first))
        #expect(try Data(contentsOf: kept) == broken)

        // The next save makes a new file and leaves the one set aside alone.
        archive.add(archived("After", from: now))
        archive.flush()
        #expect(try onDisk().map(\.title) == ["After"])
        #expect(try Data(contentsOf: kept) == broken)
    }

    /// A tab that leaves while the file is still being read (the tidy-up at
    /// launch runs before the first frame) is merged with what the file
    /// held, and nothing is written over a file not yet read.
    @Test func tabsThatLeaveBeforeTheFirstReadAreMergedNotLost() throws {
        try write([archived("Kept from before", secondsAgo: 3600, from: now)])
        let before = try Data(contentsOf: file)

        let archive = TabArchive(file: file, loading: .deferred)
        #expect(!archive.loaded)
        archive.add(archived("Left at launch", from: now))
        #expect(archive.entries.map(\.title) == ["Left at launch"])
        archive.flush()
        #expect(try Data(contentsOf: file) == before, "not written before it is read")

        archive.finishLoading(TabArchive.read(file))
        #expect(archive.loaded)
        #expect(archive.entries.map(\.title) == ["Left at launch", "Kept from before"])
        archive.flush()
        #expect(try onDisk().map(\.title) == ["Left at launch", "Kept from before"])

        // A second landing changes nothing.
        archive.finishLoading(TabArchive.Read(entries: []))
        #expect(archive.entries.count == 2)
    }

    /// This repo's own: a quit before the first read has landed still
    /// writes what left since launch, over what the file held.
    @Test func aQuitBeforeTheFirstReadKeepsWhatLeftSinceLaunch() throws {
        try write([archived("Kept from before", secondsAgo: 3600, from: now)])
        let archive = TabArchive(file: file, loading: .deferred)
        archive.add(archived("Left at launch", from: now))
        #expect(!archive.loaded)
        archive.flushAtQuit()
        #expect(archive.loaded)
        #expect(try onDisk().map(\.title) == ["Left at launch", "Kept from before"])
    }

    @Test func whatWasTakenOutBeforeTheFirstReadStaysOut() throws {
        let batch = UUID()
        let tidied = archived("Tidied", secondsAgo: 600, from: now, batch: batch)
        let reopened = archived("Reopened", secondsAgo: 500, from: now)
        let older = archived("Older", secondsAgo: 86_400, from: now)
        try write([tidied, reopened, older])

        let archive = TabArchive(file: file, loading: .deferred)
        #expect(archive.remove(ids: [reopened.id]).isEmpty, "not seen yet")
        archive.retag(batch: batch, as: .auto)
        archive.finishLoading(TabArchive.read(file))
        #expect(archive.entries.map(\.title) == ["Tidied", "Older"])
        #expect(archive.entries.first?.reason == .auto)
        archive.flush()
        #expect(try onDisk().map(\.title) == ["Tidied", "Older"])

        // Cleared before the read: what the file held from that span goes too.
        try write([tidied, reopened, older])
        let cleared = TabArchive(file: file, loading: .deferred)
        cleared.clear(since: now.addingTimeInterval(-3600))
        cleared.finishLoading(TabArchive.read(file))
        #expect(cleared.entries.map(\.title) == ["Older"])
    }

    /// Search testRemoveAndClear, and its `clear(since:)` for Clear
    /// History's ranges.
    @Test func removeClearAndBatches() {
        let archive = TabArchive(file: file, loading: .now)
        let batch = UUID()
        let one = archived("One", secondsAgo: 3 * 3600, from: now)
        let two = archived("Two", secondsAgo: 2 * 3600, from: now, index: 0, batch: batch)
        let three = archived("Three", secondsAgo: 2 * 3600, from: now, index: 1, batch: batch)
        let four = archived("Four", secondsAgo: 60, from: now)
        archive.add([one, two, three, four])
        #expect(archive.entries.map(\.title) == ["Four", "Two", "Three", "One"])
        #expect(archive.together(batch).map(\.title) == ["Two", "Three"])

        archive.retag(batch: batch, as: .auto)
        #expect(archive.entries.filter { $0.reason == .auto }.map(\.title) == ["Two", "Three"])

        #expect(archive.remove(ids: [four.id, UUID()]) == [four])
        #expect(archive.entries.map(\.title) == ["Two", "Three", "One"])
        #expect(archive.remove(ids: []).isEmpty)

        archive.clear(since: now.addingTimeInterval(-2 * 3600))
        #expect(archive.entries.map(\.title) == ["One"], "at or after the cut")

        archive.add([two, three])
        #expect(archive.remove(batch: batch).map(\.title) == ["Two", "Three"])
        #expect(archive.entries.map(\.title) == ["One"])

        archive.clear()
        #expect(archive.entries.isEmpty)
    }

    @Test func anEntryAddedAgainIsOneEntry() {
        let archive = TabArchive(file: file, loading: .now)
        let entry = archived("Once", from: now)
        archive.add(entry)
        archive.add(entry)
        #expect(archive.entries == [entry])
    }

    @Test func whatIsNeverKeptNeverReachesTheListOrTheFile() throws {
        let archive = TabArchive(file: file, loading: .now)
        archive.add([
            ArchivedTab(url: try #require(URL(string: "file:///Users/me/notes.txt")), title: "A file", at: now),
            ArchivedTab(url: try #require(URL(string: "https://me:secret@site.example/x")), title: "Signed", at: now),
        ])
        archive.flush()
        #expect(archive.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aStoreThatDoesNotPersistWritesNothing() {
        let archive = TabArchive(file: file, persist: false)
        #expect(archive.loaded)
        archive.add(archived("In memory", from: now))
        archive.flush()
        #expect(archive.entries.count == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
