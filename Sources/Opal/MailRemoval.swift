import Foundation

// Opal had a mail client until 1.5.0. This takes what it left on a Mac
// away, once, at the first launch without it: the mail it kept, the
// background job that sent mail on time with Opal closed, the settings,
// and each account's sign-in. A Google sign-in is taken back at Google
// too, so the grant doesn't outlive the client that asked for it; with the
// Mac offline the token waits in the keychain and is asked again at each
// launch. Snippets stay (mail/snippets.noindex), and so does an Outlook
// calendar's sign-in, which lives beside mail's in the keychain.

enum MailRemoval {
    /// Set once the files, the job and the settings are gone.
    static let doneKey = "mail.removed"
    /// The keychain items still holding a sign-in to take back.
    static let itemsKey = "mail.removal.items"
    /// What of the mail folder is not mail.
    static let kept: Set<String> = ["snippets.noindex", "snippets.json", "snippets"]
    /// Settings under "mail." that the rest of Opal still reads.
    static let keptSettings: Set<String> = [doneKey, itemsKey]

    @MainActor
    static func run(settings: UserDefaults = Store.settings, folder: URL = Store.folder.appendingPathComponent("mail", isDirectory: true)) {
        if !settings.bool(forKey: doneKey) {
            let accounts = (settings.stringArray(forKey: "mail.accounts") ?? []).map { $0.lowercased() }
            let waiting = settings.stringArray(forKey: "mail.revoking") ?? []
            forget(settings: settings)
            if !(accounts + waiting).isEmpty { settings.set(accounts + waiting, forKey: itemsKey) }
            settings.set(true, forKey: doneKey)
            DispatchQueue.global(qos: .utility).async {
                dropAgent()
                sweep(folder)
            }
        }
        guard !(settings.stringArray(forKey: itemsKey) ?? []).isEmpty else { return }
        Task { await signOut(settings: settings) }
    }

    /// Every file of the mail folder but what is kept.
    static func sweep(_ folder: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(name) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Mail's settings, by their prefix.
    static func forget(settings: UserDefaults) {
        for key in settings.dictionaryRepresentation().keys where key.hasPrefix("mail.") && !stays(key) {
            settings.removeObject(forKey: key)
        }
    }

    static func stays(_ key: String) -> Bool {
        keptSettings.contains(key) || keptPrefixes.contains { key.hasPrefix($0) }
    }

    /// Settings under "mail." that belong to what stays.
    static let keptPrefixes: [String] = []

    /// The job that sent scheduled mail with Opal closed.
    static func dropAgent() {
        guard !Store.testing else { return }
        let label = (Bundle.main.bundleIdentifier ?? "app.opal.browser") + ".mail-later"
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())/\(label)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { process.waitUntilExit() }
        try? FileManager.default.removeItem(at: file)
    }

    /// Whether a kept sign-in is one to take back at Google: a refresh
    /// token, not an IMAP account's password, which was kept as JSON.
    static func isToken(_ kept: String) -> Bool {
        guard let data = kept.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        return json["kind"] as? String != "imap"
    }

    /// Each sign-in gone from the keychain: a password at once, a token
    /// once Google no longer knows it.
    @MainActor
    private static func signOut(settings: UserDefaults) async {
        var left: [String] = []
        for item in settings.stringArray(forKey: itemsKey) ?? [] {
            guard let kept = MailKeychain.token(for: item) else { continue }
            if !isToken(kept) || Store.testing {
                MailKeychain.forget(item)
            } else if await takeBack(kept) {
                MailKeychain.forget(item)
            } else {
                left.append(item)
            }
        }
        if left.isEmpty { settings.removeObject(forKey: itemsKey) } else { settings.set(left, forKey: itemsKey) }
    }

    /// One ask: true once Google no longer knows the token, taken back now
    /// (200) or before (400, invalid_token); false while it can't be
    /// reached or says anything else.
    private static func takeBack(_ token: String) async -> Bool {
        guard let url = URL(string: "https://oauth2.googleapis.com/revoke") else { return false }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let escaped = token.addingPercentEncoding(withAllowedCharacters: allowed) else { return false }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("token=\(escaped)".utf8)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return false }
        if http.statusCode == 200 { return true }
        return http.statusCode == 400 && String(decoding: data, as: UTF8.self).contains("invalid_token")
    }
}
