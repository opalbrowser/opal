import Foundation
import SyncKit

// A Mac's rows for the iPhone's Now widget (docs/sync.md, `now`). They were
// rows about mail, and this Mac has none to say now: all that is left is
// taking away the rows an older version of it said. Each Mac says only its
// own rows, so another Mac's, from a version that still has mail, stay.

enum SyncNow {
    static let now = SyncCollection.now
    struct Row: Equatable {
        /// The row's id on the Mac, "mail.<thread>".
        var id: String
        var title: String
        var detail: String
        /// The sender's name, kept on a locked iPhone where the words go.
        var who: String
        /// The sender's site, for the row's mark.
        var host: String
        /// The thread in Gmail on the web.
        var web: String
        /// The last message's Message-ID, for a mail app that finds messages by it.
        var message: String
    }

    static func records(_ rows: [Row], device: String) -> SyncShapes.Collection {
        var out: SyncShapes.Collection = [:]
        for (order, row) in rows.enumerated() {
            var fields: [String: Value] = ["title": .string(row.title), "detail": .string(row.detail), "who": .string(row.who),
                                           "host": .string(row.host), "web": .string(row.web), "order": .number(Double(order)),
                                           "device": .string(device)]
            if !row.message.isEmpty { fields["message"] = .string(row.message) }
            out[row.id] = fields
        }
        return out
    }

    /// This Mac's rows told to the journal; another Mac's are its own.
    static func reconcile(_ journal: Journal, _ rows: [Row], device: String) throws {
        try journal.reconcile(now, records(rows, device: device), within: { $0.visible["device"]?.string == device }, blank: true)
    }
}
