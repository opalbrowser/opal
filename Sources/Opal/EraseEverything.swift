import AppKit
import Combine
import OpalStore
import OpalUpdate
import Security
import WebKit

// Settings → "Erase Everything…": every space and tab, history and
// bookmarks, sign-ins, saved passwords, extensions, settings and backups,
// and then Opal starts over. This Mac only: iCloud and the other Macs keep
// theirs. Behind a word that has to be typed: a button alone is one click
// from losing everything, and "are you sure?" is answered by reflex.
//
// The wipe is a list of steps run against a world, so a test runs it
// against one that only writes down what it was asked. The word and the
// order are Vane's (EraseEverything.swift).

@MainActor enum EraseEverything {
    nonisolated static let word = "ERASE"

    /// Exactly the word, spaces round it forgiven. Case is not: "erase" is
    /// a word one types by accident, "ERASE" is a decision.
    nonisolated static func accepts(_ typed: String) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines) == word
    }

    // MARK: - what goes, and in which order

    enum Step: Equatable, Sendable {
        case syncOff, keychain, quiet, websiteData, folder(URL), fresh(URL), defaults(String)

        /// Where it stands in a run, whatever list it came in.
        var rank: Int {
            switch self {
            case .syncOff: 0
            case .keychain: 1
            case .quiet: 2
            case .websiteData: 3
            case .folder: 4
            case .fresh: 5
            case .defaults: 6
            }
        }
    }

    /// In this order: sync off, the Keychain, the pages put down, website
    /// data, then every folder, the data folder made again as this app's,
    /// then the settings. Sync first, so nothing removed here is ever told
    /// to iCloud or another Mac as a deletion; the Keychain before a site is
    /// signed out or a file goes, so a Keychain that refuses leaves all of
    /// that as it was.
    ///
    /// Only what is this copy's own: its data folder, its caches, what the
    /// Mac keeps for it by its bundle id, and its settings. Not the folders
    /// of the names before, not another test world's, not Downloads. A test
    /// world runs under the bundle id of the browser somebody uses, so what
    /// is kept under that id is not its own: it leaves the WebKit folder,
    /// the cookie files and the windows' state, and its sites go store by
    /// store (`World`). Worked out from what it is given; nothing is read
    /// from disk. For a name that is no name, nothing: an empty one, or a
    /// path, would name ~/Library/Caches itself or a folder above it.
    nonisolated static func steps(folder: URL = Store.folder, name: String = Store.name, bundle: String,
                                  world: String? = Store.world,
                                  library: URL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]) -> [Step] {
        func named(_ text: String) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !text.contains("/") && text != "." && text != ".."
        }
        guard named(name), named(bundle), folder.lastPathComponent == name else { return [] }
        let caches = library.appendingPathComponent("Caches", isDirectory: true)
        var folders = [folder]
        if world == nil { folders.append(library.appendingPathComponent("WebKit/" + bundle, isDirectory: true)) }
        // Its caches whole: the pages kept for agents (PageCopy), and for
        // the browser somebody uses what the Mac caches of its own fetches.
        folders.append(PageCopy.folder(in: caches, bundle: bundle, world: world).deletingLastPathComponent())
        folders.append(caches.appendingPathComponent(name, isDirectory: true).appendingPathComponent("Chromium", isDirectory: true))
        if world == nil {
            folders += [
                library.appendingPathComponent("HTTPStorages/" + bundle, isDirectory: true),
                library.appendingPathComponent("HTTPStorages/" + bundle + ".binarycookies"),
                library.appendingPathComponent("Cookies/" + bundle + ".binarycookies"),
                library.appendingPathComponent("Saved Application State/" + bundle + ".savedState", isDirectory: true),
            ]
        }
        return [.syncOff, .keychain, .quiet, .websiteData] + folders.map(Step.folder)
            + [.fresh(folder), .defaults(world.map(Store.suite(world:)) ?? bundle)]
    }

    /// What the steps are done to: the Mac, or a test's stand-in.
    @MainActor protocol World {
        func syncOff() async
        func clearKeychain() throws
        /// Every page put down, and what was waiting to be saved, saved:
        /// nothing writes while the rest goes.
        func quiet() async
        func clearWebsiteData() async
        func remove(_ url: URL) throws
        /// The data folder made again, empty and marked as this app's
        /// (Lineage): the next launch refuses a folder that is not.
        func startFresh(_ folder: URL)
        func clearDefaults(_ domain: String)
    }

    /// Runs the steps, in their order whatever order they were handed in.
    /// A Keychain failure throws there, with nothing but sync touched. Past
    /// it nothing stops the run: a folder that will not go is said at the
    /// end (`Failure.left`), after every other folder, the data folder made
    /// again and the settings. The world is the caller's to name: there is
    /// no usual one.
    static func run(_ steps: [Step], in world: any World) async throws {
        var left = false
        for rank in 0...6 {
            for step in steps where step.rank == rank {
                switch step {
                case .syncOff: await world.syncOff()
                case .keychain: try world.clearKeychain()
                case .quiet: await world.quiet()
                case .websiteData: await world.clearWebsiteData()
                case .folder(let url):
                    do { try world.remove(url) } catch {
                        NSLog("Opal: Erase Everything could not remove %@ (%@)", url.path, String(describing: error))
                        left = true
                    }
                case .fresh(let url): world.startFresh(url)
                case .defaults(let domain): world.clearDefaults(domain)
                }
            }
        }
        if left { throw Failure.left }
    }

    /// One erase at a time: true for the press that may go on, false while
    /// its card is up or its run is on.
    static private(set) var running = false
    static func begin() -> Bool {
        guard !running else { return false }
        running = true
        return true
    }
    static func ended() { running = false }

    // MARK: - the Keychain

    enum Failure: Error, Equatable {
        /// The Keychain could not be read, or kept an item.
        case keychain(OSStatus)
        /// A folder would not go, with the rest gone.
        case left
    }

    /// What finds each kind of item the browser keeps in the Keychain, by
    /// the names in KeychainNames. Those names are the browser's own, and
    /// some are shared by every copy: one under another name (a test world,
    /// a development build) gets no query, so it cannot take the browser's.
    /// Never an item iCloud Keychain carries: the sync key's copy there is
    /// the other Macs' way in, and it stays.
    nonisolated static func keychainQueries(name: String) -> [[String: Any]] {
        guard name == Brand.dataName else { return [] }
        return KeychainNames.all.map { entry in
            var query: [String: Any] = [
                kSecClass as String: entry.internet ? kSecClassInternetPassword : kSecClassGenericPassword,
                kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
            ]
            if let service = entry.opal.service { query[kSecAttrService as String] = service }
            if let domain = entry.opal.domain { query[kSecAttrSecurityDomain as String] = domain }
            if entry.labelInQuery, let label = entry.opal.label { query[kSecAttrLabel as String] = label }
            // A routed account may have moved to another: all of the service's.
            if let account = entry.opal.account, !entry.routed { query[kSecAttrAccount as String] = account }
            return query
        }
    }

    /// Every item the queries match, removed one by one, the way Vault.carry
    /// removes what it moved: found by reference, deleted by it. A Keychain
    /// that cannot be listed, or an item that will not go, throws, and the
    /// run stops with every folder still there. `find` and `remove` are the
    /// Keychain's, or a test's.
    nonisolated static func forget(_ queries: [[String: Any]], find: ([String: Any]) -> (OSStatus, [Data]),
                                   remove: (_ kind: Any, _ reference: Data) -> OSStatus) throws {
        for query in queries {
            let (status, found) = find(query)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
            for reference in found {
                let status = remove(query[kSecClass as String] as Any, reference)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
            }
        }
    }

    // MARK: - the Mac itself

    /// The Mac. Private, and made in one place, `ask`, once the word is
    /// typed: no test and nothing else in the app can run the steps on it.
    private struct Live: World {
        /// Off on this Mac, as Settings turns it off: what is in iCloud and
        /// on the other Macs stays, and this Mac sends nothing more. Never
        /// `deleteFromCloud`, never `everywhere`: those reach the others.
        func syncOff() async {
            let sync = SyncCenter.shared
            sync.turnOffCloud()
            await withCheckedContinuation { done in
                sync.turnOff(everywhere: false) { done.resume() }
            }
        }

        /// Every page put to sleep, its view gone as a tab left alone
        /// loses it, in every window: a page that runs on writes cookies
        /// and storage behind the clearing. Then the session sign-ins that
        /// were waiting to be saved, saved, so nothing is on its way to the
        /// Keychain.
        func quiet() async {
            for browser in BrowserWindows.shared.browsers {
                for tab in browser.everyTab { tab.sleep(picture: nil) }
            }
            KeptCookies.keeper.settle()
        }

        /// Every sign-in's sites, as Sign Out everywhere clears them
        /// (Browser.clearSites), the stores of deleted spaces kept for their
        /// day, and what the extensions stored. A store of this copy's own
        /// is then removed whole where WebKit lets go of it; one a window
        /// still shows stays, emptied. Only stores this copy names: WebKit's
        /// own list of them is every copy's under the bundle id.
        func clearWebsiteData() async {
            let kept = Spaces.keptSignIns.keys.compactMap(UUID.init(uuidString:)).map { WKWebsiteDataStore(forIdentifier: $0) }
            let stores = ChromiumSiteData.stores + kept
            for store in stores {
                await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            }
            let storage: Set<WKWebExtension.DataType> = [.local, .session, .synchronized]
            for controller in Extensions.all.map(\.controller) {
                await controller.removeData(ofTypes: storage, from: await controller.dataRecords(ofTypes: storage))
            }
            for id in stores.compactMap(\.identifier) { try? await WKWebsiteDataStore.remove(forIdentifier: id) }
        }

        /// The browser's items, by the names in KeychainNames, then this
        /// copy's session sign-ins and its sync key. The sync key's copy in
        /// iCloud Keychain is the other Macs' and stays. A test world keeps
        /// its secrets under names of its own, which the table does not
        /// hold: its Keychain is left as it is.
        func clearKeychain() throws {
            guard Store.world == nil else { return }
            try EraseEverything.forget(EraseEverything.keychainQueries(name: Store.name), find: { query in
                var query = query
                query[kSecReturnPersistentRef as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitAll
                var found: CFTypeRef?
                let status = Keychain.copyMatching(query as CFDictionary, &found)
                return (status, found as? [Data] ?? (found as? Data).map { [$0] } ?? [])
            }, remove: { kind, reference in
                Keychain.delete([kSecClass as String: kind, kSecValuePersistentRef as String: reference] as CFDictionary)
            })
            Keychain.delete(KeptCookies.query as CFDictionary)
            SyncKey.forget(everywhere: false)
        }

        /// A folder that is not there is one already gone.
        func remove(_ url: URL) throws {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
        }

        /// The folder again, empty but for the mark. The session sign-ins
        /// once more first: a page's last cookies may have been kept while
        /// the sites were cleared, after the Keychain step took them.
        func startFresh(_ folder: URL) {
            KeptCookies.keeper.settle()
            if Store.world == nil { Keychain.delete(KeptCookies.query as CFDictionary) }
            Lineage.mark(folder)
        }

        func clearDefaults(_ domain: String) {
            Store.settings.removePersistentDomain(forName: domain)
            Store.settings.synchronize()
        }
    }

    // MARK: - the question

    /// The card. Its button follows the line: it answers only while the
    /// word is in it, to the pointer and to the keys alike.
    static func question() -> Question {
        let field = Question.Field("", prompt: word)
        let unlocked = Question.Enablement()
        field.$text.map(accepts).assign(to: &unlocked.$allowed)
        return Question(
            title: "Erase everything and start Opal over?",
            detail: "Every space and tab, your history and bookmarks, sign-ins, saved passwords, cards and codes, mail on this Mac, "
                + "extensions, settings and backups. iCloud and your other Macs keep theirs. Nothing brings it back. "
                + "Type \(word) to unlock the button.",
            glyph: "trash", yes: "Erase Everything", danger: true, place: .settings, field: field, enablement: unlocked)
    }

    /// The Keychain refused. Sync is off by then and some of the saved
    /// passwords may be gone, so the card promises nothing about what is
    /// left; the sites, the files and the settings are as they were.
    static func failure() -> Question {
        Question(title: "Opal could not erase everything", detail: "Some of your data is still on this Mac. Try again.",
                 glyph: "exclamationmark.triangle", yes: "OK", no: "", place: .settings)
    }

    /// Asked from Settings. A yes with the word in the line, and everything
    /// goes and Opal starts over. A Keychain that refuses says so, and Opal
    /// stays open as it is. Past the Keychain Opal starts over whatever
    /// happens: with its data folder gone it cannot stay open.
    static func ask() {
        guard begin() else { return }
        let question = question()
        Task { @MainActor in
            guard await Questions.shared.ask(question), accepts(question.field?.text ?? "") else { ended(); return }
            do {
                try await run(steps(bundle: Bundle.main.bundleIdentifier ?? "opal"), in: Live())
            } catch Failure.left {
                NSLog("Opal: Erase Everything left a folder behind")
            } catch {
                NSLog("Opal: Erase Everything stopped (%@)", String(describing: error))
                ended()
                _ = await Questions.shared.ask(failure())
                return
            }
            startOver()
        }
    }

    /// Opal again, from nothing: the helper an update restarts with waits
    /// for this process to go and opens the app. Out by `exit`, never
    /// `terminate`: a quit saves every row, which would write the files
    /// back. Without the helper Opal goes all the same, since what it holds
    /// in memory is a browser that is no longer on disk.
    private static func startOver() -> Never {
        try? Relaunch.start(bundle: Bundle.main.bundleURL)
        exit(0)
    }
}
