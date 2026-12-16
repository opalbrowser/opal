import Foundation
import Testing
@testable import Opal
@testable import OpalStore

/// What Opal still reads under the names older builds gave it. The old names
/// here are built from the constants the app keeps them in.
@MainActor @Suite(.serialized)
struct FormerNamesTests {
    private static let former = ExtensionShims.formerPrefix
    private static let formerFolder = "Gem Browser" // brand: keep

    private func scratch(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-rename-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func renamedSettingsAreReadOnceIntoTheNewKeys() throws {
        let suite = "app.opal.browser.test.rename-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        let keys = Store.renamedKeys.sorted { $0.key < $1.key }
        #expect(keys.map(\.value) == ["mail.pdf.opal", "passwords.opal"])
        settings.set(false, forKey: keys[0].key)
        settings.set(false, forKey: keys[1].key)
        settings.set(true, forKey: keys[1].value)
        Store.carryRenamedKeys(in: settings)
        #expect(settings.object(forKey: "mail.pdf.opal") as? Bool == false)
        // One already set under the new key is the newer word.
        #expect(settings.object(forKey: "passwords.opal") as? Bool == true)
        #expect(settings.object(forKey: keys[0].key) == nil && settings.object(forKey: keys[1].key) == nil)
        Store.carryRenamedKeys(in: settings)
        #expect(settings.object(forKey: "mail.pdf.opal") as? Bool == false)
    }

    @Test func aPasswordManagerModeSavedAsTheOldNameIsOpals() throws {
        let saved = Data(#"{"provider":"bitwarden","since":0,"mode":"\#(PasswordManagers.Mode.former)"}"#.utf8)
        let connection = try JSONDecoder().decode(PasswordManagers.Connection.self, from: saved)
        #expect(connection.mode == .opal)
        #expect(try JSONDecoder().decode(PasswordManagers.Mode.self, from: Data(#""you""#.utf8)) == .you)
        #expect(throws: Error.self) { try JSONDecoder().decode(PasswordManagers.Mode.self, from: Data(#""nobody""#.utf8)) }
        #expect(String(data: try JSONEncoder().encode(PasswordManagers.Mode.opal), encoding: .utf8) == #""opal""#)
    }

    @Test func oldAddressesOpenAsOpals() throws {
        let mail = try #require(URL(string: Self.former + "://mail#thread=a"))
        #expect(DiaryPage.current(mail).absoluteString == "opal://mail#thread=a")
        #expect(DiaryPage.current(URL(string: "https://example.com/")!).absoluteString == "https://example.com/")
        #expect(DiaryPage.current(Self.former + "://task/1") == "opal://task/1")
        #expect(ChromePages.place(of: URL(string: "opal://settings/passwords")!) == .settings(.passwords))
        #expect(ChromePages.place(of: URL(string: Self.former + "://settings")!) == .settings(.general))
        #expect(ChromePages.place(of: URL(string: "opal://mail")!) == nil)
        #expect(ChromePages.typed("opal://settings/privacy") == .settings(.privacy))
        #expect(ChromePages.typed(Self.former + "://settings") == .settings(.general))
        let saved = Data(#"{"tabs":[{"url":"\#(Self.former)://mail","title":"Mail","kept":true,"home":"\#(Self.former)://mail"},{"url":"https://example.com/","title":"Example"}],"active":0}"#.utf8)
        let shape = try #require(Session.decode(saved))
        #expect(shape.tabs.map(\.url) == ["opal://mail", "https://example.com/"])
        #expect(shape.tabs.first?.home == "opal://mail")
    }

    @Test func formerScriptMappingIsCompleteAndOrdered() {
        let p = Self.former
        let expected = [
            "\(p)-shim.js=>opal-shim.js", "\(p)-content.js=>opal-content.js",
            "\(p)-passkeys.js=>opal-passkeys.js", "\(p)-idle.js=>opal-idle.js",
            "\(p)-audio.js=>opal-audio.js", "\(p)-late-=>opal-late-",
            "\(p)-userscript-=>opal-userscript-", ".\(p)-action=>.opal-action",
            ".\(p)-popup=>.opal-popup", "/_\(p)/=>/_opal/",
        ]
        #expect(ExtensionShims.formerScripts.map { "\($0.0)=>\($0.1)" } == expected)
    }

    /// An extension an older build prepared, with its files under the
    /// former names, is prepared as Opal's: nothing of those names is left, and its
    /// worker carries one shim, Opal's.
    @Test func anExtensionPreparedUnderTheFormerNamesBecomesOpals() throws {
        let files = FileManager.default
        let folder = try scratch("extension")
        defer { try? files.removeItem(at: folder) }
        try #"{"manifest_version":3,"name":"Rename","version":"1.0","permissions":["storage"],"background":{"service_worker":"worker.js"},"action":{"default_popup":"popup.html"},"content_scripts":[{"matches":["https://example.com/*"],"js":["content.js"]}]}"#
            .write(to: folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "self.ready = 1;".write(to: folder.appendingPathComponent("worker.js"), atomically: true, encoding: .utf8)
        try "document.body.dataset.x = 1;".write(to: folder.appendingPathComponent("content.js"), atomically: true, encoding: .utf8)
        try "<!doctype html><html><head><title>P</title></head><body></body></html>".write(to: folder.appendingPathComponent("popup.html"), atomically: true, encoding: .utf8)
        try ExtensionShims.prepare(folder, fresh: true)
        try files.createDirectory(at: folder.appendingPathComponent("_opal"), withIntermediateDirectories: true)
        try "[]".write(to: folder.appendingPathComponent("_opal/userscripts.json"), atomically: true, encoding: .utf8)

        // As an older build left it: every name Opal writes, under the former prefix.
        func former(_ text: String) -> String {
            text.replacingOccurrences(of: ExtensionShims.marker, with: ExtensionShims.formerMarker)
                .replacingOccurrences(of: ExtensionShims.ender, with: ExtensionShims.formerEnder)
                .replacingOccurrences(of: "opal-", with: Self.former + "-")
                .replacingOccurrences(of: "_opal/", with: "_" + Self.former + "/")
        }
        let all = (files.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).sorted { $0.count > $1.count }
        for path in all {
            let url = folder.appendingPathComponent(path)
            if ["json", "html", "js"].contains(url.pathExtension) || url.lastPathComponent.hasPrefix(".opal-late"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                try former(text).write(to: url, atomically: true, encoding: .utf8)
            }
            let name = url.lastPathComponent
            let old = name == "_opal" ? "_" + Self.former
                : name.hasPrefix("opal-") || name.hasPrefix(".opal-") || name.contains(".opal-") ? name.replacingOccurrences(of: "opal-", with: Self.former + "-") : name
            if old != name { try files.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(old)) }
        }
        #expect(ExtensionShims.formerlyPrepared(folder))
        let worker = try String(contentsOf: folder.appendingPathComponent("worker.js"), encoding: .utf8)
        #expect(worker.hasPrefix(ExtensionShims.formerMarker))

        try ExtensionShims.prepare(folder)

        #expect(!ExtensionShims.formerlyPrepared(folder))
        for path in files.enumerator(atPath: folder.path)?.allObjects as? [String] ?? [] {
            #expect(!path.contains(Self.former + "-") && !path.contains("_" + Self.former), "\(path)")
            let url = folder.appendingPathComponent(path)
            if let text = try? String(contentsOf: url, encoding: .utf8), ["json", "html", "js"].contains(url.pathExtension) {
                #expect(!text.contains(Self.former + "-shim") && !text.contains(ExtensionShims.formerMarker), "\(path)")
            }
        }
        let now = try String(contentsOf: folder.appendingPathComponent("worker.js"), encoding: .utf8)
        #expect(now.hasPrefix(ExtensionShims.marker))
        #expect(now.components(separatedBy: ExtensionShims.marker).count == 2)
        #expect(now.hasSuffix("self.ready = 1;"))
        #expect(files.fileExists(atPath: folder.appendingPathComponent("_opal/userscripts.json").path))
        #expect(files.fileExists(atPath: folder.appendingPathComponent(ExtensionShims.file).path))
        #expect(files.fileExists(atPath: folder.appendingPathComponent(".opal-added").path))
    }

    @Test func extensionsDoNotSeeTheOldWorkerLifeEither() {
        #expect(ExtensionShims.script.contains(#"new Set(["__opalWorkerLife", "__\#(Self.former)WorkerLife"])"#))
    }

    @Test func aBoostWrittenForTheFormerNameStillReads() throws {
        var files = BoostTests.pageFiles()
        files["manifest.json"] = BoostScript.json([
            "manifest_version": 3, "name": "Sponsor skip", "version": "1",
            "content_scripts": [["matches": ["https://example.com/*"], "js": ["page.js"]]],
            BoostPackage.formerKey: ["permissions": [BoostPackage.formerKey + ":ask"]],
        ])
        let package = try BoostPackage.read(id: "skip", files: files, sites: ["example.com"])
        #expect(package.plugin.permissions == ["opal:ask"])
        files["manifest.json"] = BoostScript.json([
            "manifest_version": 3, "name": "Sponsor skip", "version": "1",
            "content_scripts": [["matches": ["https://example.com/*"], "js": ["page.js"]]],
            BoostPackage.formerKey: ["permissions": ["opal:ask"]], "opal": ["permissions": ["opal:ask"]],
        ])
        #expect(throws: Error.self) { try BoostPackage.read(id: "skip", files: files, sites: ["example.com"]) }
        #expect(BoostAPI.script.contains("window.chrome.\(BoostPackage.formerKey) = window.chrome.opal;"))
    }

    @Test func theFormerAgentFilesAreKnownAsOursAndRetired() {
        let formerCommand = "#!/bin/sh\n" + AgentSetup.formerMarks[0] + "; remove it there.\nOPAL_CLI=1 exec \"/Applications/\(Self.formerFolder).app/Contents/MacOS/\(Self.former)\" \"$@\"\n"
        #expect(AgentSetup.formerMarks.contains(where: formerCommand.contains))
        #expect(AgentSetup.ours(formerCommand))
        #expect(AgentSetup.ours("\"/Applications/Opal.app/Contents/MacOS/opal\""))
        #expect(!AgentSetup.ours("\"/Applications/Other.app/Contents/MacOS/other\""))
        #expect(AgentSetup.retired.commands == AgentSetup.formerNames)
        #expect(AgentSetup.retired.servers == AgentSetup.formerNames)
        #expect(!AgentSetup.formerNames.contains(AgentSetup.command))
        #expect(!AgentSetup.formerNames.contains(Self.former))
    }

    @Test func nativeHostsAdoptedBeforeAreStillKnown() throws {
        let target = try scratch("hosts")
        defer { try? FileManager.default.removeItem(at: target) }
        try JSONEncoder().encode(["com.example.host"]).write(to: target.appendingPathComponent(ChromiumNativeHosts.formerAdoptedList))
        let launchers = target.appendingPathComponent(ChromiumNativeHosts.formerLaunchers, isDirectory: true)
        try FileManager.default.createDirectory(at: launchers, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: launchers.appendingPathComponent("com.example.host-1"))
        ChromiumNativeHosts.carryFormer(target)
        let ledger = try JSONDecoder().decode([String].self, from: Data(contentsOf: target.appendingPathComponent(ChromiumNativeHosts.adoptedList)))
        #expect(ledger == ["com.example.host"])
        #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent(ChromiumNativeMessaging.launchers + "/com.example.host-1").path))
        // Opal's own list, once there, is never overwritten by the old one.
        try JSONEncoder().encode(["com.example.other"]).write(to: target.appendingPathComponent(ChromiumNativeHosts.formerAdoptedList))
        ChromiumNativeHosts.carryFormer(target)
        #expect(try JSONDecoder().decode([String].self, from: Data(contentsOf: target.appendingPathComponent(ChromiumNativeHosts.adoptedList))) == ["com.example.host"])
    }

    @Test func extensionGrantsSavedUnderTheFormerPrefixReadAsOpals() {
        #expect(ChromiumExtensionGrants.normalized([Self.former + ":history", "opal:bookmarks", "storage"])
                == ["permission:history", "permission:bookmarks", "permission:storage"])
    }

    /// The Arc archive's ids keep the seed of the first import, so a second
    /// import finds the tabs the first one brought.
    @Test func arcArchiveIdsKeepTheirFirstSeed() {
        #expect(ArcArchive.entrySeed.hasSuffix(".arc.archive:"))
        #expect(!ArcArchive.entrySeed.hasPrefix("opal"))
        #expect(ArcArchive.entryID("tab-1") == ArcArchive.entryID("tab-1"))
        #expect(ArcArchive.entryID("tab-1") != ArcArchive.entryID("tab-2"))
    }
}
