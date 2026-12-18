import Foundation
import Testing
@testable import Opal

/// Settings › Profiles and a profile's own page (ProfileSettings.swift):
/// what the rows say, what a space can move to, and the words of every
/// question the pages ask, read without a window.
struct ProfilePagesTests {
    private let personal = Space(id: Space.firstID, name: "Personal", icon: "🏠", ownSignIns: false)
    private let travel = Space(id: UUID(), name: "Travel", icon: "✈️", ownSignIns: false)
    private let reading = Space(id: UUID(), name: "Reading", icon: "📚", ownSignIns: false)
    private let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)
    private let side = Space(id: UUID(), name: "Side Project", icon: "🛠️", ownSignIns: true)

    private var clients: Space { Space(id: UUID(), name: "Clients", icon: "🧾", ownSignIns: true, signInWith: work.id) }

    private func listed(_ saved: [BrowsingProfile] = []) -> (profiles: [Profiles.Listed], clients: Space) {
        let clients = clients
        return (Profiles.listed([personal, travel, work, clients, reading, side], saved: saved), clients)
    }

    // MARK: - the list

    @Test func rowsReadAsThePicture() {
        let rows = ProfilePages.rows(listed().profiles)
        #expect(rows.map(\.name) == ["Personal", "Work", "Side Project"])
        #expect(rows.map(\.count) == ["3 spaces", "2 spaces", "1 space"])
        #expect(rows.map { $0.chips.map(\.name) } == [["Personal", "Travel", "Reading"], ["Work", "Clients"], ["Side Project"]])
        #expect(rows[1].chips.map(\.icon) == ["💼", "🧾"])
        #expect(rows.map(\.id) == [Space.firstID, work.id, side.id])
    }

    @Test func anEmptyProfileReadsNoSpaces() {
        let kept = BrowsingProfile(id: UUID(), name: "Archive", edited: 1)
        let row = ProfilePages.rows(listed([kept]).profiles).last
        #expect(row?.name == "Archive")
        #expect(row?.count == "No spaces")
        #expect(row?.chips.isEmpty == true)
    }

    // MARK: - one profile

    @Test func moveToOffersEveryOtherProfile() {
        let (profiles, clients) = listed()
        #expect(ProfilePages.moves(for: clients.id, in: profiles).map(\.title) == ["Personal", "Side Project"])
        #expect(ProfilePages.moves(for: clients.id, in: profiles).map(\.id) == [Space.firstID, side.id])
        #expect(ProfilePages.moves(for: personal.id, in: profiles).map(\.title) == ["Work", "Side Project"])
        // A space nobody lists has nowhere it is known to be: every profile.
        #expect(ProfilePages.moves(for: UUID(), in: profiles).count == 3)
    }

    @Test func theFirstProfileHasNoDelete() {
        let profiles = listed().profiles
        #expect(!ProfilePages.canDelete(profiles[0]))
        #expect(ProfilePages.canDelete(profiles[1]))
    }

    @Test func whatIsKeptLeavesOutTheRowsThatNeedASpace() {
        let empty = BrowsingProfile(id: UUID(), name: "Archive", edited: 1)
        let profiles = listed([empty]).profiles
        #expect(ProfilePages.kept(profiles[1]) == [.signIns, .history, .extensions, .boosts])
        #expect(ProfilePages.kept(profiles[3]) == [.signIns])
    }

    @Test func historyNamesTheSpacesItCovers() {
        #expect(ProfilePages.visited(in: ["Work"]) == "Pages visited in Work.")
        #expect(ProfilePages.visited(in: ["Work", "Clients"]) == "Pages visited in Work and Clients.")
        #expect(ProfilePages.visited(in: ["Personal", "Travel", "Reading"]) == "Pages visited in Personal, Travel and Reading.")
    }

    // MARK: - a space's Profile menu

    @Test func theMenuListsProfilesThenNewAndManage() {
        let (profiles, clients) = listed()
        let menu = ProfilePages.menu(chosen: clients.profileID, in: profiles)
        #expect(menu.map(\.title) == ["Personal", "Work", "Side Project", "New Profile…", "Manage Profiles…"])
        #expect(menu.map(\.value) == [Space.firstID.uuidString, work.id.uuidString, side.id.uuidString, ProfilePages.new, ProfilePages.manage])
    }

    @Test func theSpacesOwnProfileIsChecked() {
        let (profiles, clients) = listed()
        #expect(ProfilePages.menu(chosen: clients.profileID, in: profiles).filter(\.checked).map(\.title) == ["Work"])
        #expect(ProfilePages.face(chosen: clients.profileID, in: profiles) == "Work")
        #expect(ProfilePages.menu(chosen: personal.profileID, in: profiles).filter(\.checked).map(\.title) == ["Personal"])
        // A space not made yet, to have sign-ins of its own: a profile is
        // made with it.
        #expect(ProfilePages.menu(chosen: nil, in: profiles).filter(\.checked).map(\.title) == ["New Profile…"])
        #expect(ProfilePages.face(chosen: nil, in: profiles) == "New profile")
    }

    // MARK: - what is asked

    @MainActor @Test func theQuestionsSayWhatThePlanSays() {
        let (profiles, clients) = listed([BrowsingProfile(id: UUID(), name: "Archive", edited: 1)])
        let work = profiles[1], archive = profiles[3]

        let deleting = ProfilePages.question(deleting: work, first: "Personal")
        #expect(deleting.title == "Delete the Work profile?")
        #expect(deleting.detail == "Its spaces move to Personal. Its sign-ins and extensions are erased from this Mac a day later.")
        #expect(deleting.yes == "Delete Profile" && deleting.danger && deleting.place == .settings)

        let empty = ProfilePages.question(deleting: archive, first: "Personal")
        #expect(empty.title == "Delete the Archive profile?")
        #expect(empty.detail == "Its sign-ins and extensions are erased from this Mac a day later.")

        let out = ProfilePages.question(signingOut: work)
        #expect(out.title == "Sign out of every site in Work?")
        #expect(out.detail == "This clears Work's cookies and site data on this Mac. Its history and extensions stay.")
        #expect(out.yes == "Sign Out" && out.danger && out.place == .settings)

        let moving = ProfilePages.question(moving: clients, to: "Side Project")
        #expect(moving.title == "Move Clients to Side Project?")
        #expect(moving.detail == "Its tabs, pins and look stay. Its sign-ins, extensions and history become Side Project's.")
        #expect(moving.yes == "Move" && !moving.danger && moving.place == .settings)

        let field = Question.Field("", prompt: "Work")
        let naming = ProfilePages.question(naming: field, for: nil)
        #expect(naming.title == "New Profile")
        #expect(naming.detail == "It starts signed out of every site, with no extensions.")
        #expect(naming.yes == "Create" && naming.field === field && field.prompt == "Work" && naming.place == .settings)

        let away = ProfilePages.question(naming: Question.Field("Clients", prompt: "Work"), for: clients)
        #expect(away.title == "Move Clients to a new profile?")
        #expect(away.detail == "Its tabs, pins and look stay. It starts signed out of every site, with no extensions.")
        #expect(away.yes == "Move" && away.field?.text == "Clients")
    }

    // MARK: - where it is in Settings

    @Test func profilesIsInTheSidebarAfterSpaces() throws {
        // On Browsing, the row after Spaces.
        let pages = SettingsTab.browsing.pages
        let spaces = try #require(pages.firstIndex(of: .spaces))
        #expect(pages[spaces + 1] == .profiles)
        #expect(SettingsPage.profiles.parent == nil && SettingsPage.profiles.inSheet)
        #expect(SettingsPage.profiles.tab.available && SettingsPage.profiles.tab == .browsing)
        #expect(SettingsPage.profiles.englishTitle == "Profiles")
        #expect(SettingsPage.profiles.blurb == "A profile keeps its own sign-ins, cookies, extensions and history. Each space uses one, and spaces in the same profile are signed in together.")
    }

    @MainActor @Test func settingsSearchFindsProfiles() {
        #expect(SettingsItem.all.contains { $0.id == "profiles" && $0.page == .profiles })
        #expect(SettingsItem.all.contains { $0.id == "new-profile" && $0.page == .profiles })
        #expect(SettingsResult.search("Profiles").rows.contains(.page(.profiles)))
        #expect(SettingsResult.search("new profile").rows.contains { if case .item(let item) = $0 { return item.id == "new-profile" } else { return false } })
    }
}
