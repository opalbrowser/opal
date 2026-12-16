import Foundation
import Testing
@testable import Opal

/// Texted one-time codes are macOS's to fill: Opal's own reader of Messages
/// is gone, and nothing about codes asks for Full Disk Access.
struct TextedCodesAreMacOSsTests {
    private func version(_ major: Int, _ minor: Int, _ patch: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Opal/\(name)"), encoding: .utf8)
    }

    @Test func theRowSaysWhoFillsTheCode() {
        for v in [version(26, 0, 1), version(26, 6, 2), version(27, 0, 0)] {
            #expect(OneTimeCodes.textsWords(for: v) == "macOS fills texted codes itself. Opal never reads your messages.")
        }
        for v in [version(15, 4, 0), version(26, 0, 0)] {
            #expect(OneTimeCodes.textsWords(for: v) == "macOS 26 fills texted codes itself. Opal never reads your messages.")
        }
    }

    @Test func nothingForCodesReadsMessagesOrPointsAtFullDiskAccess() throws {
        for name in ["MailCodes.swift", "MailSettings.swift", "Accounts.swift", "Prefs.swift", "Browser.swift"] {
            let text = try source(name)
            #expect(!text.contains("Privacy_AllFiles"), "\(name) names the Full Disk Access pane")
            #expect(!text.contains("chat.db"), "\(name) opens the Messages database")
        }
    }

    @Test func theBoxGathersCodesFromMailKeysAndPasswordsOnly() throws {
        let text = try source("MailCodes.swift")
        for gone in ["canReadTexts", "texted(for", "textsReadable", "AgentFiles", "TextsRow", "allowTextCodes", "watch.texts"] {
            #expect(!text.contains(gone), "MailCodes.swift still has \(gone)")
        }
        #expect(!(try source("Prefs.swift")).contains("textCodes"))
        #expect(!(try source("Prefs.swift")).contains("codesFromTexts"))
    }

    @Test func theStoredChoiceIsNotSynced() {
        #expect(!SyncShapes.settingKeys.contains("codes.texts"))
    }
}
