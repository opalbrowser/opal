import Foundation

/// Morning checks need their own deliberate opt-in. General agent access,
/// old watch preferences and a one-time context Allow do not grant it.
enum BackgroundConsent {
    private static let lock = NSRecursiveLock()
    private static func atomic<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }
    static let key = "agents.morning.explicit.v1"
    static let morningEpoch = "agents.morning.generation.v1"
    /// Never while AI in Opal is When Asked or Off (AIUse): nothing in the background.
    static func canStartMorning(settings: UserDefaults = Store.settings) -> Bool {
        atomic { settings.bool(forKey: key) && AIUse.allows(.background, in: settings) }
    }
    static func enableMorning(settings: UserDefaults = Store.settings) { atomic { settings.set(UUID().uuidString, forKey: morningEpoch); settings.set(true, forKey: key) } }
    static func revokeMorning(settings: UserDefaults = Store.settings) { atomic { settings.set(false, forKey: key); settings.set(UUID().uuidString, forKey: morningEpoch) } }

    static func permit(settings: UserDefaults = Store.settings) -> BackgroundPermit? {
        atomic {
            guard canStartMorning(settings: settings) else { return nil }
            let epoch = settings.string(forKey: morningEpoch) ?? UUID().uuidString
            settings.set(epoch, forKey: morningEpoch)
            return BackgroundPermit(epoch: epoch, settings: settings)
        }
    }
    static func valid(_ permit: BackgroundPermit) -> Bool {
        atomic {
            permit.settings.string(forKey: morningEpoch) == permit.epoch
                && canStartMorning(settings: permit.settings)
        }
    }
}

struct BackgroundPermit: @unchecked Sendable {
    let epoch: String
    let settings: UserDefaults
    var valid: Bool { BackgroundConsent.valid(self) }
}
