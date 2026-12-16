import AppKit

// Chapter 5, Other Mac: iCloud's sync, held until Finish. Not on the path.

@MainActor
enum WelcomeSync: WelcomeChapter {
    /// The sync gate has not passed, so `sync` is on no path. Turning sync
    /// on for the first time on a Mac that has just imported, while iCloud
    /// already holds another Mac's import of the same Arc, leaves each Arc
    /// space that became a new Opal space there twice: a first join matches
    /// spaces by id alone, and an import mints a random id for each. Passing
    /// the gate needs the sync engine to make spaces with the same `origin`
    /// one on a first join, which is the owner's call (the plan's "The sync
    /// gate"). Then this becomes true and nothing else here changes.
    static let gatePassed = false

    /// Whether iCloud is ready to be turned on: the pretended state when one
    /// is set (`.notReady` is not), else the sync center's.
    static func ready(_ stage: WelcomeStage) -> Bool {
        if let pretend = stage.pretend.sync { return pretend != .notReady }
        return SyncCenter.cloudReady
    }

    /// Where Other Mac sits on the path (after the vault, before Connect)
    /// and when: once the gate has passed and iCloud is ready.
    static func beats(_ stage: WelcomeStage, gate: Bool) -> [WelcomeStage.Beat] {
        gate && ready(stage) ? [.sync] : []
    }

    static func beats(_ stage: WelcomeStage) -> [WelcomeStage.Beat] { beats(stage, gate: gatePassed) }

    static func words(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeWords { WelcomeWords() }

    static func board(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard { WelcomeBoard() }

    /// Back to the start with the stage.
    static func reset() {}
}
