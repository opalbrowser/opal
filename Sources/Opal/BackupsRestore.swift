import AppKit
import UniformTypeIdentifiers
import WebKit

// Restore Data…, in the app's menu and the command field: the dated copies
// of the sidebar (Backups.swift) in a list, each with what it holds, and one
// of them put back after a question that says what it replaces. Arc has the
// same under Help > Restore Data.
//
// Plain on purpose, the system's own alert and table, until this has a
// designed place of its own (docs/opal-roadmap.md, B1).
//
// The restore itself happens at the next launch, and this relaunches for
// it: a window that is open holds its rows in memory and writes them as it
// closes, so files put back under it would be written over on the way out.
// A restart that does not happen takes the asking back and says so, and the
// launch that had a restore to do says how it went (`report`): one that
// changed nothing must not look like one that worked.
//
// Settings › General › Backups (BackupSettings.swift) lists the same copies,
// each with the same question, and has a copy saved as a file and one taken
// in from a file (BackupFile.swift): `export` and `restoreFile`.

@MainActor
enum RestoreData {
    /// One line of the list.
    struct Row: Equatable {
        var point: Backups.Point
        var holds: Backups.Holds
    }

    /// What the command does. A test puts its own in its place.
    static var ask: (Browser) -> Void = { browser in
        choose(over: BrowserWindows.shared.window(for: browser))
    }

    // MARK: words

    /// "Today at 2:15 PM", "Yesterday at 6:02 PM", "Dec 5, 2026 at 9:14 AM".
    static func when(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }

    static func why(_ reason: Backups.Reason?) -> String {
        switch reason {
        case .daily: "Daily"
        case .quit: "At quit"
        case .removal: "Before a space was deleted"
        case .restore: "Before a restore"
        case .export: "Exported"
        case .imported: "From a file"
        case nil: ""
        }
    }

    /// "At quit · 3 spaces, 12 pinned tabs, 9 tabs", under a copy's date in
    /// Settings.
    static func line(_ row: Row) -> String {
        [why(row.point.reason), words(row.holds)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "3 spaces, 12 pinned tabs, 1 tab".
    static func words(_ holds: Backups.Holds) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        return [count(holds.spaces, "space", "spaces"), count(holds.pinned, "pinned tab", "pinned tabs"),
                count(holds.tabs, "tab", "tabs")].joined(separator: ", ")
    }

    /// "Work: 2 pinned, 5 tabs", a line for each space a backup holds, and
    /// "In every space: 8 pinned" for the pins they share.
    static func lines(_ spaces: [Backups.Held]) -> String {
        spaces.map {
            $0.everySpace ? "\($0.space): \($0.pinned) pinned"
                : "\($0.space): \($0.pinned) pinned, \($0.tabs) \($0.tabs == 1 ? "tab" : "tabs")"
        }.joined(separator: "\n")
    }

    /// What the question says a restore replaces, the spaces the backup
    /// holds, and which of them it brings back signed out.
    static func warning(restoring row: Row, over now: Backups.Holds?, signedOut: [String] = [], synced: Bool = false,
                        spaces: [Backups.Held] = []) -> String {
        let current = now.map { "Your sidebar now (\(words($0)))" } ?? "Your sidebar now"
        let text = "\(current) will be replaced by this backup (\(words(row.holds))). "
            + "What you have now is saved as a backup first, so you can go back. "
            + (synced ? stays + " " : "") + "Opal will quit and reopen."
        return [text, lines(spaces), signedOut.isEmpty ? "" : signedOutWords(signedOut)]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// What a restore with sync on keeps (SyncRestore), in the question
    /// and in what the next launch says.
    static let stays = "With sync on, tabs and spaces opened since the backup stay."

    /// "Work comes back signed out: its sign-ins are no longer on this Mac."
    static func signedOutWords(_ names: [String]) -> String {
        let quoted = names.map { "\u{201C}\($0)\u{201D}" }
        let list = quoted.count < 2 ? quoted.joined() : quoted.dropLast().joined(separator: ", ") + " and " + quoted[quoted.count - 1]
        return quoted.count == 1
            ? "\(list) comes back signed out: its sign-ins are no longer on this Mac."
            : "\(list) come back signed out: their sign-ins are no longer on this Mac."
    }

    /// The spaces a backup brings back with sign-ins of their own whose
    /// store has gone from this Mac, by name: erased a day after the space
    /// was (Spaces.signInsKept), or when it was given shared sign-ins. Not
    /// one listed now, which keeps the store it has, nor one whose store a
    /// space listed now signs in with or is still kept for its day.
    static func signedOut(_ spaces: [Space], listed: [Space], kept: Set<String>,
                          erasing: Set<String>, onDisk: Set<UUID>) -> [String] {
        let now = Set(listed.map(\.id))
        let routes = Spaces.routing(spaces), listedRoutes = Spaces.routing(listed)
        let inUse = Set(listed.filter(\.ownSignIns).map { listedRoutes[$0.id] ?? $0.id })
        return spaces.filter { space in
            guard space.ownSignIns, !now.contains(space.id) else { return false }
            let store = routes[space.id] ?? space.id
            if inUse.contains(store) || kept.contains(store.uuidString) { return false }
            return erasing.contains(store.uuidString) || !onDisk.contains(store)
        }.map(\.name)
    }

    /// The same, for a backup on disk and this Mac's stores as they are.
    static func signedOut(restoring point: URL) async -> [String] {
        guard let spaces = SpaceRecovery.read(at: point.appendingPathComponent("spaces.json")) else { return [] }
        let onDisk = Set(await WKWebsiteDataStore.allDataStoreIdentifiers)
        return signedOut(spaces, listed: Spaces.read(), kept: Set(Spaces.keptSignIns.keys),
                         erasing: Set(Store.settings.stringArray(forKey: "spaces.erasing") ?? []), onDisk: onDisk)
    }

    // MARK: the list

    /// Every copy a restore would take, newest first, read off the main
    /// thread: each is a folder of rows to count.
    static func rows() async -> [Row] {
        await Task.detached(priority: .userInitiated) {
            Backups.list().compactMap { point in Backups.holds(point.url).map { Row(point: point, holds: $0) } }
        }.value
    }

    static func choose(over window: NSWindow?) {
        Task { @MainActor in
            let rows = await rows()
            guard !rows.isEmpty else {
                let alert = NSAlert()
                alert.messageText = "No backups yet"
                alert.informativeText = "Opal keeps a copy of your spaces, pinned tabs and tabs once a day and each time it quits."
                alert.addButton(withTitle: "OK")
                show(alert, over: window) { _ in }
                return
            }
            let list = RestoreList(rows)
            let alert = NSAlert()
            alert.messageText = "Restore Data"
            alert.informativeText = "Choose a backup of your spaces, pinned tabs and tabs."
            alert.accessoryView = list.view
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = list.table
            show(alert, over: window) { answer in
                guard answer == .alertFirstButtonReturn, let row = list.chosen else { return }
                confirm(row, over: window)
            }
        }
    }

    static func confirm(_ row: Row, over window: NSWindow?) {
        Task { @MainActor in
            // What the windows hold, on disk, so "now" is now.
            BrowserWindows.shared.flushAll()
            let point = row.point.url
            let (now, spaces) = await Task.detached(priority: .userInitiated) { () -> (Backups.Holds?, [Backups.Held]) in
                Session.settle()
                return (Backups.holdsNow(), Backups.preview(point))
            }.value
            let signedOut = await signedOut(restoring: row.point.url)
            let alert = NSAlert()
            alert.messageText = "Restore the backup from \(when(row.point.date))?"
            alert.informativeText = warning(restoring: row, over: now, signedOut: signedOut, synced: SyncRestore.on(), spaces: spaces)
            alert.addButton(withTitle: "Restore and Reopen")
            alert.addButton(withTitle: "Cancel")
            show(alert, over: window) { answer in
                guard answer == .alertFirstButtonReturn else { return }
                restore(row.point, over: window)
            }
        }
    }

    // MARK: a backup as a file

    /// "Opal Backup 2026-12-11.opalbackup", the day this Mac's clock says.
    nonisolated static func fileName(_ now: Date = Date()) -> String {
        "Opal Backup \(Backups.stamp(now).prefix(10)).\(BackupFile.ext)"
    }

    private static var fileType: UTType { UTType(filenameExtension: BackupFile.ext) ?? .data }

    /// Export Backup…: where to save it is asked, the windows' rows are
    /// written so the copy is of now, and a notice says how it went. The
    /// panel is set up as Vane's `showExportPanel` sets up its own, and the
    /// one below as its `showRestorePanel` (MIT, Copyright (c) 2026 Nuh
    /// Naci Kusculu).
    static func export(on corner: Toaster, then done: @escaping () -> Void = {}) {
        let panel = NSSavePanel()
        panel.title = "Export Opal Backup"
        panel.nameFieldStringValue = fileName()
        panel.allowedContentTypes = [fileType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        BrowserWindows.shared.flushAll()
        Task { @MainActor in
            let said = await Task.detached(priority: .userInitiated) { exported(to: url) }.value
            corner.pop(said.words, mark: said.mark)
            done()
        }
    }

    /// The file written at `url`, and what the notice says of it.
    nonisolated static func exported(to url: URL, from data: URL = Store.folder, into backups: URL = Backups.folder,
                                     now: Date = Date()) -> (words: String, mark: String) {
        do {
            try BackupFile.export(to: url, from: data, into: backups, now: now)
            return ("Backup exported", "square.and.arrow.up")
        } catch {
            NSLog("Opal: a backup could not be exported: %@", String(describing: error))
            return ("Couldn’t write the file", "exclamationmark.triangle")
        }
    }

    /// What a file chosen for Restore Backup… turned out to be.
    enum Taken: Equatable {
        /// One more copy in the list, to ask about as any copy is.
        case row(Row)
        /// Another kind of file, or one no backup of Opal's is as large as.
        case notABackup
        /// A backup that could not be copied in.
        case notTaken
    }

    static let notABackup = "This file is not an Opal backup."

    /// Restore Backup…: a file is asked for, then `restore(file:)`.
    static func restoreFile(over window: NSWindow?, then done: @escaping () -> Void = {}) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [fileType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        restore(file: url, over: window, then: done)
    }

    /// A backup file taken in as one more copy (`done`: the list has
    /// changed), then the question any restore asks. One that is no
    /// backup says so and changes nothing.
    static func restore(file url: URL, over window: NSWindow?, then done: @escaping () -> Void = {}) {
        Task { @MainActor in
            switch await Task.detached(priority: .userInitiated, operation: { take(file: url) }).value {
            case .row(let row):
                done()
                confirm(row, over: window)
            case .notABackup:
                let alert = NSAlert()
                alert.messageText = notABackup
                alert.addButton(withTitle: "OK")
                show(alert, over: window) { _ in }
            case .notTaken:
                tell(.notAsked, over: window)
            }
        }
    }

    /// The file taken in (BackupFile.take), and the row to ask about.
    nonisolated static func take(file url: URL, into backups: URL = Backups.folder, now: Date = Date()) -> Taken {
        do {
            let name = try BackupFile.take(url, into: backups, now: now)
            guard let point = Backups.list(in: backups).first(where: { $0.id == name }),
                  let holds = Backups.holds(point.url) else { return .notTaken }
            return .row(Row(point: point, holds: holds))
        } catch is BackupFile.Refused {
            return .notABackup
        } catch {
            NSLog("Opal: a backup file could not be taken in: %@", String(describing: error))
            return .notTaken
        }
    }

    // MARK: restarting for it

    /// How the browser restarts for a restore, the way an update restarts
    /// it: every row is written on the way out. It does not come back from
    /// a restart that happens. True when it comes back with the restart
    /// under way all the same, the quit put off a moment (EngineSwitchQuit
    /// finishes the other engine's cookies first); false when the restart
    /// could not be started. A test puts its own in its place.
    static var relaunch: () -> Bool = {
        Updater.shared.relaunch()
        return Links.leaving
    }

    /// How long a quit that was put off may take before the browser, still
    /// here, is taken not to have restarted. EngineSwitchQuit gives up
    /// after five seconds.
    static let grace: TimeInterval = 20

    /// Why the browser is still here after a restore was asked for.
    enum Stayed: Equatable {
        /// The asking could not be written down.
        case notAsked
        /// The browser did not restart.
        case notRestarted
    }

    /// Asked for (Backups.ask), and the browser restarted: the next launch
    /// puts the copy back before a window reads anything
    /// (Backups.restoreAtLaunch). This returns only with the browser still
    /// here: nil when the quit is on its way, or why it is not. A restart
    /// that did not happen takes the asking back, so no later launch finds
    /// it and no quit skips its copy for it.
    static func begin(_ point: Backups.Point, backups: URL = Backups.folder,
                      relaunch: (() -> Bool)? = nil) -> Stayed? {
        guard Backups.ask(point, backups: backups) else { return .notAsked }
        guard !(relaunch ?? RestoreData.relaunch)() else { return nil }
        Backups.withdraw(in: backups)
        return .notRestarted
    }

    /// The quit that was on its way never came: the asking taken back
    /// now. Nil when there is none to take back.
    static func stillHere(backups: URL = Backups.folder) -> Stayed? {
        Backups.withdraw(in: backups) ? .notRestarted : nil
    }

    private static func restore(_ point: Backups.Point, over window: NSWindow?) {
        if let stayed = begin(point) { return tell(stayed, over: window) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(grace))
            if let stayed = stillHere() { tell(stayed, over: window) }
        }
    }

    private static func tell(_ stayed: Stayed, over window: NSWindow?) {
        let words = said(stayed)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = words.title
        alert.informativeText = words.text
        alert.addButton(withTitle: "OK")
        show(alert, over: window) { _ in }
    }

    static func said(_ stayed: Stayed) -> (title: String, text: String) {
        switch stayed {
        case .notAsked:
            ("The backup could not be restored", "Nothing was changed.")
        case .notRestarted:
            ("Opal could not restart", "The backup was not restored. Nothing was changed. Choose Restore Data… to try again.")
        }
    }

    // MARK: after the launch that had one to do

    /// What a launch says of the restore it was asked to do.
    static func said(_ outcome: Backups.Outcome) -> (title: String, text: String) {
        let copy = Backups.date(of: outcome.point).map { "the backup from \(when($0))" } ?? "the backup"
        if outcome.restored {
            let back = outcome.before == nil ? ""
                : " What you had before was saved as a backup first: choose Restore Data… to go back to it."
            let kept = outcome.synced == true ? " " + stays : ""
            if let missed = outcome.missed, !missed.isEmpty {
                return ("The backup was only partly restored",
                        "Part of \(copy) is damaged: \(ListFormatter.localizedString(byJoining: missed)). What could be read was put back, "
                            + "and where nothing could, what you had stayed. Everything else is as it was in the backup.\(kept)\(back)")
            }
            return ("Your sidebar was restored", "Your spaces, pinned tabs and tabs are as they were in \(copy).\(kept)\(back)")
        }
        let nothing = " Nothing was changed."
        switch outcome.why {
        case .partial:
            let before = outcome.before.flatMap(Backups.date(of:)).map { "the backup from \(when($0)), marked Before a restore" }
                ?? "the newest backup marked Before a restore"
            return ("The backup was only partly restored",
                    "Some files of \(copy) were put back and one could not be, so your sidebar is part that backup and part what you had. "
                        + "What you had is saved whole as \(before): choose Restore Data… to go back to it.")
        case .late:
            return ("The backup was not restored",
                    "Opal took too long to reopen after you asked for \(copy)." + nothing + " Choose Restore Data… to try again.")
        case .notSaved:
            return ("The backup was not restored",
                    "What you have now could not be saved as a backup first, so \(copy) was not put back." + nothing)
        case .notPlaced:
            return ("The backup was not restored", "The files of \(copy) could not be put in place." + nothing)
        case .unreadable, nil:
            let named = copy.prefix(1).uppercased() + String(copy.dropFirst())
            return ("The backup was not restored", named + " could not be read." + nothing)
        }
    }

    /// At a launch that had a restore to do (Backups.launched): how it
    /// went, on the window in front once there is one, by itself when none
    /// comes. Kept until it has been said (Backups.told).
    static func report(waiting: Int = 40) {
        guard let outcome = Backups.outcome() else { return }
        let window = BrowserWindows.shared.activeWindow
        if window?.isVisible != true, waiting > 0 {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                report(waiting: waiting - 1)
            }
            return
        }
        let words = said(outcome)
        let alert = NSAlert()
        alert.alertStyle = outcome.restored && outcome.missed == nil ? .informational : .warning
        alert.messageText = words.title
        alert.informativeText = words.text
        alert.addButton(withTitle: "OK")
        show(alert, over: window) { _ in Backups.told() }
    }

    /// On the window it was asked from, or by itself when there is none.
    private static func show(_ alert: NSAlert, over window: NSWindow?, then: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: then)
        } else {
            then(alert.runModal())
        }
    }
}

/// The copies as a table in the alert: when, why, and what each holds.
@MainActor
final class RestoreList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let rows: [RestoreData.Row]
    let table = NSTableView()
    let view: NSScrollView

    var chosen: RestoreData.Row? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
    }

    init(_ rows: [RestoreData.Row]) {
        self.rows = rows
        view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 660, height: min(CGFloat(rows.count), 8) * 24 + 30))
        super.init()
        for (id, title, width) in [("when", "Backup", 170.0), ("why", "Taken", 190.0), ("holds", "Holds", 270.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.isEditable = false
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 22
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel("Backups")
        view.documentView = table
        view.hasVerticalScroller = true
        view.borderType = .bezelBorder
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func words(_ row: Int, _ column: String) -> String {
        switch column {
        case "when": RestoreData.when(rows[row].point.date)
        case "why": RestoreData.why(rows[row].point.reason)
        default: RestoreData.words(rows[row].holds)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = words(row, id.rawValue)
        return cell
    }
}
