import Foundation
import UniformTypeIdentifiers

// The Library's Media, as values: which files are media (images and videos,
// by their names), which folders are read for them (Downloads and Pictures,
// and in a test world never those), what is listed of the files found there
// (one row a file, the newest first, only so many), what the words typed
// find, and what the section says before it is turned on. Nothing here
// reads a folder: it is given the files found (RecentFile, FormFiles.swift)
// and the folders' addresses.
//
// Where this came from:
// - Opal's own RecentFiles (FormFiles.swift): a file as it is found at the
//   top of a folder, with when it came there and whether it is a screenshot
//   (`RecentFiles.look`, `captured`). This file takes those as they are.
// - The earlier Opal, search-browser/Sources/Opal/LibraryMedia.swift: `LibraryMedia.kind(of:)`, an
//   image or a video by its type; `scan`, newest first and one row for a
//   file found through two folders, 400 at most; `filter`, by name;
//   `duration`, a video's length as a clock; and `place(of:downloads:)`,
//   a test run's folders being its own. (c) 2026 Office Commun, MIT.

/// What a file is, of the two kinds Media lists.
enum LibraryMediaKind: String, Sendable {
    case image, video

    /// By its name's extension, in any case; nil for anything else.
    static func of(name: String) -> LibraryMediaKind? {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        return nil
    }
}

/// An image or a video found in one of the folders.
struct LibraryMediaItem: Equatable, Identifiable, Sendable {
    let url: URL
    let kind: LibraryMediaKind
    /// When it came into its folder, or was last changed.
    let date: Date
    let size: Int
    /// The folder it was found in, as that is called: "Downloads".
    let place: String
    /// A screenshot or a screen recording (RecentFiles.captured).
    let screenshot: Bool

    var id: String { url.path }
    var path: String { url.path }
    var name: String { url.lastPathComponent }

    /// What it is, in a word or two.
    var what: String {
        switch (screenshot, kind) {
        case (true, .image): return "Screenshot"
        case (true, .video): return "Screen recording"
        case (false, .image): return "Image"
        case (false, .video): return "Video"
        }
    }

    /// What it is and where it lies: "Screenshot in Downloads".
    var detail: String { "\(what) in \(place)" }
}

enum LibraryMediaModel {
    // MARK: - the folders

    /// A folder Media reads, and what it is called.
    struct Place: Equatable, Sendable {
        let url: URL
        let title: String
    }

    /// The folders read: Downloads, where downloads are saved if that is
    /// somewhere else, and Pictures.
    ///
    /// In a test world, never those. A setting may name the folders to
    /// read instead (`named`); with none named they are the world's own,
    /// inside its folder. A folder named that is, or lies inside, the
    /// Mac's real Downloads or Pictures is left out all the same, so no
    /// test run can be pointed at somebody's own files. Outside a test
    /// world the setting is not looked at.
    static func places(testing: Bool, named: [String]?, downloads: URL?, saveTo: URL?, pictures: URL?, world: URL) -> [Place] {
        if testing {
            guard let named else {
                return [Place(url: world.appendingPathComponent("Downloads", isDirectory: true), title: "Downloads"),
                        Place(url: world.appendingPathComponent("Media/Pictures", isDirectory: true), title: "Pictures")]
            }
            let real = [downloads, pictures].compactMap { $0?.standardizedFileURL.path }
            return named.compactMap { path -> Place? in
                guard path.hasPrefix("/") else { return nil }
                let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                guard !real.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) else { return nil }
                return Place(url: url, title: url.lastPathComponent)
            }
        }
        var out: [Place] = []
        func add(_ url: URL?, _ title: String?) {
            guard let url = url?.standardizedFileURL, !out.contains(where: { $0.url.path == url.path }) else { return }
            out.append(Place(url: url, title: title ?? url.lastPathComponent))
        }
        add(downloads, "Downloads")
        add(saveTo, nil)
        add(pictures, "Pictures")
        return out
    }

    // MARK: - what is listed

    /// The most listed at once: Media is for what came lately.
    static let most = 400

    /// Of the files found, the images and the videos: one row a file, even
    /// one found through two folders, the newest first, and of two that
    /// came at once the one whose name comes first, so the order holds
    /// still from one reading to the next.
    static func items(_ files: [RecentFile], most: Int = most) -> [LibraryMediaItem] {
        var seen = Set<String>()
        var out: [LibraryMediaItem] = []
        for file in files {
            guard let kind = LibraryMediaKind.of(name: file.name) else { continue }
            let url = file.url.standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            out.append(LibraryMediaItem(url: url, kind: kind, date: file.added, size: file.size, place: file.place,
                                        screenshot: file.capture))
        }
        out.sort { a, b in
            a.date != b.date ? a.date > b.date : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return Array(out.prefix(max(0, most)))
    }

    /// Every word typed is in the file's name, in what it is ("screenshot",
    /// "video") or in its folder's name, whatever the case or the accents.
    /// No words match everything.
    static func matches(_ item: LibraryMediaItem, query: String) -> Bool {
        let fields = [item.name, item.what, item.kind.rawValue, item.place]
        let loosely: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            fields.contains { $0.range(of: word, options: loosely) != nil }
        }
    }

    /// What is listed with these words typed, in the order it was in.
    static func shown(_ items: [LibraryMediaItem], query: String) -> [LibraryMediaItem] {
        items.filter { matches($0, query: query) }
    }

    // MARK: - what the section says

    /// Before it is turned on: what turning it on does, and the button.
    static let offer = (title: "Your media in the Library",
                        detail: "Show screenshots, images and videos from Downloads and Pictures here. Media never leaves this Mac.",
                        action: "Show Media")

    /// On, with nothing in the folders.
    static let empty = (title: "No media yet", detail: "Screenshots, images and videos in Downloads and Pictures show up here.")

    /// A video's length as a clock: "0:42", "3:00", "1:02:05".
    static func length(_ seconds: Double) -> String {
        let whole = seconds.isFinite ? max(0, Int(min(seconds, 360_000).rounded())) : 0
        let (hours, minutes, rest) = (whole / 3600, whole % 3600 / 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
