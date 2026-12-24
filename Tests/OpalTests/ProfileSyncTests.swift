import Foundation
import Testing
import SyncKit
@testable import Opal

/// Profile names and deletions between Macs (Profiles.swift): two copies
/// of the records merged profile by profile, what a copy from another Mac
/// does to this Mac's file, the sync records that carry them, and when a
/// profile deleted elsewhere may be erased here. Fixtures only: no account
/// and no iCloud (the two-Mac run is ICloudTransportTests').
struct ProfileSyncTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!

    private func record(_ id: UUID, _ name: String, gone: Bool = false, at edited: Double = 10) -> BrowsingProfile {
        BrowsingProfile(id: id, name: name, edited: edited, gone: gone)
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("profile-sync-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - two copies into one

    @Test func theNewerEditWinsPerProfile() {
        let mine = [record(a, "Work", at: 10), record(b, "Side", at: 30)]
        let theirs = [record(a, "Office", at: 20), record(b, "Old side", at: 5)]
        #expect(Profiles.merged(mine, theirs) == [record(a, "Office", at: 20), record(b, "Side", at: 30)])
        // The same from the other Mac's side: both end with one list.
        #expect(Profiles.merged(theirs, mine) == Profiles.merged(mine, theirs))
    }

    @Test func aDeletionNewerThanARenameWinsAndAnOlderOneLoses() {
        #expect(Profiles.merged([record(a, "Work", at: 10)], [record(a, "Work", gone: true, at: 20)]) == [record(a, "Work", gone: true, at: 20)])
        #expect(Profiles.merged([record(a, "Back", at: 30)], [record(a, "Work", gone: true, at: 20)]) == [record(a, "Back", at: 30)])
    }

    @Test func aTieGoesToGone() {
        let live = record(a, "Work", at: 10), gone = record(a, "Work", gone: true, at: 10)
        #expect(Profiles.merged([live], [gone]) == [gone])
        #expect(Profiles.merged([gone], [live]) == [gone])
    }

    @Test func aTieBetweenTwoNamesGoesTheSameWayOnBothMacs() {
        let one = record(a, "Alpha", at: 10), two = record(a, "Beta", at: 10)
        #expect(Profiles.merged([one], [two]) == Profiles.merged([two], [one]))
    }

    @Test func aProfileOnlyOneSideHasIsKeptAndTheListIsInOneOrder() {
        let merged = Profiles.merged([record(b, "Side")], [record(a, "Work")])
        #expect(merged == [record(a, "Work"), record(b, "Side")])
        #expect(Profiles.merged([record(a, "Work")], [record(b, "Side")]) == merged)
        #expect(Profiles.merged([], []) == [])
    }

    // MARK: - a copy from another Mac

    @Test func aMacWithNoFileTakesTheOthersNames() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(Profiles.take([record(b, "Side"), record(a, "Office", at: 20)], in: folder))
        #expect(Profiles.saved(in: folder) == [record(a, "Office", at: 20), record(b, "Side")])
    }

    @Test func takingTheSameCopyTwiceWritesOnce() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(Profiles.take([record(a, "Office", at: 20)], in: folder))
        #expect(!Profiles.take([record(a, "Office", at: 20)], in: folder))
    }

    @Test func anOlderCopyDoesNotUndoARenameHere() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        Profiles.save([record(a, "Office", at: 20)], in: folder)
        #expect(!Profiles.take([record(a, "Work", at: 10)], in: folder))
        #expect(Profiles.saved(in: folder) == [record(a, "Office", at: 20)])
    }

    // MARK: - stamps

    @Test func anEditIsNeverStampedBehindTheRecordItChanges() {
        // This Mac's clock is behind the Mac that wrote the record: a
        // rename or a deletion here still counts as the later of the two.
        let ahead = [record(a, "Office", at: 500)]
        #expect(Profiles.kept(ahead, a, name: "Studio", at: 100) == [record(a, "Studio", at: 501)])
        #expect(Profiles.removed(ahead, a, name: "Office", at: 100) == [record(a, "Office", gone: true, at: 501)])
        #expect(Profiles.kept(ahead, a, name: "Studio", at: 900) == [record(a, "Studio", at: 900)])
    }

    @Test func aNameWrittenDownAsAGuessLosesToAnyTypedOne() {
        // A profile nobody named is written down under its space's name
        // when that space leaves. That is this Mac's guess, not an edit.
        let pinned = Profiles.pinned([], a, name: "Work")
        #expect(pinned == [record(a, "Work", at: 0)])
        #expect(Profiles.merged(pinned, [record(a, "Office", at: 20)]) == [record(a, "Office", at: 20)])
        // One already written down is left as it is.
        #expect(Profiles.pinned([record(a, "Office", at: 20)], a, name: "Work") == [record(a, "Office", at: 20)])
        #expect(Profiles.pinned([record(a, "Office", gone: true, at: 20)], a, name: "Work") == [record(a, "Office", gone: true, at: 20)])
    }

    // MARK: - the records that carry them

    @Test func eachProfileIsARecordAndReadsBackTheSame() throws {
        let list = [record(a, "Office", at: 20), record(b, "Side", gone: true, at: 30)]
        let journal = try Journal(path: nil, device: "mac-a")
        try journal.reconcile(SyncShapes.spaceProfile, Profiles.records(list))
        #expect(Profiles.profiles(from: journal.all(SyncShapes.spaceProfile)) == list)
    }

    @Test func aRecordThatIsNoProfileIsLeftOut() throws {
        let journal = try Journal(path: nil, device: "mac-a")
        try journal.reconcile(SyncShapes.spaceProfile, ["not-an-id": ["name": .string("X"), "edited": .number(1), "gone": .bool(false)],
                                                        b.uuidString: ["edited": .number(1)]])
        #expect(Profiles.profiles(from: journal.all(SyncShapes.spaceProfile)).isEmpty)
    }

    @Test func aFlushTellsTheFilesProfilesAndAnEmptyFileRemovesNone() throws {
        let journal = try Journal(path: nil, device: "mac-a")
        var flush = SyncCenter.Flush(collections: [SyncShapes.space])
        flush.profiles = [record(a, "Office", at: 20)]
        try SyncCenter.tell(flush, into: journal)
        #expect(Profiles.profiles(from: journal.living(SyncShapes.spaceProfile)) == [record(a, "Office", at: 20)])
        // A Mac new to profiles has no file: what the others wrote stands.
        flush.profiles = []
        try SyncCenter.tell(flush, into: journal)
        #expect(Profiles.profiles(from: journal.living(SyncShapes.spaceProfile)) == [record(a, "Office", at: 20)])
    }

    @Test func aStaleFileDoesNotUndoANewerRecord() throws {
        let journal = try Journal(path: nil, device: "mac-a")
        try journal.reconcile(SyncShapes.spaceProfile, Profiles.records([record(a, "Office", at: 20)]))
        var flush = SyncCenter.Flush(collections: [SyncShapes.space])
        flush.profiles = [record(a, "Work", at: 10)]
        try SyncCenter.tell(flush, into: journal)
        #expect(Profiles.profiles(from: journal.living(SyncShapes.spaceProfile)) == [record(a, "Office", at: 20)])
    }

    @Test func profilesTravelAsTheirOwnKindWithTheSpaces() {
        // iCloud carries no files (ICloudKinds): the names go as records.
        #expect(!SyncShapes.files.contains(Profiles.fileName))
        #expect(ICloudKinds.may(SyncShapes.spaceProfile))
        #expect(SyncCategory.spaces.collections.contains(SyncShapes.spaceProfile))
    }

    // MARK: - a profile deleted on another Mac

    @Test func aDeletedProfileWaitsForItsSpacesThenIsErasedOnce() {
        let work = Space(id: a, name: "Work", icon: "💼", ownSignIns: true)
        let clients = Space(id: UUID(), name: "Clients", icon: "📁", ownSignIns: true, signInWith: a)
        let saved = [record(a, "Work", gone: true), record(b, "Side")]
        #expect(Profiles.erasable(saved, spaces: [work, clients], done: []).isEmpty)
        #expect(Profiles.erasable(saved, spaces: [clients], done: []).isEmpty)
        var moved = clients
        moved.ownSignIns = false
        moved.signInWith = nil
        #expect(Profiles.erasable(saved, spaces: [moved], done: []) == [a])
        #expect(Profiles.erasable(saved, spaces: [moved], done: [a]).isEmpty)
        // One kept is never erasable, with or without a space.
        #expect(Profiles.erasable([record(b, "Side")], spaces: [], done: []).isEmpty)
    }

    @Test func theFirstProfileIsNeverErasable() {
        let saved = [record(Space.firstID, "Personal", gone: true), record(Space.retiredMailID, "Mail", gone: true), record(Space.pinsID, "Pins", gone: true)]
        #expect(Profiles.erasable(saved, spaces: [], done: []).isEmpty)
    }
}
