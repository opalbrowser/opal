import AppKit
import Foundation
import SyncKit
import Testing
import WebKit
@testable import Opal

/// What can be done to a profile (ProfileActions.swift): made, renamed, a
/// space moved into it, signed out, deleted. Every file, setting and cookie
/// below belongs to an isolated test world.
@MainActor
@Suite(.serialized, .spacesListAlone)
struct ProfileActionsTests {
    /// Personal on the shared sign-ins; Work with its own; Clients signed
    /// in with Work. The window is on Personal.
    private func world(_ check: (Browser, Space, Space) async throws -> Void) async throws {
        try #require(Store.testing)
        Session.settle()
        let saved = Spaces.read(), sharing = Spaces.sharing, current = Spaces.current
        let settings = Store.settings
        let keys = ["spaces", "space.current", "spaces.erasing-soon", "spaces.erasing", "spaces.erasing-later", "pins.everySpace", "profiles.swept"]
        let kept = keys.map { ($0, settings.object(forKey: $0)) }
        let files = ["session.json", "session-\(Space.pinsID.uuidString).json", Profiles.fileName]
            .map { (Store.file($0), try? Data(contentsOf: Store.file($0))) }
        try? FileManager.default.removeItem(at: Store.file(Profiles.fileName))
        let personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)
        let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)
        let clients = Space(id: UUID(), name: "Clients", icon: "📁", ownSignIns: true, signInWith: work.id)
        settings.set(false, forKey: "pins.everySpace")
        Spaces.write([personal, work, clients])
        let browser = Browser(windowID: UUID())
        browser.prefs.usesSpaces = true
        browser.spaces = [personal, work, clients]
        browser.spaceID = personal.id
        Spaces.sharing = [personal.id]
        browser.lay([])
        defer {
            browser.letGo()
            Spaces.write(saved); Spaces.sharing = sharing; Spaces.current = current
            for (key, value) in kept { settings.set(value, forKey: key) }
            Session.settle()
            for id in [personal.id, work.id, clients.id] {
                let suffix = id == Space.firstID ? "" : "-\(id.uuidString)"
                try? FileManager.default.removeItem(at: Store.file("session-window-\(browser.windowID!.uuidString)\(suffix).json"))
            }
            Session.erase(space: work.id); Session.erase(space: clients.id)
            settings.removeObject(forKey: "window.\(browser.windowID!.uuidString).space")
            for (url, data) in files {
                try? FileManager.default.removeItem(at: url)
                if let data { try? data.write(to: url, options: .atomic) }
            }
        }
        try await check(browser, work, clients)
    }

    private func profile(_ id: UUID, in browser: Browser) -> Profiles.Listed? {
        browser.profiles.first { $0.id == id }
    }

    // MARK: - made and renamed

    @Test func theWorldStartsWithTwoProfilesAndNoFile() async throws {
        try await world { browser, work, clients in
            #expect(browser.profiles.map(\.name) == ["Personal", "Work"])
            #expect(browser.profiles.map { $0.spaces.map(\.name) } == [["Personal"], ["Work", "Clients"]])
            #expect(!FileManager.default.fileExists(atPath: Store.file(Profiles.fileName).path))
        }
    }

    @Test func aNewProfileIsListedEmptyAndSignedOut() async throws {
        try await world { browser, work, _ in
            let made = try #require(browser.makeProfile(named: "Side"))
            let listed = try #require(profile(made, in: browser))
            #expect(listed.name == "Side")
            #expect(listed.spaces.isEmpty)
            #expect(Profiles.keeps(made, saved: Profiles.saved()))
            #expect(made != work.id && made != Space.firstID)
            // A name already taken is made its own.
            let second = try #require(browser.makeProfile(named: "Work"))
            #expect(profile(second, in: browser)?.name == "Work 2")
        }
    }

    @Test func renamingSticksAndAnEmptyNameDoesNot() async throws {
        try await world { browser, work, _ in
            browser.renameProfile(work.id, to: "  Office ")
            #expect(profile(work.id, in: browser)?.name == "Office")
            #expect(Profiles.saved().first { $0.id == work.id }?.name == "Office")
            browser.renameProfile(work.id, to: "   ")
            #expect(profile(work.id, in: browser)?.name == "Office")
            // The space keeps its own name.
            #expect(browser.spaces.first { $0.id == work.id }?.name == "Work")
        }
    }

    // MARK: - a space moved

    @Test func movingASpaceChangesItsStoreAndKeepsBothNames() async throws {
        try await world { browser, work, clients in
            #expect(browser.moveSpace(work.id, toProfile: Space.firstID))
            let moved = try #require(browser.spaces.first { $0.id == work.id })
            #expect(moved.profileID == Space.firstID)
            #expect(Spaces.read().first { $0.id == work.id }?.profileID == Space.firstID)
            // Clients stays where it was, and its profile is not renamed
            // for it now that Work, which named it, has left.
            #expect(browser.spaces.first { $0.id == clients.id }?.profileID == work.id)
            #expect(browser.profiles.map(\.name) == ["Personal", "Work"])
            #expect(browser.profiles.map { $0.spaces.map(\.name) } == [["Personal", "Work"], ["Clients"]])
        }
    }

    @Test func aSpaceMovesIntoAProfileWithNoSpaces() async throws {
        try await world { browser, _, clients in
            let side = try #require(browser.makeProfile(named: "Side"))
            #expect(browser.moveSpace(clients.id, toProfile: side))
            #expect(browser.spaces.first { $0.id == clients.id }?.profileID == side)
            #expect(profile(side, in: browser)?.spaces.map(\.name) == ["Clients"])
            #expect(profile(side, in: browser)?.name == "Side")
        }
    }

    @Test func movingToAProfileThatIsNotThereDoesNothing() async throws {
        try await world { browser, _, clients in
            #expect(!browser.moveSpace(clients.id, toProfile: UUID()))
            #expect(!browser.moveSpace(UUID(), toProfile: Space.firstID))
            #expect(browser.spaces.first { $0.id == clients.id }?.profileID != Space.firstID)
        }
    }

    @Test func movingTheLastSpaceOutKeepsTheProfile() async throws {
        try await world { browser, work, clients in
            #expect(browser.moveSpace(clients.id, toProfile: Space.firstID))
            #expect(browser.moveSpace(work.id, toProfile: Space.firstID))
            let left = try #require(profile(work.id, in: browser))
            #expect(left.name == "Work")
            #expect(left.spaces.isEmpty)
            #expect(Spaces.inUse(work.id))
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
        }
    }

    @Test func anotherWindowOnAMovedSpaceFollowsIt() async throws {
        try await world { browser, work, _ in
            _ = NSApplication.shared
            let second = Browser(windowID: UUID())
            second.prefs.usesSpaces = true
            second.spaces = browser.spaces
            second.spaceID = work.id
            second.lay([])
            defer {
                second.letGo()
                Store.settings.removeObject(forKey: "window.\(second.windowID!.uuidString).space")
            }
            #expect(browser.moveSpace(work.id, toProfile: Space.firstID))
            #expect(second.spaceID == work.id)
            #expect(second.spaces.first { $0.id == work.id }?.profileID == Space.firstID)
        }
    }

    // MARK: - deleted

    @Test func deletingAProfileMovesItsSpacesToTheFirstAndSchedulesItsStore() async throws {
        try await world { browser, work, clients in
            #expect(browser.deleteProfile(work.id))
            #expect(browser.spaces.map(\.id) == [Space.firstID, work.id, clients.id])
            #expect(browser.spaces.allSatisfy { $0.profileID == Space.firstID })
            #expect(Spaces.read().allSatisfy { $0.profileID == Space.firstID })
            #expect(browser.profiles.map(\.id) == [Space.firstID])
            #expect(browser.profiles[0].name == "Personal")
            #expect(Spaces.keptSignIns[work.id.uuidString] != nil)
            #expect(!Spaces.inUse(work.id))
            #expect(browser.toaster.words == "Work deleted")
            #expect(Profiles.saved().first { $0.id == work.id }?.gone == true)
        }
    }

    @Test func aProfileWithNoSpacesIsDeletedToo() async throws {
        try await world { browser, _, _ in
            let side = try #require(browser.makeProfile(named: "Side"))
            #expect(browser.deleteProfile(side))
            #expect(profile(side, in: browser) == nil)
            #expect(Spaces.keptSignIns[side.uuidString] != nil)
        }
    }

    @Test func theFirstProfileCannotBeDeleted() async throws {
        try await world { browser, _, _ in
            #expect(!browser.deleteProfile(Space.firstID))
            #expect(browser.profiles.map(\.name) == ["Personal", "Work"])
            #expect(!FileManager.default.fileExists(atPath: Store.file(Profiles.fileName).path))
        }
    }

    @Test func aFailedSaveRefusesTheDeletion() async throws {
        try await world { browser, work, clients in
            // A folder where the file should be: the list cannot be saved.
            let file = Store.file(Profiles.fileName)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
            #expect(!browser.deleteProfile(work.id))
            #expect(browser.spaces.first { $0.id == work.id }?.profileID == work.id)
            #expect(browser.spaces.first { $0.id == clients.id }?.profileID == work.id)
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
            #expect(browser.makeProfile(named: "Side") == nil)
        }
    }

    // MARK: - what is kept

    @Test func aKeptProfilesStoreIsInUse() async throws {
        try await world { browser, _, _ in
            let side = try #require(browser.makeProfile(named: "Side"))
            #expect(Spaces.inUse(side))
            // Its day out on the list of deleted spaces' stores, it stays.
            var kept = Spaces.keptSignIns
            kept[side.uuidString] = 1
            Spaces.keptSignIns = kept
            Spaces.eraseKeptWhenDue(now: Date())
            #expect(!(Store.settings.stringArray(forKey: "spaces.erasing") ?? []).contains(side.uuidString))
            #expect(!Spaces.gone(side))
        }
    }

    @Test func deletingASpaceLeavesAKeptProfilesStoreAlone() async throws {
        try await world { browser, work, clients in
            browser.renameProfile(work.id, to: "Office")
            browser.deleteSpace(clients.id)
            browser.deleteSpace(work.id)
            #expect(browser.spaces.map(\.id) == [Space.firstID])
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
            #expect(profile(work.id, in: browser)?.name == "Office")
        }
    }

    // MARK: - its last space deleted

    @Test func theLastSpaceOfAProfileOffersToKeepIt() async throws {
        try await world { browser, work, clients in
            browser.deleteSpace(clients.id)
            let only = try #require(browser.spaces.first { $0.id == work.id })
            #expect(SpaceTray.lastInProfile(only, browser: browser))
            let question = SpaceTray.deletion(only, browser: browser, place: .page)
            #expect(question.title == "Delete Work?")
            #expect(question.yes == "Delete Space")
            #expect(question.other == "Delete Profile Too")
            #expect(question.danger)
            #expect(question.detail == "Work is the only space in the Work profile. Keep Work signed in for another space, or delete it too: its sign-ins and extensions are erased from this Mac a day later.")
        }
    }

    @Test func aSpaceWithProfileMatesAsksAsBefore() async throws {
        try await world { browser, work, clients in
            for space in [clients, work, browser.spaces[0]] {
                #expect(!SpaceTray.lastInProfile(space, browser: browser))
                let question = SpaceTray.deletion(space, browser: browser, place: .page)
                #expect(question.yes == "Delete")
                #expect(question.other == nil)
                #expect(question.detail == SpaceTray.goesWith(space, browser: browser))
            }
            // A profile already deleted, its last space still here: no choice to offer.
            browser.deleteSpace(clients.id)
            Profiles.save(Profiles.removed(Profiles.saved(), work.id, name: "Work", at: 1))
            #expect(!SpaceTray.lastInProfile(work, browser: browser))
        }
    }

    @Test func keepingLeavesTheProfileListedAndItsStoreUnscheduled() async throws {
        try await world { browser, work, clients in
            browser.deleteSpace(clients.id)
            browser.deleteSpace(work.id, undoable: true, profile: .kept)
            #expect(browser.spaces.map(\.id) == [Space.firstID])
            let left = try #require(profile(work.id, in: browser))
            #expect(left.name == "Work")
            #expect(left.spaces.isEmpty)
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
            #expect(!(Store.settings.stringArray(forKey: "spaces.erasing-soon") ?? []).contains("\(work.id.uuidString):own"))
            #expect(Spaces.inUse(work.id))
        }
    }

    @Test func deletingTooSchedulesTheStoreAndHidesTheProfile() async throws {
        try await world { browser, work, clients in
            browser.deleteSpace(clients.id)
            browser.deleteSpace(work.id, profile: .deleted)
            #expect(profile(work.id, in: browser) == nil)
            #expect(Profiles.saved().first { $0.id == work.id }?.gone == true)
            #expect(Profiles.saved().first { $0.id == work.id }?.name == "Work")
            #expect(Spaces.keptSignIns[work.id.uuidString] != nil)
        }
    }

    @Test func deletingTooTakesAKeptProfileOffTheKeptOnes() async throws {
        try await world { browser, work, clients in
            browser.renameProfile(work.id, to: "Office")
            browser.deleteSpace(clients.id)
            browser.deleteSpace(work.id, undoable: true, profile: .deleted)
            #expect(profile(work.id, in: browser) == nil)
            #expect((Store.settings.stringArray(forKey: "spaces.erasing-soon") ?? []).contains("\(work.id.uuidString):own"))
        }
    }

    @Test func undoingTheDeletionBringsTheProfileBack() async throws {
        try await world { browser, work, clients in
            browser.deleteSpace(clients.id)
            browser.deleteSpace(work.id, undoable: true, profile: .deleted)
            #expect(profile(work.id, in: browser) == nil)
            #expect(browser.undoWindow())
            #expect(browser.spaces.contains { $0.id == work.id })
            let back = try #require(profile(work.id, in: browser))
            #expect(back.name == "Work")
            #expect(back.spaces.map(\.id) == [work.id])
            #expect(Profiles.saved().first { $0.id == work.id }?.gone == false)
            #expect(!(Store.settings.stringArray(forKey: "spaces.erasing-soon") ?? []).contains { $0.hasPrefix(work.id.uuidString) })
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
        }
    }

    @Test func aFateForASpaceThatIsNotItsProfilesLastChangesNothing() async throws {
        try await world { browser, work, clients in
            browser.deleteSpace(clients.id, profile: .deleted)
            // Work is still in it: the profile stays, and nothing is written down.
            #expect(profile(work.id, in: browser)?.spaces.map(\.id) == [work.id])
            #expect(!FileManager.default.fileExists(atPath: Store.file(Profiles.fileName).path))
        }
    }

    // MARK: - a new space, into a profile

    @Test func aNewSpaceMadeIntoAProfileUsesItsStore() async throws {
        try await world { browser, work, _ in
            let side = try #require(browser.makeProfile(named: "Side"))
            let form = SpaceForm(new: browser)
            form.name = "Lab"
            form.store = side
            let lab = form.make(in: browser, named: "Space", show: false)
            #expect(browser.spaces.first { $0.id == lab }?.profileID == side)
            #expect(profile(side, in: browser)?.spaces.map(\.id) == [lab])
            // Nothing is left under the new space's own id.
            #expect(profile(lab, in: browser) == nil)
            #expect(!Profiles.saved().contains { $0.id == lab })

            // Into one with spaces, and into the first.
            let second = SpaceForm(new: browser)
            second.store = work.id
            let desk = second.make(in: browser, named: "Desk", show: false)
            #expect(browser.spaces.first { $0.id == desk }?.profileID == work.id)
            let third = SpaceForm(new: browser)
            third.profile = nil
            third.store = Space.firstID
            let home = third.make(in: browser, named: "Home", show: false)
            #expect(browser.spaces.first { $0.id == home }?.ownSignIns == false)
        }
    }

    @Test func aNewSpaceWhoseProfileWentWhileItWasDrawnKeepsItsOtherChoice() async throws {
        try await world { browser, _, _ in
            let form = SpaceForm(new: browser)
            form.profile = nil
            form.store = UUID()
            let made = form.make(in: browser, named: "Space", show: false)
            // Its own sign-ins, as the form said before a profile was picked.
            #expect(browser.spaces.first { $0.id == made }?.profileID == made)
        }
    }

    // MARK: - deleted on another Mac

    @Test func aProfileDeletedElsewhereIsErasedOnceItsSpacesHaveLeft() async throws {
        try await world { browser, work, clients in
            // The other Mac's deletion arrives before its spaces' moves do.
            Profiles.save(Profiles.removed(Profiles.saved(), work.id, name: "Work", at: 5))
            Profiles.sweep()
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
            #expect(profile(work.id, in: browser)?.spaces.count == 2)
            // The moves arrive: the spaces are in the first profile now.
            browser.setSpaceProfile(work.id, store: Space.firstID)
            browser.setSpaceProfile(clients.id, store: Space.firstID)
            Profiles.sweep()
            #expect(Spaces.keptSignIns[work.id.uuidString] != nil)
            #expect(profile(work.id, in: browser) == nil)
            // Once: a store given back its day is not put on the list again.
            Spaces.spare(work.id)
            Profiles.sweep()
            #expect(Spaces.keptSignIns[work.id.uuidString] == nil)
            // Kept again and deleted again, it is erased again.
            Profiles.save(Profiles.kept(Profiles.saved(), work.id, name: "Work", at: 6))
            Profiles.sweep()
            Profiles.save(Profiles.removed(Profiles.saved(), work.id, name: "Work", at: 7))
            Profiles.sweep()
            #expect(Spaces.keptSignIns[work.id.uuidString] != nil)
        }
    }

    // MARK: - found in review

    @Test func aNameWrittenDownForAMoveIsAGuessAndARenameElsewhereStands() async throws {
        try await world { browser, work, _ in
            #expect(browser.moveSpace(work.id, toProfile: Space.firstID))
            #expect(Profiles.saved().first { $0.id == work.id }?.edited == 0)
            // Renamed on another Mac before this move, heard of after it.
            #expect(Profiles.take([BrowsingProfile(id: work.id, name: "Office", edited: 100)]))
            #expect(profile(work.id, in: browser)?.name == "Office")
        }
    }

    @Test func keepingAProfileNobodyNamedWritesItsNameAsAGuess() async throws {
        try await world { browser, work, clients in
            browser.deleteSpace(clients.id)
            browser.deleteSpace(work.id, undoable: true, profile: .kept)
            #expect(Profiles.saved().first { $0.id == work.id } == BrowsingProfile(id: work.id, name: "Work", edited: 0))
        }
    }

    @Test func profileRecordsFromAnotherMacAreMergedIntoTheFile() async throws {
        try await world { browser, work, _ in
            let other = try Journal(path: nil, device: "mac-b")
            try other.reconcile(SyncShapes.spaceProfile, Profiles.records([BrowsingProfile(id: work.id, name: "Office", edited: 100)]))
            SyncCenter().adopt(other.all(SyncShapes.spaceProfile), from: other)
            #expect(profile(work.id, in: browser)?.name == "Office")
            #expect(Profiles.saved() == [BrowsingProfile(id: work.id, name: "Office", edited: 100)])
        }
    }

    @Test func clearingEverythingReachesAProfileWithNoSpace() async throws {
        try await world { browser, _, _ in
            let side = try #require(browser.makeProfile(named: "Side"))
            // Clear Site Data and Clear History go through these two lists.
            #expect(ChromiumSiteData.stores.contains { $0 === Spaces.store(identified: side) })
            #expect(AddonProfiles.existing.contains(side))
            // One deleted is not signed out again: its store is on its way out.
            #expect(browser.deleteProfile(side))
            #expect(!AddonProfiles.existing.contains(side))
        }
    }

    @Test func theOldSharedChoiceLeavesAProfileListedAsAMoveDoes() async throws {
        try await world { browser, work, clients in
            // The space menu's Shared, which this release did not change.
            browser.setSpaceSignIns(clients.id, own: false)
            browser.setSpaceSignIns(work.id, own: false)
            let left = try #require(profile(work.id, in: browser))
            #expect(left.name == "Work")
            #expect(left.spaces.isEmpty)
            #expect(Spaces.inUse(work.id))
        }
    }

    // MARK: - signed out

    @Test func signingOutEmptiesOnlyThatStore() async throws {
        try await world { browser, work, _ in
            let mine = Spaces.store(identified: work.id).httpCookieStore
            let others = Store.websites.httpCookieStore
            let cookie = try #require(HTTPCookie(properties: [.name: "profile-actions-session", .value: "fixture-only",
                                                             .domain: "profile-actions.test", .path: "/"]))
            await mine.setCookie(cookie)
            await others.setCookie(cookie)
            await browser.signOut(profile: work.id).value
            let left = await mine.allCookies(), kept = await others.allCookies()
            await others.deleteCookie(cookie)
            #expect(!left.contains { $0.name == cookie.name })
            #expect(kept.contains { $0.name == cookie.name })
            #expect(browser.toaster.words == "Signed out of Work")
        }
    }
}
