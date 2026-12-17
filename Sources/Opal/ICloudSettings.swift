import AppKit
import Combine
import SwiftUI
import SyncKit

/// Settings › Sync, iCloud's own page (docs/ICLOUD-PROVISIONING.md): the
/// switch with how sync is under it, what syncs, and Delete from iCloud.
/// Nothing of upstream's account, codes or server is on it.
struct ICloudSyncPage: View {
    @ObservedObject var sync = SyncCenter.shared
    /// Moves every half minute, so "Synced 2 minutes ago" stays true.
    @State private var now = Date()

    struct Kind: Identifiable {
        let title: String
        let icon: String
        let tint: NSColor
        let category: SyncCategory
        /// Where SyncCenter's counts keep its number.
        let count: String
        var id: String { category.rawValue }
    }

    /// What goes to iCloud (ICloudKinds), each switch its own, each with
    /// the tile of its own page where it has one.
    static var kinds: [Kind] { [
        Kind(title: "Spaces", icon: SettingsPage.spaces.icon, tint: .systemGreen, category: .spaces, count: SyncShapes.space),
        Kind(title: "Tabs, pins and folders", icon: SettingsPage.tabs.icon, tint: .systemGray, category: .tabs, count: SyncShapes.tab),
        Kind(title: "Bookmarks", icon: "bookmark", tint: .systemBlue, category: .bookmarks, count: SyncShapes.bookmark),
        Kind(title: "Settings", icon: SettingsPage.general.icon, tint: .systemGray, category: .settings, count: SyncShapes.setting),
        // On iCloud the files category carries custom icons alone.
        Kind(title: "Custom icons", icon: "photo", tint: .systemOrange, category: .files, count: SyncShapes.file),
        Kind(title: "Routines", icon: SettingsPage.agentRoutines.icon, tint: .systemPink, category: .routines, count: SyncShapes.routine),
    ] }

    private var running: Bool { sync.on && sync.cloud != nil }

    var body: some View {
        Section {
            SettingsRow("Sync with iCloud", detail: sync.cloudLine(now: now) ?? "") {
                Button(SettingsWords.text("Sync Now")) { sync.syncNow() }
                    .settingsButton()
                    .disabled(!sync.canSyncNow)
                    .settingsAnchor("sync-now")
                Toggle(SettingsWords.text("Sync with iCloud"), isOn: Binding(
                    get: { running },
                    set: { $0 ? sync.turnOnCloud() : sync.turnOffCloud() }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!SyncCenter.cloudReady)
                    .accessibilityIdentifier("sync.icloud")
            }
            .settingsAnchor("sync-icloud")
        }
        // The numbers here are counted only while they are on screen.
        .onAppear { sync.showCounts(true) }
        .onDisappear { sync.showCounts(false) }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0 }
        if running {
            Section {
                ForEach(Self.kinds) { kind in
                    HStack(spacing: 10) {
                        SymbolTileView(symbol: kind.icon, tint: kind.tint).frame(width: 28, height: 28)
                        Text(SettingsWords.text(kind.title)).frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(sync.counts[kind.count] ?? 0)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Toggle(kind.title, isOn: Binding(
                            get: { sync.syncs(kind.category) },
                            set: { sync.setSync(kind.category, enabled: $0) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityLabel("Sync \(kind.title)")
                            .accessibilityIdentifier("sync.category.\(kind.category.rawValue)")
                    }
                }
            } header: {
                Text(SettingsWords.text("What Syncs"))
            } footer: {
                Text(SettingsWords.text("Passwords, two-factor codes, cards, addresses, history and chats stay on each Mac."))
            }
            .settingsAnchor("sync-what")
        }
        // For a week after turning it on, on or off since.
        if sync.canUndoJoining {
            Section {
                SettingsRow("Undo Joining", detail: "Turn sync off here and go back to this Mac's spaces, tabs, bookmarks and routines from before it was turned on.") {
                    Button(SettingsWords.text("Undo…")) { undo() }
                        .settingsButton()
                        .disabled(sync.erasing)
                }
                .settingsAnchor("sync-undo")
            }
        }
        if running {
            Section {
                SettingsRow("Delete from iCloud") {
                    Button(SettingsWords.text("Delete…")) { delete() }
                        .buttonStyle(.opal(.quiet, .regular, tint: ButtonCSS.danger))
                        .disabled(sync.erasing)
                }
                .settingsAnchor("sync-delete")
            }
        }
    }

    private func undo() {
        Task {
            guard await Questions.shared.ask(Question(
                title: "Go back to before sync was turned on?",
                detail: "Sync turns off on this Mac. Spaces, tabs, bookmarks and routines added here since then go from this Mac. Other Macs and iCloud keep theirs.",
                glyph: "arrow.uturn.backward", yes: "Go Back", danger: true, place: .settings)) else { return }
            sync.undoJoining()
        }
    }

    private func delete() {
        Task {
            guard await Questions.shared.ask(Question(
                title: "Delete Opal’s data from iCloud?",
                detail: "Sync turns off on every Mac. Each Mac keeps its spaces, tabs, bookmarks and settings.",
                glyph: "trash", yes: "Delete from iCloud", danger: true, place: .settings)) else { return }
            sync.deleteFromCloud()
        }
    }
}
