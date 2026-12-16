import Foundation

// What the blocker stopped on a page since it loaded, for Site Controls'
// "Block ads and trackers" row (0.17.0). WebKit tells Shield of each load
// its lists block (Shield.blocked); this counts them by site, and
// Shield.blockedHere reads it. In memory only, on the tab's own controller:
// never saved, never synced, and gone at the tab's next navigation.
struct BlockedHere: Equatable {
    struct Site: Equatable, Identifiable {
        let host: String
        let count: Int
        var id: String { host }
    }

    /// Sites kept. A load from one more still counts in `total`.
    static let most = 200

    private(set) var total = 0
    private var counts: [String: Int] = [:]

    /// One blocked load, under its site (example.com for ads.example.com).
    /// An address with no host counts in the total alone.
    mutating func note(_ url: URL) {
        total += 1
        guard let host = url.host(), !host.isEmpty else { return }
        let site = Vault.registrable(host)
        if let count = counts[site] {
            counts[site] = count + 1
        } else if counts.count < Self.most {
            counts[site] = 1
        }
    }

    /// Most first, then by name.
    var sites: [Site] {
        counts.map { Site(host: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.host < $1.host }
    }

    /// The first `limit` sites, and how many more there are.
    func shown(_ limit: Int = 8) -> (sites: [Site], more: Int) {
        let all = sites
        return (Array(all.prefix(limit)), max(0, all.count - limit))
    }
}
