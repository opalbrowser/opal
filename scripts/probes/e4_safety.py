#!/usr/bin/env python3
"""Compile small, actual-source E4 regression paths without a full app build.

Support types replace unrelated UI/storage side effects. Actual source bodies
cover history/Diary URLs, close dispatch/ACK, extension registry, destination and
failure handling; manual export calls and asynchronous start callbacks are also
replayed. The destination callback signature is projected into the synchronous
fixture; its body is unchanged. Rendering and real export byte generation are
left to native integration tests.
No personal data or browser store is read. Full native tests remain required.
"""
from pathlib import Path
import os
import argparse
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--consumer-ref', help='Replay manual export/start calls from an earlier source revision')
parser.add_argument('--browser-source', type=Path, help='Lead-reviewed Browser integration candidate, without modifying the hot file')
args = parser.parse_args()

def consumer_source(file):
    if args.consumer_ref:
        return subprocess.check_output(['git', 'show', args.consumer_ref + ':Sources/Opal/' + file], cwd=ROOT, text=True)
    return (ROOT / 'Sources/Opal' / file).read_text()

def declaration(file, marker):
    path = args.browser_source if file == 'Sources/Opal/Browser.swift' and args.browser_source else ROOT / file
    source = path.read_text()
    start = source.index(marker)
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

h = 'Sources/Opal/History.swift'
d = 'Sources/Opal/Diary.swift'
b = 'Sources/Opal/Browser.swift'
w = 'Sources/Opal/WebKitBrowser.swift'
parts = ['import Foundation']
parts += [declaration(h, 'struct Visit:'), declaration(h, 'struct SpaceVisits:')]
helper = ROOT / 'Sources/Opal/HistoryURL.swift'
if helper.exists():
    parts.append(helper.read_text().replace('import Foundation', '').replace('@MainActor\n', ''))
parts.append('''
struct Address {
    static func pretty(_ url: URL, port: Bool = false) -> String {
        guard let host = url.host() else { return url.absoluteString }
        let bare = host + (port ? url.port.map { ":\\($0)" }! : "")
        let path = url.path()
        return path.isEmpty || path == "/" ? bare : bare + path
    }
}
final class Noticing { static let shared = Noticing(); func opened(_ url: URL) {} }
final class History {
    var visits: [String: Visit] = [:]
    var cuts: [String: Date] = [:]
    func save() {}
    func noteSpace(_ space: UUID?, _ key: String) {}
    func record(_ url: URL) { recordNow(url, title: "Fixture", space: nil) }
    func imported(_ url: URL) { Self.merge(url, title: "Imported", count: 3, typed: 1, last: Date(), into: &visits) }
''')
for marker in ['static func signInStep(', 'private func recordNow(', 'private static func count(', 'func typedIn(', 'nonisolated private static func merge(', 'func adoptSynced(', 'func putBack(', 'nonisolated static func key(for', 'nonisolated static func ownPort(']:
    parts.append(declaration(h, marker))
parts.append('}')
parts.append('''
struct SQLiteRow { let values: [Any?]; subscript(_ i: Int) -> Any? { values[i] } }
final class FixtureTask { func resume() {} }
final class FixtureFetcher {
    func dataTask(with url: URL, completionHandler: @escaping (Data?, URLResponse?, Error?) -> Void) -> FixtureTask { FixtureTask() }
}
final class FixtureRepresentation { var pixelsWide = 0 }
final class NSImage { init?(data: Data) { nil }; var representations: [FixtureRepresentation] { [] } }
func sqlite3_last_insert_rowid(_ db: Int) -> Int64 { 1 }
final class Diary {
    var db = 1
    var writtenURL: String?
    var writtenImage: String?
    let queue = DispatchQueue(label: "e4.fixture.diary")
    var legacyImages: [SQLiteRow] = []
    static let fetcher = FixtureFetcher()
    static var shots: URL { FileManager.default.temporaryDirectory }
    static func og(_ key: String) -> URL { shots.appendingPathComponent("fixture-unused.jpg") }
    static func link(_ key: String) -> String { "" }
    static func jpeg(_ image: NSImage, width: CGFloat) -> Data? { nil }
    func strings(_ sql: String, _ args: [Any]) -> [String] { [] }
    func query(_ sql: String, _ args: [Any]) -> [SQLiteRow] { sql.contains("looks") ? legacyImages : [] }
    func importImage(_ image: URL) { fetch(image, for: "fixture", then: { _ in }); queue.sync {} }
    func migrateImage(_ image: URL) { legacyImages = [SQLiteRow(values: ["fixture", image.absoluteString])]; redactCredentials() }
    static func key(_ url: URL) -> String { url.host()! + url.path() }
    static func clean(_ title: String) -> String { title }
    static func host(_ url: URL) -> String { url.host() ?? "" }
    func run(_ sql: String, _ args: [Any]) {
        if sql.contains("INSERT INTO pages") { writtenURL = args[1] as? String }
        if sql.contains("INSERT OR REPLACE INTO looks") { writtenImage = args[1] as? String }
        if sql.contains("UPDATE looks") { writtenImage = args[0] as? String }
    }
    func string(_ sql: String, _ args: [Any]) -> String? { nil }
    func name(_ key: String, title: String, url: URL) {}
''')
parts += [declaration(d, 'func write(_ url:'), declaration(d, 'private func fetch(_ image:'), declaration(d, 'private func redactCredentials()'), '}']
parts.append('''
protocol PageHandle: AnyObject { var webKit: WKWebView? { get } }
class FixturePage: PageHandle { var webKit: WKWebView? { self as? WKWebView } }
final class Tab {
    let id = UUID()
    let page: FixturePage
    var opener: UUID?
    var pageMayClose = false
    var title = "Fixture title"
    var bench = false
    var pin: UUID? = UUID()
    var shy = false
    var pageStore = FixturePageStore()
    struct FixturePageStore { var isPersistent = true }
    init(_ page: FixturePage) { self.page = page }
}
final class WKWebView: FixturePage {
    var url: URL? = URL(string: "https://private.invalid/document.pdf")
    var title: String? = "Private fixture"
    let configuration = Configuration()
    final class Configuration { let websiteDataStore = DataStore() }
    final class DataStore { var isPersistent = false }
}
struct Keep {
    let name: String, from: String, path: String
    let date: Date
    let page: URL?
    let pageTitle: String?
    var source: URL? = nil
    var url: URL { URL(fileURLWithPath: path) }
    var redacted: Keep { Keep(name: name, from: from, path: path, date: date, page: page.flatMap(History.kept), pageTitle: pageTitle, source: source.flatMap(History.kept)) }
}
final class Loot { var kept: [Keep] = []; func add(_ keep: Keep) { kept.append(keep) } }
final class Hoard { let privacy = DownloadPrivacy(); func lifting() {}; func touched(_ name: String) {}; func fail(_ download: any PageDownload, resumeData: Data?) {} }
final class Toaster { func pop(_ words: String, mark: String) {} }
enum SiteDownloads {
    static var source: URL?, page: URL?
    static func quarantine(_ file: URL, from: URL?, page: URL?) { source = from; self.page = page }
}
enum DownloadNames { static var warmed = 0; static func tidy(_ keep: Keep, page: String?, browser: Browser) {}; static func warm(_ name: String, browser: Browser) { warmed += 1 } }
protocol PageDownload: AnyObject {
    var downloadID: UUID { get }
    var progress: Progress { get }
    var isExtensionDownload: Bool { get }
    var originalRequest: URLRequest? { get }
    var page: (any PageHandle)? { get }
    var sourceView: AnyObject? { get }
    func webKitFinished(file: URL?)
    func webKitFailed(resumable: Bool, canceled: Bool)
}
class FixtureDownload: PageDownload {
    let downloadID = UUID(), progress = Progress(totalUnitCount: 0)
    let isExtensionDownload = false
    let originalRequest: URLRequest? = URLRequest(url: URL(string: "https://private.invalid/file.bin")!)
    var page: (any PageHandle)?
    var sourceView: AnyObject? { page?.webKit }
    var registered = false
    func webKitFinished(file: URL?) { registered = true }
    func webKitFailed(resumable: Bool, canceled: Bool) {}
}
final class WKDownload: FixtureDownload { var downloadIsPrivate = false }
final class Prefs { var asksWhereToSave = false }
final class FixtureContinuation { func resume(returning download: WKDownload) {} }
final class FixtureReply { var pending = true; func answer(_ file: URL?) {} }
final class FixturePartial { func stop() {} }
final class FixturePart { let partial: FixturePartial? = nil; let staging: URL? = nil; func discard() {} }
enum DownloadFailureLog { static func note(_ error: Error, destination: URL?, staging: URL?) {} }
final class AgentFiles { static let shared = AgentFiles(); func ended(_ download: any PageDownload, error: String) {} }
enum DownloadRequest { static func filename(_ name: String) -> String { name }; static func extensionFolder(for name: String, in folder: URL) throws -> URL { folder } }
enum BrowserWindowPurpose { case regular, privateOnly }
protocol PageEvents: AnyObject { func pageClosed(_ page: any PageHandle) }
final class Browser: PageEvents {
    var windowPurpose = BrowserWindowPurpose.regular
    var completedDownloadIDs = Set<UUID>(), failedDownloadIDs = Set<UUID>(), retryingDownloadIDs = Set<UUID>(), pictureDownloads = Set<UUID>()
    var downloadFiles: [ObjectIdentifier: URL] = [:], downloadParts: [ObjectIdentifier: FixturePart] = [:], downloadReplies: [ObjectIdentifier: FixtureReply] = [:]
    var downloading: [any PageDownload] = []
    var downloadFolders: [ObjectIdentifier: URL] = [:]
    var downloadNames: [ObjectIdentifier: String] = [:]
    var tidyDownloadFiles = Set<ObjectIdentifier>()
    func prepareDownload(_ download: any PageDownload, response: URLResponse, destination: URL, from host: String, _ done: @escaping @MainActor (URL?) -> Void) {}
    func replayTidyStart(isPrivate: Bool) {
        let download = FixtureDownload()
        defer { DownloadDestinations.release(download.downloadID) }
        hoard.privacy.capture(download, isPrivate: isPrivate)
        downloadReplies[ObjectIdentifier(download)] = FixtureReply()
        writeDownload(download, response: URLResponse(), name: "private-title.bin", from: "private.invalid", in: folder, { _ in })
    }
    func keep(_ download: any PageDownload) { captureDownloadPrivacy(download) }
    func fetched(_ download: any PageDownload) {}
    func discardPart(of id: ObjectIdentifier) { downloadFiles[id] = nil; hoard.privacy.forget(id) }
    var tabs: [Tab] = []
    var activeID: UUID?
    var closed = false
    var folder: URL
    let prefs = Prefs(), loot = Loot(), hoard = Hoard(), toaster = Toaster()
    init(folder: URL) { self.folder = folder }
    func tab(owning page: any PageHandle) -> Tab? { tabs.first { $0.page === page } }
    func tab(id: UUID?) -> Tab? { tabs.first { $0.id == id } }
    func closePeekTab(_ tab: Tab) -> Bool { false }
    func select(_ tab: Tab) { activeID = tab.id }
    func close(_ tab: Tab) { closed = true }
    func downloadFolder(for tab: Tab?) -> URL { folder }
    static func free(_ name: String, in folder: URL) -> URL { folder.appendingPathComponent(name) }
    static var provenance: [String: [URL]] = [:]
    static func writeWhereFrom(_ file: URL, _ urls: [URL]) { provenance[file.path] = urls }
    func chooseDownloadLocation(_ name: String, _ folder: URL, _ done: (URL?) -> Void) { done(folder.appendingPathComponent(name)) }
''')
# Project the main-actor callback type into this synchronous source-body fixture.
parts += [declaration(b, 'private func writeDownload(').replace('@MainActor ', ''), declaration(b, 'func download(\n        _ download: any PageDownload,\n        didFailWithError'), declaration(b, 'func pageClosed('), declaration(w, 'func _webView(_ webView: WKWebView, saveDataToFile'), declaration(w, 'private func saveData(')]
for index, file in enumerate(['VideoSave.swift', 'JSONView.swift', 'PDFDesk.swift', 'Capture.swift']):
    text = consumer_source(file)
    marker = 'recordExport(' if 'recordExport(' in text else 'loot.add(Keep('
    at = text.index(marker)
    line = text.rfind('\n', 0, at) + 1
    prefix = text[line:at].strip()
    receiver = prefix.split()[-1] if prefix else ''
    if receiver in ['guard', '_', '=']: receiver = ''
    # Extract the real call, retaining only its receiver and expression.
    call_start = at - len(receiver) if receiver.endswith('.') else at
    opening = text.index('(', at)
    depth = 1; end = opening + 1
    while depth:
        depth += (text[end] == '(') - (text[end] == ')'); end += 1
    call = text[call_start:end]
    parts.append('''
    func replayExportINDEX(sourceIsLocal: Bool = false, isPrivate: Bool = true) {
        let browser = self, listed = !isPrivate, unkept = isPrivate
        let file = folder.appendingPathComponent("export-INDEX.bin"), target = file
        let source: URL? = sourceIsLocal ? folder.appendingPathComponent("local-input.pdf") : URL(string: "https://private.invalid/source")
        let page: URL? = URL(string: "https://private.invalid/page")
        let title = "Private title", from = "private.invalid"
        struct Desk { let source: URL? }
        struct Shot { let title: String }
        let desk = Desk(source: source), shot = Shot(title: title), tab = Tab(FixturePage())
        tab.shy = isPrivate
        CALL
    }
'''.replace('INDEX', str(index)).replace('CALL', call))
for index, (file, marker) in enumerate([
    ('ImageMenu.swift', 'web.startDownload(using: request)'),
    ('VideoSave.swift', 'web.startDownload(using: DownloadRequest.resource(url, from: tab.address))'),
    ('Userscripts.swift', 'web.startDownload(using: URLRequest(url: url))'),
    ('AgentBenchPage.swift', 'web.startDownload(using: DownloadRequest.resource(url, from: tab.address))'),
    ('ExtensionShims.swift', 'web.startDownload(using: URLRequest(url: url))')
]):
    text = consumer_source(file)
    at = text.index(marker)
    opening = text.index('{', at); depth = 1; end = opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}'); end += 1
    closure = text[opening:end]
    parts.append('''
    func replayDelayedStartINDEX() -> Bool {
        let listed = false, destination = folder, browser = self
        let name: String? = nil, id = "synthetic.private.extension", done = FixtureContinuation()
        let callback: (WKDownload) -> Void = CLOSURE
        let download = WKDownload() // The private source disappeared before this callback.
        callback(download)
        return hoard.privacy.isPrivate(download)
    }
'''.replace('INDEX', str(index)).replace('CLOSURE', closure))
parts.append('}')
parts.append(declaration('Sources/Opal/DownloadRequest.swift', 'enum DownloadDestinations {'))
privacy = ROOT / 'Sources/Opal/DownloadPrivacy.swift'
if privacy.exists():
    parts.append(privacy.read_text().replace('import WebKit', '').replace('@MainActor\n', ''))
parts.append('''
typealias PageView = WKWebView
enum ClientCertificates { static func cancel(in view: WKWebView) {} }
enum Leaving {
    static var expecting = false, consumed = false
    static func closed(_ view: WKWebView) -> Bool { if expecting { consumed = true; return true }; return false }
}
final class FixtureDocument { func didClose() {} }
enum DocumentPiP { static func owning(page: WKWebView) -> FixtureDocument? { nil } }
final class LinkWindow {
    static var current: LinkWindow?
    let tab: Tab
    var closed = false
    init(_ tab: Tab) { self.tab = tab }
    static func owning(page: WKWebView) -> LinkWindow? { current }
    func close() { closed = true }
}
enum WebKitQuestions {
''')
parts.append(declaration('Sources/Opal/WebKitQuestions.swift', 'static func closed('))
parts.append('}')
parts.append('enum ExtensionDownloads {')
parts.append(declaration('Sources/Opal/ExtensionDownloads.swift', 'struct Item {'))
parts.append('''
    static var items: [Int: Item] = [:], ids: [ObjectIdentifier: Int] = [:]
    static var asked: [URL: String] = [:], askedByID: [ObjectIdentifier: String] = [:]
    static var next = 1, events = 0
    static func emit(_ name: String, _ value: Any) { events += 1 }
''')
for marker in ['static func created(', 'static func started(', 'static func asking(_ download:', 'private static func endedID(']:
    parts.append(declaration('Sources/Opal/ExtensionDownloads.swift', marker))
if 'private static func admits(' in (ROOT / 'Sources/Opal/ExtensionDownloads.swift').read_text():
    parts.append(declaration('Sources/Opal/ExtensionDownloads.swift', 'private static func admits('))
parts.append('}')
parts.append('''
var failures: [String] = []
func check(_ value: Bool, _ name: String) { if !value { failures.append(name); print("FAIL: " + name) } else { print("PASS: " + name) } }
let raw = URL(string: "https://fixture-user:fixture-secret@history.invalid:8443/A%2FB?q=x%2Fy#Frag")!
let clean = "https://history.invalid:8443/A%2FB?q=x%2Fy#Frag"
let record = History(); record.record(raw)
check(record.visits.values.allSatisfy { !$0.url.contains("fixture-secret") && !$0.url.contains("fixture-user") }, "record/home omit credentials")
check(record.visits.values.contains { $0.url == clean }, "record preserves encoded path query fragment port")
let typed = History(); typed.typedIn(raw)
check(typed.visits.values.first?.url == clean, "typed history omits credentials")
let imported = History(); imported.imported(raw)
check(imported.visits.values.first?.url == clean, "import omits credentials")
let synced = History(); synced.adoptSynced([(raw, "Synced", Date(), true)])
check(synced.visits.values.first?.url == clean, "sync omits credentials")
let undo = History(); let visit = Visit(url: raw.absoluteString, key: "history.invalid:8443/a/b", title: "Undo", count: 7, last: Date(), typed: nil)
undo.putBack([visit.key: visit])
check(undo.visits.values.first?.url == clean, "undo omits credentials")
let diary = Diary(); _ = diary.write(raw, title: "Diary", at: Date(), count: 1)
check(diary.writtenURL == clean, "diary SQL omits credentials")
let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["E4_FIXTURE_FOLDER"]!)
let browser = Browser(folder: folder), regular = Tab(FixturePage())
browser.tabs = [regular]; browser.activeID = regular.id; browser.pageClosed(regular.page)
check(!browser.closed && regular.pin != nil, "ordinary user tab refuses page close")
let popup = Tab(FixturePage()); popup.opener = regular.id; popup.pageMayClose = true; browser.tabs.append(popup); browser.closed = false
browser.pageClosed(popup.page)
check(browser.closed && browser.activeID == regular.id, "page-opened popup closes and returns to opener")
let userChild = Tab(FixturePage()); userChild.opener = regular.id; browser.tabs.append(userChild); browser.closed = false
browser.pageClosed(userChild.page)
check(!browser.closed && userChild.pin != nil, "browser-created child with ancestry cannot close itself")
let ackView = WKWebView(), ackTab = Tab(ackView); browser.tabs = [ackTab]; browser.closed = false
Leaving.expecting = true
WebKitQuestions.closed(ackView, listener: browser)
check(Leaving.consumed && !browser.closed, "beforeunload close acknowledgment is consumed before close permission")
Leaving.expecting = false
let undecodable = URL(string: "https://%FF:%80@history.invalid:8443/A%2FB?q=x%2Fy#Frag")!
let undecodedHistory = History(); undecodedHistory.record(undecodable)
check(undecodedHistory.visits.values.contains { $0.url == clean }, "undecodable encoded credentials are removed")
let relative = URL(string: "A%2FB?q=x%2Fy#Frag", relativeTo: URL(string: "https://fixture-user:fixture-secret@history.invalid:8443/")!)!
let relativeHistory = History(); relativeHistory.record(relative)
check(relativeHistory.visits.values.contains { $0.url == clean }, "relative address cannot inherit credential-bearing base")
let privateView = WKWebView(), privateTab = Tab(privateView); privateTab.shy = true; browser.tabs = [privateTab]
let bytes = Data("private PDF fixture bytes".utf8)
browser._webView(privateView, saveDataToFile: bytes, suggestedFilename: "private.pdf", mimeType: "application/pdf", originatingURL: privateView.url)
check((try? Data(contentsOf: folder.appendingPathComponent("private.pdf"))) == bytes, "private PDF bytes still save")
check(browser.loot.kept.isEmpty, "private PDF omitted from persistent download list")
let privateDownload = FixtureDownload(); privateDownload.page = privateView
browser.captureDownloadPrivacy(privateDownload)
check(browser.hoard.privacy.isPrivate(privateDownload), "capture actual private source store")
privateDownload.page = nil
browser.captureDownloadPrivacy(privateDownload)
check(browser.hoard.privacy.isPrivate(privateDownload), "source closure cannot clear privacy")
let retry = FixtureDownload()
browser.hoard.privacy.carry(from: ObjectIdentifier(privateDownload), to: retry)
check(browser.hoard.privacy.isPrivate(retry), "retry retains captured privacy")
browser.keepCompletedDownload(retry, file: folder.appendingPathComponent("private.pdf"), page: (raw, "Private"), mayTidy: true)
check(browser.loot.kept.isEmpty && !retry.registered, "private completion omitted from Library and extension history")
check(SiteDownloads.source == nil && SiteDownloads.page == nil, "private quarantine omits source metadata")
let privateExtension = WKDownload(); privateExtension.downloadIsPrivate = true
ExtensionDownloads.asking(privateExtension, by: "synthetic.extension")
let privateExtensionID = ExtensionDownloads.started(privateExtension, by: "synthetic.extension")
check(privateExtensionID == nil && ExtensionDownloads.items.isEmpty && ExtensionDownloads.events == 0, "registry itself rejects direct private extension starts")
check(ExtensionDownloads.askedByID.isEmpty && ExtensionDownloads.asked.isEmpty, "private extension ownership does not remain pending")
let image = URL(string: "https://%FF:%80@images.invalid/image%2Fname.jpg?size=%2F#part")!
let safeImage = "https://images.invalid/image%2Fname.jpg?size=%2F#part"
let imageDiary = Diary(); imageDiary.importImage(image)
check(imageDiary.writtenImage == safeImage, "Diary image ingress omits encoded credentials")
imageDiary.writtenImage = nil; imageDiary.migrateImage(image)
check(imageDiary.writtenImage == safeImage, "legacy Diary image URLs are redacted")
for index in 0..<4 {
    let exportBrowser = Browser(folder: folder)
    let file = folder.appendingPathComponent("export-\\(index).bin"), bytes = Data("private export bytes".utf8)
    try! bytes.write(to: file)
    switch index { case 0: exportBrowser.replayExport0(); case 1: exportBrowser.replayExport1(); case 2: exportBrowser.replayExport2(); default: exportBrowser.replayExport3() }
    check(exportBrowser.loot.kept.isEmpty && (try? Data(contentsOf: file)) == bytes, "private manual export \\(index) keeps bytes and omits shared history")
}
let failedPrivate = FixtureDownload(), publicRetry = FixtureDownload()
let reserved = DownloadDestinations.reserve("same-name.bin", in: folder, for: failedPrivate.downloadID)
browser.hoard.privacy.capture(failedPrivate, isPrivate: true)
browser.download(failedPrivate, didFailWithError: URLError(.networkConnectionLost), resumeData: nil)
let reused = DownloadDestinations.reserve("same-name.bin", in: folder, for: publicRetry.downloadID)
check(reserved == reused, "private failure releases the name for a public retry")
DownloadDestinations.release(publicRetry.downloadID)
check(Browser(folder: folder).replayDelayedStart0(), "image start retains privacy after source disappears")
check(Browser(folder: folder).replayDelayedStart1(), "media start retains privacy after source disappears")
check(Browser(folder: folder).replayDelayedStart2(), "userscript start retains privacy after source disappears")
check(Browser(folder: folder).replayDelayedStart3(), "agent start retains privacy after source disappears")
check(Browser(folder: folder).replayDelayedStart4(), "extension start retains privacy after source disappears")
let warmBefore = DownloadNames.warmed
Browser(folder: folder).replayTidyStart(isPrivate: true)
check(DownloadNames.warmed == warmBefore, "private download filename never reaches Tidy warmup")
let publicWarmBefore = DownloadNames.warmed
Browser(folder: folder).replayTidyStart(isPrivate: false)
check(DownloadNames.warmed == publicWarmBefore + 1, "public download still reaches its normal Tidy warmup")
let localPDF = Browser(folder: folder)
localPDF.replayExport2(sourceIsLocal: true, isPrivate: false)
let pdfPath = folder.appendingPathComponent("export-2.bin").path
check(localPDF.loot.kept.count == 1 && Browser.provenance[pdfPath] == nil,
      "public local PDF export keeps its row without local Finder provenance")
Browser.provenance[pdfPath] = nil
let webPDF = Browser(folder: folder)
webPDF.replayExport2(sourceIsLocal: false, isPrivate: false)
check(webPDF.loot.kept.count == 1 && Browser.provenance[pdfPath]?.contains(where: { $0.scheme == "https" }) == true,
      "public web PDF export keeps its row and web Finder provenance")
print("\\(failures.count) failed")
exit(failures.isEmpty ? 0 : 1)
''')
with tempfile.TemporaryDirectory(prefix='opal-e4-source-') as temp:
    temp = Path(temp)
    swift = temp / 'main.swift'
    swift.write_text('\n'.join(parts))
    env = os.environ.copy()
    env['OPAL_PROBE'] = 'OPAL_PROBE_E4_SOURCE_' + temp.name
    env['OPAL_SWITCH_ISOLATE_WEBKIT'] = '1'
    env['E4_FIXTURE_FOLDER'] = str(temp)
    subprocess.run(['swiftc', '-suppress-warnings', '-module-cache-path', str(temp / 'modules'), str(swift), '-o', str(temp / 'probe')], check=True, env=env)
    result = subprocess.run([str(temp / 'probe')], env=env)
    raise SystemExit(result.returncode)
