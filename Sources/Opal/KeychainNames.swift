import Foundation
import Security

// Every keychain item the app keeps, under the name Gem Browser gives it
// today and the name Opal will give it: one table, so the handover and the
// rename agree.
//
// Data, not the app's own reads. Today the app reads and writes the Gem
// names where it always has (the files each entry lists), and nothing here
// changes that. KeychainHandover copies each item under its Opal name, with
// access for Opal; the later rename to Opal points the app's reads at the
// Opal names in this table, and the copies are what it finds there.
//
// The browser's own names only: a test world keeps items of its own
// (Store.name and "(world)" suffixes) and has nothing to hand over.
// The Gem side keeps its brand through the rename: `// brand: keep`.
enum KeychainNames {
    /// One item's name: what the app's queries match on and what it writes.
    struct Name: Equatable, Sendable {
        /// A generic password's service.
        var service: String? = nil
        /// An internet password's security domain.
        var domain: String? = nil
        /// The label the app writes, or its start where `labelPrefix`.
        var label: String? = nil
        /// The account, where the app keeps one only.
        var account: String? = nil
    }

    /// How an item's account changes, when it does.
    enum Accounts: Equatable, Sendable {
        /// Copied as it is.
        case same
        /// "Gem Signature N" and "Gem Initials N", which one by the item's
        /// description (PDFSignature), never by the account's words.
        case signatures
    }

    struct Entry: Sendable {
        /// Its handle, for tests and the handover's lines.
        let id: String
        /// What the handover prints it as.
        let title: String
        /// An internet password (the passwords themselves); otherwise generic.
        var internet = false
        let gem: Name
        let opal: Name
        /// The app's own queries match the label as well (Vault, Wallet,
        /// PDFSignature): an item with another label is not this one.
        var labelInQuery = false
        /// The label is `label` and then something of the item's own.
        var labelPrefix = false
        /// Read and written through Keychain.SavedItems: the account may
        /// have moved to `<account>.yab.<UUID>`, named in settings.
        var routed = false
        var accounts: Accounts = .same
        /// Attributes copied as they are, besides the name above.
        let kept: [String]
        /// Where the app names it.
        let files: [String]
        /// The source text there that makes today's name, so a test
        /// notices when the app's name and this table part.
        let evidence: [String]
    }

    private static let generic = [kSecAttrAccount as String]
    private static let internetKept = [kSecAttrServer, kSecAttrAccount, kSecAttrProtocol, kSecAttrPort, kSecAttrPath,
                                       kSecAttrAuthenticationType, kSecAttrComment, kSecAttrDescription].map { $0 as String }

    static let all: [Entry] = [
        Entry(id: "passwords", title: "Passwords", internet: true,
              gem: Name(domain: "Gem Browser · com.gembrowser.mac", label: "Gem Browser"), // brand: keep
              opal: Name(domain: "Opal · app.opal.browser", label: "Opal"),
              labelInQuery: true, kept: internetKept,
              files: ["Sources/Opal/Vault.swift"],
              evidence: ["private static let label = Store.name",
                         #"Bundle.main.bundleIdentifier.map { "\(label) · \($0)" } ?? label"#]),
        Entry(id: "cards", title: "Cards and addresses",
              gem: Name(service: "Gem Browser · autofill · com.gembrowser.mac", label: "Gem Browser"), // brand: keep
              opal: Name(service: "Opal · autofill · app.opal.browser", label: "Opal"),
              labelInQuery: true,
              kept: [kSecAttrAccount, kSecAttrDescription, kSecAttrGeneric].map { $0 as String },
              files: ["Sources/Opal/Wallet.swift"],
              evidence: ["private static let label = Store.name",
                         #"Bundle.main.bundleIdentifier.map { "\(label) · autofill · \($0)" }"#]),
        Entry(id: "twoFactor", title: "Two-factor keys",
              gem: Name(service: "Gem 2FA", label: "Gem 2FA"), // brand: keep
              opal: Name(service: "Opal 2FA", label: "Opal 2FA"),
              kept: generic,
              files: ["Sources/Opal/OneTime.swift"],
              evidence: [#"Store.world.map { "Gem 2FA (\($0))" } ?? "Gem 2FA""#]), // brand: keep
        Entry(id: "mail", title: "Mail sign-ins",
              gem: Name(service: "Gem Mail", label: "Gem Mail"), // brand: keep
              opal: Name(service: "Opal Mail", label: "Opal Mail"),
              kept: generic,
              files: ["Sources/MailCore/MailAccount.swift"],
              evidence: [#"Store.world.map { "Gem Mail (\($0))" } ?? "Gem Mail""#]), // brand: keep
        Entry(id: "clipboard", title: "Clipboard history key",
              gem: Name(service: "Gem Clipboard", label: "Gem Clipboard", account: "history"), // brand: keep
              opal: Name(service: "Opal Clipboard", label: "Opal Clipboard", account: "history"),
              kept: [],
              files: ["Sources/Opal/Clipboard.swift"],
              evidence: [#"Store.world.map { "Gem Clipboard (\($0))" } ?? "Gem Clipboard""#, // brand: keep
                         #"kSecAttrAccount as String: "history""#]),
        Entry(id: "agentKeys", title: "Agent API keys",
              gem: Name(service: "com.gembrowser.mac.agent-key"), // brand: keep
              opal: Name(service: "app.opal.browser.agent-key"),
              routed: true, kept: generic,
              files: ["Sources/Opal/AgentAPIKey.swift"],
              evidence: [#"private static let service = "com.gembrowser.mac.agent-key""#]), // brand: keep
        Entry(id: "openRouter", title: "OpenRouter keys",
              gem: Name(service: "com.gembrowser.mac.openrouter"), // brand: keep
              opal: Name(service: "app.opal.browser.openrouter"),
              routed: true, kept: generic,
              files: ["Sources/Opal/FieldRequestModel.swift"],
              evidence: [#"private static let service = "com.gembrowser.mac.openrouter""#]), // brand: keep
        Entry(id: "safeStorage", title: "Chromium Safe Storage",
              gem: Name(service: "Gem Safe Storage", account: "Gem"), // brand: keep
              opal: Name(service: "Opal Safe Storage", account: "Opal"),
              kept: [],
              files: ["Sources/Opal/ChromiumSafeStorage.swift"],
              evidence: [#"static let service = "Gem Safe Storage""#, #"static let account = "Gem""#]), // brand: keep
        Entry(id: "managerUnlock", title: "Password manager unlock",
              gem: Name(service: "Gem · password manager unlock", label: "Gem: "), // brand: keep
              opal: Name(service: "Opal · password manager unlock", label: "Opal: "),
              labelPrefix: true, kept: generic,
              files: ["Sources/Opal/ManagerUnlock.swift"],
              evidence: [#""Gem · password manager unlock" + (Store.testing"#, // brand: keep
                         #""Gem: \(PasswordManagers.name(id)) unlock password""#]), // brand: keep
        Entry(id: "sessionCookies", title: "Session sign-ins",
              gem: Name(service: "com.gembrowser.mac.session-cookies.Gem Browser", // brand: keep
                        label: "Gem session sign-ins", account: "session"), // brand: keep
              opal: Name(service: "app.opal.browser.session-cookies.Opal", label: "Opal session sign-ins", account: "session"),
              kept: [],
              files: ["Sources/Opal/KeptCookies.swift"],
              evidence: [#"(Bundle.main.bundleIdentifier ?? "dev.serafim.yab") + ".session-cookies." + Store.name"#,
                         #""Gem session sign-ins""#]), // brand: keep
        Entry(id: "signatures", title: "PDF signatures",
              gem: Name(service: "Gem Browser · signatures · com.gembrowser.mac", label: "Gem Browser"), // brand: keep
              opal: Name(service: "Opal · signatures · app.opal.browser", label: "Opal"),
              labelInQuery: true, accounts: .signatures,
              kept: [kSecAttrDescription as String],
              files: ["Sources/Opal/PDFSignature.swift"],
              evidence: ["private let label = Store.name",
                         #"Bundle.main.bundleIdentifier.map { "\(label) · signatures · \($0)" }"#,
                         #"initials ? "Gem Initials" : "Gem Signature""#, // brand: keep
                         #"item[kSecAttrDescription as String] = initials ? "Initials" : "Signature""#]),
        Entry(id: "privacyJournal", title: "Privacy journal",
              gem: Name(service: "Gem Browser · context provenance · com.gembrowser.mac", account: "journal-v1"), // brand: keep
              opal: Name(service: "Opal · context provenance · app.opal.browser", account: "journal-v1"),
              routed: true, kept: [],
              files: ["Sources/Opal/ContextPrivacy.swift"],
              evidence: [#"Store.name + " · context provenance · " + (Bundle.main.bundleIdentifier ?? "Fast")"#,
                         #"kSecAttrAccount as String: "journal-v1""#]),
        Entry(id: "assistants", title: "Assistants",
              gem: Name(service: "Gem Browser · assistants", label: "Gem Browser Assistants"), // brand: keep
              opal: Name(service: "Opal · assistants", label: "Opal Assistants"),
              routed: true, kept: generic,
              files: ["Sources/Opal/AssistantHost.swift"],
              evidence: [#""\(Store.name) · assistants""#, #""\(Store.name) Assistants""#]),
        Entry(id: "firstDay", title: "First day",
              gem: Name(service: "Gem Browser First Day", account: "since"), // brand: keep
              opal: Name(service: "Opal First Day", account: "since"),
              kept: [],
              files: ["Sources/Opal/Stamp.swift"],
              evidence: [#""\(Store.name) First Day""#, #"kSecAttrAccount as String: "since""#]),
        Entry(id: "invites", title: "Invites",
              gem: Name(service: "Gem Browser Invites", account: "installation"), // brand: keep
              opal: Name(service: "Opal Invites", account: "installation"),
              routed: true, kept: [],
              files: ["Sources/Opal/Invites.swift"],
              evidence: [#""\(Store.name) Invites""#, #"kSecAttrAccount as String: "installation""#]),
        // This Mac's copies only: the one in iCloud Keychain is another
        // keychain's, and sync is off in Gem Browser.
        Entry(id: "sync", title: "Sync",
              gem: Name(service: "Gem Browser · sync", label: "Gem Browser Sync"), // brand: keep
              opal: Name(service: "Opal · sync", label: "Opal Sync"),
              routed: true, kept: generic,
              files: ["Sources/Opal/SyncKey.swift"],
              evidence: [#""\(Store.name) · sync""#, #""\(Store.name) Sync""#]),
        Entry(id: "webPush", title: "Web push",
              gem: Name(service: "Gem Browser · web push", label: "Gem Browser Web Push", account: "state"), // brand: keep
              opal: Name(service: "Opal · web push", label: "Opal Web Push", account: "state"),
              routed: true, kept: [],
              files: ["Sources/Opal/WebPush.swift"],
              evidence: [#""\(Store.name) · web push""#, #""\(Store.name) Web Push""#,
                         #"private nonisolated static let account = "state""#]),
    ]

    /// Files that name keychain items without keeping one of the app's own:
    /// other apps' items (another browser's Safe Storage in Import, Claude
    /// Code's sign-in in PlanAccounts) and the routing the entries marked
    /// `routed` go through, and Erase Everything, which removes what this
    /// table names and keeps nothing.
    static let notOurs = [
        "Sources/Opal/EraseEverything.swift",
        "Sources/Opal/Import.swift",
        "Sources/Opal/PlanAccounts.swift",
        "Sources/OpalStore/SavedKeychain.swift",
    ]

    /// A PDF signature's account, `<stem> N`, under Opal (PDFSignature.keep).
    static let opalSignature = "Opal Signature"
    static let opalInitials = "Opal Initials"
}
