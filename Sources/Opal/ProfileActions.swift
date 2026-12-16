import Foundation
import WebKit

// What can be done to a profile: made, renamed, a space moved into it,
// signed out, deleted. Settings › Profiles and a space's Profile menu call
// these; the records are Profiles.swift's.
//
// A profile's sign-ins are only ever erased through Spaces.eraseLater, a
// day after, so Restore Data and ⌘Z have the same day they have for a
// deleted space. Deleting moves the spaces out first, as lilo's
// ProfileManager.deleteProfile(id:successor:) does (MIT), and stops before
// anything moves when the list cannot be saved, as Vane's
// ProfileManager.delete does (MIT).

extension Browser {
    /// The profiles, as Settings lists them.
    var profiles: [Profiles.Listed] { Profiles.listed(spaces, saved: Profiles.saved()) }

    private static var profileClock: Double { Date().timeIntervalSince1970 }

    /// A profile with no space in it yet, signed out of everything, under
    /// a name no other has. Nil when it could not be written down.
    @discardableResult
    func makeProfile(named name: String) -> UUID? {
        let saved = Profiles.saved()
        let taken = Profiles.listed(spaces, saved: saved).map(\.name)
        let id = UUID()
        let list = Profiles.kept(saved, id, name: Profiles.freeName(name, taken: taken), at: Self.profileClock)
        return Profiles.save(list) ? id : nil
    }

    /// Its name, and only that: its spaces keep theirs. A name of nothing
    /// but spaces changes nothing.
    func renameProfile(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = Profiles.saved()
        guard !name.isEmpty, Profiles.listed(spaces, saved: saved).contains(where: { $0.id == id }),
              Profiles.name(of: id, among: spaces, saved: saved) != name else { return }
        Profiles.save(Profiles.kept(saved, id, name: name, at: Self.profileClock))
    }

    /// The records with these profiles written down under the names they
    /// go by now, for any that had no record: a profile named for a space
    /// keeps that name when the space leaves, and one left with no space
    /// stays listed. One deleted and still in use is left as it is. The
    /// name is this Mac's guess (Profiles.pinned): one typed elsewhere wins.
    func named(_ ids: [UUID], in saved: [BrowsingProfile]) -> [BrowsingProfile] {
        ids.reduce(saved) { Profiles.pinned($0, $1, name: Profiles.name(of: $1, among: spaces, saved: saved)) }
    }

    /// A space into another profile: its tabs, pins and look stay, and it
    /// signs in where that profile's spaces do, or signed out of
    /// everything in one with no space yet. The profile it leaves stays,
    /// with its sign-ins, even with no space left in it. False for a space
    /// or a profile that is not there, or when nothing could be saved.
    @discardableResult
    func moveSpace(_ space: UUID, toProfile profile: UUID) -> Bool {
        let saved = Profiles.saved()
        guard let moving = spaces.first(where: { $0.id == space }), space != Space.mailID, space != Space.pinsID,
              Profiles.listed(spaces, saved: saved).contains(where: { $0.id == profile }) else { return false }
        guard moving.profileID != profile else { return true }
        let list = named([moving.profileID, profile], in: saved)
        if list != saved, !Profiles.save(list) { return false }
        setSpaceProfile(space, store: profile)
        return true
    }

    /// A profile gone: its spaces into the first one, signed in as that
    /// one is, and its own sign-ins and extensions erased from this Mac a
    /// day later. Never the first, which Mail and every space without
    /// sign-ins of its own use. False, with nothing moved, when the list
    /// could not be saved.
    @discardableResult
    func deleteProfile(_ id: UUID, on corner: Toaster? = nil) -> Bool {
        let saved = Profiles.saved()
        guard id != Space.firstID, let profile = Profiles.listed(spaces, saved: saved).first(where: { $0.id == id }) else { return false }
        // The first keeps its name, whoever joins it.
        let list = Profiles.removed(named(profile.spaces.isEmpty ? [] : [Space.firstID], in: saved), id, name: profile.name, at: Self.profileClock)
        guard Profiles.save(list) else { return false }
        for space in profile.spaces { setSpaceProfile(space.id, store: Space.firstID) }
        Spaces.eraseLater(id)
        announce("\(profile.name) deleted", mark: "person.crop.circle.badge.minus", on: corner)
        return true
    }

    /// Signed out of every site in one profile: its cookies and everything
    /// its sites left on this Mac. Its history and extensions stay, and so
    /// does every other profile. The task ends when it is done.
    @discardableResult
    func signOut(profile id: UUID, on corner: Toaster? = nil) -> Task<Void, Never> {
        let store = id == Space.firstID ? Store.websites : Spaces.store(identified: id)
        let name = Profiles.name(of: id, among: spaces, saved: Profiles.saved())
        return Task { @MainActor [weak self] in
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            let whole = await ChromiumSiteData.clear([.cookies, .cache], in: [store]) {
                ChromiumClearingDebt.owe(ChromiumClearingDebt.everything, store: $0)
            }
            EngineStorageCarry.forgetAll(stores: [store])
            self?.announce(whole ? "Signed out of \(name)" : "Some sites could not be signed out", mark: "cookie",
                           feedback: whole ? .success : nil, on: corner)
        }
    }
}
