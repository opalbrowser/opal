import Foundation
import Testing
@testable import Opal

/// The card a space's menu asks before its sign-ins change
/// (SpaceTray.signInsQuestion). Since profiles (0.11.0) sharing erases
/// nothing: the profile the space leaves is written down under its name
/// and stays listed, signed in (Browser.setSpaceProfile), so the card says
/// that, and is not drawn as a choice that can't be taken back.
@MainActor
struct ShareSignInsTests {
    private let work = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: true)

    @Test func sharingSaysTheSignInsStayAsAProfile() {
        let question = SpaceTray.signInsQuestion(work, own: false, profile: "Work", well: nil, place: .page)
        #expect(question.title == "Share sign-ins with Work?")
        #expect(question.detail == "It is signed in wherever your other spaces are, with their extensions, and its tabs open again. Its own sign-ins stay on this Mac as the Work profile, in Settings › Profiles.")
        #expect(!question.detail.localizedCaseInsensitiveContains("erased"))
        #expect(question.yes == "Share")
        #expect(question.no == "Cancel")
        #expect(question.place == .page)
        // Named as Settings › Profiles names the profile it leaves, which
        // a rename there or another space's name may have changed.
        let renamed = SpaceTray.signInsQuestion(work, own: false, profile: "Clients", well: nil, place: .settings)
        #expect(renamed.title == "Share sign-ins with Work?")
        #expect(renamed.detail.hasSuffix("Its own sign-ins stay on this Mac as the Clients profile, in Settings › Profiles."))
        #expect(renamed.place == .settings)
    }

    @Test func sharingIsNotDrawnAsDanger() {
        let question = SpaceTray.signInsQuestion(work, own: false, profile: "Work", well: nil, place: .page)
        #expect(!question.danger)
        #expect(question.glyph == "person.key")
    }

    @Test func givingItsOwnSignInsReadsAsBefore() {
        let shared = Space(id: UUID(), name: "Work", icon: "💼", ownSignIns: false)
        let question = SpaceTray.signInsQuestion(shared, own: true, profile: "Personal", well: nil, place: .page)
        #expect(question.title == "Give Work its own sign-ins?")
        #expect(question.detail == "It starts signed out of every site, with no extensions, and its tabs open again.")
        #expect(question.yes == "Use Its Own")
        #expect(!question.danger)
        #expect(question.glyph == "person.key")
    }
}
