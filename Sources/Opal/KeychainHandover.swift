import Foundation
import Security
import LocalAuthentication
import OpalStore

// `yab --handover-to <path of Opal.app> [--dry-run]`: Gem Browser's keychain
// items copied under Opal's names (KeychainNames), with access for Opal.
//
// Every item trusts only the code that wrote it, Gem Browser's signature
// (identifier com.gembrowser.mac and its team), and the app reads with the
// system's window off: Opal, under another bundle id, would find nothing it
// may read. A process signed as Gem reads them unasked, so this one does,
// once, before Opal's first launch: each item read and added again under
// its Opal name, in the same keychain, with an access list trusting this
// app and the Opal named. A rebuilt Opal reads them too: the list holds
// each app's designated requirement, not its file.
//
// Gem's items are never changed or removed; they stay until the person
// says Opal works. An Opal item already there is left as it is, counted as
// the same or as differing. The lines printed are counts and names, never
// a secret. `--dry-run` lists attributes only: no secret is read, nothing
// is added. `--keychain PATH` works on that keychain file instead of the
// login keychain, for a check on a scratch one; a test run (YAB_PROBE)
// takes nothing else.
//
// Settings that point at items (the `keychain.accounts.v1.*` routes, the
// OpenRouter key list) are left to the migration: a routed item is copied
// under the account the app asks for, so Opal needs no route to find it.
enum KeychainHandover {
    static let flag = "--handover-to"

    struct Options: Equatable {
        var target: String
        var dryRun = false
        var keychain: String? = nil
    }

    /// The words after the binary, `--handover-to PATH [--dry-run] [--keychain PATH]`.
    static func options(_ words: [String]) -> Options? {
        var target: String?
        var dryRun = false
        var keychain: String?
        var rest = words[...]
        while let word = rest.popFirst() {
            switch word {
            case flag:
                guard target == nil, let path = rest.popFirst(), !path.hasPrefix("-") else { return nil }
                target = path
            case "--dry-run":
                dryRun = true
            case "--keychain":
                guard keychain == nil, let path = rest.popFirst(), !path.hasPrefix("-") else { return nil }
                keychain = path
            default:
                return nil
            }
        }
        return target.map { Options(target: $0, dryRun: dryRun, keychain: keychain) }
    }

    // MARK: - what each item becomes

    /// One Gem item, to be added under its Opal name.
    struct Copy {
        /// The Gem item's persistent reference: where its secret is read.
        let ref: Data?
        /// The Gem item's account, for a routed one the account it moved to.
        let from: String?
        /// The Opal item, all but its secret.
        let attributes: [String: Any]
        /// What makes the Opal item that item: an add that finds one is a duplicate.
        let identity: [String: Any]
        /// When the Gem item was made, kept on the copy.
        let created: Date?
        /// What the access list is described as.
        let label: String
    }

    struct Plan {
        var found = 0
        var copies: [Copy] = []
        /// Routed items the app removed: an empty route, the original kept
        /// only because the app couldn't delete it.
        var removed = 0
        /// Routed items a newer account replaced.
        var superseded = 0
        /// Routes to an account that is not there.
        var missing = 0
        /// The routes followed, `account → rotated account`.
        var redirects: [String] = []
    }

    /// What the app's own queries match: an item without these is not this kind.
    static func query(_ entry: KeychainNames.Entry) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: entry.internet ? kSecClassInternetPassword : kSecClassGenericPassword]
        if let service = entry.gem.service { query[kSecAttrService as String] = service }
        if let domain = entry.gem.domain { query[kSecAttrSecurityDomain as String] = domain }
        if entry.labelInQuery, let label = entry.gem.label { query[kSecAttrLabel as String] = label }
        // A routed account may have moved to another: all of the service's.
        if let account = entry.gem.account, !entry.routed { query[kSecAttrAccount as String] = account }
        return query
    }

    /// The setting SavedItems keeps a routed account's move in, as the app's
    /// own read and write of it (login keychain, no access group) key it.
    static func routeKey(_ entry: KeychainNames.Entry, account: String) -> String? {
        guard entry.routed, let service = entry.gem.service else { return nil }
        return Keychain.savedRouteKey([kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: service, kSecAttrAccount as String: account])
    }

    /// Which Gem items to copy and as what. `route` reads a setting.
    static func plan(_ entry: KeychainNames.Entry, rows: [[String: Any]], route: (String) -> String?) -> Plan {
        var plan = Plan(found: rows.count)
        func account(_ row: [String: Any]) -> String? { row[kSecAttrAccount as String] as? String }
        guard entry.routed else {
            let renamed = entry.accounts == .signatures ? signatureAccounts(rows) : [:]
            plan.copies = rows.map { row in
                let named = entry.opal.account ?? account(row).flatMap { renamed[$0] }
                return copy(entry, row, account: named)
            }
            return plan
        }
        // SavedItems moves an account it may no longer write to
        // `<account>.yab.<UUID>` and names the move in settings; an empty
        // route is an item removed. The account it names is the one the app
        // reads, whatever else is there, and the copy goes under the account
        // the app asks for.
        var byAccount: [String: [String: Any]] = [:]
        for row in rows { if let name = account(row) { byAccount[name] = row } }
        let originals = Set(byAccount.keys.map { Keychain.savedOriginal(of: $0) ?? $0 })
            .filter { entry.gem.account == nil || $0 == entry.gem.account }
        var removed: Set<String> = []
        for name in originals.sorted() {
            let moved = routeKey(entry, account: name).flatMap(route)
            if moved == "" { removed.insert(name); continue }
            if let moved { plan.redirects.append("\(name) → \(moved)") }
            guard let row = byAccount[moved ?? name] else { plan.missing += 1; continue }
            plan.copies.append(copy(entry, row, account: name == entry.gem.account ? entry.opal.account ?? name : name))
        }
        plan.removed = byAccount.keys.filter { removed.contains(Keychain.savedOriginal(of: $0) ?? $0) }.count
        plan.superseded = rows.count - plan.copies.count - plan.removed
        return plan
    }

    private static let identityKeys = [kSecAttrSecurityDomain, kSecAttrServer, kSecAttrAccount, kSecAttrProtocol,
                                       kSecAttrAuthenticationType, kSecAttrPort, kSecAttrPath].map { $0 as String }

    /// The Opal item for one Gem row: its Opal name, its account (`account`
    /// where it changes) and the attributes kept as they are.
    static func copy(_ entry: KeychainNames.Entry, _ row: [String: Any], account: String?) -> Copy {
        let kind: CFString = entry.internet ? kSecClassInternetPassword : kSecClassGenericPassword
        var item: [String: Any] = [kSecClass as String: kind]
        for key in entry.kept { if let value = row[key] { item[key] = value } }
        if let service = entry.opal.service { item[kSecAttrService as String] = service }
        if let domain = entry.opal.domain { item[kSecAttrSecurityDomain as String] = domain }
        if let account { item[kSecAttrAccount as String] = account }
        let label = label(entry, row[kSecAttrLabel as String] as? String)
        if let label { item[kSecAttrLabel as String] = label }
        var identity: [String: Any] = [kSecClass as String: kind]
        if entry.internet {
            for key in identityKeys { if let value = item[key] { identity[key] = value } }
        } else {
            identity[kSecAttrService as String] = item[kSecAttrService as String]
            identity[kSecAttrAccount as String] = item[kSecAttrAccount as String]
        }
        return Copy(ref: row[kSecValuePersistentRef as String] as? Data, from: row[kSecAttrAccount as String] as? String,
                    attributes: item, identity: identity, created: row[kSecAttrCreationDate as String] as? Date,
                    label: label ?? entry.opal.service ?? entry.opal.domain ?? "Opal")
    }

    /// A Gem label as Opal writes it: the app's own label, or one the
    /// keychain made from the service, renamed; any other kept.
    static func label(_ entry: KeychainNames.Entry, _ old: String?) -> String? {
        if entry.labelInQuery { return entry.opal.label }
        guard let old else { return nil }
        if let gem = entry.gem.label, let opal = entry.opal.label {
            if entry.labelPrefix, old.hasPrefix(gem) { return opal + old.dropFirst(gem.count) }
            if old == gem { return opal }
        }
        if let gem = entry.gem.service, old == gem { return entry.opal.service }
        return old
    }

    /// PDF signatures' accounts under Opal, `Opal Signature N` or `Opal
    /// Initials N`: which one by the item's description, as PDFSignature
    /// writes it, never by the old account's words. Each keeps its number
    /// unless another of its kind took it first.
    static func signatureAccounts(_ rows: [[String: Any]]) -> [String: String] {
        let ones = rows.compactMap { row -> (old: String, initials: Bool, number: Int)? in
            guard let old = row[kSecAttrAccount as String] as? String else { return nil }
            let number = old.split(separator: " ").last.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil } ?? Int.max
            return (old, row[kSecAttrDescription as String] as? String == "Initials", number)
        }
        var taken: Set<String> = []
        var names: [String: String] = [:]
        for one in ones.sorted(by: { ($0.number, $0.old) < ($1.number, $1.old) }) {
            let stem = one.initials ? KeychainNames.opalInitials : KeychainNames.opalSignature
            var name = one.number == .max ? nil : "\(stem) \(one.number)"
            if name == nil || taken.contains(name!) {
                var n = 1
                while taken.contains("\(stem) \(n)") { n += 1 }
                name = "\(stem) \(n)"
            }
            taken.insert(name!)
            names[one.old] = name
        }
        return names
    }

    // MARK: - doing it

    struct Tally: Equatable {
        var found = 0
        /// Added; in a dry run, to be added.
        var copied = 0
        /// A dry run's: an Opal item of that name is there already.
        var taken = 0
        /// There already, with the same secret.
        var same = 0
        /// There already, with another secret or one this app can't read: left as it was.
        var differs = 0
        /// The Gem item's secret could not be read without asking.
        var unreadable = 0
        /// The add failed, with these statuses.
        var failed = 0
        var removed = 0
        var superseded = 0
        var missing = 0
        var statuses: [OSStatus] = []
        /// Listing the kind failed (a locked keychain).
        var listing: OSStatus? = nil

        var complete: Bool { listing == nil && unreadable == 0 && failed == 0 }
    }

    struct Result {
        var tally: Tally
        var redirects: [String]
    }

    /// One kind handed over.
    static func handOver(_ entry: KeychainNames.Entry, shelf: HandoverShelf, route: (String) -> String?, dryRun: Bool) -> Result {
        var tally = Tally()
        let (status, rows) = shelf.rows(query(entry))
        guard status == errSecSuccess || status == errSecItemNotFound else {
            tally.listing = status
            return Result(tally: tally, redirects: [])
        }
        let plan = plan(entry, rows: rows, route: route)
        tally.found = plan.found
        tally.removed = plan.removed
        tally.superseded = plan.superseded
        tally.missing = plan.missing
        for copy in plan.copies {
            if dryRun {
                if shelf.existing(copy.identity, data: false).0 == errSecSuccess { tally.taken += 1 } else { tally.copied += 1 }
                continue
            }
            let (read, secret) = copy.ref.map { shelf.secret($0, internet: entry.internet) } ?? (errSecItemNotFound, nil)
            guard read == errSecSuccess, let secret else { tally.unreadable += 1; continue }
            var item = copy.attributes
            item[kSecValueData as String] = secret
            let added = shelf.add(item, label: copy.label)
            if added == errSecSuccess {
                tally.copied += 1
                if let created = copy.created { _ = shelf.date(copy.identity, created) }
            } else if added == errSecDuplicateItem {
                let (found, there) = shelf.existing(copy.identity, data: true)
                if found == errSecSuccess, there == secret { tally.same += 1 } else { tally.differs += 1 }
            } else {
                tally.failed += 1
                if !tally.statuses.contains(added) { tally.statuses.append(added) }
            }
        }
        return Result(tally: tally, redirects: plan.redirects)
    }

    /// One kind's line: counts only.
    static func line(_ entry: KeychainNames.Entry, _ tally: Tally, dryRun: Bool) -> String {
        if let listing = tally.listing { return "\(entry.title): couldn't be listed (\(listing))" }
        var parts = ["\(tally.found) found", "\(tally.copied) \(dryRun ? "to copy" : "copied")"]
        if tally.taken > 0 { parts.append("\(tally.taken) with an Opal item of that name already") }
        if tally.same > 0 { parts.append("\(tally.same) already there") }
        if tally.differs > 0 { parts.append("\(tally.differs) differing Opal item\(tally.differs == 1 ? "" : "s") left as they were") }
        if tally.unreadable > 0 { parts.append("\(tally.unreadable) unreadable") }
        if tally.failed > 0 { parts.append("\(tally.failed) failed (\(tally.statuses.map(String.init).joined(separator: ", ")))") }
        if tally.removed > 0 { parts.append("\(tally.removed) removed in Gem, skipped") }
        if tally.superseded > 0 { parts.append("\(tally.superseded) replaced in Gem, skipped") }
        if tally.missing > 0 { parts.append("\(tally.missing) routed to an item that isn't there") }
        return "\(entry.title): " + parts.joined(separator: ", ")
    }

    // MARK: - the command

    struct Signer: Equatable {
        var identifier: String
        var team: String?
        var described: String { identifier + ", team " + (team ?? "none") }
    }

    /// Who signed the app or binary at a path; nil when nothing valid did.
    static func signer(of path: String) -> Signer? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), nil) == errSecSuccess
        else { return nil }
        return signer(code)
    }

    private static func signer(_ code: SecStaticCode) -> Signer? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any], let identifier = info[kSecCodeInfoIdentifier as String] as? String
        else { return nil }
        return Signer(identifier: identifier, team: info[kSecCodeInfoTeamIdentifier as String] as? String)
    }

    private static func ownSigner() -> Signer? {
        var running: SecCode?, code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code else { return nil }
        return signer(code)
    }

    static let usage = "usage: yab --handover-to <path of Opal.app> [--dry-run] [--keychain <scratch keychain>]"

    /// The keychain to work on: the one named, or the login keychain (the
    /// default one, where the app's own adds go). Nil when it won't open.
    static func openKeychain(_ options: Options) -> (HandoverShelf, String)? {
        var keychain: SecKeychain?
        if let path = options.keychain {
            guard FileManager.default.fileExists(atPath: path), SecKeychainOpen(path, &keychain) == errSecSuccess else { return nil }
        } else {
            guard SecKeychainCopyDefault(&keychain) == errSecSuccess else { return nil }
        }
        guard let keychain else { return nil }
        var length: UInt32 = 1024
        var name = [CChar](repeating: 0, count: 1025)
        let path = SecKeychainGetPath(keychain, &length, &name) == errSecSuccess ? String(cString: name) : "the default keychain"
        return (SystemShelf(keychain: keychain, opal: options.target), path)
    }

    /// The launch mode. 0: everything found is there under Opal's names;
    /// 1: something couldn't be read, added or listed (each kind's line
    /// says); 64: the words; 66: no signed app at the path.
    static func run(_ words: [String],
                    say: (String) -> Void = { print($0) },
                    route: (String) -> String? = { Store.settings.string(forKey: $0) },
                    open: (Options) -> (HandoverShelf, String)? = openKeychain) -> Int32 {
        guard let options = options(words) else { say(usage); return 64 }
        let target = URL(fileURLWithPath: options.target).standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: target) else { say("No app at \(target)."); return 66 }
        guard let opal = signer(of: target) else {
            say("\(target) isn't validly signed: the access list names an app by its signature.")
            return 66
        }
        // A test world's settings are its own, not the browser's: its routes
        // would be wrong for the login keychain's items.
        guard !Store.testing || options.keychain != nil else {
            say("A test run hands over a scratch keychain only: --keychain PATH.")
            return 64
        }
        guard let opened = open(Options(target: target, dryRun: options.dryRun, keychain: options.keychain)) else {
            say("The keychain didn't open\(options.keychain.map { ": \($0)" } ?? "").")
            return 66
        }
        let (shelf, place) = opened
        let me = ownSigner()
        say("Keychain handover to Opal" + (options.dryRun ? ", dry run: attributes only, no secret read, nothing added" : ""))
        say("from: \(me?.described ?? "this process, unsigned")")
        say("to: \(target) (\(opal.described))")
        if let mine = me?.team, opal.team != mine {
            say("note: \(target) is not signed by team \(mine); it may not be able to read the copies.")
        }
        say("keychain: \(place)")
        var complete = true
        Keychain.quietly {
            for entry in KeychainNames.all {
                let result = handOver(entry, shelf: shelf, route: route, dryRun: options.dryRun)
                say(line(entry, result.tally, dryRun: options.dryRun))
                for redirect in result.redirects { say("  followed \(entry.gem.service ?? ""): \(redirect)") }
                complete = complete && (options.dryRun ? result.tally.listing == nil : result.tally.complete)
            }
        }
        say(options.dryRun ? "Dry run: nothing was read or added." : complete
            ? "Done. Gem's items are as they were; remove them only once Opal works."
            : "Not everything was handed over: see the lines above. Gem's items are as they were.")
        return complete ? 0 : 1
    }
}

/// The keychain as the handover uses it: lists, reads, adds. Nothing else,
/// so nothing it is handed can remove or rewrite an item.
protocol HandoverShelf {
    /// Matching items: attributes and persistent references, no secrets.
    func rows(_ query: [String: Any]) -> (OSStatus, [[String: Any]])
    /// One item's secret, by its persistent reference.
    func secret(_ reference: Data, internet: Bool) -> (OSStatus, Data?)
    /// An item with this identity: its secret when `data`, else only whether it's there.
    func existing(_ identity: [String: Any], data: Bool) -> (OSStatus, Data?)
    /// Added, with an access list trusting this app and Opal.
    func add(_ item: [String: Any], label: String) -> OSStatus
    /// The item just added given its original's creation date.
    func date(_ identity: [String: Any], _ created: Date) -> OSStatus
}

/// The real keychain, one file of it: every query is held to it and none
/// may show the system's window.
final class SystemShelf: HandoverShelf {
    private let keychain: SecKeychain
    private let opal: String
    private var trusted: [SecTrustedApplication]?

    init(keychain: SecKeychain, opal: String) {
        self.keychain = keychain
        self.opal = opal
    }

    private func held(_ query: [String: Any]) -> [String: Any] {
        var query = query
        query[kSecMatchSearchList as String] = [keychain]
        query[kSecUseDataProtectionKeychain as String] = false
        let quiet = LAContext()
        quiet.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = quiet
        return query
    }

    func rows(_ query: [String: Any]) -> (OSStatus, [[String: Any]]) {
        var query = held(query)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnPersistentRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        return (status, out as? [[String: Any]] ?? (out as? [String: Any]).map { [$0] } ?? [])
    }

    func secret(_ reference: Data, internet: Bool) -> (OSStatus, Data?) {
        var query = held([kSecClass as String: internet ? kSecClassInternetPassword : kSecClassGenericPassword,
                          kSecValuePersistentRef as String: reference])
        query[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        return (status, out as? Data)
    }

    func existing(_ identity: [String: Any], data: Bool) -> (OSStatus, Data?) {
        var query = held(identity)
        query[data ? kSecReturnData as String : kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        return (status, data ? out as? Data : nil)
    }

    /// This app and Opal, by their designated requirements.
    private func apps() -> ([SecTrustedApplication], OSStatus) {
        if let trusted { return (trusted, errSecSuccess) }
        var me: SecTrustedApplication?, them: SecTrustedApplication?
        var status = SecTrustedApplicationCreateFromPath(nil, &me)
        if status == errSecSuccess { status = SecTrustedApplicationCreateFromPath(opal, &them) }
        guard status == errSecSuccess, let me, let them else { return ([], status) }
        trusted = [me, them]
        return ([me, them], errSecSuccess)
    }

    func add(_ item: [String: Any], label: String) -> OSStatus {
        let (apps, status) = apps()
        guard status == errSecSuccess else { return status }
        var access: SecAccess?
        let made = SecAccessCreate(label as CFString, apps as CFArray, &access)
        guard made == errSecSuccess, let access else { return made }
        var item = item
        item[kSecAttrAccess as String] = access
        item[kSecUseKeychain as String] = keychain
        item[kSecUseDataProtectionKeychain as String] = false
        let quiet = LAContext()
        quiet.interactionNotAllowed = true
        item[kSecUseAuthenticationContext as String] = quiet
        return SecItemAdd(item as CFDictionary, nil)
    }

    private static let stamp: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMddHHmmss'Z'"
        return format
    }()

    /// SecItemAdd ignores a creation date; the item's own attribute takes one.
    func date(_ identity: [String: Any], _ created: Date) -> OSStatus {
        var query = held(identity)
        query[kSecReturnRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let found = SecItemCopyMatching(query as CFDictionary, &out)
        guard found == errSecSuccess, let out, CFGetTypeID(out) == SecKeychainItemGetTypeID() else { return found }
        var bytes = Array(Self.stamp.string(from: created).utf8CString.map { UInt8(bitPattern: $0) })
        return bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            var attribute = SecKeychainAttribute(tag: SecItemAttr.creationDateItemAttr.rawValue,
                                                 length: UInt32(buffer.count), data: buffer.baseAddress)
            return withUnsafeMutablePointer(to: &attribute) { pointer in
                var list = SecKeychainAttributeList(count: 1, attr: pointer)
                return SecKeychainItemModifyAttributesAndData(out as! SecKeychainItem, &list, 0, nil)
            }
        }
    }
}
