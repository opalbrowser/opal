import Foundation
import Testing
@testable import Opal

/// A profile's record and the rules around it (Profiles.swift): who is
/// listed, what a profile is called, and what the file on disk is worth.
/// No window and no browser: spaces are made by hand.
struct ProfilesTests {
    private func space(_ name: String, id: UUID = UUID(), own: Bool = false, with other: UUID? = nil) -> Space {
        Space(id: id, name: name, icon: "📁", ownSignIns: own, signInWith: other)
    }

    private func record(_ id: UUID, _ name: String, gone: Bool = false, at edited: Double = 10) -> BrowsingProfile {
        BrowsingProfile(id: id, name: name, edited: edited, gone: gone)
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("profiles-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    // MARK: - who is listed

    @Test func theFirstProfileIsListedFirstEvenWithNoSpace() {
        let work = space("Work", own: true)
        let listed = Profiles.listed([work], saved: [])
        #expect(listed.map(\.id) == [Space.firstID, work.id])
        #expect(listed[0].name == "Personal")
        #expect(listed[0].spaces.isEmpty)
        #expect(listed[0].isFirst)
        #expect(!listed[1].isFirst)
    }

    @Test func spacesOfOneStoreAreOneProfileInTheSpacesOrder() {
        let work = space("Work", own: true)
        let home = space("Home", id: Space.firstID)
        let clients = space("Clients", own: true, with: work.id)
        let travel = space("Travel")
        let listed = Profiles.listed([work, home, clients, travel], saved: [])
        #expect(listed.map(\.id) == [Space.firstID, work.id])
        #expect(listed[0].spaces.map(\.name) == ["Home", "Travel"])
        #expect(listed[1].spaces.map(\.name) == ["Work", "Clients"])
    }

    @Test func mailAndTheSharedPinsAreNobodysSpaces() {
        let mail = space("Mail", id: Space.retiredMailID)
        let pins = space("Pins", id: Space.pinsID, own: true)
        let listed = Profiles.listed([mail, pins], saved: [])
        #expect(listed.map(\.id) == [Space.firstID])
        #expect(listed[0].spaces.isEmpty)
    }

    @Test func aKeptProfileWithNoSpaceIsListedAndAGoneOneIsNot() {
        let kept = UUID(), gone = UUID()
        let listed = Profiles.listed([space("Home", id: Space.firstID)], saved: [record(gone, "Old", gone: true), record(kept, "Side")])
        #expect(listed.map(\.id) == [Space.firstID, kept])
        #expect(listed[1].name == "Side")
        #expect(listed[1].spaces.isEmpty)
    }

    @Test func profilesWithNoSpaceAreListedByName() {
        let side = UUID(), archive = UUID()
        for saved in [[record(side, "Side"), record(archive, "archive")], [record(archive, "archive"), record(side, "Side")]] {
            #expect(Profiles.listed([], saved: saved).map(\.name) == ["Personal", "archive", "Side"])
        }
    }

    @Test func aGoneProfileASpaceStillUsesIsListed() {
        let work = space("Work", own: true)
        let listed = Profiles.listed([work], saved: [record(work.id, "Office", gone: true)])
        #expect(listed.map(\.id) == [Space.firstID, work.id])
        #expect(listed[1].spaces.map(\.id) == [work.id])
    }

    // MARK: - names

    @Test func aRecordNamesItsProfileElseItsOwnSpaceDoes() {
        let work = space("Work", own: true)
        let clients = space("Clients", own: true, with: work.id)
        // Its own space names it, wherever that space is in the order.
        #expect(Profiles.name(of: work.id, among: [clients, work], saved: []) == "Work")
        // With its own space gone, the first member does.
        #expect(Profiles.name(of: work.id, among: [clients], saved: []) == "Clients")
        // A record wins over both, unless it has no name.
        #expect(Profiles.name(of: work.id, among: [clients, work], saved: [record(work.id, "Office")]) == "Office")
        #expect(Profiles.name(of: work.id, among: [clients, work], saved: [record(work.id, "  ")]) == "Work")
        #expect(Profiles.name(of: Space.firstID, among: [], saved: []) == "Personal")
    }

    @Test func aFreeNameCountsUp() {
        #expect(Profiles.freeName("Work", taken: []) == "Work")
        #expect(Profiles.freeName("Work", taken: ["Work"]) == "Work 2")
        #expect(Profiles.freeName("Work", taken: ["Work", "Work 2"]) == "Work 3")
        #expect(Profiles.freeName(" work ", taken: ["Work"]) == "work 2")
        #expect(Profiles.freeName("  ", taken: []) == "New Profile")
        #expect(Profiles.freeName("", taken: ["New Profile"]) == "New Profile 2")
    }

    @Test func countsReadAsWords() {
        #expect(Profiles.count(0) == "No spaces")
        #expect(Profiles.count(1) == "1 space")
        #expect(Profiles.count(3) == "3 spaces")
    }

    // MARK: - keeping and removing

    @Test func aProfileIsKeptWhileItsRecordIsNotGone() {
        let id = UUID()
        #expect(!Profiles.keeps(id, saved: []))
        let kept = Profiles.kept([], id, name: "Side", at: 20)
        #expect(kept == [record(id, "Side", at: 20)])
        #expect(Profiles.keeps(id, saved: kept))
        let removed = Profiles.removed(kept, id, name: "Side", at: 30)
        #expect(removed == [record(id, "Side", gone: true, at: 30)])
        #expect(!Profiles.keeps(id, saved: removed))
        // Kept again, it is back, under the name it is given.
        #expect(Profiles.kept(removed, id, name: "Side again", at: 40) == [record(id, "Side again", at: 40)])
        // One never heard of can be removed all the same: the other Mac hears of it.
        let other = UUID()
        #expect(Profiles.removed([], other, name: "Gone", at: 5) == [record(other, "Gone", gone: true, at: 5)])
    }

    // MARK: - the file

    @Test func recordsRoundTripThroughDisk() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = [record(UUID(), "Work"), record(UUID(), "Old", gone: true, at: 12.5)]
        #expect(Profiles.save(list, in: folder))
        // On disk in one order whichever Mac wrote them: by id.
        #expect(Profiles.saved(in: folder) == list.sorted { $0.id.uuidString < $1.id.uuidString })
        #expect(names(in: folder) == [Profiles.fileName])
    }

    @Test func aFileWithoutGoneReadsAsNotGone() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        let json = #"[{"id":"\#(id.uuidString)","name":"Work","edited":7}]"#
        try Data(json.utf8).write(to: folder.appendingPathComponent(Profiles.fileName))
        #expect(Profiles.saved(in: folder) == [record(id, "Work", at: 7)])
    }

    @Test func anUnreadableFileIsSetAsideAndNothingIsGone() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bytes = Data("not a list".utf8)
        try bytes.write(to: folder.appendingPathComponent(Profiles.fileName))
        #expect(Profiles.saved(in: folder).isEmpty)
        // The bytes are kept under another name, and the file is out of the way.
        let left = names(in: folder)
        #expect(left.count == 1)
        let aside = try #require(left.first)
        #expect(aside.hasPrefix("space-profiles.unreadable-"))
        #expect(try Data(contentsOf: folder.appendingPathComponent(aside)) == bytes)
        // Every profile a space uses is still listed, by its space's name.
        let work = space("Work", own: true)
        let listed = Profiles.listed([work], saved: Profiles.saved(in: folder))
        #expect(listed.map(\.name) == ["Personal", "Work"])
    }

    @Test func aFailedWriteSaysSo() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A folder where the file should be: nothing can be written there.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(Profiles.fileName), withIntermediateDirectories: true)
        #expect(!Profiles.save([record(UUID(), "Work")], in: folder))
    }

    @Test func listingWritesNothing() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let work = space("Work", own: true)
        let saved = Profiles.saved(in: folder)
        #expect(saved.isEmpty)
        _ = Profiles.listed([work], saved: saved)
        _ = Profiles.name(of: work.id, among: [work], saved: saved)
        #expect(names(in: folder).isEmpty)
    }
}
