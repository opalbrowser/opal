import SwiftUI

// Settings › General › Backups: how long the dated copies of the sidebar
// are kept (Backups.swift), the copies there are, each put back the way
// Restore Data… puts one back (BackupsRestore.swift), and a copy saved as a
// file or taken in from one (BackupFile.swift).

extension BackupDays {
    /// "14 days", as the choice says it.
    var title: String { SettingsWords.format("%ld days", [rawValue]) }
}

struct BackupsPage: View {
    @State private var days = BackupDays.saved
    /// Nil until the copies have been read.
    @State private var rows: [RestoreData.Row]?

    var body: some View {
        PageHero(page: .backups)
        Section {
            SettingsRow("Keep backups for") {
                DropMenu("Keep backups for", options: BackupDays.allCases.map { (title: $0.title, value: $0) },
                         selection: Binding(get: { days }, set: keep))
                    .fixedSize()
            }
            .settingsAnchor("backups-days")
            .task { await load() }
            // Changed from elsewhere (an agent's setting): the choice shown follows.
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: Store.settings)
                .receive(on: RunLoop.main)) { _ in
                if days != BackupDays.saved { days = BackupDays.saved }
            }
        }
        if let rows {
            Section {
                if rows.isEmpty {
                    SettingsRow("No backups yet") { EmptyView() }
                        .settingsAnchor("backups-restore")
                }
                ForEach(Array(rows.enumerated()), id: \.element.point.id) { at, row in
                    let line = SettingsRow(verbatim: RestoreData.when(row.point.date), detail: RestoreData.line(row)) {
                        Button(SettingsWords.text("Restore…")) {
                            RestoreData.confirm(row, over: SettingsWindow.shared.window)
                        }
                        .settingsButton()
                    }
                    // The list is found by its first line.
                    if at == 0 { line.settingsAnchor("backups-restore") } else { line }
                }
            }
        }
        Section {
            SettingsRow("Export Backup", detail: SettingsWords.format("Saves %@ where you choose.", [RestoreData.fileName()])) {
                Button(SettingsWords.text("Export Backup…")) {
                    RestoreData.export(on: SettingsWindow.shared.toaster) { Task { await load() } }
                }
                .settingsButton()
            }
            .settingsAnchor("backups-export")
            SettingsRow("Restore Backup", detail: "From a file you exported.") {
                Button(SettingsWords.text("Restore Backup…")) {
                    RestoreData.restoreFile(over: SettingsWindow.shared.window) { Task { await load() } }
                }
                .settingsButton()
            }
            .settingsAnchor("backups-restore-file")
        }
    }

    private func load() async {
        rows = await RestoreData.rows()
    }

    /// A time chosen: the copies now too old go at once, off the main
    /// thread, and the list is read again.
    private func keep(_ chosen: BackupDays) {
        days = chosen
        Task {
            await Task.detached(priority: .userInitiated) { BackupDays.choose(chosen) }.value
            await load()
        }
    }
}
