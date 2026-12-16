import AppKit
import Testing
import WebKit
@testable import Opal

// Downloads that survive a quit and a network gone quiet (E1): real
// WKDownloads from a loopback server (DownloadHTTPFixture), through the real
// Browser delegate, Hoard and the records on disk (DownloadResume.swift).
// The cases follow Vane's DownloadReliabilityTests and DownloadWebKitTests,
// Copyright (c) 2026 Nuh Naci Kusculu, MIT (THIRD_PARTY_NOTICES.md).
@MainActor @Suite(.serialized)
struct DownloadReliabilityTests {
    @MainActor final class World {
        let server: DownloadHTTPFixture
        let browser: Browser
        let root: URL
        let web: WKWebView
        private let old: (URL, Bool, Bool)

        init(store: WKWebsiteDataStore? = nil) async throws {
            try #require(Store.testing)
            _ = NSApplication.shared
            DownloadResumes.load().forEach { DownloadResumes.remove($0.id) }
            server = try DownloadHTTPFixture()
            try await server.ready()
            browser = Self.window()
            root = FileManager.default.temporaryDirectory.appendingPathComponent("download-reliability-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            old = (browser.prefs.downloads, browser.prefs.asksWhereToSave, browser.prefs.tidyDownloads)
            browser.prefs.downloads = root; browser.prefs.asksWhereToSave = false; browser.prefs.tidyDownloads = false
            let configuration = WKWebViewConfiguration()
            if let store { configuration.websiteDataStore = store }
            web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: configuration)
        }

        static func window() -> Browser {
            let browser = Browser(windowID: UUID())
            browser.dropSpare(); browser.lay([]); browser.activeID = nil
            return browser
        }

        /// A download asked for in the page's view, handed to Browser as
        /// any download is (`keep`), its row and its file under way.
        func start(_ path: String = "/file", bytes: Bool = true) async throws -> WKDownload {
            let download: WKDownload = await withCheckedContinuation { done in
                web.startDownload(using: URLRequest(url: server.url(path))) { download in
                    MainActor.assumeIsolated { self.browser.keep(download) }
                    done.resume(returning: download)
                }
            }
            // A cold network process on a busy Mac took over 15 s once.
            try await until("the row", timeout: 45) {
                self.fetch(download.downloadID) != nil || self.landed != nil || self.browser.failedDownloadIDs.contains(download.downloadID)
            }
            if bytes { try await until("bytes", timeout: 45) { download.progress.completedUnitCount > 0 } }
            return download
        }

        func fetch(_ id: UUID) -> Hoard.Fetch? { browser.hoard.fetches.first { $0.id == id } }
        func step(_ id: UUID) -> Hoard.Step? { browser.hoard.meter.steps[id] }
        var row: Hoard.Fetch? { browser.hoard.fetches.first }
        var landed: URL? { browser.loot.kept.first { $0.path.hasPrefix(root.path) }?.url }

        func until(_ what: String, timeout: Double = 20, _ ok: () -> Bool) async throws {
            let end = Date().addingTimeInterval(timeout)
            while !ok() {
                guard Date() < end else {
                    let parts = browser.downloadParts.values.map { "\($0.staging.lastPathComponent):\(DownloadResumes.validFileSize($0.staging) ?? -1)" }
                    Issue.record("Timed out waiting for \(what): rows \(browser.hoard.fetches), steps \(browser.hoard.meter.steps), parts \(parts), requests \(server.requests.count)")
                    throw CancellationError()
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        func close() {
            server.stop()
            browser.discardUnfinishedDownloads()
            for fetch in browser.hoard.fetches { browser.hoard.dismiss(fetch) }
            browser.downloading = []
            browser.dropSpare(); browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.prefs.downloads = old.0; browser.prefs.asksWhereToSave = old.1; browser.prefs.tidyDownloads = old.2
            for keep in browser.loot.kept where keep.path.hasPrefix(root.path) { browser.loot.forget(keep) }
            DownloadResumes.load().forEach { DownloadResumes.remove($0.id) }
            try? FileManager.default.removeItem(at: root)
        }
    }

    // MARK: - surviving a quit

    /// Quit mid-transfer: the download stops for its resume data, which is
    /// on disk with its checksum; the launch cleanup keeps its staging
    /// folder; the next window goes on with it by itself in a helper view,
    /// with a Range request, and the file lands whole.
    @Test func quitThenRelaunchResumesToTheExactBytes() async throws {
        let world = try await World()
        defer { world.close() }
        world.server.held = true
        let download = try await world.start()
        let record = try #require(world.browser.downloadRecords[download.downloadID])
        #expect(record.method == "GET" && record.source == world.server.url())

        world.browser.suspendDownloadsForQuit()
        await withCheckedContinuation { done in DownloadResumes.whenStopped(within: 5) { done.resume() } }
        let saved = try #require(DownloadResumes.load().first)
        #expect(saved.checksum != nil && !saved.paused)
        #expect(saved.got > 0 && saved.got < Int64(world.server.bytes.count))
        #expect(DownloadResumes.blob(for: saved) != nil)
        #expect(FileManager.default.fileExists(atPath: saved.staging))

        // The next launch: its cleanup leaves the staging folder alone.
        let stale = Browser.downloadPartsFolder.appendingPathComponent("999999.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stale) }
        let leftovers = DownloadFile.leftovers(in: Browser.downloadPartsFolder, keeping: DownloadResumes.stagingFolders())
        #expect(!leftovers.contains { $0.standardizedFileURL.path == saved.stagingURL.deletingLastPathComponent().standardizedFileURL.path })
        #expect(leftovers.contains { $0.lastPathComponent == stale.lastPathComponent })

        // The old window and its download are gone, as with the process.
        world.browser.downloading = []
        let next = World.window()
        next.prefs.downloads = world.root
        defer {
            for fetch in next.hoard.fetches { next.hoard.dismiss(fetch) }
            next.dropSpare(); next.dozing?.invalidate(); next.stuck.timer?.invalidate(); next.pressure?.cancel()
            for keep in next.loot.kept where keep.path.hasPrefix(world.root.path) { next.loot.forget(keep) }
        }
        let ranges = world.server.rangeRequests.count
        world.server.held = false
        next.adoptDownloadRecords()
        #expect(next.hoard.fetches.count == 1)
        try await world.until("the file in", timeout: 45) {
            next.loot.kept.contains { $0.path.hasPrefix(world.root.path) }
        }
        let file = try #require(next.loot.kept.first { $0.path.hasPrefix(world.root.path) }?.url)
        #expect(try Data(contentsOf: file) == world.server.bytes)
        #expect(world.server.rangeRequests.count > ranges, "It went on from where it stopped")
        #expect(DownloadResumes.load().isEmpty, "Its record goes once it lands")
        #expect(!FileManager.default.fileExists(atPath: saved.stagingURL.deletingLastPathComponent().path))
        #expect(next.hoard.fetches.isEmpty)
    }

    /// A tab coming back at launch can ask for a file before last run's
    /// records are adopted: it must not take the name a record lands under,
    /// and both land whole under names of their own.
    @Test(arguments: [true, false])
    func downloadAtLaunchKeepsOffARecord(readAtLaunch: Bool) async throws {
        let world = try await World()
        defer { world.close() }
        world.server.held = true
        _ = try await world.start()
        world.browser.suspendDownloadsForQuit()
        await withCheckedContinuation { done in DownloadResumes.whenStopped(within: 5) { done.resume() } }
        world.browser.downloading = []
        let failures = Store.file("download-failures.jsonl")
        try? FileManager.default.removeItem(at: failures)

        // The next launch, as Links does before any window.
        let lastRun = Browser.holdRecordedDestinations()
        #expect(lastRun.count == 1)
        let next = World.window()
        next.prefs.downloads = world.root
        defer {
            for fetch in next.hoard.fetches { next.hoard.dismiss(fetch) }
            next.dropSpare(); next.dozing?.invalidate(); next.stuck.timer?.invalidate(); next.pressure?.cancel()
            for keep in next.loot.kept where keep.path.hasPrefix(world.root.path) { next.loot.forget(keep) }
        }
        // Slower than the rest of the record's file, so the record lands first.
        let tab = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let fresh: WKDownload = await withCheckedContinuation { done in
            tab.startDownload(using: URLRequest(url: world.server.url())) { download in
                MainActor.assumeIsolated { next.keep(download) }
                done.resume(returning: download)
            }
        }
        try await world.until("the fresh one named", timeout: 45) { next.downloadFiles[fresh.downloadID] != nil }
        #expect(DownloadResumes.load().count == 2, "The fresh one has a record of its own")
        next.adoptDownloadRecords(readAtLaunch ? lastRun : nil)
        world.server.held = false
        try await world.until("both in", timeout: 60) {
            next.loot.kept.filter { $0.path.hasPrefix(world.root.path) }.count == 2
                || next.failedDownloadIDs.contains(fresh.downloadID)
        }
        let failed = (try? String(contentsOf: failures, encoding: .utf8)) ?? ""
        #expect(!next.failedDownloadIDs.contains(fresh.downloadID), "The fresh one failed: \(failed)")
        let landed = next.loot.kept.filter { $0.path.hasPrefix(world.root.path) }.map(\.url)
        #expect(Set(landed.map(\.lastPathComponent)).count == landed.count)
        for file in landed { #expect(try Data(contentsOf: file) == world.server.bytes, "\(file.lastPathComponent)") }
    }

    /// Paused on purpose (an extension's pause) before the quit: it comes
    /// back paused and waits for Resume.
    @Test func pausedOnPurposeComesBackPaused() async throws {
        let world = try await World()
        defer { world.close() }
        world.server.held = true
        let download = try await world.start()
        #expect(await world.browser.hoard.pause(download))
        let saved = try #require(DownloadResumes.load().first)
        #expect(saved.paused && saved.checksum != nil)
        world.browser.downloading = []
        let next = World.window()
        defer { for fetch in next.hoard.fetches { next.hoard.dismiss(fetch) }; next.dropSpare() }
        next.adoptDownloadRecords()
        let row = try #require(next.hoard.fetches.first)
        #expect(row.failed && row.paused && next.hoard.canResume(row.id))
        try await Task.sleep(for: .milliseconds(300))
        #expect(world.server.rangeRequests.isEmpty, "Nothing asked for until Resume")
    }

    /// Damaged or missing resume data is never handed to WebKit: the row
    /// comes back failed, its piece gone, Try Again from the top.
    @Test func damagedResumeDataComesBackAsTryAgain() async throws {
        let world = try await World()
        defer { world.close() }
        world.server.held = true
        let download = try await world.start()
        world.browser.suspendDownloadsForQuit()
        await withCheckedContinuation { done in DownloadResumes.whenStopped(within: 5) { done.resume() } }
        let saved = try #require(DownloadResumes.load().first)
        _ = download
        // A valid header, the rest torn (Vane's damaged archive case).
        try (Data("bplist00".utf8) + Data(repeating: 0, count: 64)).write(to: DownloadResumes.blobURL(saved.id))
        world.browser.downloading = []
        let next = World.window()
        defer { for fetch in next.hoard.fetches { next.hoard.dismiss(fetch) }; next.dropSpare() }
        next.adoptDownloadRecords()
        let row = try #require(next.hoard.fetches.first)
        #expect(row.failed && !row.paused && !next.hoard.canResume(row.id))
        #expect(!FileManager.default.fileExists(atPath: saved.staging))
        // Try Again, a plain GET, asks for it again from the top.
        world.server.held = false
        next.hoard.retry(row)
        try await world.until("the file in", timeout: 45) { next.loot.kept.contains { $0.path.hasPrefix(world.root.path) } }
        let file = try #require(next.loot.kept.first { $0.path.hasPrefix(world.root.path) }?.url)
        #expect(try Data(contentsOf: file) == world.server.bytes)
        for keep in next.loot.kept where keep.path.hasPrefix(world.root.path) { next.loot.forget(keep) }
    }

    // MARK: - a network gone quiet

    /// No bytes for a while: Stalled. They come again: not, and the file
    /// lands whole.
    @Test func quietConnectionShowsStalledThenGoesOn() async throws {
        let world = try await World()
        defer { world.close(); Hoard.stallAfter = 10 }
        Hoard.stallAfter = 1
        world.server.held = true
        let download = try await world.start()
        try await world.until("Stalled", timeout: 10) { world.fetch(download.downloadID)?.stalled == true }
        let stalled = try #require(world.fetch(download.downloadID))
        let step = world.step(download.downloadID) ?? Hoard.Step()
        #expect(LibraryDownloads.said(stalled, step: step).hasPrefix("Stalled"))
        #expect(HoardList.said(stalled, step: step).hasPrefix("Stalled"))
        world.server.held = false
        try await world.until("going again") { world.fetch(download.downloadID)?.stalled == false }
        try await world.until("the file in", timeout: 30) { world.landed != nil }
        #expect(try Data(contentsOf: try #require(world.landed)) == world.server.bytes)
    }

    // MARK: - what may be published

    /// A server that refuses the rest (416) leaves WebKit an empty file it
    /// calls finished: never published, the row failed (Vane).
    @Test func rejectedRangeNeverCompletes() async throws {
        let world = try await World()
        defer { world.close() }
        world.server.held = true
        let download = try await world.start()
        #expect(await world.browser.hoard.pause(download))
        world.server.rejectRanges = true
        world.server.held = false
        let row = try #require(world.row)
        world.browser.hoard.retry(row)
        try await world.until("the 416") { !world.server.rangeRequests.isEmpty }
        try await world.until("failed", timeout: 30) { world.row?.failed == true }
        #expect(world.landed == nil)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: world.root.path))?.isEmpty ?? true,
                "Nothing at the destination: \(String(describing: try? FileManager.default.contentsOfDirectory(atPath: world.root.path)))")
    }

    /// A connection cut with no validators: no resume data, no piece left,
    /// nothing published, the row failed and kept for Try Again.
    @Test func cutWithoutResumeDataNeverCompletes() async throws {
        let world = try await World()
        defer { world.close() }
        world.server.offersValidators = false
        world.server.supportsRanges = false
        world.server.disconnectAfter = 65536
        let download = try await world.start(bytes: false)
        try await world.until("failed", timeout: 30) { world.fetch(download.downloadID)?.failed == true }
        #expect(world.landed == nil)
        #expect(!world.browser.hoard.canResume(download.downloadID))
        let saved = try #require(DownloadResumes.load().first)
        #expect(saved.checksum == nil)
        #expect(!FileManager.default.fileExists(atPath: saved.staging))
    }

    /// The size check must not refuse what WebKit wrote whole: a gzip body,
    /// and one with no length.
    @Test(arguments: ["gzip", "unknown"])
    func encodedAndUnknownLengthLandWhole(_ kind: String) async throws {
        let world = try await World()
        defer { world.close() }
        if kind == "gzip" { world.server.encodedBody = try Self.gzip() } else { world.server.omitLength = true }
        _ = try await world.start(bytes: false)
        try await world.until("the file in", timeout: 30) { world.landed != nil }
        #expect(try Data(contentsOf: try #require(world.landed)) == world.server.bytes)
    }

    /// Where a redirect took it is kept in its record.
    @Test func redirectIsRecorded() async throws {
        let world = try await World()
        defer { world.close() }
        world.server.held = true
        let download = try await world.start("/redirect")
        let record = try #require(world.browser.downloadRecords[download.downloadID])
        #expect(record.source == world.server.url("/redirect"))
        #expect(record.transfer == world.server.url("/file"))
    }

    /// A private window's download never has a record on disk.
    @Test func privateDownloadHasNoRecord() async throws {
        let world = try await World(store: .nonPersistent())
        defer { world.close() }
        world.server.held = true
        let download: WKDownload = await withCheckedContinuation { done in
            world.web.startDownload(using: URLRequest(url: world.server.url())) { download in
                MainActor.assumeIsolated { world.browser.keep(download) }
                done.resume(returning: download)
            }
        }
        try await world.until("named") { world.browser.downloadParts[download.downloadID] != nil }
        #expect(world.browser.downloadRecords.isEmpty)
        #expect(DownloadResumes.load().isEmpty)
        #expect(world.browser.hoard.fetches.isEmpty)
    }

    /// The fixture's bytes, gzipped by the system's own gzip.
    static func gzip() throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gzip-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = folder.appendingPathComponent("body")
        try Data((0..<262144).map { UInt8($0 % 251) }).write(to: plain)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-n", plain.path]
        try process.run()
        process.waitUntilExit()
        return try Data(contentsOf: folder.appendingPathComponent("body.gz"))
    }
}

/// The records and checks on their own, no WebKit.
@MainActor @Suite
struct DownloadResumeTests {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("download-resume-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func record(_ root: URL) -> DownloadResume {
        DownloadResume(id: UUID(), name: "file.bin", from: "example.invalid",
                       staging: root.appendingPathComponent("1.x/transfer").path,
                       destination: root.appendingPathComponent("file.bin").path,
                       source: URL(string: "https://example.invalid/file.bin"))
    }

    private func plist() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["NSURLSessionResumeBytesReceived": 3], format: .binary, options: 0)
    }

    @Test func recordAndBlobRoundTripWithChecksum() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let blob = try plist()
        let saved = DownloadResumes.save(record(root), resumeData: blob, in: root)
        #expect(saved.checksum == DownloadResumes.checksum(blob))
        let loaded = try #require(DownloadResumes.load(in: root).first)
        #expect(loaded == saved)
        #expect(DownloadResumes.blob(for: loaded, in: root) == blob)
        // A blob that isn't the one the record vouches for is never used.
        try Data("other".utf8).write(to: DownloadResumes.blobURL(saved.id, in: root))
        #expect(DownloadResumes.blob(for: loaded, in: root) == nil)
        DownloadResumes.remove(saved.id, in: root)
        #expect(DownloadResumes.load(in: root).isEmpty)
    }

    @Test func noResumeDataClearsTheChecksumAndBlob() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let saved = DownloadResumes.save(record(root), resumeData: try plist(), in: root)
        let cleared = DownloadResumes.save(saved, resumeData: nil, in: root)
        #expect(cleared.checksum == nil)
        #expect(!FileManager.default.fileExists(atPath: DownloadResumes.blobURL(saved.id, in: root).path))
    }

    @Test func damagedOrMissingResumeDataIsRefused() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("transfer")
        try Data([1, 2, 3]).write(to: staging)
        #expect(DownloadResumes.resumeBlocker(staging: staging, resumeData: nil) != nil)
        #expect(DownloadResumes.resumeBlocker(staging: staging, resumeData: Data("bplist00".utf8) + Data(repeating: 0, count: 64)) != nil)
        #expect(DownloadResumes.resumeBlocker(staging: staging, resumeData: Data("bplist00invalid".utf8)) != nil)
        #expect(DownloadResumes.resumeBlocker(staging: staging, resumeData: try plist()) == nil)
        // The piece gone, or a folder in its place.
        #expect(DownloadResumes.resumeBlocker(staging: root.appendingPathComponent("gone"), resumeData: try plist()) != nil)
        #expect(DownloadResumes.resumeBlocker(staging: root, resumeData: try plist()) != nil)
    }

    @Test func publishingChecksTheSize() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("staged")
        try Data(repeating: 7, count: 100).write(to: file)
        #expect(DownloadResumes.publishBlocker(file, expected: 100, before: 0) == nil)
        #expect(DownloadResumes.publishBlocker(file, expected: 0, before: 50) == nil)
        #expect(DownloadResumes.publishBlocker(file, expected: 200, before: 0) != nil)
        // A 416's empty file after a resume.
        try Data().write(to: file)
        #expect(DownloadResumes.publishBlocker(file, expected: 0, before: 50) != nil)
        #expect(DownloadResumes.publishBlocker(file, expected: 0, before: 0) == nil)
        // Not a file at all.
        #expect(DownloadResumes.publishBlocker(root, expected: 0, before: 0) != nil)
    }

    @Test func launchCleanupKeepsWhatARecordPointsTo() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        let kept = root.appendingPathComponent("999998.\(UUID().uuidString)")
        let stale = root.appendingPathComponent("999997.\(UUID().uuidString)")
        for folder in [kept, stale] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let leftovers = DownloadFile.leftovers(in: root, keeping: [kept.standardizedFileURL.path])
        #expect(leftovers.map(\.lastPathComponent) == [stale.lastPathComponent])
    }

    @Test func httpsNeverRedirectsToPlainHTTP() {
        let secure = URL(string: "https://example.com/file")
        #expect(WebKitDownloadEvents.redirectAllowed(from: secure, to: URL(string: "https://cdn.example.com/file")))
        #expect(!WebKitDownloadEvents.redirectAllowed(from: secure, to: URL(string: "http://cdn.example.com/file")))
        #expect(WebKitDownloadEvents.redirectAllowed(from: secure, to: URL(string: "http://127.0.0.1:8080/file")))
        #expect(WebKitDownloadEvents.redirectAllowed(from: URL(string: "http://example.com/a"), to: URL(string: "http://example.com/b")))
        #expect(!WebKitDownloadEvents.redirectAllowed(from: secure, to: nil))
    }

    @Test func onlyPlainGetsAreAskedAgainFromTheTop() throws {
        let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
        var get = record(root)
        #expect(get.replayable)
        get.method = "POST"
        #expect(!get.replayable)
        var blob = record(root)
        blob.source = URL(string: "blob:https://example.invalid/id")
        #expect(!blob.replayable)
    }

    @Test func stalledRowsSaySo() {
        var fetch = Hoard.Fetch(id: UUID(), name: "file.bin", from: "example.com")
        fetch.stalled = true
        let step = Hoard.Step(fraction: 0.25, got: 2_000_000, total: 8_000_000)
        #expect(LibraryDownloads.said(fetch, step: step) == "Stalled, 2 of 8 MB")
        #expect(HoardList.said(fetch, step: step).hasPrefix("Stalled · "))
        fetch.stalled = false
        #expect(!LibraryDownloads.said(fetch, step: step).hasPrefix("Stalled"))
    }
}
