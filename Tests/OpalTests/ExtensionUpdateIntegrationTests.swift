import AppKit
import Foundation
import Testing
@testable import Opal

@Suite(.serialized)
@MainActor
struct ExtensionUpdateIntegrationTests {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/crx-update")
    }

    @Test func failedStartupCheckDoesNotCountAsSuccess() async throws {
        try #require(Store.testing && Store.world != "test")
        _ = NSApplication.shared
        let owner = Extensions.of(signIn: UUID())
        try #require(owner.installed.isEmpty)
        let package = try Data(contentsOf: fixtures.appendingPathComponent("before.crx"))
        let id = try Crx.id(inPackage: package)
        let staged = Extensions.folder.appendingPathComponent("c2-startup-\(UUID().uuidString)")
        try Crx.unpack(try Crx.verifiedZip(package, id: id), into: staged)
        try await owner.admit(staged, as: id, fromStore: true, finalFolder: Extensions.folder(for: id), confirm: false, quiet: true,
                              synced: .init(enabled: false, pinned: false, allowed: []))
        defer { owner.remove(id); owner.shutDown() }
        let last = Date().addingTimeInterval(-86400)
        Store.settings.set(last, forKey: "extensions.checked")
        URLProtocol.registerClass(C2FailureProtocol.self)
        defer { URLProtocol.unregisterClass(C2FailureProtocol.self) }
        owner.checkForUpdates()
        // The old code overwrote success synchronously, before any network answer.
        #expect(Store.settings.object(forKey: "extensions.checked") as? Date == last)
        _ = try await Loaded.until(5) { Store.settings.object(forKey: "extensions.retry") != nil }
        #expect(Store.settings.object(forKey: "extensions.checked") as? Date == last)
        let retry = try #require(Store.settings.object(forKey: "extensions.retry") as? Date)
        #expect(retry.timeIntervalSinceNow > 3500 && retry.timeIntervalSinceNow < 3700)
    }

    private func installBefore(enabled: Bool = false, fixture: String = "before") async throws -> (Extensions, Installed) {
        try #require(Store.testing && Store.world != "test")
        _ = NSApplication.shared
        let owner = Extensions.of(signIn: UUID())
        try #require(owner.installed.isEmpty)
        let package = try Data(contentsOf: fixtures.appendingPathComponent(fixture + ".crx"))
        let id = try Crx.id(inPackage: package)
        let staged = Extensions.folder.appendingPathComponent("c2-before-\(UUID().uuidString)")
        try Crx.unpack(try Crx.verifiedZip(package, id: id), into: staged)
        try await owner.admit(staged, as: id, fromStore: true, finalFolder: Extensions.folder(for: id), confirm: false, quiet: true,
                              synced: .init(enabled: enabled, pinned: false, allowed: fixture == "runtime-before" ? ["site:https://example.invalid/*"] : []))
        return (owner, try #require(owner.installed.first))
    }

    private func session(id: String, package: Data, version: String = "2.0", beforePackage: (@MainActor () -> Void)? = nil) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [C2UpdateProtocol.self]
        C2UpdateProtocol.respond = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            if query?.contains(where: { $0.name == "response" && $0.value == "updatecheck" }) == true {
                return Data("<gupdate><app appid='\(id)'><updatecheck status='ok' version='\(version)'/></app></gupdate>".utf8)
            }
            beforePackage?()
            return package
        }
        return URLSession(configuration: config)
    }

    @Test func outOfDateSyntheticExtensionTakesVerifiedPackage() async throws {
        let (owner, item) = try await installBefore(enabled: true)
        let package = try Data(contentsOf: fixtures.appendingPathComponent("after.crx"))
        let network = session(id: item.id, package: package)
        defer { network.invalidateAndCancel(); owner.remove(item.id); owner.shutDown(); C2UpdateProtocol.respond = nil }
        let oldContext = try #require(owner.contexts[item.id])
        #expect(await owner.update(item, session: network))
        #expect(owner.contexts[item.id]?.isLoaded == true)
        #expect(owner.contexts[item.id] !== oldContext)
        #expect(owner.installed.first?.version == "2.0")
        #expect(owner.installed.first?.enabled == true)
        let manifest = try Data(contentsOf: Extensions.folder(for: item.id).appendingPathComponent("manifest.json"))
        #expect((try JSONSerialization.jsonObject(with: manifest) as? [String: Any])?["version"] as? String == "2.0")
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: Extensions.folder.path)).contains { $0.hasPrefix(".update-") })
    }

    @Test func damagedPackageRetainsInstalledVersionForRetry() async throws {
        let (owner, item) = try await installBefore()
        var package = try Data(contentsOf: fixtures.appendingPathComponent("after.crx"))
        package[package.count - 1] ^= 1
        let network = session(id: item.id, package: package)
        defer { network.invalidateAndCancel(); owner.remove(item.id); owner.shutDown(); C2UpdateProtocol.respond = nil }
        #expect(!(await owner.update(item, session: network)))
        #expect(owner.installed.first?.version == "1.0")
        #expect(FileManager.default.fileExists(atPath: Extensions.folder(for: item.id).appendingPathComponent("manifest.json").path))
    }

    @Test func declinedPermissionGrowthKeepsOldVersion() async throws {
        let (owner, item) = try await installBefore()
        let package = try Data(contentsOf: fixtures.appendingPathComponent("more.crx"))
        let network = session(id: item.id, package: package, version: "3.0")
        owner.answerForTests = false
        defer { owner.answerForTests = nil; network.invalidateAndCancel(); owner.remove(item.id); owner.shutDown(); C2UpdateProtocol.respond = nil }
        #expect(await owner.update(item, session: network))
        #expect(owner.installed.first?.version == "1.0")
        for _ in 0..<1000 where owner.asked.isEmpty { await Task.yield() }
        #expect(!owner.asked.isEmpty)
        #expect(owner.installed.first?.permissions == [])
    }

    @Test func removedInstallIsNotResurrectedByPendingDownload() async throws {
        let (owner, item) = try await installBefore()
        let package = try Data(contentsOf: fixtures.appendingPathComponent("after.crx"))
        let network = session(id: item.id, package: package, beforePackage: { owner.remove(item.id) })
        defer { network.invalidateAndCancel(); owner.shutDown(); C2UpdateProtocol.respond = nil }
        #expect(await owner.update(item, session: network))
        #expect(owner.installed.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: Extensions.folder(for: item.id).path))
    }

    @Test func failedWebKitReloadRestoresWorkingVersionAndRetries() async throws {
        let (owner, item) = try await installBefore(enabled: true, fixture: "runtime-before")
        try #require(owner.contexts[item.id]?.isLoaded == true)
        try #require(item.wants == nil)
        let package = try Data(contentsOf: fixtures.appendingPathComponent("runtime-after.crx"))
        let network = session(id: item.id, package: package)
        let defaults = try #require(UserDefaults(suiteName: "app.opal.c2.rollback.\(UUID().uuidString)"))
        let scheduler = ExtensionUpdates(settings: defaults)
        defer {
            scheduler.clock?.invalidate()
            network.invalidateAndCancel()
            owner.remove(item.id)
            owner.shutDown()
            C2UpdateProtocol.respond = nil
        }
        scheduler.check { await owner.update(item, session: network) }
        await scheduler.round?.value
        #expect(defaults.object(forKey: "extensions.checked") == nil)
        #expect(defaults.object(forKey: "extensions.retry") is Date)
        #expect(owner.installed.first?.version == "1.0")
        #expect(owner.installed.first?.enabled == true)
        #expect(owner.contexts[item.id]?.isLoaded == true)
        let manifest = try Data(contentsOf: Extensions.folder(for: item.id).appendingPathComponent("manifest.json"))
        #expect((try JSONSerialization.jsonObject(with: manifest) as? [String: Any])?["version"] as? String == "1.0")
    }

    @Test func failedRenameLeavesLiveOldContextAndFilesUntouched() async throws {
        let (owner, item) = try await installBefore(enabled: true)
        let old = try #require(owner.contexts[item.id])
        defer { owner.remove(item.id); owner.shutDown() }
        let missing = Extensions.folder.appendingPathComponent("c2-missing-\(UUID().uuidString)")
        #expect(throws: (any Error).self) { try ExtensionUpdateFiles.replace(missing, at: Extensions.folder(for: item.id)) }
        #expect(owner.contexts[item.id] === old)
        #expect(old.isLoaded)
        #expect(owner.installed.first?.version == "1.0")
        #expect(FileManager.default.fileExists(atPath: Extensions.folder(for: item.id).appendingPathComponent("manifest.json").path))
    }

    @Test(arguments: [false, true])
    func staleConsentCannotRestoreRemovedOrReplacedInstall(replace: Bool) async throws {
        try #require(Questions.shared.current == nil)
        let (owner, item) = try await installBefore()
        let package = try Data(contentsOf: fixtures.appendingPathComponent("more.crx"))
        let network = session(id: item.id, package: package, version: "3.0")
        defer {
            Questions.shared.answer(false)
            network.invalidateAndCancel()
            owner.remove(item.id)
            owner.shutDown()
            C2UpdateProtocol.respond = nil
        }
        #expect(await owner.update(item, session: network))
        for _ in 0..<1000 where Questions.shared.current == nil { await Task.yield() }
        let question = try #require(Questions.shared.current)
        let asked = owner.asked.count
        #expect(await owner.update(item, session: network))
        #expect(owner.asked.count == asked)
        #expect(Questions.shared.current?.id == question.id)
        owner.remove(item.id)
        if replace {
            let replacement = try Data(contentsOf: fixtures.appendingPathComponent("after.crx"))
            let staged = Extensions.folder.appendingPathComponent("c2-replacement-\(UUID().uuidString)")
            try Crx.unpack(try Crx.verifiedZip(replacement, id: item.id), into: staged)
            try await owner.admit(staged, as: item.id, fromStore: true, finalFolder: Extensions.folder(for: item.id),
                                  confirm: false, quiet: true, synced: .init(enabled: false, pinned: false, allowed: []))
        }
        Questions.shared.answer(true)
        func stagedRemains() -> Bool {
            ((try? FileManager.default.contentsOfDirectory(atPath: Extensions.folder.path)) ?? [])
                .contains { $0.hasPrefix(".update-" + item.id) }
        }
        for _ in 0..<1000 where stagedRemains() { await Task.yield() }
        #expect(!stagedRemains())
        #expect(owner.installed.first?.version == (replace ? "2.0" : nil))
        #expect(FileManager.default.fileExists(atPath: Extensions.folder(for: item.id).path) == replace)
    }

}

private final class C2FailureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "clients2.google.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("Unavailable".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class C2UpdateProtocol: URLProtocol {
    static var respond: (@MainActor (URLRequest) -> Data)?
    private var pending: Task<Void, Never>?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "clients2.google.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        pending = Task { @MainActor in
            guard let body = Self.respond?(request) else { return }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { pending?.cancel() }
}
