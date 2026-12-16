import AppKit
import SwiftUI

/// Settings › General's update rows when Sparkle updates Opal
/// (SoftwareUpdate): the version, and what is true of the next one,
/// checking, found, downloading, ready to install on quit, or that this
/// build doesn't update at all. Then Update automatically, only for a build
/// that updates. The first updater's rows (GeneralPage) are drawn only for
/// its own feed.
struct SoftwareUpdateRows: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var update = SoftwareUpdate.shared
    @AppStorage(Updater.Away.automaticKey, store: Store.settings) private var automatic = true

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(SoftwareUpdate.title(update.phase, version: Updater.version))
                    .font(.system(size: 13, weight: .semibold))
                Text(SoftwareUpdate.detail(update.phase, checked: update.lastChecked, automatic: automatic))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .settingsAnchor("updates")
        if !isOff {
            SettingsRow("Update automatically", detail: "Restart Opal to install updates while your Mac is idle.") {
                Toggle("Update automatically", isOn: $automatic)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .settingsAnchor("update-automatically")
        }
    }

    private var isOff: Bool {
        if case .off = update.phase { return true }
        return false
    }

    @ViewBuilder
    private var control: some View {
        switch update.phase {
        case .off:
            EmptyView()
        case .idle, .failed:
            Button(SettingsWords.text("Check Now")) {
                update.check { answer in
                    if answer == .upToDate {
                        browser.announce("Opal is up to date", mark: "checkmark.circle", on: SettingsWindow.shared.toaster)
                    }
                }
            }
            .settingsButton()
        case .checking:
            Button(SettingsWords.text("Checking…")) {}
                .settingsButton()
                .disabled(true)
        case .available:
            Button(SettingsWords.text("Download")) { update.download(in: browser) }
                .settingsButton(.primary)
        case .downloading, .preparing, .installing:
            ProgressView().controlSize(.small)
        case .ready:
            Button(SettingsWords.text("Restart")) { update.restart() }
                .settingsButton(.primary)
        }
    }
}
