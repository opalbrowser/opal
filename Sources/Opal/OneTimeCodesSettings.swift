import SwiftUI

/// Settings › Autofill's One-time codes: where the codes offered under a
/// box that asks for one come from, beside the cards and forms they fill
/// with. Texted codes are macOS's to fill, so their row has nothing to
/// turn: Opal never reads Messages for them, and never asks for Full Disk
/// Access.
struct OneTimeCodes: View {
    @ObservedObject var prefs: Preferences

    var body: some View {
        Section("One-time codes") {
            SettingsRow("From your mail", detail: "Unread Gmail, read with the tab’s own sign-in the moment a site asks.") {
                Toggle("From your mail", isOn: $prefs.mailCodes)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .settingsAnchor("codes-mail")
            SettingsRow("From Messages", detail: Self.textsWords(for: ProcessInfo.processInfo.operatingSystemVersion)) {
                EmptyView()
            }
            .settingsAnchor("codes-texts")
            SettingsNote("Verification codes appear below the field. Press Return to fill one. Codes stay on this Mac and are never filled automatically.")
        }
    }

    /// What the Messages row says: macOS fills texted codes where its offer
    /// is on (26.0.1 and later), and before that macOS 26 will.
    static func textsWords(for version: OperatingSystemVersion) -> String {
        AutoFillGuessing.leavesSystemOffer(on: version)
            ? "macOS fills texted codes itself. Opal never reads your messages."
            : "macOS 26 fills texted codes itself. Opal never reads your messages."
    }
}
