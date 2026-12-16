import WebKit
import Darwin

/// Captured from the source, before a tab closes or a retry replaces its
/// engine download. Selecting another tab never makes a private transfer public.
@MainActor
final class DownloadPrivacy {
    private var hidden = Set<UUID>()

    func capture(_ download: any PageDownload, isPrivate: Bool) {
        if isPrivate {
            hidden.insert(download.downloadID)
            (download as? WKDownload)?.downloadIsPrivate = true
        }
    }

    func isPrivate(_ download: any PageDownload) -> Bool {
        hidden.contains(download.downloadID)
    }

    func carry(from old: UUID, to download: any PageDownload) {
        if hidden.remove(old) != nil { capture(download, isPrivate: true) }
    }

    func forget(_ id: UUID) { hidden.remove(id) }

    /// WebKit may have marked the staging file before publication. Remove
    /// that address too, while keeping the file's quarantine protection.
    nonisolated static func forgetSourceMetadata(_ file: URL) {
        file.withUnsafeFileSystemRepresentation { path in
            guard let path else { return }
            _ = removexattr(path, "com.apple.metadata:kMDItemWhereFroms", 0)
        }
    }
}

extension Browser {
    /// Snapshot the actual source before an asynchronous manual start/export.
    func listsDownloads(from tab: Tab) -> Bool {
        windowPurpose != .privateOnly && !tab.shy && tab.pageStore.isPersistent
    }

    func listsDownloads(from view: WKWebView) -> Bool {
        let owner = (view as? any PageHandle).flatMap { tab(owning: $0) }
        return windowPurpose != .privateOnly && owner?.shy != true
            && view.configuration.websiteDataStore.isPersistent
    }

    /// Direct exports use the same private boundary as engine downloads. The
    /// explicit file still exists; shared rows, provenance and badges do not.
    @discardableResult
    func recordExport(_ keep: Keep, listed: Bool, provenance: Bool = true,
                      quarantine: Bool = false, announces: Bool = true) -> Bool {
        let keep = keep.redacted
        if quarantine { SiteDownloads.quarantine(keep.url, from: listed ? keep.source : nil, page: listed ? keep.page : nil) }
        guard listed else {
            DownloadPrivacy.forgetSourceMetadata(keep.url)
            return false
        }
        if provenance { Browser.writeWhereFrom(keep.url, [keep.source, keep.page].compactMap { $0 }) }
        loot.add(keep)
        if announces {
            hoard.lifting()
            hoard.touched(keep.name)
        }
        return true
    }

    func captureDownloadPrivacy(_ download: any PageDownload, page: (any PageHandle)? = nil) {
        let source = page ?? download.page
        let owner = source.flatMap { tab(owning: $0) }
        let view = (download.sourceView as? WKWebView) ?? source?.webKit
        let hidden = windowPurpose == .privateOnly || owner?.shy == true
            || view?.configuration.websiteDataStore.isPersistent == false
        hoard.privacy.capture(download, isPrivate: hidden)
    }

    /// The file is the person's, even in private browsing. Only a public
    /// download enters the Library, extension history, metadata or Tidy naming.
    /// The list policy follows Search's private-download completion guard,
    /// Copyright (c) 2026 Office Commun, MIT. See THIRD_PARTY_NOTICES.md.
    func keepCompletedDownload(_ download: any PageDownload, file: URL?,
                               page: (url: URL, title: String)?, mayTidy: Bool) {
        let listed = !hoard.privacy.isPrivate(download)
        if listed { download.webKitFinished(file: file) }
        guard let file else { return }
        let source = (download.originalRequest?.url).flatMap(History.kept)
        let address = (page?.url).flatMap(History.kept)
        if !listed { DownloadPrivacy.forgetSourceMetadata(file) }
        // Quarantine remains, without recording a private page's addresses.
        SiteDownloads.quarantine(file, from: listed ? source : nil, page: listed ? address : nil)
        guard listed else { return }
        Browser.writeWhereFrom(file, [source, address].compactMap { $0 })
        let keep = Keep(name: file.lastPathComponent, from: source?.host() ?? "", path: file.path, date: Date(),
                        page: address, pageTitle: page.flatMap { $0.title.isEmpty ? nil : $0.title }, source: source)
        loot.add(keep)
        if mayTidy { DownloadNames.tidy(keep, page: keep.pageTitle, browser: self) }
    }
}
