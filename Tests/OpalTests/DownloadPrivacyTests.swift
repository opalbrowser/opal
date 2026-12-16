import AppKit
import Darwin
import Testing
import WebKit
@testable import Opal

@MainActor @Suite(.serialized)
struct DownloadPrivacyTests {
    private final class Download: PageDownload {
        let downloadID = UUID()
        let originalRequest: URLRequest? = URLRequest(url: URL(string: "https://source.invalid/private.bin")!)
        let isUserInitiated = true
        let progress = Progress(totalUnitCount: 10)
        var page: (any PageHandle)?
        var sourceView: NSView? { page }
        var pageURL: URL? { page?.url }
        var pageTitle: String? { page?.title }
        weak var downloadEvents: (any PageDownloadEvents)?
        func cancelDownload(_ done: @escaping @MainActor (Data?) -> Void) { done(nil) }
        func restartDownload(from resumeData: Data?, fallback: (any PageHandle)?,
                             done: @escaping @MainActor ((any PageDownload)?) -> Void) { done(nil) }
    }

    @Test func privacyIsStickyThroughSourceClosureAndRetry() {
        let browser = Browser(windowID: UUID()), tab = Tab(shy: true, factory: .webKitOnly)
        browser.lay([tab])
        let original = Download()
        original.page = tab.page
        browser.captureDownloadPrivacy(original)
        #expect(browser.hoard.privacy.isPrivate(original))
        original.page = nil
        browser.lay([])
        browser.captureDownloadPrivacy(original)
        #expect(browser.hoard.privacy.isPrivate(original))
        let retry = Download()
        browser.hoard.privacy.carry(from: original.downloadID, to: retry)
        #expect(browser.hoard.privacy.isPrivate(retry))
        browser.hoard.privacy.capture(retry, isPrivate: false)
        #expect(browser.hoard.privacy.isPrivate(retry))
        browser.hoard.privacy.forget(retry.downloadID)
        #expect(!browser.hoard.privacy.isPrivate(retry))
        tab.close()
    }

    @Test func privateTransferNeverCreatesProgressFailureOrCompletionNotifications() {
        let hoard = Hoard(), download = Download()
        hoard.privacy.capture(download, isPrivate: true)
        hoard.expect(download)
        hoard.begin(download, name: "private.bin", from: "source.invalid")
        hoard.fail(download, resumeData: Data("resume fixture".utf8))
        hoard.finish(download)
        #expect(hoard.fetches.isEmpty && hoard.meter.steps.isEmpty)
        #expect(!hoard.shown && !hoard.unseen && !hoard.staying && !hoard.filling && hoard.waiting == nil)
    }

    @Test func completedPrivateBytesRemainButHistoryAndSourceMetadataDoNot() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("private-download-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = Browser(windowID: UUID()), download = Download(), file = folder.appendingPathComponent("private.bin")
        let before = browser.loot.kept
        try Data("private download fixture".utf8).write(to: file)
        // WebKit may already have attached a source address to its staging file.
        Browser.writeWhereFrom(file, [URL(string: "https://private.invalid/")!])
        try #require(file.withUnsafeFileSystemRepresentation { getxattr($0, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) } > 0)
        browser.hoard.privacy.capture(download, isPrivate: true)
        browser.keepCompletedDownload(download, file: file, page: (URL(string: "https://private.invalid/")!, "Private"), mayTidy: true)
        #expect(try Data(contentsOf: file) == Data("private download fixture".utf8))
        #expect(browser.loot.kept == before)
        #expect(file.withUnsafeFileSystemRepresentation { getxattr($0, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) } == -1)
        let properties = try #require(file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        #expect(properties[kLSQuarantineAgentNameKey as String] as? String == "Opal")
        #expect(properties[kLSQuarantineTypeKey as String] as? String == kLSQuarantineTypeWebDownload as String)
        #expect(properties[kLSQuarantineDataURLKey as String] == nil)
        #expect(properties[kLSQuarantineOriginURLKey as String] == nil)
    }

    @Test func privatePDFSaveWritesBytesWithoutListingOrProvenance() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("private-pdf-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = Browser(windowID: UUID())
        let previousFolder = browser.prefs.downloads, asked = browser.prefs.asksWhereToSave
        browser.prefs.downloads = folder; browser.prefs.asksWhereToSave = false
        defer { browser.prefs.downloads = previousFolder; browser.prefs.asksWhereToSave = asked }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        let before = browser.loot.kept, bytes = Data("private PDF fixture".utf8)
        browser._webView(view, saveDataToFile: bytes, suggestedFilename: "private.pdf", mimeType: "application/pdf", originatingURL: URL(string: "https://private.invalid/report")!)
        let file = folder.appendingPathComponent("private.pdf")
        #expect(try Data(contentsOf: file) == bytes)
        #expect(browser.loot.kept == before && browser.hoard.waiting == nil)
        #expect(file.withUnsafeFileSystemRepresentation { getxattr($0, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) } == -1)
    }
    @Test func privateFailureReleasesItsNameForAPublicRetry() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("private-retry-" + UUID().uuidString)
        let browser = Browser(windowID: UUID()), failed = Download(), retry = Download()
        defer { DownloadDestinations.release(failed.downloadID); DownloadDestinations.release(retry.downloadID) }
        let first = DownloadDestinations.reserve("same.bin", in: folder, for: failed.downloadID)
        browser.hoard.privacy.capture(failed, isPrivate: true)
        browser.download(failed, didFailWithError: URLError(.networkConnectionLost), resumeData: nil)
        let second = DownloadDestinations.reserve("same.bin", in: folder, for: retry.downloadID)
        #expect(first == second)
    }

    @Test func manualPrivateExportsKeepBytesWithoutRowsBadgesOrMetadata() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("private-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = Browser(windowID: UUID()), file = folder.appendingPathComponent("export.bin")
        let bytes = Data("explicit private export".utf8), before = browser.loot.kept
        try bytes.write(to: file)
        Browser.writeWhereFrom(file, [URL(string: "https://private.invalid/")!])
        try #require(file.withUnsafeFileSystemRepresentation { getxattr($0, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) } > 0)
        let recorded = browser.recordExport(Keep(name: file.lastPathComponent, from: "private.invalid", path: file.path, date: Date(),
                                               page: URL(string: "https://private.invalid/")!, pageTitle: "Private"), listed: false)
        #expect(!recorded && browser.loot.kept == before && browser.hoard.waiting == nil && !browser.hoard.shown)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(file.withUnsafeFileSystemRepresentation { getxattr($0, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) } == -1)
    }

    @Test func privateNativeDownloadCannotEnterExtensionRegistryThroughStarted() async throws {
        let server = try DownloadPartTests.SlowServer()
        defer { server.stop() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        let download = await view.startDownload(using: URLRequest(url: server.url("/slow")))
        ExtensionDownloads.asking(download, by: "synthetic.private.extension")
        #expect(ExtensionDownloads.started(download, by: "synthetic.private.extension") == nil)
        download.cancelDownload { _ in }
        view.stopLoading()
    }

    @Test func publicLocalPDFExportKeepsItsRowWithoutFinderSourceMetadata() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("local-pdf-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = Browser(windowID: UUID()), file = folder.appendingPathComponent("signed.pdf")
        let source = folder.appendingPathComponent("local input.pdf")
        try Data("synthetic signed PDF bytes".utf8).write(to: file)
        let keep = Keep(name: file.lastPathComponent, from: "", path: file.path, date: Date(), page: source, pageTitle: "Local PDF")
        defer { browser.loot.forget(keep) }
        #expect(browser.recordExport(keep, listed: true, provenance: source.isFileURL == false, announces: false))
        #expect(browser.loot.kept.contains { $0.path == file.path && $0.page == source })
        #expect(file.withUnsafeFileSystemRepresentation { getxattr($0, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) } == -1)
    }

}
