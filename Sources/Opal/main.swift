import AppKit
import SyncKit

// One binary, several doors. With no word after it, the browser. With `mcp`,
// a Model Context Protocol server on stdin and stdout, for Claude Code,
// Codex or anything else that speaks it, a thin translator onto the
// bench's socket, never touching AppKit. With `agent`, the same from a
// terminal: a task handed to an agent the running browser starts, its steps
// printed as they happen, and with any other word, `opal` as Cli.swift
// reads it: a task, a page, the guide, sessions, memory, setup. `browse` is
// what a signing-in agent CLI calls for its browser (see Agents.login).
//
// The browser is what almost every launch is, so it is the default and the
// others cost it one comparison.

// CEF's native messaging launcher must remain a stdio-only browser process.
// Enter before LaunchCopy, settings, dates, CLI dispatch or AppKit startup.
if CommandLine.arguments.dropFirst().first == ChromiumNativeHostLauncher.flag {
    exit(ChromiumNativeHostLauncher.run(Array(CommandLine.arguments.dropFirst(2))))
}

// Opal's keychain items copied for Opal (KeychainHandover): no window, and
// nothing else of the app run, nor its settings written.
if CommandLine.arguments.dropFirst().contains(KeychainHandover.flag) {
    exit(KeychainHandover.run(Array(CommandLine.arguments.dropFirst())))
}

// The app this was started from still there, and its bundle read while it
// is, before anything else asks for it (LaunchCopy).
LaunchCopy.ensure()

// Retire the old date locale override before native input services start.
EnglishDates.apply()

let launchWords = Array(CommandLine.arguments.dropFirst())

// The earlier Opal's folder (search-browser), found where this app's would
// be: none of its files is opened as this app's (Lineage). The browser says
// so in a window, the command in the terminal, and either stops.
func refuseTheEarlierOpal(window: Bool) -> Never {
    if window, !NoScreen.here {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = Lineage.title
        alert.informativeText = Lineage.detail
        alert.addButton(withTitle: "Quit")
        alert.runModal()
    } else {
        FileHandle.standardError.write(Data((Lineage.title + " " + Lineage.detail + "\n").utf8))
    }
    exit(1)
}

switch launchWords.first {
case "mcp":
    if Lineage.refuses() { refuseTheEarlierOpal(window: false) }
    // An agent's server lives for hours, and an update can move the app
    // away under it: which settings and world it uses is settled now,
    // while the app is whole, not at initialize.
    _ = Store.settings
    Mcp.serve(Array(launchWords.dropFirst()))
case "browse":
    if Lineage.refuses() { refuseTheEarlierOpal(window: false) }
    AgentCLI.browse(Array(launchWords.dropFirst()))
case let first where Cli.wants(first) || ProcessInfo.processInfo.environment["OPAL_CLI"] == "1":
    if Lineage.refuses() { refuseTheEarlierOpal(window: false) }
    Cli.run(launchWords)
default:
    LaunchArrivalPreview.prepareProcess()
    // A test run never reopens the windows macOS kept for the app, nor asks
    // to: that record is one per bundle id, shared by every dev build and
    // test world on a Mac, not one per world. Three probe runs that crashed
    // in their first seconds (0.46.24's bench probe, m2, 2026-11-05) left
    // AppKit asking "reopen its windows?" at every later launch of any tree
    // there, a question nobody saw, and no browser window ever came. In the
    // registration domain: nothing is written to the app's own settings.
    if Store.testing {
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true, "NSQuitAlwaysKeepsWindows": false])
    }
    // AppKit's AutoFill guessing on native text fields (E2's beachball).
    UserDefaults.standard.register(defaults: AutoFillGuessing.off(for: ProcessInfo.processInfo.operatingSystemVersion))
    // No window server to join (an agent's sandbox, ssh): a line, not an
    // abort in AppKit. Dash words AppKit doesn't know still come here, as
    // NSUserDefaults reads `-Key value` from the command line.
    if NoScreen.here { NoScreen.leave() }
    // A launch to be profiled from its first line (evals/stand/startup.py
    // --sample): stopped here until `sample` is attached and sends SIGCONT.
    if ProcessInfo.processInfo.environment["OPAL_LAUNCH_STOP"] == "1" { raise(SIGSTOP) }
    // A write to a socket or pipe whose other end has gone fails, and
    // nothing more: an agent's `opal mcp` killed in the middle of a call
    // took the whole browser down with SIGPIPE (exit 141), SO_NOSIGPIPE on
    // the bench's sockets notwithstanding.
    signal(SIGPIPE, SIG_IGN)
    // A Mac app opens with room for 256 files, and a long day of pages,
    // extensions and agents ran out of it: Core Animation could not open
    // its Metal library and took the browser down, and Pipe() handed back
    // a nil handle. OPEN_MAX is the most macOS takes for the soft limit.
    var files = rlimit()
    if getrlimit(RLIMIT_NOFILE, &files) == 0, files.rlim_cur < min(rlim_t(OPEN_MAX), files.rlim_max) {
        files.rlim_cur = min(rlim_t(OPEN_MAX), files.rlim_max)
        setrlimit(RLIMIT_NOFILE, &files)
    }
    // One browser on one set of files, before it touches any of them,
    // moved first from the name they had before (Store.folder), and never
    // the earlier Opal's.
    if Lineage.refuses() { refuseTheEarlierOpal(window: true) }
    Store.movesOldFolder = true
    LaunchJournal.record("browser.entry")
    LaunchWarm.start()
    OneOpal.take()
    Lineage.claim()
    MainActor.assumeIsolated {
        OneOpal.listen()
        CrashSessions.start()
        CursorUpdateGuard.install()
        ScrollWheelGuard.install()
        _ = AppleWritingTools.shared
        OpalApp.main()
    }
}


/// AppKit guesses, field by field, what AutoFill could offer in a native
/// text field, and before macOS 26.0.1 that guessing beachballed (roadmap
/// E2). Two keys run it. `NSAutoFillHeuristicsEnabled` is off on every
/// system. `NSAutoFillHeuristicControllerEnabled` is the key macOS 26's own
/// offer of texted and mailed codes runs on: off before 26.0.1, where the
/// slowdown was, and left to the system's default from 26.0.1 on, where it
/// is fixed, so macOS fills a code into a box without Opal reading any
/// message. In the registration domain only: nothing is written to settings,
/// and a value set by hand in Opal's settings domain wins either way. Opal's
/// own native fields lose the Passwords app's suggestions; web pages keep
/// WebKit's own AutoFill.
enum AutoFillGuessing {
    /// The first system where the slowdown is fixed.
    static let fixedIn = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1)

    /// Whether the system's own code offer is left on at this version.
    static func leavesSystemOffer(on version: OperatingSystemVersion) -> Bool {
        (version.majorVersion, version.minorVersion, version.patchVersion)
            >= (fixedIn.majorVersion, fixedIn.minorVersion, fixedIn.patchVersion)
    }

    static func off(for version: OperatingSystemVersion) -> [String: Any] {
        var keys: [String: Any] = ["NSAutoFillHeuristicsEnabled": false]
        if !leavesSystemOffer(on: version) {
            keys["NSAutoFillHeuristicControllerEnabled"] = false
        }
        return keys
    }
}
