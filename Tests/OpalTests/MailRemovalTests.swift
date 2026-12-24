import Foundation
import Testing
@testable import Opal

struct MailRemovalTests {
    @Test func theSweepLeavesOnlySnippets() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("mail-removal-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder.appendingPathComponent("snippets.noindex"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.appendingPathComponent("me@example.com.noindex"), withIntermediateDirectories: true)
        for name in ["me@example.com.sqlite", "me@example.com.sqlite-wal", "wake.lock", "snippets.json", "snippets.noindex/snippets.json"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        MailRemoval.sweep(folder)
        #expect(try fm.contentsOfDirectory(atPath: folder.path).sorted() == ["snippets.json", "snippets.noindex"])
        #expect(fm.fileExists(atPath: folder.appendingPathComponent("snippets.noindex/snippets.json").path))
    }

    @Test func aFolderThatIsNotThereIsNoTrouble() {
        MailRemoval.sweep(FileManager.default.temporaryDirectory.appendingPathComponent("mail-removal-none-\(UUID().uuidString)"))
    }

    @Test func mailSettingsGoAndTheRestStay() throws {
        let name = "mail-removal-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        settings.set(["me@example.com"], forKey: "mail.accounts")
        settings.set("needs", forKey: "mail.notify.me@example.com")
        settings.set(true, forKey: "codes.mail")
        settings.set(["work@example.com"], forKey: "outlook.accounts")
        settings.set(["me@example.com"], forKey: MailRemoval.itemsKey)
        MailRemoval.forget(settings: settings)
        #expect(settings.object(forKey: "mail.accounts") == nil)
        #expect(settings.object(forKey: "mail.notify.me@example.com") == nil)
        #expect(settings.bool(forKey: "codes.mail"))
        #expect(settings.stringArray(forKey: "outlook.accounts") == ["work@example.com"])
        #expect(settings.stringArray(forKey: MailRemoval.itemsKey) == ["me@example.com"])
    }

    @Test func onlyATokenIsTakenBackAtGoogle() {
        #expect(MailRemoval.isToken("1//0abcDEF-refresh_token"))
        #expect(!MailRemoval.isToken(#"{"kind":"imap","password":"hunter2"}"#))
    }
}
