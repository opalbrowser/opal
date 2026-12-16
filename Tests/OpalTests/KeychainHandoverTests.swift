import Foundation
import Security
import Testing
@testable import Opal
@testable import OpalStore

/// The handover to Opal (KeychainHandover) and its table (KeychainNames).
/// Pure logic and an in-memory shelf only: never the login keychain, nor any
/// keychain at all. The Security calls themselves are proven on a scratch
/// keychain by the signed app (`--keychain`), not here.
struct KeychainHandoverTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: - the table

    /// Every source file that names a keychain item is in the table, or
    /// listed as keeping none of the app's own: a new item can't be added
    /// without the handover knowing it.
    @Test func everyFileThatKeepsAnItemIsInTheTable() throws {
        let words = ["kSecClassGenericPassword", "kSecClassInternetPassword", "kSecAttrService", "kSecAttrSecurityDomain"]
        var found: Set<String> = []
        let enumerator = try #require(FileManager.default.enumerator(at: Self.root.appendingPathComponent("Sources"),
                                                                     includingPropertiesForKeys: nil))
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let path = String(file.path.dropFirst(Self.root.path.count + 1))
            guard path != "Sources/Opal/KeychainNames.swift", path != "Sources/Opal/KeychainHandover.swift" else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if words.contains(where: text.contains) { found.insert(path) }
        }
        try #require(found.count > 10)
        let listed = Set(KeychainNames.all.flatMap(\.files)).union(KeychainNames.notOurs)
        #expect(found.subtracting(listed).sorted() == [], "keychain items the table doesn't know")
        #expect(listed.subtracting(found).sorted() == [], "table files that keep no item")
    }

    /// Each Opal name is the one the renamed app makes: the source text that
    /// made the Gem name, renamed as the rename renamed it, is where the
    /// table says, and the names made from Store.name and the bundle id are
    /// Opal's. With `namesMapOneToOne`, the app's own names are the table's
    /// Opal column.
    @Test func opalNamesAreTheAppsOwn() throws {
        for entry in KeychainNames.all {
            let text = try entry.files.map(Self.source).joined(separator: "\n")
            for evidence in entry.evidence {
                #expect(text.contains(Self.opalized(evidence)), "\(entry.id): \(Self.opalized(evidence))")
            }
        }
        #expect(Brand.dataName == "Opal")
        #expect(Brand.bundleID == "app.opal.browser")
        #expect(try Self.source("build.sh").contains(#"BUNDLE_ID="app.opal.browser""#))
    }

    private static func strings(_ name: KeychainNames.Name) -> [String] {
        [name.service, name.domain, name.label, name.account].compactMap { $0 }
    }

    /// What the rename makes of a Gem name: the same rules, in this order.
    private static func opalized(_ text: String) -> String {
        text.replacingOccurrences(of: "com.gembrowser.mac", with: "app.opal.browser")
            .replacingOccurrences(of: "dev.serafim.yab", with: "app.opal")
            .replacingOccurrences(of: #"?? "Fast")"#, with: #"?? "Opal")"#)
            .replacingOccurrences(of: "Gem Browser", with: "Opal")
            .replacingOccurrences(of: "Gem", with: "Opal")
    }

    @Test func namesMapOneToOne() {
        let all = KeychainNames.all
        #expect(Set(all.map(\.id)).count == all.count)
        func identity(_ entry: KeychainNames.Entry, _ name: KeychainNames.Name) -> String {
            [entry.internet ? "internet" : "generic", name.service ?? "", name.domain ?? "",
             entry.labelInQuery ? name.label ?? "" : "", name.account ?? ""].joined(separator: "|")
        }
        let gem = all.map { identity($0, $0.gem) }
        let opal = all.map { identity($0, $0.opal) }
        #expect(Set(gem).count == all.count)
        #expect(Set(opal).count == all.count)
        #expect(Set(gem).isDisjoint(with: opal))
        for entry in all {
            #expect(entry.internet ? entry.gem.domain != nil : entry.gem.service != nil, "\(entry.id)")
            #expect(entry.opal.service.map(Self.opalized) == entry.opal.service)
            #expect(entry.gem.service.map(Self.opalized) == entry.opal.service, "\(entry.id) service")
            #expect(entry.gem.domain.map(Self.opalized) == entry.opal.domain, "\(entry.id) domain")
            #expect(entry.gem.label.map(Self.opalized) == entry.opal.label, "\(entry.id) label")
            #expect(entry.gem.account.map(Self.opalized) == entry.opal.account, "\(entry.id) account")
            for text in Self.strings(entry.opal) {
                #expect(!text.contains("Gem") && !text.contains("gembrowser"), "\(entry.id): \(text)")
            }
            for text in Self.strings(entry.gem) { #expect(!text.contains("Opal"), "\(entry.id): \(text)") }
        }
        // Every name the survey found, by its Opal name.
        let services = Set(all.compactMap(\.opal.service))
        for name in ["Opal 2FA", "Opal Mail", "Opal Clipboard", "Opal Safe Storage", "app.opal.browser.agent-key",
                     "app.opal.browser.openrouter", "Opal · password manager unlock", "Opal · autofill · app.opal.browser",
                     "Opal · signatures · app.opal.browser", "Opal · context provenance · app.opal.browser",
                     "Opal · assistants", "Opal First Day", "Opal Invites", "Opal · sync", "Opal · web push",
                     "app.opal.browser.session-cookies.Opal"] {
            #expect(services.contains(name), "\(name)")
        }
        #expect(all.first { $0.internet }?.opal == KeychainNames.Name(domain: "Opal · app.opal.browser", label: "Opal"))
    }

    // MARK: - accounts

    private static func row(_ account: String, _ description: String? = nil) -> [String: Any] {
        var row: [String: Any] = [kSecAttrAccount as String: account]
        if let description { row[kSecAttrDescription as String] = description }
        return row
    }

    /// A signature's kind is its description, whatever its account says.
    @Test func signaturesAreClassifiedByDescription() {
        let names = KeychainHandover.signatureAccounts([
            Self.row("Gem Signature 1", "Signature"),
            Self.row("Gem Initials 1", "Initials"),
            Self.row("Gem Initials 2", "Signature"),
            Self.row("Gem Signature 3", "Initials"),
            Self.row("Gem Signature 4"),
        ])
        #expect(names == [
            "Gem Signature 1": "Opal Signature 1",
            "Gem Initials 1": "Opal Initials 1",
            "Gem Initials 2": "Opal Signature 2",
            "Gem Signature 3": "Opal Initials 3",
            "Gem Signature 4": "Opal Signature 4",
        ])
        // Two that would land on one name: the second takes the first free.
        let clash = KeychainHandover.signatureAccounts([Self.row("Gem Initials 1", "Initials"), Self.row("Gem Signature 1", "Initials")])
        #expect(Set(clash.values) == ["Opal Initials 1", "Opal Initials 2"])
        #expect(clash["Gem Initials 1"] == "Opal Initials 1")
    }

    private static func entry(_ id: String) throws -> KeychainNames.Entry {
        try #require(KeychainNames.all.first { $0.id == id })
    }

    /// The route the handover reads is the one the app's own calls write:
    /// the app's query, with its own attributes, keys the same setting.
    @Test func routesAreTheSavedItemsOwn() throws {
        let agent = try Self.entry("agentKeys")
        let appQuery: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.gembrowser.mac.agent-key",
                                       kSecAttrAccount as String: "claude", kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
        #expect(KeychainHandover.routeKey(agent, account: "claude") == Keychain.savedRouteKey(appQuery))
        let sync = try Self.entry("sync")
        let syncQuery: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Gem Browser · sync",
                                        kSecAttrAccount as String: "key", kSecUseDataProtectionKeychain as String: false,
                                        kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
        #expect(KeychainHandover.routeKey(sync, account: "key") == Keychain.savedRouteKey(syncQuery))
        #expect(KeychainHandover.routeKey(agent, account: "claude")?.hasPrefix("keychain.accounts.v1.") == true)

        // A rotated account is the original's, as SavedItems writes it.
        let rotated = "claude.yab." + UUID().uuidString
        #expect(Keychain.savedOriginal(of: rotated) == "claude")
        #expect(Keychain.savedOriginal(of: "claude") == nil)
        #expect(Keychain.savedOriginal(of: "claude.yab.not-a-uuid") == nil)
        #expect(Keychain.savedOriginal(of: "a.yab.b.yab." + UUID().uuidString) == "a.yab.b")
    }

    @Test func routedAccountsFollowTheirRedirects() throws {
        let agent = try Self.entry("agentKeys")
        let one = "claude.yab." + UUID().uuidString, two = "claude.yab." + UUID().uuidString
        let gone = "gone.yab." + UUID().uuidString, lost = "lost.yab." + UUID().uuidString
        let rows = ["claude", one, two, "acct-2", "gone", gone, "lost"].map { Self.row($0) }
        var routes: [String: String] = [:]
        routes[try #require(KeychainHandover.routeKey(agent, account: "claude"))] = two
        routes[try #require(KeychainHandover.routeKey(agent, account: "gone"))] = ""
        routes[try #require(KeychainHandover.routeKey(agent, account: "lost"))] = lost
        let plan = KeychainHandover.plan(agent, rows: rows, route: { routes[$0] })
        let copied = plan.copies.map { ($0.attributes[kSecAttrAccount as String] as? String ?? "", $0.from) }
        #expect(copied.map(\.0) == ["acct-2", "claude"])
        #expect(copied.map(\.1) == ["acct-2", two], "the routed account's secret, under the account the app asks for")
        #expect(plan.found == 7)
        #expect(plan.removed == 2)
        #expect(plan.superseded == 3, "claude, its first rotation, and lost's original")
        #expect(plan.missing == 1)
        #expect(plan.redirects.count == 2)
        for copy in plan.copies {
            #expect(copy.attributes[kSecAttrService as String] as? String == "app.opal.browser.agent-key")
            #expect(copy.identity[kSecAttrService as String] as? String == "app.opal.browser.agent-key")
        }
    }

    @Test func copiesTakeOpalNamesAndKeepTheRest() throws {
        let passwords = try Self.entry("passwords")
        let made = Date(timeIntervalSince1970: 1_600_000_000)
        let row: [String: Any] = [
            kSecAttrServer as String: "example.com", kSecAttrAccount as String: "me", kSecAttrProtocol as String: kSecAttrProtocolHTTPS,
            kSecAttrComment as String: "1700000000", kSecAttrDescription as String: UUID().uuidString,
            kSecAttrSecurityDomain as String: "Gem Browser · com.gembrowser.mac", kSecAttrLabel as String: "Gem Browser",
            kSecAttrCreationDate as String: made,
        ]
        let copy = try #require(KeychainHandover.plan(passwords, rows: [row], route: { _ in nil }).copies.first)
        #expect(copy.attributes[kSecAttrSecurityDomain as String] as? String == "Opal · app.opal.browser")
        #expect(copy.attributes[kSecAttrLabel as String] as? String == "Opal")
        for key in [kSecAttrServer, kSecAttrAccount, kSecAttrProtocol, kSecAttrComment, kSecAttrDescription] {
            #expect(copy.attributes[key as String] as? String == row[key as String] as? String)
        }
        #expect(copy.created == made)
        #expect(copy.identity[kSecAttrLabel as String] == nil, "a label is not part of an item's identity")

        let unlock = try Self.entry("managerUnlock")
        let unlockRow: [String: Any] = [kSecAttrAccount as String: "bitwarden", kSecAttrLabel as String: "Gem: Bitwarden unlock password"]
        let unlockCopy = try #require(KeychainHandover.plan(unlock, rows: [unlockRow], route: { _ in nil }).copies.first)
        #expect(unlockCopy.attributes[kSecAttrLabel as String] as? String == "Opal: Bitwarden unlock password")

        let storage = try Self.entry("safeStorage")
        let storageCopy = try #require(KeychainHandover.plan(storage, rows: [Self.row("Gem")], route: { _ in nil }).copies.first)
        #expect(storageCopy.attributes[kSecAttrAccount as String] as? String == "Opal")
        #expect(storageCopy.attributes[kSecAttrService as String] as? String == "Opal Safe Storage")

        // A label the keychain made from the service follows the service.
        let agent = try Self.entry("agentKeys")
        let agentRow: [String: Any] = [kSecAttrAccount as String: "claude", kSecAttrLabel as String: "com.gembrowser.mac.agent-key"]
        let agentCopy = try #require(KeychainHandover.plan(agent, rows: [agentRow], route: { _ in nil }).copies.first)
        #expect(agentCopy.attributes[kSecAttrLabel as String] as? String == "app.opal.browser.agent-key")
    }

    // MARK: - the run, on a shelf in memory

    /// The keychain as the handover sees it, in memory. It has no way to
    /// delete or change an item, so a run can't have done either.
    final class Shelf: HandoverShelf {
        struct Item {
            var attributes: [String: Any]
            var secret: Data
            var readable = true
        }
        var items: [Item] = []
        var secretReads = 0
        var adds: [[String: Any]] = []
        var dated = 0
        var listing = errSecSuccess

        private static let matched = [kSecClass, kSecAttrService, kSecAttrSecurityDomain, kSecAttrLabel, kSecAttrAccount,
                                      kSecAttrServer, kSecAttrProtocol, kSecAttrPort, kSecAttrPath].map { $0 as String }

        private static func text(_ value: Any) -> String { value as? String ?? "\(value)" }

        private func matches(_ item: Item, _ query: [String: Any]) -> Bool {
            Self.matched.allSatisfy { key in
                guard let wanted = query[key] else { return true }
                guard let have = item.attributes[key] else { return false }
                return Self.text(have) == Self.text(wanted)
            }
        }

        func rows(_ query: [String: Any]) -> (OSStatus, [[String: Any]]) {
            guard listing == errSecSuccess else { return (listing, []) }
            let found = items.indices.filter { matches(items[$0], query) }.map { index -> [String: Any] in
                var row = items[index].attributes
                row[kSecValuePersistentRef as String] = Data(String(index).utf8)
                return row
            }
            return (found.isEmpty ? errSecItemNotFound : errSecSuccess, found)
        }

        func secret(_ reference: Data, internet: Bool) -> (OSStatus, Data?) {
            secretReads += 1
            guard let index = Int(String(decoding: reference, as: UTF8.self)), items.indices.contains(index) else { return (errSecItemNotFound, nil) }
            return items[index].readable ? (errSecSuccess, items[index].secret) : (errSecAuthFailed, nil)
        }

        func existing(_ identity: [String: Any], data: Bool) -> (OSStatus, Data?) {
            guard let item = items.first(where: { matches($0, identity) }) else { return (errSecItemNotFound, nil) }
            guard data else { return (errSecSuccess, nil) }
            secretReads += 1
            return item.readable ? (errSecSuccess, item.secret) : (errSecAuthFailed, nil)
        }

        func add(_ item: [String: Any], label: String) -> OSStatus {
            adds.append(item)
            if existing(item, data: false).0 == errSecSuccess { return errSecDuplicateItem }
            var attributes = item
            let secret = attributes.removeValue(forKey: kSecValueData as String) as? Data ?? Data()
            items.append(Item(attributes: attributes, secret: secret))
            return errSecSuccess
        }

        func date(_ identity: [String: Any], _ created: Date) -> OSStatus {
            dated += 1
            return errSecSuccess
        }
    }

    private static let secrets = ["synthetic-password-1", "synthetic-2fa-2", "synthetic-key-3", "synthetic-clip-4", "synthetic-opal-5"]

    /// Gem's items: two logins, a 2FA key, an agent key behind a redirect,
    /// the clipboard's key, and Opal's 2FA key already there.
    private static func shelf() -> (Shelf, [String: String]) {
        let shelf = Shelf()
        func generic(_ service: String, _ account: String, _ secret: String, label: String? = nil, readable: Bool = true) {
            var attributes: [String: Any] = [kSecClass as String: kSecClassGenericPassword as String,
                                             kSecAttrService as String: service, kSecAttrAccount as String: account]
            if let label { attributes[kSecAttrLabel as String] = label }
            shelf.items.append(.init(attributes: attributes, secret: Data(secret.utf8), readable: readable))
        }
        for (host, secret) in [("example.com", secrets[0]), ("example.org", "unreadable-secret")] {
            shelf.items.append(.init(attributes: [
                kSecClass as String: kSecClassInternetPassword as String, kSecAttrServer as String: host,
                kSecAttrAccount as String: "me", kSecAttrProtocol as String: kSecAttrProtocolHTTPS as String,
                kSecAttrSecurityDomain as String: "Gem Browser · com.gembrowser.mac", kSecAttrLabel as String: "Gem Browser",
                kSecAttrCreationDate as String: Date(timeIntervalSince1970: 1_600_000_000),
            ], secret: Data(secret.utf8), readable: host == "example.com"))
        }
        generic("Gem 2FA", "example.com\u{1}me", secrets[1], label: "Gem 2FA")
        generic("Gem 2FA", "example.net\u{1}me", "differs-from-opal", label: "Gem 2FA")
        generic("Opal 2FA", "example.net\u{1}me", secrets[4], label: "Opal 2FA")
        let rotated = "claude.yab." + UUID().uuidString
        generic("com.gembrowser.mac.agent-key", "claude", "superseded-secret")
        generic("com.gembrowser.mac.agent-key", rotated, secrets[2])
        generic("Gem Clipboard", "history", secrets[3], label: "Gem Clipboard")
        let agent = KeychainNames.all.first { $0.id == "agentKeys" }!
        return (shelf, [KeychainHandover.routeKey(agent, account: "claude")!: rotated])
    }

    @Test func dryRunCountsByAttributesOnly() {
        let (shelf, routes) = Self.shelf()
        let before = shelf.items.count
        var tallies: [String: KeychainHandover.Tally] = [:]
        for entry in KeychainNames.all {
            tallies[entry.id] = KeychainHandover.handOver(entry, shelf: shelf, route: { routes[$0] }, dryRun: true).tally
        }
        #expect(shelf.secretReads == 0)
        #expect(shelf.adds.isEmpty)
        #expect(shelf.items.count == before)
        #expect(tallies["passwords"] == KeychainHandover.Tally(found: 2, copied: 2))
        #expect(tallies["twoFactor"] == KeychainHandover.Tally(found: 2, copied: 1, taken: 1))
        #expect(tallies["agentKeys"] == KeychainHandover.Tally(found: 2, copied: 1, superseded: 1))
        #expect(tallies["clipboard"] == KeychainHandover.Tally(found: 1, copied: 1))
        #expect(tallies["mail"] == KeychainHandover.Tally())
    }

    @Test func runCopiesEachOnceAndLeavesGemAsItWas() throws {
        let (shelf, routes) = Self.shelf()
        let gem = shelf.items.map { ($0.attributes, $0.secret) }
        var tallies: [String: KeychainHandover.Tally] = [:]
        for entry in KeychainNames.all {
            tallies[entry.id] = KeychainHandover.handOver(entry, shelf: shelf, route: { routes[$0] }, dryRun: false).tally
        }
        #expect(tallies["passwords"] == KeychainHandover.Tally(found: 2, copied: 1, unreadable: 1))
        #expect(tallies["twoFactor"] == KeychainHandover.Tally(found: 2, copied: 1, differs: 1))
        #expect(tallies["agentKeys"] == KeychainHandover.Tally(found: 2, copied: 1, superseded: 1))
        #expect(tallies["clipboard"] == KeychainHandover.Tally(found: 1, copied: 1))
        #expect(shelf.dated == 1, "the login keeps the day it was saved")
        // Gem's items are all still there, as they were.
        for (index, (attributes, secret)) in gem.enumerated() {
            #expect(NSDictionary(dictionary: shelf.items[index].attributes) == NSDictionary(dictionary: attributes))
            #expect(shelf.items[index].secret == secret)
        }
        let agentCopy = try #require(shelf.items.first { $0.attributes[kSecAttrService as String] as? String == "app.opal.browser.agent-key" })
        #expect(agentCopy.attributes[kSecAttrAccount as String] as? String == "claude")
        #expect(agentCopy.secret == Data(Self.secrets[2].utf8))
        let opalTwoFactor = shelf.items.filter { $0.attributes[kSecAttrService as String] as? String == "Opal 2FA" }
        #expect(opalTwoFactor.count == 2)
        #expect(opalTwoFactor.contains { $0.secret == Data(Self.secrets[4].utf8) }, "an Opal item already there is left as it was")

        // Again: everything copied is there with the same data.
        let added = shelf.adds.count
        var again: [String: KeychainHandover.Tally] = [:]
        for entry in KeychainNames.all {
            again[entry.id] = KeychainHandover.handOver(entry, shelf: shelf, route: { routes[$0] }, dryRun: false).tally
        }
        #expect(again["passwords"] == KeychainHandover.Tally(found: 2, same: 1, unreadable: 1))
        #expect(again["clipboard"] == KeychainHandover.Tally(found: 1, same: 1))
        #expect(shelf.items.count == gem.count + 4)
        #expect(shelf.adds.count > added)
    }

    @Test func printsCountsAndNeverASecret() throws {
        let (shelf, routes) = Self.shelf()
        var lines: [String] = []
        let target = "/System/Applications/Calculator.app"
        try #require(FileManager.default.fileExists(atPath: target))
        let status = KeychainHandover.run([KeychainHandover.flag, target, "--keychain", "/nonexistent/scratch.keychain-db"],
                                          say: { lines.append($0) }, route: { routes[$0] },
                                          open: { _ in (shelf, "scratch") })
        #expect(status == 1, "one login could not be read")
        let text = lines.joined(separator: "\n")
        for secret in Self.secrets + ["unreadable-secret", "differs-from-opal", "superseded-secret"] {
            #expect(!text.contains(secret))
        }
        for entry in KeychainNames.all { #expect(text.contains(entry.title + ":"), "\(entry.title)") }
        #expect(text.contains("Passwords: 2 found, 1 copied, 1 unreadable"))
        #expect(text.contains("followed"))
    }

    // MARK: - the command line

    @Test func optionsAreRead() {
        typealias Options = KeychainHandover.Options
        #expect(KeychainHandover.options(["--handover-to", "/Applications/Opal.app"]) == Options(target: "/Applications/Opal.app"))
        #expect(KeychainHandover.options(["--handover-to", "/A.app", "--dry-run"]) == Options(target: "/A.app", dryRun: true))
        #expect(KeychainHandover.options(["--dry-run", "--handover-to", "/A.app", "--keychain", "/k"])
                == Options(target: "/A.app", dryRun: true, keychain: "/k"))
        #expect(KeychainHandover.options(["--handover-to"]) == nil)
        #expect(KeychainHandover.options(["--handover-to", "--dry-run"]) == nil)
        #expect(KeychainHandover.options(["--handover-to", "/A.app", "--now"]) == nil)
        #expect(KeychainHandover.options(["--dry-run"]) == nil)
        #expect(KeychainHandover.options(["--handover-to", "/A.app", "--keychain"]) == nil)
    }

    /// A missing app, or a test run with no scratch keychain, stops before
    /// any keychain is opened.
    @Test func refusesBeforeTouchingAKeychain() {
        var opened = 0
        var lines: [String] = []
        let missing = KeychainHandover.run([KeychainHandover.flag, "/nonexistent-\(UUID().uuidString).app", "--dry-run"],
                                           say: { lines.append($0) }, route: { _ in nil },
                                           open: { _ in opened += 1; return nil })
        #expect(missing == 66)
        let usage = KeychainHandover.run([KeychainHandover.flag], say: { lines.append($0) }, route: { _ in nil },
                                         open: { _ in opened += 1; return nil })
        #expect(usage == 64)
        // This is a test run (YAB_PROBE): only a scratch keychain.
        #expect(Store.testing)
        let login = KeychainHandover.run([KeychainHandover.flag, "/System/Applications/Calculator.app", "--dry-run"],
                                         say: { lines.append($0) }, route: { _ in nil },
                                         open: { _ in opened += 1; return nil })
        #expect(login == 64)
        #expect(opened == 0)
    }

    /// The handover reads and adds; nothing in it removes or rewrites an item.
    @Test func handoverNeverDeletesOrUpdates() throws {
        let text = try Self.source("Sources/Opal/KeychainHandover.swift")
        for call in ["SecItemDelete(", "SecItemUpdate(", "Keychain.delete(", "Keychain.update(", "Keychain.removeSaved(",
                     "Keychain.save(", "SecKeychainItemDelete(", "SecKeychainItemSetAccess("] {
            #expect(!text.contains(call), "\(call)")
        }
    }
}
