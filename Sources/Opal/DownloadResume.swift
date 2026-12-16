import Foundation
import CryptoKit
import WebKit

// A download that outlives Opal: quit with one under way, or lose the
// network for a while, and it goes on from where it stopped.
//
// Each download a person can see (not a private one, not an agent's) has a
// record on disk from the moment its file is named until it lands or is let
// go: where its bytes are staged, where it lands, where it came from, which
// sign-ins asked for it, and, once it has stopped, WebKit's resume data
// beside it with that data's SHA-256. At launch the staging folders records
// point to are kept (`Browser.clearLeftoverDownloads`), the rows come back,
// and each one that wasn't paused on purpose goes on, in a hidden view on
// its own sign-ins (`DownloadHelpers`).
//
// The record, the resume blob kept in a file of its own beside it with its
// checksum, and the checks before WebKit is handed old resume data
// (`resumeBlocker`, `validFileSize`) are adapted from Vane's
// Sources/Vane/Downloads.swift (Record, writeResume, resumeBlocker,
// validFileSize, pauseAll), Copyright (c) 2026 Nuh Naci Kusculu, MIT. See
// THIRD_PARTY_NOTICES.md.

/// One download's record. A string for the method and optional fields
/// throughout: a record a later Opal writes still reads here.
struct DownloadResume: Codable, Equatable, Sendable {
    /// The download's own id (`PageDownload.downloadID`). A resumed one is
    /// a new WebKit download with a new id: the record moves with the row.
    var id: UUID
    var name: String
    /// The host the row says it came from.
    var from: String
    /// WebKit's file, `<pid>.<uuid>/transfer` in DownloadParts.
    var staging: String
    /// Where the finished file goes.
    var destination: String
    /// What was asked for, and where the last redirect took it.
    var source: URL?
    var transfer: URL?
    var method: String = "GET"
    var page: URL?
    var pageTitle: String?
    /// The space whose own sign-ins asked for it; nil for the shared ones.
    var signIn: UUID?
    var got: Int64 = 0
    var total: Int64 = 0
    /// SHA-256 of `<id>.resume`, when there is one.
    var checksum: String?
    /// Stopped on purpose (an extension's pause): it waits to be resumed.
    /// Otherwise it goes on by itself at the next launch.
    var paused = false
    var replacesExisting = false
    var showsPartial = true
    var tidy = false
    var started = Date()

    var stagingURL: URL { URL(fileURLWithPath: staging) }
    var destinationURL: URL { URL(fileURLWithPath: destination) }

    /// Asked again from the top only as it was asked: a plain GET or HEAD.
    /// A form's download (a POST) would send the form again (Search,
    /// FetchEntry.replayable).
    var replayable: Bool { ["GET", "HEAD"].contains(method.uppercased()) && source.map { ["http", "https"].contains($0.scheme?.lowercased() ?? "") } == true }
}

/// The records, one JSON file and at most one resume blob per download,
/// in Opal's folder (`Store.file("DownloadResume")`). A file per download
/// rather than one list: a record changes only when its download stops,
/// and a blob runs from kilobytes into megabytes.
enum DownloadResumes {
    static var folder: URL { Store.file("DownloadResume") }

    static func recordURL(_ id: UUID, in root: URL = folder) -> URL {
        root.appendingPathComponent(id.uuidString + ".json")
    }

    static func blobURL(_ id: UUID, in root: URL = folder) -> URL {
        root.appendingPathComponent(id.uuidString + ".resume")
    }

    @discardableResult
    static func save(_ record: DownloadResume, in root: URL = folder) -> Bool {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(record) else { return false }
        return (try? data.write(to: recordURL(record.id, in: root), options: .atomic)) != nil
    }

    /// The blob written first, then its checksum into the record: a record
    /// never promises data that isn't on disk. False when it couldn't be
    /// kept, and the record then says there is none.
    @discardableResult
    static func save(_ record: DownloadResume, resumeData: Data?, in root: URL = folder) -> DownloadResume {
        var record = record
        let blob = blobURL(record.id, in: root)
        if let resumeData, !resumeData.isEmpty {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            if (try? resumeData.write(to: blob, options: .atomic)) != nil {
                record.checksum = checksum(resumeData)
            } else {
                record.checksum = nil
                try? FileManager.default.removeItem(at: blob)
            }
        } else {
            record.checksum = nil
            try? FileManager.default.removeItem(at: blob)
        }
        save(record, in: root)
        return record
    }

    static func load(in root: URL = folder) -> [DownloadResume] {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let record = try? decoder.decode(DownloadResume.self, from: data),
                  file.deletingPathExtension().lastPathComponent == record.id.uuidString else { return nil }
            return record
        }.sorted { $0.started < $1.started }
    }

    /// The blob, only when it is the one the record vouches for.
    static func blob(for record: DownloadResume, in root: URL = folder) -> Data? {
        guard let expected = record.checksum,
              let data = try? Data(contentsOf: blobURL(record.id, in: root)),
              checksum(data) == expected else { return nil }
        return data
    }

    static func remove(_ id: UUID, in root: URL = folder) {
        try? FileManager.default.removeItem(at: recordURL(id, in: root))
        try? FileManager.default.removeItem(at: blobURL(id, in: root))
    }

    /// The staging folders records still point to: kept at launch.
    static func stagingFolders(in root: URL = folder) -> Set<String> {
        Set(load(in: root).map { $0.stagingURL.deletingLastPathComponent().standardizedFileURL.path })
    }

    static func checksum(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Why a resume can't work, or nil if it can. Damaged binary property
    /// lists are refused without decoding WebKit's private fields; one
    /// whole in form is still only an attempt, and WebKit and the server
    /// decide whether it goes on (Vane, Downloads.resumeBlocker).
    static func resumeBlocker(staging: URL?, resumeData: Data?, fm: FileManager = .default) -> String? {
        guard let data = resumeData, !data.isEmpty else {
            return "The server didn't offer a way to continue this download."
        }
        guard data.count > 8, data.prefix(8) == Data("bplist00".utf8),
              (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] else {
            return "The saved resume data is damaged."
        }
        guard let staging else { return "This download has no file to go on with." }
        guard (try? fm.attributesOfItem(atPath: staging.path)[.type]) as? FileAttributeType == .typeRegular,
              fm.isReadableFile(atPath: staging.path) else {
            return "The partial file was moved or deleted."
        }
        return nil
    }

    /// A path existing is not enough: a folder, an unreadable file or one
    /// of the wrong size can't be called a finished download (Vane,
    /// Downloads.validFileSize).
    static func validFileSize(_ url: URL, expected: Int64? = nil) -> Int64? {
        // A URL keeps what it was told about its file: the size asked for
        // as a download went on must not answer for it once it is in.
        var url = url
        url.removeAllCachedResourceValues()
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize,
              FileManager.default.isReadableFile(atPath: url.path),
              expected == nil || Int64(size) == expected else { return nil }
        return Int64(size)
    }

    /// Why a staged file can't be published: nil when it can. `expected`,
    /// the size the server gave, when it gave one; `before`, the bytes a
    /// resumed download already had. A server that refuses the range (416)
    /// leaves WebKit an empty file it calls finished.
    static func publishBlocker(_ staged: URL, expected: Int64, before: Int64) -> String? {
        guard let size = validFileSize(staged) else { return "The downloaded file is unavailable or unreadable." }
        if expected > 0, size != expected {
            return "The download stopped at \(size) of \(expected) bytes."
        }
        if before > 0, size < before {
            return "The server refused to continue the download."
        }
        return nil
    }

    /// A launch's records: adopted once, by the first window that can.
    @MainActor static var adopted = false
    /// Last run's records, read at launch before any window could start a
    /// download of its own: only these are adopted. A download this run
    /// begins has a record too, and is never taken for one of them.
    @MainActor static var fromLastRun: [DownloadResume]?

    /// While quitting, the downloads still being stopped for their resume
    /// data (`Browser.suspendDownloadsForQuit`).
    @MainActor static var stopping = 0
    @MainActor private static var stopped: [() -> Void] = []

    @MainActor static func stoppingBegan() { stopping += 1 }
    @MainActor static func stoppingEnded() {
        stopping = max(0, stopping - 1)
        guard stopping == 0 else { return }
        let waiting = stopped
        stopped = []
        waiting.forEach { $0() }
    }

    /// `done` once every download stopping for the quit has its resume data
    /// on disk, or `within` seconds, whichever is first: Vane spins the run
    /// loop two seconds for it in pauseAll.
    @MainActor static func whenStopped(within: TimeInterval, _ done: @escaping () -> Void) {
        guard stopping > 0 else { return done() }
        var called = false
        let once = { if !called { called = true; done() } }
        stopped.append(once)
        DispatchQueue.main.asyncAfter(deadline: .now() + within) { once() }
    }
}

/// A hidden view on a download's own sign-ins, only to own WebKit's resume
/// of a download whose page has gone: after a relaunch, or a tab closed.
/// The view's store carries the cookies the range request needs (Vane's
/// profileResumer, Search's retry in the same store).
@MainActor
enum DownloadHelpers {
    private static var views: [ObjectIdentifier: WKWebView] = [:]

    static func view(for store: WKWebsiteDataStore) -> WKWebView {
        if let made = views[ObjectIdentifier(store)] { return made }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let view = WKWebView(frame: .zero, configuration: configuration)
        views[ObjectIdentifier(store)] = view
        return view
    }

    static func store(for signIn: UUID?) -> WKWebsiteDataStore {
        signIn.map { Spaces.store(for: $0) } ?? Store.websites
    }

    /// Resumed from `data` when it holds up, from the top otherwise, and
    /// only for a plain GET; nil when neither can be asked.
    static func restart(_ record: DownloadResume, resumeData: Data?,
                        done: @escaping @MainActor ((any PageDownload)?) -> Void) {
        let view = view(for: store(for: record.signIn))
        if let resumeData {
            view.resumeDownload(fromResumeData: resumeData) { done($0) }
        } else if record.replayable, let source = record.source {
            var request = URLRequest(url: source)
            request.httpMethod = record.method.uppercased()
            if let page = record.page,
               let referrer = DownloadRequest.referrer(from: page, to: source) {
                request.setValue(referrer, forHTTPHeaderField: "Referer")
            }
            view.startDownload(using: request) { done($0) }
        } else {
            done(nil)
        }
    }
}

// MARK: - Browser

extension Browser {
    /// A download whose page is gone: no tab in any window shows its view.
    func downloadPageGone(_ download: any PageDownload) -> Bool {
        guard download is WKDownload, !download.isExtensionDownload else { return false }
        guard let page = download.page else { return true }
        return !BrowserWindows.shared.browsers.contains { browser in
            browser.tab(owning: page) != nil || browser.peeking?.builtPage === page
        }
    }

    /// The record begun, once the file has its name and place. Private and
    /// agents' downloads never get one, nor an engine's with its own journal.
    func beginDownloadRecord(_ download: any PageDownload, part: DownloadFile, response: URLResponse,
                             name: String, from host: String, agent: Bool) {
        guard download is WKDownload, !agent, !hoard.privacy.isPrivate(download),
              !download.isExtensionDownload else { return }
        let view = download.sourceView as? WKWebView
        let store = view?.configuration.websiteDataStore
        let page = downloadPages[download.downloadID]
        let record = DownloadResume(
            id: download.downloadID, name: name, from: host,
            staging: part.staging.path, destination: part.destination.path,
            source: download.originalRequest?.url, transfer: (download as? WKDownload)?.transferURL ?? response.url,
            method: download.originalRequest?.httpMethod ?? "GET",
            page: page?.url, pageTitle: page.flatMap { $0.title.isEmpty ? nil : $0.title },
            signIn: store.flatMap { Spaces.ownSpace(of: $0) },
            got: max(0, download.progress.completedUnitCount),
            total: max(response.expectedContentLength, 0),
            replacesExisting: part.replacesExisting, showsPartial: part.partial != nil,
            tidy: tidyDownloadFiles.contains(download.downloadID))
        downloadRecords[record.id] = record
        DownloadResumes.save(record)
    }

    /// Stopped: what it has on disk, and WebKit's data to go on with when
    /// there is some. `paused`: on purpose, so not gone on by itself.
    func stoppedDownloadRecord(_ id: UUID, resumeData: Data?, paused: Bool, progress: Progress? = nil) {
        guard var record = downloadRecords[id] else { return }
        record.paused = paused
        if let size = DownloadResumes.validFileSize(record.stagingURL) { record.got = size }
        if let total = progress?.totalUnitCount, total > 0 { record.total = total }
        downloadRecords[id] = DownloadResumes.save(record, resumeData: resumeData)
    }

    /// Gone on as a new WebKit download: the record moves to its id, and
    /// the old resume data goes, as the file has grown past it.
    func movedDownloadRecord(from old: UUID, to new: any PageDownload) {
        guard var record = downloadRecords.removeValue(forKey: old) else { return }
        DownloadResumes.remove(old)
        record.id = new.downloadID
        record.paused = false
        record.checksum = nil
        if let transfer = (new as? WKDownload)?.transferURL { record.transfer = transfer }
        downloadRecords[record.id] = record
        DownloadResumes.save(record)
    }

    /// Landed or let go: nothing more to come back to.
    func endDownloadRecord(_ id: UUID) {
        guard downloadRecords.removeValue(forKey: id) != nil else { return }
        DownloadResumes.remove(id)
    }

    /// Where the last redirect took it, kept for the record.
    func redirectedDownload(_ download: any PageDownload, to url: URL) {
        guard var record = downloadRecords[download.downloadID] else { return }
        record.transfer = url
        downloadRecords[record.id] = record
        DownloadResumes.save(record)
    }

    /// At launch, before a window can start a download: last run's records
    /// read, and the names they land under kept theirs. A tab coming back
    /// can ask for a file before they are adopted (Startup.later).
    @discardableResult
    static func holdRecordedDestinations() -> [DownloadResume] {
        let records = DownloadResumes.load()
        DownloadResumes.fromLastRun = records
        for record in records { DownloadDestinations.hold(record.destinationURL, for: record.id) }
        return records
    }

    /// Once a launch, in the first ordinary window, shown or not.
    static func adoptDownloadRecordsAtLaunch() {
        guard !DownloadResumes.adopted,
              let browser = BrowserWindows.shared.browsers.first(where: { $0.windowPurpose == .normal }) else { return }
        DownloadResumes.adopted = true
        browser.adoptDownloadRecords(DownloadResumes.fromLastRun)
    }

    /// At launch, in the first window: last run's downloads back in the
    /// list, and on their way again unless they were paused on purpose.
    /// One without resume data that holds up stays, failed, for Try Again.
    ///
    /// `records`: last run's, as read at launch; nil reads them now. Either
    /// way one a download of this run owns is left to it.
    func adoptDownloadRecords(_ records: [DownloadResume]? = nil, from root: URL = DownloadResumes.folder,
                              resuming: Bool = true) {
        let live = Set(downloadRecords.keys).union(BrowserWindows.shared.browsers.flatMap { $0.downloadRecords.keys })
        let records = (records ?? DownloadResumes.load(in: root)).filter { !live.contains($0.id) }
        guard !records.isEmpty else { return }
        for var record in records.reversed() {
            let data = DownloadResumes.blob(for: record, in: root)
            let blocker = DownloadResumes.resumeBlocker(staging: record.stagingURL, resumeData: data)
            let part = DownloadFile(restoring: record.destinationURL, staging: record.stagingURL,
                                    showsPartial: record.showsPartial, replacesExisting: record.replacesExisting)
            if blocker != nil {
                // Nothing to go on from: the piece is only a broken file.
                // Try Again starts from the top under the same name; the
                // destination is never this row's to remove (discardPart).
                part.discard()
                record = DownloadResumes.save(record, resumeData: nil, in: root)
                downloadNames[record.id] = record.destinationURL.lastPathComponent
            } else {
                downloadParts[record.id] = part
                downloadFiles[record.id] = record.destinationURL
                if let partial = part.partial {
                    DispatchQueue.global(qos: .utility).async { partial.place() }
                }
            }
            downloadFolders[record.id] = record.destinationURL.deletingLastPathComponent()
            if let page = record.page { downloadPages[record.id] = (page, record.pageTitle ?? "") }
            if record.tidy { tidyDownloadFiles.insert(record.id) }
            DownloadDestinations.hold(record.destinationURL, for: record.id)
            downloadRecords[record.id] = record
            hoard.restore(record, resumeData: blocker == nil ? data : nil)
        }
        guard resuming else { return }
        let going = Set(records.filter { !$0.paused }.map(\.id))
        for fetch in hoard.fetches where fetch.failed && going.contains(fetch.id) && hoard.canResume(fetch.id) {
            hoard.retry(fetch)
        }
    }

    /// Quitting: each download under way stopped for WebKit's resume data,
    /// kept on disk for the next launch (Vane's pauseAll). The quit waits
    /// for them, two seconds at most (`DownloadResumes.whenStopped`).
    /// Private ones, and any without a record, go as before.
    func suspendDownloadsForQuit() {
        for download in downloading {
            guard downloadRecords[download.downloadID] != nil else {
                failedDownloadIDs.insert(download.downloadID)
                DownloadDestinations.release(download.downloadID)
                download.cancelDownload { _ in }
                continue
            }
            DownloadResumes.stoppingBegan()
            Task { @MainActor in
                _ = await hoard.pause(download, onPurpose: false)
                DownloadResumes.stoppingEnded()
            }
        }
        let kept = Set(downloadRecords.keys)
        for id in Set(downloadFiles.keys).union(downloadFolders.keys) where !kept.contains(id) { discardPart(of: id) }
    }
}
