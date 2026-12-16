import Foundation
import Testing
@testable import Opal

@Suite(.serialized)
@MainActor
struct ExtensionUpdateTests {
    private let id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

    @Test func chromeRequestCarriesOneEncodedExtensionQuery() throws {
        let request = try #require(Crx.updateCheckRequest(id: id, version: "1.2.3"))
        let url = try #require(request.url)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query["response"] == "updatecheck")
        #expect(query["prod"] == "chromecrx")
        #expect(query["os"] == "mac")
        #expect(query["acceptformat"] == "crx3")
        #expect(query["x"] == "id=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa&v=1.2.3&installsource=ondemand&installedby=internal&uc")
        #expect(query["v"] == nil)
        #expect(parts.percentEncodedQuery?.contains("%26v%3D1.2.3%26") == true)
        #expect(request.value(forHTTPHeaderField: "X-Goog-Update-Interactivity") == "fg")
        #expect(request.value(forHTTPHeaderField: "X-Goog-Update-AppId") == id)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test func manifestReadsOnlyMatchingAppAndRejectsBrokenReplies() throws {
        let data = Data("<?xml version='1.0'?><gupdate><app appid='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'><updatecheck status='ok' version='99'/></app><app appid='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'><updatecheck status='ok' version='2.0'/></app></gupdate>".utf8)
        #expect(try ExtensionUpdateManifest.version(in: data, id: id, current: "1.0") == "2.0")
        #expect(try ExtensionUpdateManifest.version(in: data, id: id, current: "2.0") == nil)
        #expect(try ExtensionUpdateManifest.version(in: data, id: id, current: "3.0") == nil)
        let unchanged = Data("<gupdate><app appid='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' status='ok'><updatecheck status='noupdate'/></app></gupdate>".utf8)
        #expect(try ExtensionUpdateManifest.version(in: unchanged, id: id, current: "1") == nil)
        for text in ["", "<gupdate>", "<gupdate><app appid='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'><updatecheck status='ok'/></app></gupdate>", "<gupdate><app appid='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'><updatecheck status='broken'/></app></gupdate>"] {
            #expect(throws: (any Error).self) { try ExtensionUpdateManifest.version(in: Data(text.utf8), id: id, current: "1") }
        }
    }

    @Test func recentStartupStillSchedulesLaterChecks() async throws {
        let defaults = try #require(UserDefaults(suiteName: "app.opal.c2.\(UUID().uuidString)"))
        var now = Date(timeIntervalSince1970: 1_000_000)
        defaults.set(now, forKey: "extensions.checked")
        let scheduler = ExtensionUpdates(settings: defaults, now: { now })
        defer { scheduler.clock?.invalidate() }
        var rounds = 0
        scheduler.check { rounds += 1; return true }
        let clock = try #require(scheduler.clock)
        #expect(clock.isValid)
        #expect(clock.timeInterval == 3600)
        #expect(rounds == 0)
        scheduler.check { rounds += 1; return true }
        #expect(scheduler.clock === clock)
        now = now.addingTimeInterval(3600)
        clock.fire()
        await scheduler.round?.value
        #expect(rounds == 1)
        #expect(defaults.object(forKey: "extensions.checked") as? Date == now)
        clock.fire()
        await scheduler.round?.value
        #expect(rounds == 1)
        now = now.addingTimeInterval(3600)
        clock.fire()
        await scheduler.round?.value
        #expect(rounds == 2, "Successful network rounds must repeat hourly")
    }

    @Test func failedRoundKeepsLastSuccessAndRetriesWithBackoff() async throws {
        let defaults = try #require(UserDefaults(suiteName: "app.opal.c2.\(UUID().uuidString)"))
        var now = Date(timeIntervalSince1970: 1_000_000)
        let last = now.addingTimeInterval(-86400)
        defaults.set(last, forKey: "extensions.checked")
        let scheduler = ExtensionUpdates(settings: defaults, now: { now })
        defer { scheduler.clock?.invalidate() }
        var rounds = 0
        for delay in [3600.0, 7200, 14400, 28800, 57600, 72000, 72000] {
            scheduler.check { rounds += 1; return false }
            await scheduler.round?.value
            #expect(defaults.object(forKey: "extensions.checked") as? Date == last)
            let retry = try #require(defaults.object(forKey: "extensions.retry") as? Date)
            #expect(retry.timeIntervalSince(now) == delay)
            let count = rounds
            scheduler.check { rounds += 1; return false }
            #expect(rounds == count)
            now = retry
        }
        scheduler.check { rounds += 1; return true }
        await scheduler.round?.value
        #expect(defaults.object(forKey: "extensions.checked") as? Date == now)
        #expect(defaults.object(forKey: "extensions.retry") == nil)
        #expect(defaults.object(forKey: "extensions.failures") == nil)
    }

    @Test func pendingRoundAndExtensionShareOneFailure() async throws {
        let defaults = try #require(UserDefaults(suiteName: "app.opal.c2.\(UUID().uuidString)"))
        let scheduler = ExtensionUpdates(settings: defaults)
        defer { scheduler.clock?.invalidate() }
        var answer: CheckedContinuation<Bool, Never>?
        var calls = 0
        scheduler.check {
            await scheduler.updating("synthetic") {
                calls += 1
                return await withCheckedContinuation { answer = $0 }
            }
        }
        for _ in 0..<1000 where answer == nil { await Task.yield() }
        try #require(answer != nil)
        scheduler.check { calls += 1; return true }
        var attached = false
        let other = Task {
            attached = true
            return await scheduler.updating("synthetic") { calls += 1; return true }
        }
        for _ in 0..<1000 where !attached { await Task.yield() }
        try #require(attached)
        answer?.resume(returning: false)
        #expect(!(await other.value))
        await scheduler.round?.value
        #expect(calls == 1)
        #expect(defaults.object(forKey: "extensions.checked") == nil)
        #expect(defaults.object(forKey: "extensions.retry") is Date)
    }

    @Test func pendingConsentDoesNotDelayOtherHourlyUpdates() async throws {
        let defaults = try #require(UserDefaults(suiteName: "app.opal.c2.\(UUID().uuidString)"))
        var now = Date()
        let scheduler = ExtensionUpdates(settings: defaults, now: { now })
        defer { scheduler.clock?.invalidate() }
        var answer: CheckedContinuation<Void, Never>?
        var finished = false
        var prompts = 0
        scheduler.check {
            await scheduler.updating("permission") {
                prompts += 1
                scheduler.deferForConsent("permission") {
                    await withCheckedContinuation { answer = $0 }
                    finished = true
                }
                return true
            }
        }
        await scheduler.round?.value
        for _ in 0..<1000 where answer == nil { await Task.yield() }
        try #require(answer != nil)
        now = now.addingTimeInterval(3600)
        var other = 0
        scheduler.check {
            let held = await scheduler.updating("permission") { prompts += 1; return true }
            let checked = await scheduler.updating("other") { other += 1; return true }
            return held && checked
        }
        await scheduler.round?.value
        #expect(prompts == 1)
        #expect(other == 1)
        #expect(!finished)
        answer?.resume()
        for _ in 0..<1000 where !finished { await Task.yield() }
        #expect(finished)
    }

    @Test func deferredFailureBackoffSurvivesPendingRoundSuccess() async throws {
        let defaults = try #require(UserDefaults(suiteName: "app.opal.c2.\(UUID().uuidString)"))
        let scheduler = ExtensionUpdates(settings: defaults)
        defer { scheduler.clock?.invalidate() }
        var answer: CheckedContinuation<Bool, Never>?
        scheduler.check { await withCheckedContinuation { answer = $0 } }
        for _ in 0..<1000 where answer == nil { await Task.yield() }
        try #require(answer != nil)
        scheduler.failed()
        let retry = try #require(defaults.object(forKey: "extensions.retry") as? Date)
        answer?.resume(returning: true)
        await scheduler.round?.value
        #expect(defaults.object(forKey: "extensions.retry") as? Date == retry)
        #expect(defaults.object(forKey: "extensions.checked") == nil)
        #expect(defaults.integer(forKey: "extensions.failures") == 1)
    }

    @Test func atomicSwapKeepsOldFolderUntilCallerReleasesIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("c2-swap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("installed")
        let staged = root.appendingPathComponent("staged")
        for (folder, version) in [(old, "1"), (staged, "2")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(version.utf8).write(to: folder.appendingPathComponent("version"))
        }
        try ExtensionUpdateFiles.replace(staged, at: old)
        #expect(try String(contentsOf: old.appendingPathComponent("version"), encoding: .utf8) == "2")
        #expect(try String(contentsOf: staged.appendingPathComponent("version"), encoding: .utf8) == "1")
        #expect(throws: (any Error).self) { try ExtensionUpdateFiles.replace(root.appendingPathComponent("missing"), at: old) }
        #expect(try String(contentsOf: old.appendingPathComponent("version"), encoding: .utf8) == "2")
        let fresh = root.appendingPathComponent("fresh")
        try ExtensionUpdateFiles.replace(staged, at: fresh)
        #expect(try String(contentsOf: fresh.appendingPathComponent("version"), encoding: .utf8) == "1")
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }
}
