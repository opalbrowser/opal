import SwiftUI

/// Settings › Small Window, the way Arc has a page for Little Arc: what it
/// is for at the top, as every feature's page has it, and the ways into it.
struct SmallWindowPage: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject private var newKey = Keymap.shared.slot(.newSmallWindow)
    @ObservedObject private var keepKey = Keymap.shared.slot(.peekTab)
    @ObservedObject private var closeKey = Keymap.shared.slot(.closeTab)
    @ObservedObject private var heard = LinkWindow.globalKey

    var body: some View {
        PageHero(page: .smallWindow)
        Section {
            SettingsSwitch("Give links from other apps a small window", isOn: $prefs.smallLinks)
                .settingsPicture(.smallLinks).settingsAnchor("small-links")
            SettingsSwitch("Open a link in a small window with ⌥⌘-click", isOn: $prefs.smallClick)
                .settingsAnchor("small-click")
            SettingsRow("Archive small windows you haven't used in") {
                DropMenu("Archive small windows you haven't used in",
                         options: LittleWindowArchive.allCases.map { (title: $0.title, value: $0) },
                         selection: $prefs.smallIdle)
                    .fixedSize()
            }
            .settingsAnchor("small-idle")
            SettingsSwitch("Open a small window with \(newKey.keys?.settingsHint ?? "a shortcut") in any app", isOn: $prefs.smallKey)
                .settingsAnchor("small-key")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if prefs.smallKey && heard.state == .taken {
                    SettingsNote("Another app uses \(newKey.keys?.settingsHint ?? "this shortcut"). Close that app or choose another hotkey in Shortcuts.")
                }
                SettingsNote("\(keepKey.keys.map { $0.settingsHint + " or " } ?? "")Open moves the page to your tabs. \(closeKey.keys.map { $0.settingsHint + " closes" } ?? "Close closes") this window.")
            }
        }
    }
}
