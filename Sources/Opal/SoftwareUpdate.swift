import AppKit
import Combine
import Sparkle

// Opal updating itself, through Sparkle 2: an appcast signed with the
// owner's EdDSA key, published with each release (scripts/opal/release.sh),
// read every hour. A newer Opal is downloaded quietly and checked against
// that key, and installed when Opal quits, or now with Restart, or once
// nobody is at the Mac (Updater.Away). Lifted from Cra's SoftwareUpdater
// (MIT, THIRD_PARTY_NOTICES.md): an SPUUpdater with a user driver of its
// own, so none of Sparkle's windows show. What it says goes to the update
// note (UpdateNews), Settings › General (SoftwareUpdateRows), the Opal menu
// (UpdateMenu) and ⌘K's Check for Updates and Restart to Update, each
// saying only what is true.
//
// Sparkle is imported here and nowhere else.
//
// A build updates only with both halves in its Info.plist, which build.sh
// writes into a Developer ID build: SUFeedURL, the appcast, and
// SUPublicEDKey, the public half of the owner's key (docs/updates.md).
// Without them it says so (`.off`) and asks nobody anything. A test world
// takes only a feed on this Mac (127.0.0.1, localhost), so a test run of the
// owner's signed build is never updated from GitHub.
//
// The first updater (Updater.swift, OpalUpdate) stays in the tree,
// dormant: Opal builds have no OpalFeed. Were one given, it would have the
// say (`live`).

@MainActor
final class SoftwareUpdate: NSObject, ObservableObject {
    static let shared = SoftwareUpdate()

    struct Release: Equatable {
        var version: String
        var build: String
        /// The appcast's sparkle:criticalUpdate: restarts once nobody is
        /// using Opal, not only once nobody is at the Mac (Updater.Away).
        var critical = false
        /// Where what's new is read: the release's page.
        var notes: URL?
        /// Sparkle can't fetch this one here; `notes` is where it is.
        var informational = false
    }

    enum Phase: Equatable {
        /// This build has no feed or no key, or Sparkle refused them (why).
        case off(String?)
        /// Nothing newer, as far as the last look knew.
        case idle
        case checking
        /// Found, and waiting for Download: Sparkle couldn't fetch it
        /// quietly here, or only its page can be offered.
        case available(Release)
        case downloading(Release, received: UInt64, expected: UInt64)
        /// Downloaded: unpacked and its signature checked.
        case preparing(Release)
        /// In place: installed when Opal quits, or now with Restart.
        case ready(Release)
        case installing(Release)
        /// The last look someone asked for got no answer.
        case failed(String)
    }

    /// What a look someone asked for found.
    enum Answer: Equatable {
        case found(Release)
        case upToDate
        case failed(String)
    }

    @Published private(set) var phase: Phase
    /// When Sparkle last read the appcast.
    @Published private(set) var lastChecked: Date?

    private override init() {
        phase = SoftwareUpdate.live ? .idle : .off(nil)
        // When Sparkle last looked, as it keeps it (SULastCheckTime), for
        // Settings opened before Sparkle starts, a moment after launch.
        lastChecked = SoftwareUpdate.live ? UserDefaults.standard.object(forKey: "SULastCheckTime") as? Date : nil
        super.init()
    }

    // MARK: whether this build updates

    /// The appcast this build reads: none without a public key to check an
    /// update against, none but plain https outside a test world, and none
    /// but this Mac's inside one.
    nonisolated static let feed: URL? = feed(in: Bundle.main.infoDictionary ?? [:], testing: Store.testing)

    nonisolated static func feed(in info: [String: Any], testing: Bool) -> URL? {
        guard let text = info["SUFeedURL"] as? String, let url = URL(string: text),
              let key = info["SUPublicEDKey"] as? String, !key.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        if testing { return loopback(url) ? url : nil }
        return url.scheme == "https" ? url : nil
    }

    nonisolated static func loopback(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme ?? "") && ["127.0.0.1", "localhost", "::1"].contains(url.host ?? "")
    }

    /// Sparkle opens Opal again without this run's environment: a test
    /// world named by OPAL_PROBE alone would come back as the browser
    /// somebody uses, in their folder (Store.testing). A copy in a build
    /// folder is a test run without it. The other, Restart only quits, and
    /// the update is installed on quit.
    nonisolated static func reopensOutsideItsWorld(testing: Bool, executable: String?) -> Bool {
        testing && !(executable ?? "").contains("/.build/")
    }

    /// Sparkle updates this Opal: it has a feed, and the first updater doesn't.
    static var live: Bool { feed != nil && !Updater.enabled }

    // MARK: Sparkle

    private var updater: SPUUpdater?
    /// Install now and restart, from an update downloaded in the background
    /// (willInstallUpdateOnQuit). Sparkle takes it again if the quit is
    /// called off.
    private var installNow: (() -> Void)?
    /// The answer Sparkle waits for while a downloaded update is offered
    /// (showReady, or showUpdateFound once it is installing).
    private var readyReply: ((SPUUserUpdateChoice) -> Void)?
    /// The answer Sparkle waits for while a found update isn't on its way.
    private var choice: ((SPUUserUpdateChoice) -> Void)?
    /// The last release Sparkle named: showReady names none.
    private var offered: Release?
    /// A look someone asked for is under way: its errors are said.
    private var asked = false
    private var answers: [(Answer) -> Void] = []
    /// Restart was pressed: the quit is Sparkle's to make now.
    private var restarting = false
    /// Restart pressed while Sparkle held no answer to give: the next
    /// showUpdateFound for the update in place is told to install it.
    private var restartWhenFound = false

    /// At launch, after the window is up. Sparkle reads the appcast at once
    /// if the last look was over an hour ago, then every hour.
    func start() {
        guard updater == nil, SoftwareUpdate.live else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do {
            try updater.start()
        } catch {
            NSLog("Opal: Sparkle didn't start: %@", error.localizedDescription)
            phase = .off(error.localizedDescription)
            return
        }
        self.updater = updater
        // Quietly, whatever an older build of Sparkle's settings said.
        updater.automaticallyDownloadsUpdates = true
        updater.sendsSystemProfile = false
        lastChecked = updater.lastUpdateCheckDate
        Updater.Away.start()
    }

    /// Check Now, the Opal menu's Check for Updates… and ⌘K's: Sparkle's
    /// own look, answered here, with nothing of Sparkle's on screen. A
    /// newer one found is on its way before anyone is told.
    func check(then answer: @escaping (Answer) -> Void = { _ in }) {
        start()
        switch phase {
        case .available(let release), .downloading(let release, _, _), .preparing(let release),
             .ready(let release), .installing(let release):
            answer(.found(release))
            return
        case .off(let why):
            answer(.failed(why ?? SettingsWords.text("This build doesn't update itself")))
            return
        case .idle, .checking, .failed:
            break
        }
        guard updater != nil else { return }
        answers.append(answer)
        phase = .checking
        look()
    }

    /// Sparkle's own look, once it may take one. Until then a look in the
    /// background is under way, whose end answers this one too
    /// (didFinishUpdateCycle).
    private func look(tries: Int = 0) {
        guard let updater, !answers.isEmpty, phase == .checking else { return }
        guard updater.canCheckForUpdates else {
            guard tries < 60 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.look(tries: tries + 1) }
            return
        }
        updater.checkForUpdates()
    }

    private func answer(_ answer: Answer) {
        let waiting = answers
        answers = []
        for one in waiting { one(answer) }
    }

    /// Download, for an update found but not fetched: its page, when Sparkle
    /// can only offer that.
    func download(in browser: Browser?) {
        guard case .available(let release) = phase else { return }
        if release.informational {
            if let page = release.notes { _ = browser?.open(page, foreground: true) }
            choice?(.dismiss)
            choice = nil
            phase = .idle
            return
        }
        guard let reply = choice else { return }
        choice = nil
        phase = .downloading(release, received: 0, expected: 0)
        reply(.install)
    }

    /// Restart, the update note's Update and ⌘K's Restart to Update: the
    /// update in place now, and Opal opened again as the new one. Asked
    /// once already, or nobody there to ask (Away): Warn Before Quitting
    /// doesn't hold the quit (Links.leaving).
    func restart() {
        guard case .ready = phase, !restarting else {
            // Nothing in place to restart for: the note's Update comes back.
            if !restarting { UpdateNews.shared.restartFailed() }
            return
        }
        LaunchJournal.record("update.relaunch", target: Bundle.main.bundleURL)
        restarting = true
        Links.leaving = true
        LaunchPlan.restarting = true
        if SoftwareUpdate.reopensOutsideItsWorld(testing: Store.testing, executable: Bundle.main.executablePath) {
            // Installed on quit, and opened again by whoever started the run.
            NSApp.terminate(nil)
            return
        }
        if let reply = readyReply {
            readyReply = nil
            reply(.install)
        } else if let installNow {
            installNow()
        } else if let updater, updater.canCheckForUpdates {
            // In place, with Sparkle's session over: its own look finds it
            // waiting to install (showUpdateFound, installing) and is told to.
            restartWhenFound = true
            updater.checkForUpdates()
        } else {
            restartFailed()
        }
    }

    private func restartFailed() {
        guard restarting else { return }
        restarting = false
        restartWhenFound = false
        Links.leaving = false
        LaunchPlan.restarting = false
        LaunchJournal.record("update.relaunch.failed")
        UpdateNews.shared.restartFailed()
    }

    /// Ready: the note is written in, and Opal restarts for it once nobody
    /// is at the Mac.
    private func ready(_ release: Release) {
        phase = .ready(release)
        restartWhenAway()
    }

    /// A minute's tick while an update waits in place, until Opal may
    /// restart for it by itself (Updater.Away.restarts: a critical one once
    /// nobody is using Opal, any other once nobody is at the Mac, and
    /// nothing a restart would cut off). Then it restarts, as Update would.
    private var awayClock: Timer?

    private func restartWhenAway() {
        guard awayClock == nil else { return }
        awayClock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, case .ready(let release) = self.phase,
                      Updater.Away.restarts(critical: release.critical) else { return }
                self.awayClock?.invalidate()
                self.awayClock = nil
                self.restart()
            }
        }
        awayClock?.tolerance = 10
    }

    // MARK: words

    /// The version row's first line.
    static func title(_ phase: Phase, version: String) -> String {
        switch phase {
        case .off, .idle, .checking, .failed: return "Opal \(version)"
        case .available(let next): return SettingsWords.format("Opal %@ is available", [next.version])
        case .downloading(let next, _, _): return SettingsWords.format("Downloading Opal %@…", [next.version])
        case .preparing(let next): return SettingsWords.format("Opal %@ is downloaded", [next.version])
        case .ready(let next): return SettingsWords.format("Opal %@ is ready", [next.version])
        case .installing(let next): return SettingsWords.format("Installing Opal %@…", [next.version])
        }
    }

    /// The version row's second line: what is so, never how it works.
    static func detail(_ phase: Phase, checked: Date?, automatic: Bool, now: Date = Date()) -> String {
        switch phase {
        case .off(let why):
            return why ?? SettingsWords.text("This build doesn't update itself")
        case .idle:
            guard let checked else { return SettingsWords.text("Not checked yet") }
            let relative = RelativeDateTimeFormatter()
            relative.dateTimeStyle = .named
            relative.locale = AppDates.locale
            let when = now.timeIntervalSince(checked) < 60 ? SettingsWords.text("just now")
                : relative.localizedString(for: checked, relativeTo: now)
            return SettingsWords.format("Up to date. Checked %@", [when])
        case .checking:
            return SettingsWords.text("Checking for a new version…")
        case .available(let next):
            return next.informational ? SettingsWords.text("On its release page") : SettingsWords.text("Not downloaded yet")
        case .downloading(_, let received, let expected):
            guard expected > 0 else { return SettingsWords.text("In the background") }
            let size = ByteCountFormatter()
            size.countStyle = .file
            return SettingsWords.format("%@ of %@", [size.string(fromByteCount: Int64(received)), size.string(fromByteCount: Int64(expected))])
        case .preparing:
            return SettingsWords.text("Checking its signature")
        case .ready(let next):
            if next.critical { return SettingsWords.text("A fix: Opal restarts for it once you are away") }
            return automatic ? SettingsWords.text("Installs when you quit Opal or step away")
                : SettingsWords.text("Installs when you quit Opal")
        case .installing:
            return SettingsWords.text("Opal opens again in a moment")
        case .failed(let why):
            return SettingsWords.format("Couldn't check: %@", [why])
        }
    }

    /// ./bench ui update software-PHASE in a test world: the rows as each
    /// phase leaves them, for pictures, without Sparkle. software-check and
    /// software-restart are Check Now and Restart, for real, against the
    /// world's own feed (scripts/opal/sparkle-loopback.sh); software-state
    /// changes nothing.
    func bench(_ name: String) {
        guard Store.testing else { return }
        if name == "check" { return check() }
        if name == "restart" { return restart() }
        let next = Release(version: "0.10.0", build: "202612091200", critical: name == "critical",
                           notes: URL(string: "https://github.com/mordvigant/opal-browser/releases/tag/v0.10.0"))
        switch name {
        case "off": phase = .off(nil)
        case "idle":
            lastChecked = Date().addingTimeInterval(-5 * 60)
            phase = .idle
        case "never":
            lastChecked = nil
            phase = .idle
        case "checking": phase = .checking
        case "available": phase = .available(next)
        case "downloading": phase = .downloading(next, received: 12_400_000, expected: 31_800_000)
        case "preparing": phase = .preparing(next)
        case "ready", "critical": phase = .ready(next)
        case "installing": phase = .installing(next)
        case "failed": phase = .failed("The appcast couldn't be read")
        default: break
        }
    }
}

extension SoftwareUpdate.Release {
    init(_ item: SUAppcastItem) {
        self.init(version: item.displayVersionString, build: item.versionString, critical: item.isCriticalUpdate,
                  notes: item.fullReleaseNotesURL ?? item.infoURL, informational: item.isInformationOnlyUpdate)
    }
}

// MARK: - SPUUpdaterDelegate: the background path, which no user driver sees

extension SoftwareUpdate: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        let release = SoftwareUpdate.Release(item)
        offered = release
        if case .downloading = phase { return }
        phase = .downloading(release, received: 0, expected: 0)
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        phase = .preparing(SoftwareUpdate.Release(item))
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        NSLog("Opal: the update didn't download: %@", error.localizedDescription)
        // One someone asked for is said by showUpdaterError.
        if !asked { phase = .idle }
    }

    /// Downloaded and checked in the background, and waiting for Opal to
    /// quit. Kept, so Restart and the away restart can install it now.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        installNow = immediateInstallHandler
        let release = SoftwareUpdate.Release(item)
        offered = release
        ready(release)
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        lastChecked = updater.lastUpdateCheckDate ?? lastChecked
        if phase == .checking { phase = .idle }
        // Check Now pressed while a look in the background was under way.
        guard !answers.isEmpty else { return }
        switch phase {
        case .available(let release), .downloading(let release, _, _), .preparing(let release),
             .ready(let release), .installing(let release):
            answer(.found(release))
        case .failed(let why): answer(.failed(why))
        case .off, .idle, .checking: answer(.upToDate)
        }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let code = (error as NSError).code
        guard code != Int(SUError.noUpdateError.rawValue) else { return }
        NSLog("Opal: Sparkle stopped: %@", error.localizedDescription)
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        Links.leaving = true
        LaunchPlan.restarting = true
    }

}

// MARK: - SPUUserDriver: the looks someone asked for, and Sparkle's questions

extension SoftwareUpdate: SPUUserDriver {
    /// Never asked: SUEnableAutomaticChecks is in the Info.plist.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        asked = true
        if case .ready = phase { return }
        phase = .checking
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let release = SoftwareUpdate.Release(appcastItem)
        offered = release
        if release.informational {
            choice = reply
            phase = .available(release)
        } else {
            switch state.stage {
            case .installing:
                // Unpacked and waiting for Opal to quit; Restart is the press
                // that installs it now.
                if restartWhenFound {
                    restartWhenFound = false
                    reply(.install)
                    return
                }
                readyReply = reply
                ready(release)
            case .downloaded:
                phase = .preparing(release)
                reply(.install)
            case .notDownloaded where state.userInitiated || updater?.automaticallyDownloadsUpdates == true:
                phase = .downloading(release, received: 0, expected: 0)
                reply(.install)
            default:
                choice = reply
                phase = .available(release)
            }
        }
        answer(.found(release))
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        lastChecked = updater?.lastUpdateCheckDate ?? Date()
        if phase == .checking { phase = .idle }
        answer(.upToDate)
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        NSLog("Opal: update error: %@", error.localizedDescription)
        if restarting {
            restartFailed()
        } else if asked {
            phase = .failed(error.localizedDescription)
            answer(.failed(error.localizedDescription))
        } else if case .ready = phase {
            // Stays in place: it installs on quit all the same.
        } else {
            // A look in the background that got nowhere (offline, GitHub
            // down) is tried again on the hour, without a word.
            phase = .idle
        }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard let release = offered else { return }
        phase = .downloading(release, received: 0, expected: 0)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        guard case .downloading(let release, _, _) = phase else { return }
        phase = .downloading(release, received: 0, expected: expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard case .downloading(let release, let received, let expected) = phase else { return }
        phase = .downloading(release, received: received + length, expected: max(expected, received + length))
    }

    func showDownloadDidStartExtractingUpdate() {
        guard let release = offered else { return }
        phase = .preparing(release)
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard let release = offered else {
            reply(.dismiss)
            return
        }
        if restartWhenFound {
            restartWhenFound = false
            reply(.install)
            return
        }
        readyReply = reply
        ready(release)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        if let release = offered { phase = .installing(release) }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func showUpdateInFocus() {}

    func dismissUpdateInstallation() {
        choice = nil
        asked = false
        // Restart asked Sparkle for the update in place and it wasn't found.
        if restartWhenFound { restartFailed() }
        // An answer waited for and never given: nothing was found.
        if !answers.isEmpty, phase == .checking { answer(.upToDate) }
        switch phase {
        case .checking, .downloading, .preparing, .available, .installing:
            phase = .idle
        case .ready:
            // Sparkle's session is over, the update still in place: it
            // installs on quit, and Restart asks Sparkle for it again.
            readyReply = nil
        case .off, .idle, .failed:
            break
        }
    }
}
