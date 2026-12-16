import Foundation
import UniformTypeIdentifiers

// The Library's Downloads, as values: which files a kind keeps (all, images,
// documents, other), the line under a file's name ("Disk Image from
// github.com"), how far a download has got ("214 of 345 MB"), what the words
// typed find, and one row per file when the same path was downloaded twice.
// Nothing here knows the list of downloads kept (Loot) or the ones under way
// (Hoard); it is given names, hosts and numbers.
//
// What it is given, in this repo: a finished download is a `Keep`
// (Loot.swift: name, from, path, date), which already has what
// `LibraryDownload` asks for, so `extension Keep: LibraryDownload {}` is all
// it takes. One under way is a `Hoard.Fetch` (name, from) with its
// `Hoard.Step` (got, total): `matches(name:host:query:)`,
// `LibraryDownloadKind.keeps(name:)` and `progress(received:total:)` take
// those as they are.
//
// Where this came from:
// - Cra, Packages/CraCore/Sources/CraCore/DownloadList.swift
//   (`newestPerPath`, `library`) and DownloadRow.swift (`progress`, `bytes`).
//   (c) 2026 Victor Kildahl, MIT. Cra writes "4.7/24.0 MB"; the sizes here
//   read "214 of 345 MB".
// - Vane, Sources/Vane/LibraryWindow.swift: `Library.describe`, `host` and
//   `isImage`, a file's kind as the Finder names it and the site it came
//   from. (c) 2026 Nuh Naci Kusculu, MIT.
// - The earlier Opal, search-browser/Sources/Opal/LibraryDownloads.swift: `DownloadKind`, a kind by
//   the name's extension, and `LibraryDownloads.matches` and `kept`.
//   (c) 2026 Office Commun, MIT.

/// What a row of Downloads has to say for itself to be listed.
protocol LibraryDownload {
    var name: String { get }
    /// The site it came from, a host, or "" when nobody knows.
    var from: String { get }
    var path: String { get }
    var date: Date { get }
}

/// The chips over Downloads: every file, or one kind of them.
enum LibraryDownloadKind: String, CaseIterable, Sendable {
    case all, images, documents, other

    var title: String {
        switch self {
        case .all: return "All"
        case .images: return "Images"
        case .documents: return "Documents"
        case .other: return "Other"
        }
    }

    /// Whether the chip keeps a file of this name.
    func keeps(name: String) -> Bool {
        self == .all || LibraryDownloadKind.of(name: name) == self
    }

    /// A file's kind by its name: images, documents, or other. Never `.all`.
    static func of(name: String) -> LibraryDownloadKind {
        of(fileExtension: (name as NSString).pathExtension)
    }

    /// By its extension, with or without the dot, in any case.
    static func of(fileExtension: String) -> LibraryDownloadKind {
        let ext = (fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension).lowercased()
        guard !ext.isEmpty else { return .other }
        return of(type: UTType(filenameExtension: ext), fileExtension: ext)
    }

    /// By its type's identifier, "public.png", "com.adobe.pdf".
    static func of(typeIdentifier: String) -> LibraryDownloadKind {
        guard let type = UTType(typeIdentifier) else { return .other }
        return of(type: type, fileExtension: type.preferredFilenameExtension ?? "")
    }

    /// The type decides when the Mac knows it; the lists below decide for
    /// the extensions it may not, so the answer is the same on every Mac.
    private static func of(type: UTType?, fileExtension ext: String) -> LibraryDownloadKind {
        if imageExtensions.contains(ext) || type?.conforms(to: .image) == true { return .images }
        if documentExtensions.contains(ext) { return .documents }
        if let type, documentTypes.contains(where: { type.conforms(to: $0) }) { return .documents }
        return .other
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg", "avif", "ico",
    ]

    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "pages", "txt", "rtf", "md", "csv", "xls", "xlsx", "numbers", "ppt", "pptx", "key",
        "odt", "ods", "odp", "epub", "html", "json", "xml",
    ]

    private static let documentTypes: [UTType] = [.pdf, .text, .presentation, .spreadsheet, .compositeContent]
}

enum LibraryDownloadsModel {
    // MARK: - the line under a name

    /// A finished file's second line: what kind of file it is, as the
    /// Finder would call it, and the site it came from: "Disk Image from
    /// github.com". The kind alone when nobody knows the site.
    static func describe(name: String, host: String) -> String {
        let what = kindName(ofExtension: (name as NSString).pathExtension)
        let site = bare(host)
        return site.isEmpty ? what : "\(what) from \(site)"
    }

    /// What a kind of file is called: the Mac's own word for a type it
    /// knows; "ZST File" for an extension nobody declared; "File" for a
    /// name with no extension. It starts a line, so with a capital: the
    /// Mac says "text" for a .txt.
    static func kindName(ofExtension fileExtension: String) -> String {
        let ext = fileExtension.lowercased()
        guard !ext.isEmpty else { return "File" }
        if let type = UTType(filenameExtension: ext), type.isDeclared,
           let said = type.localizedDescription, !said.isEmpty {
            return said.prefix(1).uppercased() + said.dropFirst()
        }
        return "\(ext.uppercased()) File"
    }

    /// A host as a site is named: lowercased, without its "www.".
    static func bare(_ host: String) -> String {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: - sizes

    private static let units = ["KB", "MB", "GB", "TB"]
    /// Sizes read the same on every Mac, as the rest of the app's numbers do.
    private static let plain = Locale(identifier: "en_US_POSIX")

    /// A size as the Finder writes it, in thousands: "980 bytes", "12 KB",
    /// "3 MB", "1.5 GB".
    static func bytes(_ count: Int64) -> String {
        let count = max(0, count)
        if count < 1000 { return count == 1 ? "1 byte" : "\(count) bytes" }
        var value = Double(count) / 1000
        var unit = 0
        // What will be written, not what is: 999.96 MB is written "1 GB".
        func written(_ value: Double, _ unit: Int) -> Double { unit == 0 ? value.rounded() : (value * 10).rounded() / 10 }
        while written(value, unit) >= 1000, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let shown = written(value, unit)
        let digits = shown == shown.rounded() ? String(format: "%.0f", locale: plain, shown)
                                              : String(format: "%.1f", locale: plain, shown)
        return "\(digits) \(units[unit])"
    }

    /// How far a download has got: both sizes in the total's unit, written
    /// once, "214 of 345 MB"; to a tenth from a gigabyte up, "1.2 of 4.7
    /// GB". What has come alone while nobody knows how big it is.
    static func progress(received: Int64, total: Int64) -> String {
        let received = max(0, received)
        guard total > 0 else { return bytes(received) }
        let got = min(received, total)
        guard total >= 1000 else { return "\(got) of \(total) bytes" }
        var scale = 1000.0
        var unit = 0
        while Double(total) / scale >= 999.5, unit < units.count - 1 {
            scale *= 1000
            unit += 1
        }
        let format = unit >= 2 ? "%.1f" : "%.0f"
        func amount(_ count: Int64) -> String { String(format: format, locale: plain, Double(count) / scale) }
        return "\(amount(got)) of \(amount(total)) \(units[unit])"
    }

    /// 0 to 1 for the bar; nil while nobody knows how big it is.
    static func fraction(received: Int64, total: Int64) -> Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(received) / Double(total)))
    }

    // MARK: - the list

    /// Every word typed is in the file's name or the site it came from,
    /// whatever the case or the accents. No words match everything.
    static func matches(name: String, host: String = "", query: String) -> Bool {
        let fields = [name, bare(host)]
        let loosely: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            fields.contains { $0.range(of: word, options: loosely) != nil }
        }
    }

    /// One row per file: where several name the same path, the newest, since
    /// the file there is that download now. A file deleted and downloaded
    /// again under the same name is one row, not its old one beside the new.
    /// The others keep the order they came in.
    static func newestPerPath<T>(_ items: [T], path: (T) -> String, date: (T) -> Date) -> [T] {
        var newest: [String: (at: Int, date: Date)] = [:]
        for (at, item) in items.enumerated() {
            let when = date(item)
            if let known = newest[path(item)], when < known.date { continue }
            newest[path(item)] = (at, when)
        }
        return items.enumerated().filter { newest[path($0.element)]?.at == $0.offset }.map(\.element)
    }

    static func newestPerPath<T: LibraryDownload>(_ items: [T]) -> [T] {
        newestPerPath(items, path: { $0.path }, date: { $0.date })
    }

    /// What Downloads lists of the files that came in: one row per file, of
    /// the kind picked, matching the words typed, newest first. `fileExists`
    /// leaves out the ones moved or deleted since, for a list that wants
    /// that; left alone, every file is listed.
    static func kept<T: LibraryDownload>(_ items: [T], kind: LibraryDownloadKind = .all, query: String = "",
                                         fileExists: (String) -> Bool = { _ in true }) -> [T] {
        newestPerPath(items)
            .filter { kind.keeps(name: $0.name) && matches(name: $0.name, host: $0.from, query: query) && fileExists($0.path) }
            .enumerated()
            .sorted { a, b in a.element.date != b.element.date ? a.element.date > b.element.date : a.offset < b.offset }
            .map(\.element)
    }
}
