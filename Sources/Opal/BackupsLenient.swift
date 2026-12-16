import Foundation

// A row of tabs read tab by tab: one that cannot be read, a field of a kind
// this build does not know, a title that is not text, loses that tab and
// not the window.

/// A saved value read leniently: nil if it can't be read, so that a list
/// keeps its readable entries instead of losing them all to one.
///
/// From Matcha (Apache-2.0, Copyright 2026 Jérémy Mouton;
/// THIRD_PARTY_NOTICES.md), MatchaCore's Lenient.swift, as it is there.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension Session {
    /// A row's bytes, read: whole, or, where some of it does not read,
    /// what does (`salvage`). Nil for bytes that are no row at all.
    static func decode(_ data: Data) -> Shape? {
        guard var shape = (try? JSONDecoder().decode(Shape.self, from: data)) ?? salvage(data) else { return nil }
        // A pin of one of this app's own pages saved under the former
        // scheme (DiaryPage.current) opens as this app's.
        shape.tabs = shape.tabs.map { entry in
            var entry = entry
            entry.url = DiaryPage.current(entry.url)
            entry.home = entry.home.map { DiaryPage.current($0) }
            return entry
        }
        return shape
    }

    /// What a row's bytes are worth (LastGood): good only when every tab
    /// reads, so a row read with tabs missing is still kept as it was
    /// before it is written over.
    static func health(_ data: Data) -> LastGood.Health {
        guard let shape = try? JSONDecoder().decode(Shape.self, from: data) else { return .damaged }
        return .good(hollow: shape.tabs.isEmpty)
    }

    /// A row some of whose tabs cannot be read, without them: the tab in
    /// front still the one that was (the one before it, if it is the one
    /// lost), and a pair that lost a half no pair. Nil when it is no row,
    /// or when not one of its tabs reads: that is a damaged file, not an
    /// empty row.
    static func salvage(_ data: Data) -> Shape? {
        struct Loose: Decodable {
            var tabs: [Lenient<Entry>]
            var active: Lenient<Int>?
            var pairs: Lenient<[Lenient<Pair>]>?
            var nothingInFront: Lenient<Bool>?
        }
        guard let loose = try? JSONDecoder().decode(Loose.self, from: data) else { return nil }
        // Where each tab that reads now stands.
        var place: [Int: Int] = [:]
        var tabs: [Entry] = []
        for (at, entry) in loose.tabs.enumerated() {
            guard let entry = entry.value else { continue }
            place[at] = tabs.count
            tabs.append(entry)
        }
        guard !tabs.isEmpty || loose.tabs.isEmpty else { return nil }
        // Below zero is one of the shared pins, which are not in this row.
        var active = loose.active?.value ?? 0
        if active >= 0 {
            active = place[active] ?? (0..<min(active, loose.tabs.count)).reversed().compactMap { place[$0] }.first ?? 0
        }
        let pairs = (loose.pairs?.value ?? []).compactMap { pair -> Pair? in
            guard let pair = pair.value, let first = place[pair.first], let second = place[pair.second] else { return nil }
            return Pair(first: first, second: second, share: pair.share)
        }
        return Shape(tabs: tabs, active: active, pairs: pairs.isEmpty ? nil : pairs,
                     nothingInFront: loose.nothingInFront?.value)
    }
}
