import Foundation
import Security
import Testing
import OpalStore
@testable import Opal

/// Erase Everything (docs/opal-roadmap.md, F18): the word that unlocks it,
/// what it removes and in which order, and what it never names. Every run
/// here is against a world that only writes down what it was asked, and a
/// Library made in the test's own temporary folder: nothing here turns sync
/// off, clears a site, opens the Keychain or removes a file of anyone's.
@MainActor
struct EraseEverythingTests {
    /// A world that writes down what it was asked. It removes only below
    /// `root`, the test's own folder, and never a setting or a secret.
    private final class Recording: EraseEverything.World {
        enum Call: Equatable { case syncOff, keychain, quiet, websiteData, remove(URL), fresh(URL), defaults(String) }
        struct Refused: Error {}

        var calls: [Call] = []
        var keychainFails = false
        /// Folders that will not go.
        var stuck: Set<URL> = []
        let root: URL?

        init(root: URL? = nil) { self.root = root }

        func syncOff() async { calls.append(.syncOff) }
        func quiet() async { calls.append(.quiet) }
        func clearWebsiteData() async { calls.append(.websiteData) }
        func clearKeychain() throws {
            calls.append(.keychain)
            if keychainFails { throw Refused() }
        }
        func remove(_ url: URL) throws {
            calls.append(.remove(url))
            if stuck.contains(url) { throw Refused() }
            guard let root, url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { return }
            try? FileManager.default.removeItem(at: url)
        }
        /// As the Mac does it (Lineage.mark), below `root` only.
        func startFresh(_ folder: URL) {
            calls.append(.fresh(folder))
            guard let root, folder.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { return }
            Lineage.mark(folder)
        }
        func clearDefaults(_ domain: String) { calls.append(.defaults(domain)) }

        var removed: [URL] { calls.compactMap { if case .remove(let url) = $0 { return url } else { return nil } } }
    }

    /// A Library of the test's own, with a browser's things in it, another
    /// test world's, the folders of the names before, and Downloads beside it.
    private struct Mac {
        let home: URL
        let bundle = "app.opal.browser"

        var library: URL { home.appendingPathComponent("Library", isDirectory: true) }
        var support: URL { library.appendingPathComponent("Application Support", isDirectory: true) }
        var caches: URL { library.appendingPathComponent("Caches", isDirectory: true) }
        var webKit: URL { library.appendingPathComponent("WebKit/" + bundle, isDirectory: true) }
        var downloads: URL { home.appendingPathComponent("Downloads", isDirectory: true) }
        func data(_ name: String) -> URL { support.appendingPathComponent(name, isDirectory: true) }

        /// Everything on this Mac that some step could be wrong about.
        var files: [URL] {
            [data("Opal").appendingPathComponent("session.json"),
             data("Opal").appendingPathComponent("Backups/2026-12-11/spaces.json"),
             data("Opal (a)").appendingPathComponent("session.json"),
             data("Opal (b)").appendingPathComponent("session.json"),
             data("Opal Earlier").appendingPathComponent("session.json"),
             data("Gem Browser").appendingPathComponent("session.json"), // brand: keep
             webKit.appendingPathComponent("WebsiteData/Default/cookies"),
             caches.appendingPathComponent(bundle + "/pages/example-com.md"),
             caches.appendingPathComponent(bundle + "/fsCachedData/1"),
             caches.appendingPathComponent(bundle + "-a/pages/example-com.md"),
             caches.appendingPathComponent(bundle + "-b/pages/example-com.md"),
             caches.appendingPathComponent("Opal/Chromium/space-1/Cache"),
             caches.appendingPathComponent("Opal (a)/Chromium/space-1/Cache"),
             caches.appendingPathComponent("Opal (b)/Chromium/space-1/Cache"),
             library.appendingPathComponent("HTTPStorages/" + bundle + "/httpstorages.sqlite"),
             library.appendingPathComponent("HTTPStorages/" + bundle + ".binarycookies"),
             library.appendingPathComponent("Cookies/" + bundle + ".binarycookies"),
             library.appendingPathComponent("Saved Application State/" + bundle + ".savedState/windows.plist"),
             downloads.appendingPathComponent("report.pdf")]
        }

        init() throws {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("erase-everything-tests-" + UUID().uuidString, isDirectory: true)
            for file in files {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("kept".utf8).write(to: file)
            }
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
        func has(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

        /// The steps of the browser somebody uses, or of a test world.
        func steps(world: String? = nil) -> [EraseEverything.Step] {
            let name = world.map { "Opal (\($0))" } ?? "Opal"
            return EraseEverything.steps(folder: data(name), name: name, bundle: bundle, world: world, library: library)
        }
    }

    /// The folders a list of steps removes.
    private static func folders(_ steps: [EraseEverything.Step]) -> [URL] {
        steps.compactMap { if case .folder(let url) = $0 { return url } else { return nil } }
    }

    /// Whether removing `folder` takes `url` with it: the same place, or one above it.
    private static func takes(_ folder: URL, _ url: URL) -> Bool {
        let folder = folder.standardizedFileURL.path, url = url.standardizedFileURL.path
        return url == folder || url.hasPrefix(folder + "/")
    }

    // MARK: the word

    @Test func onlyTheExactWordUnlocks() {
        #expect(EraseEverything.word == "ERASE")
        #expect(EraseEverything.accepts("ERASE"))
        #expect(EraseEverything.accepts("  ERASE \n"))
        for typed in ["", " ", "erase", "Erase", "ERASe", "ERAS", "ERASED", "ERASE EVERYTHING", "E R A S E", "ERASE.", "ЕRASE"] {
            #expect(!EraseEverything.accepts(typed), "\(typed)")
        }
    }

    // MARK: the order

    @Test func syncIsOffBeforeAnythingIsRemoved() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        let steps = mac.steps()
        #expect(steps.first == .syncOff)
        // The Keychain before a site is signed out or a page put down: one
        // that refuses leaves everything but sync as it was.
        #expect(Array(steps.prefix(4)) == [.syncOff, .keychain, .quiet, .websiteData])
        #expect(Array(steps.suffix(2)) == [.fresh(mac.data("Opal")), .defaults(mac.bundle)])
        #expect(steps.dropFirst(4).dropLast(2).allSatisfy { if case .folder = $0 { return true } else { return false } })

        // In whatever order the steps are handed over, they run in that one.
        for handed in [steps, Array(steps.reversed()), steps.shuffled()] {
            let world = Recording()
            try await EraseEverything.run(handed, in: world)
            #expect(Array(world.calls.prefix(4)) == [.syncOff, .keychain, .quiet, .websiteData])
            #expect(Array(world.calls.suffix(2)) == [.fresh(mac.data("Opal")), .defaults(mac.bundle)])
            #expect(world.calls.count == steps.count)
            #expect(Set(world.removed) == Set(Self.folders(steps)))
        }
    }

    @Test func aKeychainFailureRemovesNoFiles() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        let world = Recording(root: mac.home)
        world.keychainFails = true
        await #expect(throws: Recording.Refused.self) {
            try await EraseEverything.run(mac.steps(), in: world)
        }
        // No site signed out, no page put down, no file gone.
        #expect(world.calls == [.syncOff, .keychain])
        for file in mac.files { #expect(mac.has(file), "\(file.path)") }
    }

    /// Past the Keychain nothing stops the run: a folder that will not go
    /// is said at the end, with every other folder gone, the data folder
    /// Opal's again and the settings cleared. Opal cannot stay open on a
    /// folder that is half there.
    @Test func aFolderThatWillNotGoStopsNothingElse() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        let steps = mac.steps()
        let world = Recording(root: mac.home)
        world.stuck = [mac.webKit]
        await #expect(throws: EraseEverything.Failure.left) {
            try await EraseEverything.run(steps, in: world)
        }
        #expect(Set(world.removed) == Set(Self.folders(steps)))
        #expect(Array(world.calls.suffix(2)) == [.fresh(mac.data("Opal")), .defaults(mac.bundle)])
        #expect(!mac.has(mac.data("Opal").appendingPathComponent("session.json")))
        #expect(mac.has(mac.webKit))
    }

    /// The wipe takes the data folder and with it the mark that says the
    /// folder is this Opal's (Lineage). Whatever writes there next, the
    /// launch journal on the way out, would leave a folder the next launch
    /// refuses to open, every time: so the folder is made again, marked.
    @Test func theDataFolderIsOpalsAgainAfterTheWipe() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        Lineage.mark(mac.data("Opal"))
        #expect(!Lineage.refuses(support: mac.support, name: "Opal", production: true))
        let world = Recording(root: mac.home)
        try await EraseEverything.run(mac.steps(), in: world)
        // What the relaunch helper's journal does next.
        try Data("{}\n".utf8).write(to: mac.data("Opal").appendingPathComponent("launches.jsonl"))
        #expect(mac.has(mac.data("Opal").appendingPathComponent(Lineage.marker)))
        #expect(!Lineage.refuses(support: mac.support, name: "Opal", production: true))
        #expect((try FileManager.default.contentsOfDirectory(atPath: mac.data("Opal").path)).sorted() == [Lineage.marker, "launches.jsonl"])
        // A test world's is marked the same, after its own folder goes.
        #expect(mac.steps(world: "a").contains(.fresh(mac.data("Opal (a)"))))
    }

    /// A name that is empty, or a path, names a folder above the browser's
    /// own: ~/Library/Caches whole, or WebKit's. Nothing is removed for one.
    @Test func aNameThatIsNoNameRemovesNothing() throws {
        let mac = try Mac()
        defer { mac.remove() }
        for (name, bundle) in [("", mac.bundle), ("Opal", ""), ("Opal", "."), ("Opal", ".."), ("..", mac.bundle),
                               ("Opal", "a/b"), ("a/b", mac.bundle), (" ", mac.bundle), ("Opal", " ")] {
            #expect(EraseEverything.steps(folder: mac.data("Opal"), name: name, bundle: bundle, world: nil, library: mac.library).isEmpty,
                    "\(name) \(bundle)")
        }
        // Nor for a data folder that is not under a name of its own.
        for folder in [mac.support, mac.library, mac.home, URL(fileURLWithPath: "/")] {
            #expect(EraseEverything.steps(folder: folder, name: "Opal", bundle: mac.bundle, world: nil, library: mac.library).isEmpty,
                    "\(folder.path)")
        }
    }

    /// One erase at a time: a second press while the card is up, or while
    /// the run is on, starts nothing.
    @Test func aSecondPressStartsNothing() {
        #expect(!EraseEverything.running)
        #expect(EraseEverything.begin())
        #expect(EraseEverything.running)
        #expect(!EraseEverything.begin())
        EraseEverything.ended()
        #expect(!EraseEverything.running)
        #expect(EraseEverything.begin())
        EraseEverything.ended()
    }

    // MARK: what goes

    @Test func theDataFolderAndItsCachesGo() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        let steps = mac.steps()
        #expect(Self.folders(steps) == [
            mac.data("Opal"),
            mac.webKit,
            // Its caches whole: the pages kept for agents, and what the Mac
            // keeps there of what the app fetched.
            mac.caches.appendingPathComponent(mac.bundle, isDirectory: true),
            mac.caches.appendingPathComponent("Opal/Chromium", isDirectory: true),
            // What the Mac keeps for the app outside its folders: cookies
            // and site storage of its own fetches, and its windows' state.
            mac.library.appendingPathComponent("HTTPStorages/" + mac.bundle, isDirectory: true),
            mac.library.appendingPathComponent("HTTPStorages/" + mac.bundle + ".binarycookies"),
            mac.library.appendingPathComponent("Cookies/" + mac.bundle + ".binarycookies"),
            mac.library.appendingPathComponent("Saved Application State/" + mac.bundle + ".savedState", isDirectory: true),
        ])
        let world = Recording(root: mac.home)
        try await EraseEverything.run(steps, in: world)
        // Every one gone, and the data folder there again with nothing in it but the mark.
        for gone in Self.folders(steps).dropFirst() { #expect(!mac.has(gone), "\(gone.path)") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: mac.data("Opal").path) == [Lineage.marker])
        #expect(world.calls.last == .defaults(mac.bundle))
        #expect(!mac.has(mac.caches.appendingPathComponent(mac.bundle + "/fsCachedData/1")))
        // The folders the others are in.
        #expect(mac.has(mac.support) && mac.has(mac.caches) && mac.has(mac.library.appendingPathComponent("WebKit")))
        for name in ["HTTPStorages", "Cookies", "Saved Application State"] { #expect(mac.has(mac.library.appendingPathComponent(name)), "\(name)") }
    }

    @Test func aTestWorldsOwnFolderCachesAndSettingsGo() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        let steps = mac.steps(world: "a")
        #expect(steps == [
            .syncOff, .keychain, .quiet, .websiteData,
            .folder(mac.data("Opal (a)")),
            .folder(mac.caches.appendingPathComponent(mac.bundle + "-a", isDirectory: true)),
            .folder(mac.caches.appendingPathComponent("Opal (a)/Chromium", isDirectory: true)),
            .fresh(mac.data("Opal (a)")),
            .defaults("app.opal.browser.test.a"),
        ])
        #expect(mac.steps(world: "test").last == .defaults("app.opal.browser.test"))
    }

    // MARK: what stays

    @Test func theOldGemAndEarlierFoldersAreNotInTheList() async throws { // brand: keep
        let mac = try Mac()
        defer { mac.remove() }
        let kept = [mac.data("Gem Browser"), mac.data("Opal Earlier"), mac.downloads, // brand: keep
                    mac.home, mac.library, mac.support, mac.caches, mac.library.appendingPathComponent("WebKit"),
                    mac.library.appendingPathComponent("HTTPStorages"), mac.library.appendingPathComponent("Cookies"),
                    mac.library.appendingPathComponent("Saved Application State")]
        for steps in [mac.steps(), mac.steps(world: "a")] {
            for folder in Self.folders(steps) {
                for url in kept { #expect(!Self.takes(folder, url), "\(folder.path) takes \(url.path)") }
            }
        }
        let world = Recording(root: mac.home)
        try await EraseEverything.run(mac.steps(), in: world)
        for name in ["Gem Browser", "Opal Earlier"] { // brand: keep
            #expect(mac.has(mac.data(name).appendingPathComponent("session.json")), "\(name)")
        }
        #expect(mac.has(mac.downloads.appendingPathComponent("report.pdf")))
    }

    @Test func anotherWorldsFolderIsNotInTheList() async throws {
        let mac = try Mac()
        defer { mac.remove() }
        // What is not world a's: the browser's own, world b's, and the WebKit
        // folder every copy under the one bundle id keeps its sites in.
        let others = mac.files.filter { !$0.path.contains("Opal (a)/") && !$0.path.contains(mac.bundle + "-a/") }
        #expect(others.count == mac.files.count - 3)
        let steps = mac.steps(world: "a")
        for folder in Self.folders(steps) {
            for url in others { #expect(!Self.takes(folder, url), "\(folder.path) takes \(url.path)") }
        }
        #expect(!steps.contains(.defaults(mac.bundle)))
        #expect(!steps.contains(.defaults("app.opal.browser.test.b")))
        #expect(!steps.contains(.defaults("app.opal.browser.test")))

        let world = Recording(root: mac.home)
        try await EraseEverything.run(steps, in: world)
        for url in others { #expect(mac.has(url), "\(url.path)") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: mac.data("Opal (a)").path) == [Lineage.marker])

        // And the browser's own run leaves both worlds' as they are.
        let own = Self.folders(mac.steps())
        for url in mac.files where url.path.contains("Opal (b)/") || url.path.contains(mac.bundle + "-b/") {
            for folder in own { #expect(!Self.takes(folder, url), "\(folder.path) takes \(url.path)") }
        }
    }

    // MARK: the card

    @Test func theButtonStaysLockedUntilTheWordIsTyped() throws {
        let question = EraseEverything.question()
        let field = try #require(question.field)
        #expect(field.text.isEmpty && field.prompt == "ERASE")
        #expect(question.title == "Erase everything and start Opal over?")
        #expect(question.yes == "Erase Everything" && question.no == "Cancel")
        #expect(question.danger && question.place == .settings)
        #expect(!question.canAnswer(true))
        for typed in ["E", "ERAS", "erase", "Erase", "ERASED", "ERASE EVERYTHING", "yes"] {
            field.text = typed
            #expect(!question.canAnswer(true), "\(typed)")
        }
        for typed in ["ERASE", " ERASE "] {
            field.text = typed
            #expect(question.canAnswer(true), "\(typed)")
        }
        // A letter more, or the line emptied, and it is locked again.
        for typed in ["ERASEE", ""] {
            field.text = typed
            #expect(!question.canAnswer(true), "\(typed)")
        }
        // Cancel is never locked.
        #expect(question.canAnswer(false))
    }

    @Test func theFailureCardIsTrueWhereverTheWipeStopped() {
        let card = EraseEverything.failure()
        #expect(card.title == "Opal could not erase everything")
        #expect(card.detail == "Some of your data is still on this Mac. Try again.")
        #expect(card.yes == "OK" && card.no.isEmpty && !card.danger && card.field == nil)
        #expect(card.place == .settings && card.canAnswer(true))
    }

    // MARK: the Keychain

    /// What a query may narrow by: nothing in one widens it.
    private static let narrowing = Set([kSecClass, kSecAttrService, kSecAttrSecurityDomain, kSecAttrLabel,
                                        kSecAttrAccount, kSecAttrSynchronizable].map { $0 as String })

    @Test func theKeychainStepNamesOnlyWhatTheTableNames() throws {
        let queries = EraseEverything.keychainQueries(name: "Opal")
        try #require(queries.count == KeychainNames.all.count)
        for (query, entry) in zip(queries, KeychainNames.all) {
            let kind = entry.internet ? kSecClassInternetPassword : kSecClassGenericPassword
            #expect(query[kSecClass as String] as? String == kind as String, "\(entry.id)")
            #expect(query[kSecAttrService as String] as? String == entry.opal.service, "\(entry.id)")
            #expect(query[kSecAttrSecurityDomain as String] as? String == entry.opal.domain, "\(entry.id)")
            // Each is held to a service or a domain of Opal's: none matches the Keychain at large.
            let own = try #require(entry.opal.service ?? entry.opal.domain, "\(entry.id)")
            #expect(own.contains("Opal") || own.hasPrefix("app.opal.browser"), "\(entry.id)")
            #expect(Set(query.keys).isSubset(of: Self.narrowing), "\(entry.id)")
        }
    }

    @Test func theSyncKeysCopyInICloudKeychainIsLeft() throws {
        let queries = EraseEverything.keychainQueries(name: "Opal")
        // No query reaches an item iCloud Keychain carries.
        for query in queries { #expect(query[kSecAttrSynchronizable as String] as? Bool == false) }
        // The sync key's: found under the service both copies are kept
        // under, and this Mac's only, the one that does not sync.
        let local = SyncKey.query("key", synced: false), shared = SyncKey.query("key", synced: true)
        #expect(local[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(shared[kSecAttrSynchronizable as String] as? Bool == true)
        let sync = try #require(queries.first { $0[kSecAttrService as String] as? String == "Opal · sync" })
        #expect(sync[kSecAttrSynchronizable as String] as? Bool == false)
    }

    @Test func aCopyUnderAnotherNameLeavesTheBrowsersKeychainItems() {
        for name in ["Opal (a)", "Opal (test)", "Opal Dev", "Opal Prerelease", "Gem Browser", ""] { // brand: keep
            #expect(EraseEverything.keychainQueries(name: name).isEmpty, "\(name)")
        }
    }

    @Test func aKeychainItemThatWillNotGoStopsTheStep() throws {
        func query(_ kind: CFString, _ service: String) -> [String: Any] {
            [kSecClass as String: kind, kSecAttrService as String: service]
        }
        let queries = [query(kSecClassInternetPassword, "passwords"), query(kSecClassGenericPassword, "none"),
                       query(kSecClassGenericPassword, "keys")]
        let one = Data([1]), two = Data([2]), three = Data([3])
        let held: [String: (OSStatus, [Data])] = ["passwords": (errSecSuccess, [one, two]), "none": (errSecItemNotFound, []),
                                                  "keys": (errSecSuccess, [three])]
        func find(_ query: [String: Any]) -> (OSStatus, [Data]) { held[query[kSecAttrService as String] as? String ?? ""]! }

        // Every item found goes, by its own reference and as its own kind.
        // Nothing found, or one gone meanwhile, is not a failure.
        var removed: [Data] = []
        var kinds: [String] = []
        try EraseEverything.forget(queries, find: find) { kind, reference in
            removed.append(reference)
            kinds.append(kind as? String ?? "")
            return reference == two ? errSecItemNotFound : errSecSuccess
        }
        #expect(removed == [one, two, three])
        #expect(kinds == [kSecClassInternetPassword, kSecClassInternetPassword, kSecClassGenericPassword].map { $0 as String })

        // A Keychain that cannot be read: it throws with nothing removed.
        removed = []
        #expect(throws: EraseEverything.Failure.keychain(errSecInteractionNotAllowed)) {
            try EraseEverything.forget(queries, find: { _ in (errSecInteractionNotAllowed, []) }) { _, reference in
                removed.append(reference)
                return errSecSuccess
            }
        }
        #expect(removed.isEmpty)

        // An item that will not go: it throws there, and no more is asked for.
        #expect(throws: EraseEverything.Failure.keychain(errSecAuthFailed)) {
            try EraseEverything.forget(queries, find: find) { _, reference in
                removed.append(reference)
                return errSecAuthFailed
            }
        }
        #expect(removed == [one])
    }

    // MARK: the row

    @Test func eraseEverythingIsInSettingsSearchAndIsThePersons() throws {
        let row = try #require(SettingsItem.all.first { $0.id == "erase-everything" })
        #expect(row.title == "Erase Everything" && row.page == .privacy)
        #expect(SettingsItem.all.filter { $0.id == row.id }.count == 1)
        // Found by its name and by what a person might call it.
        for query in ["Erase Everything", "erase", "start over", "reset", "wipe"] {
            #expect(row.score(query) != nil, "\(query)")
            #expect(SettingsResult.search(query).rows.contains(.item(row)), "\(query)")
        }
        // The person's alone: no agent and no automation presses it.
        #expect(NativeActions.controlled.contains(row.id))
        #expect(NativeActions.classification(row) == "user_only")
        #expect(!NativeSetting.all.contains { $0.id == row.id })
    }
}
