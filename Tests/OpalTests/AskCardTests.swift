import Foundation
import SyncKit
import Testing
@testable import Opal

/// What the question card shows, shaped from a permit (docs/chat-asks.md,
/// "The card"), and what the stand at the page's bottom right holds.
@MainActor
@Suite(.serialized)
struct AskCardTests {
    private func session() -> Agents.Session {
        let id = "ask-card-" + UUID().uuidString
        Agents.shared.benchTask(id, state: .running)
        let made = Agents.shared.session(id)!
        made.cli = "claude"
        return made
    }

    @Test func arrivalMetadataDoesNotChangeTheQuestionsSemanticIdentity() {
        let first = AgentPermit(kind: .sendMessage(to: "Mom"), session: "same-caller", detail: "Messages", draft: "Landing at 18:40")
        let second = AgentPermit(kind: .sendMessage(to: "Mom"), session: "same-caller", detail: "Messages", draft: "Landing at 18:40")
        #expect(first == second)
        #expect(first.askOrder <= second.askOrder)
    }

    @Test func aMessageIsItsBubbleUnderThePerson() {
        let asker = session()
        let permit = AgentPermit(kind: .sendMessage(to: "Mom"), session: asker.id, detail: "Messages", draft: "Landing at 18:40")
        let content = AskContent.make(permit, tab: nil)
        #expect(content.mark == .person("Mom"))
        #expect(content.name == "Mom")
        #expect(content.question == nil)
        #expect(content.body == .bubble("Landing at 18:40"))
        #expect(content.sub.hasPrefix("iMessage"))
    }

    @Test func aSignInIsItsAccounts() {
        let asker = session()
        let permit = AgentPermit(kind: .signIn(host: "vercel.com", users: ["a@x.dev", "b@x.dev", "c@x.dev", "d@x.dev"]), session: asker.id, detail: "")
        let content = AskContent.make(permit, tab: nil)
        #expect(content.mark == .site("vercel.com"))
        #expect(content.body == .accounts(["a@x.dev", "b@x.dev", "c@x.dev"]))
    }

    @Test func theHeadSaysWhoseQuestion() {
        let asker = session()
        asker.title = "Plan Lisbon trip"
        let permit = AgentPermit(kind: .computer, session: asker.id, detail: "Files and terminal for this task.")
        let content = AskContent.make(permit, tab: nil)
        #expect(content.sub == "Claude \u{00B7} Plan Lisbon trip")
        #expect(content.mark == .mac)
        #expect(content.body == .lines(["Files and terminal for this task."]))
    }

    @Test func initialsAndTintsAreStable() {
        #expect(AskMark.initials("Lucas Vocos") == "LV")
        #expect(AskMark.initials("sam@2labs.test") == "S2")
        #expect(AskMark.tint("Lucas Vocos") == AskMark.tint("Lucas Vocos"))
    }
}
