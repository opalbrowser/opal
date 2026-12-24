import Foundation
import Testing
import SyncKit
@testable import Opal

/// The `now` records an older version of this Mac told the iPhone's widget
/// (SyncNow): a Mac removes only its own.
struct SyncNowTests {
    init() { SyncShapes.register() }

    private func row(_ thread: String) -> SyncNow.Row {
        SyncNow.Row(id: "mail." + thread, title: "Danny says hi", detail: "12m · Re: Hi", who: "Danny", host: "example.com",
                    web: "https://mail.google.com/mail/u/me@example.com/#all/" + thread, message: "")
    }

    @Test func aMacRemovesOnlyItsOwnRows() throws {
        let journal = try Journal(path: nil, device: "mac-a")
        let a = [row("t1"), row("t2")]
        try SyncNow.reconcile(journal, a, device: "mac-a")
        try journal.change(.init(collection: SyncNow.now, id: "mail.b1"), ["title": "From B", "device": "mac-b"])
        let all = journal.all(SyncNow.now).filter { $0.alive() }
        #expect(Set(all.map(\.id)) == ["mail.t1", "mail.t2", "mail.b1"])
        #expect(all.first { $0.id == "mail.t1" }?["order"] == .number(0) && all.first { $0.id == "mail.t1" }?["message"] == nil)

        // Danny answered on this Mac: his row leaves, Mac B's stays.
        try SyncNow.reconcile(journal, Array(a.dropFirst()), device: "mac-a")
        #expect(Set(journal.all(SyncNow.now).filter { $0.alive() }.map(\.id)) == ["mail.t2", "mail.b1"])
    }
}
