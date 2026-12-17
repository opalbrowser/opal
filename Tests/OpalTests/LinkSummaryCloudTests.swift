import Foundation
import Testing
@testable import Opal

/// docs/privacy.md: a linked page's words go to the AI you connected only
/// "when the Mac has no model". One that says nothing of a page, or refuses
/// it, leaves the page's own words on the card.
@MainActor
struct LinkSummaryCloudTests {
    private func asked(onMac: Bool, cloud: Bool, says: String = "") async -> (asked: Int, shown: [String]) {
        var asked = 0, shown: [String] = []
        await LinkSummary.preview(LinkSummary.Page(title: "A page", text: "Its words"), cloud: cloud, onMac: onMac,
                                  mac: { _, update in if onMac { update(LinkSummary.Preview(summary: says)) } },
                                  ask: { _ in asked += 1; return LinkSummary.Preview(summary: "From the cloud") },
                                  update: { shown.append($0.summary) })
        return (asked, shown.filter { !$0.isEmpty })
    }

    @Test func aMacWithItsOwnModelNeverSendsThePage() async {
        #expect(await asked(onMac: true, cloud: true).asked == 0)
        #expect(await asked(onMac: true, cloud: true, says: "Said here") == (0, ["Said here"]))
    }

    @Test func aMacWithNoModelAsksTheConnectedOne() async {
        #expect(await asked(onMac: false, cloud: true) == (1, ["From the cloud"]))
    }

    @Test func aPrivatePageIsNeverSent() async {
        #expect(await asked(onMac: false, cloud: false).asked == 0)
    }
}
