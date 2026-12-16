import Foundation

// Ported from Cra, Packages/CraCore/Sources/CraCore/LittleWindowArchive.swift,
// (c) 2026 Victor Kildahl, MIT. Opal adds Never, and keeps the choice in
// Store.settings beside the small window's other switches (Prefs.smallIdle).

/// Arc's Settings ▸ Links ▸ "Archive Little Arcs after:" (Arc 1.172.1): a Little Arc left alone
/// that long is closed, its page kept in the archive. Arc offers 1 hour, 6 hours (its default)
/// and 12 hours.
enum LittleWindowArchive: String, Codable, CaseIterable, Identifiable, Sendable {
    case oneHour, sixHours, twelveHours, never

    var id: String { rawValue }
    static let key = "links.small.idle"
    nonisolated static func saved(in store: UserDefaults = Store.settings) -> Self {
        store.string(forKey: key).flatMap(Self.init) ?? .sixHours
    }

    var seconds: TimeInterval? {
        switch self {
        case .oneHour: 3600
        case .sixHours: 6 * 3600
        case .twelveHours: 12 * 3600
        case .never: nil
        }
    }

    var title: String {
        switch self {
        case .oneHour: "1 hour"
        case .sixHours: "6 hours"
        case .twelveHours: "12 hours"
        case .never: "Never"
        }
    }

    /// Whether a Little Window last in use at `lastUsed` is archived now. The key one is in use.
    func expired(lastUsed: Date, now: Date, isKey: Bool) -> Bool {
        guard let seconds else { return false }
        return !isKey && now.timeIntervalSince(lastUsed) >= seconds
    }
}
