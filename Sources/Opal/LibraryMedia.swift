import AppKit
import AVFoundation
import SwiftUI

// The Library's Media: the screenshots, images and videos lying in
// Downloads and Pictures, the newest first, each as its own picture, to
// find by name, open, show in the Finder, copy, or carry out of the window
// as the file itself. Nothing of them leaves the Mac: the pictures are
// Quick Look's, made here (Thumbs).
//
// It is off until it is turned on, here or in Settings › General
// (LibraryMediaSwitch). Until then the section is only the offer, and no
// folder is read, so macOS has nothing to ask about; turned off again, what
// was read is forgotten. Each folder is read at its top only: a photo
// library or a project's folder inside Pictures is not walked.
//
// In a test world it never reads the Mac's own Downloads or Pictures: a
// setting there names the folders to read instead ("library.media.folders",
// a list of paths), and with none named they are the world's own
// (LibraryMediaModel.places).
//
// This file is the section as drawn and the window's side of it. What is
// media, the folders and what the words find are LibraryMediaModel.swift.
//
// The folders are read by this browser's own RecentFiles (FormFiles.swift),
// as the field's Files reads them. The section follows the earlier Opal's
// (search-browser/Sources/Opal/LibraryMedia.swift: off until asked for and
// the offer in its place, what was found read off the main thread and
// forgotten when it is turned off, a grid of pictures with a video's play
// mark and length; (c) 2026 Office Commun, MIT), redrawn to this browser's
// design.

/// Whether Media is on: off until the person turns it on. One for the app,
/// kept in the settings, read by the Library and by Settings.
///
/// Observed as LibraryState is (docs/state-observation.md): a body reads
/// `drawn`.
@MainActor @Observable
final class LibraryMediaSwitch {
    static let shared = LibraryMediaSwitch()

    nonisolated static let key = "library.media"
    /// In a test world only: the folders to read, a list of paths, in
    /// place of Downloads and Pictures.
    nonisolated static let foldersKey = "library.media.folders"

    var on: Bool {
        didSet {
            settled &+= 1
            guard on != oldValue else { return }
            Store.settings.set(on, forKey: Self.key)
            // Off: what was read is not kept.
            if !on { LibraryMediaShelf.shared.forget() }
        }
    }
    /// See LibraryState.settled: a body run inside a change is told again.
    private(set) var settled = 0

    var drawn: Bool {
        _ = settled
        return on
    }

    private init() {
        on = Store.settings.bool(forKey: Self.key)
    }
}

/// What Media has found, read away from the main thread when asked, and
/// only while Media is on. One for the app: the folders are the same in
/// every window.
@MainActor @Observable
final class LibraryMediaShelf {
    static let shared = LibraryMediaShelf()

    struct Shown: Equatable {
        var items: [LibraryMediaItem] = []
        /// The folders are being read.
        var reading = false
        /// They have been read at least once since it was turned on.
        var read = false
    }

    private(set) var shown = Shown() {
        didSet { settled &+= 1 }
    }
    /// See LibraryState.settled: a body run inside a change is told again.
    private(set) var settled = 0

    var drawn: Shown {
        _ = settled
        return shown
    }

    /// Counts the readings, so an earlier one's answer is dropped.
    @ObservationIgnored private var ticket = 0

    /// The folders read again. With Media off nothing is read, whoever asks.
    @discardableResult
    func read(_ places: [LibraryMediaModel.Place]) -> Task<Void, Never>? {
        guard LibraryMediaSwitch.shared.on else { return nil }
        // No folder to read: nothing is found, and nothing is asked of the Mac.
        guard !places.isEmpty else {
            ticket += 1
            shown = Shown(items: [], reading: false, read: true)
            return nil
        }
        ticket += 1
        let mine = ticket
        shown.reading = true
        let look = LibraryMedia.look
        return Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { LibraryMediaModel.items(look(places)) }.value
            guard let self, mine == self.ticket, LibraryMediaSwitch.shared.on else { return }
            self.shown = Shown(items: found, reading: false, read: true)
        }
    }

    func forget() {
        ticket += 1
        shown = Shown()
    }
}

/// What Media asks of the Mac, and what it says around its pictures.
@MainActor
enum LibraryMedia {
    /// The folders read, as things are set.
    static func places(saveTo: URL?) -> [LibraryMediaModel.Place] {
        let files = FileManager.default
        return LibraryMediaModel.places(
            testing: Store.testing,
            named: Store.testing ? Store.settings.stringArray(forKey: LibraryMediaSwitch.foldersKey) : nil,
            downloads: files.urls(for: .downloadsDirectory, in: .userDomainMask).first,
            saveTo: saveTo,
            pictures: files.urls(for: .picturesDirectory, in: .userDomainMask).first,
            world: Store.folder
        )
    }

    /// The files at the top of the folders, as the field's Files finds
    /// them (RecentFiles.look); a test reads its own.
    static var look: @Sendable ([LibraryMediaModel.Place]) -> [RecentFile] = { places in
        RecentFiles.look(in: places.map { ($0.url, $0.title) }, kept: [])
    }

    /// A file opened with its app, and shown in the Finder; a test's own.
    static var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    static var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    /// What the section says with nothing listed. A search that found
    /// nothing says what every section says (LibrarySectionView.empty).
    static func empty(searching: Bool) -> (title: String, detail: String) {
        searching ? LibrarySectionView.empty(.media, searching: true) : LibraryMediaModel.empty
    }

    /// Videos' lengths, read once each.
    private static var lengths: [String: String] = [:]

    static func length(of item: LibraryMediaItem) async -> String? {
        guard item.kind == .video else { return nil }
        if let known = lengths[item.path] { return known }
        guard let seconds = try? await AVURLAsset(url: item.url).load(.duration).seconds, seconds.isFinite, seconds > 0 else { return nil }
        let said = LibraryMediaModel.length(seconds)
        if lengths.count > 600 { lengths.removeAll() }
        lengths[item.path] = said
        return said
    }
}

extension Browser {
    /// The folders Media reads in this window: Downloads, where this
    /// browser saves downloads, and Pictures.
    var libraryMediaPlaces: [LibraryMediaModel.Place] { LibraryMedia.places(saveTo: prefs.downloads) }

    /// What Media lists now: what was found, or while searching, whatever
    /// of it the words find.
    var libraryMediaRows: (items: [LibraryMediaItem], searching: Bool) {
        let query = library.search(in: .media).trimmingCharacters(in: .whitespacesAndNewlines)
        return (LibraryMediaModel.shown(LibraryMediaShelf.shared.drawn.items, query: query), !query.isEmpty)
    }

    /// Show Media: turned on, and the folders read for the first time,
    /// which is when macOS asks about the ones it guards.
    func showMedia() {
        LibraryMediaSwitch.shared.on = true
        readMedia()
    }

    /// Turned off: nothing is read from here on, and what was is forgotten.
    func hideMedia() {
        LibraryMediaSwitch.shared.on = false
    }

    /// The folders read again, as the section comes up. Nothing while
    /// Media is off.
    @discardableResult
    func readMedia() -> Task<Void, Never>? {
        LibraryMediaShelf.shared.read(libraryMediaPlaces)
    }

    /// A picture clicked: the file opened with its app, if it is still there.
    func openMedia(_ item: LibraryMediaItem) {
        guard FileManager.default.fileExists(atPath: item.path) else {
            announce("\(item.name) was moved or deleted", mark: "exclamationmark.triangle")
            readMedia()
            return
        }
        LibraryMedia.open(item.url)
    }

    func revealMedia(_ item: LibraryMediaItem) {
        LibraryMedia.reveal(item.url)
    }

    /// Copy: the file itself on the clipboard, as Downloads puts one there.
    func copyMedia(_ item: LibraryMediaItem, to board: NSPasteboard = .general) {
        board.clearContents()
        board.writeObjects([item.url as NSURL])
    }
}

/// The Media section: before it is on, the offer; on, its search and the
/// pictures.
struct LibraryMediaView: View {
    let browser: Browser
    let state: LibraryState

    var body: some View {
        let section = LibrarySection.media
        let on = LibraryMediaSwitch.shared.drawn
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader(title: section.title, subtitle: section.subtitle) {
                // Nothing to search until there is something read.
                if on {
                    LibrarySearch(text: Binding(get: { state.search(in: section) }, set: { state.queries[section] = $0 }),
                                  prompt: "Search " + section.title.lowercased())
                }
            }
            .padding(.bottom, 12)
            if on {
                found
            } else {
                let offer = LibraryMediaModel.offer
                LibraryOffer(symbol: section.symbol, title: offer.title, detail: offer.detail, action: offer.action) {
                    browser.showMedia()
                }
            }
        }
        // Read as the section comes up, and when it is turned on from
        // Settings while it is up; never while it is off (LibraryMediaShelf.read).
        .onAppear { browser.readMedia() }
        .onChange(of: on) { _, now in if now { browser.readMedia() } }
    }

    @ViewBuilder private var found: some View {
        let shelf = LibraryMediaShelf.shared.drawn
        let listed = browser.libraryMediaRows
        if listed.searching, !listed.items.isEmpty {
            Text(LibraryArchive.count(listed.items.count))
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.muted)
        }
        if !listed.items.isEmpty {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: MediaTile.narrowest), spacing: 14, alignment: .top)],
                          alignment: .leading, spacing: 14) {
                    ForEach(listed.items) { item in
                        MediaTile(item: item,
                                  open: { browser.openMedia(item) },
                                  reveal: { browser.revealMedia(item) },
                                  copy: { browser.copyMedia(item) })
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
        } else if shelf.read {
            let words = LibraryMedia.empty(searching: listed.searching)
            LibraryEmpty(symbol: LibrarySection.media.symbol, title: words.title, detail: words.detail)
        } else {
            // Being read for the first time: nothing is said yet.
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One image or video: its picture, 108 high, a play mark and its length on
/// a video, and its name under it. A click opens it, its menu shows it in
/// the Finder or copies it, and it is carried out of the window as the
/// file itself.
struct MediaTile: View {
    let item: LibraryMediaItem
    let open: () -> Void
    let reveal: () -> Void
    let copy: () -> Void
    @State private var hovering: Bool
    @State private var length: String?

    static let height: CGFloat = 108
    /// Four across in the Library at its own width, fewer in a narrow window.
    static let narrowest: CGFloat = 150

    /// `hot`: drawn as under the pointer from the start, for a picture of it.
    init(item: LibraryMediaItem, hot: Bool = false, open: @escaping () -> Void, reveal: @escaping () -> Void,
         copy: @escaping () -> Void) {
        self.item = item
        self.open = open
        self.reveal = reveal
        self.copy = copy
        _hovering = State(initialValue: hot)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.surface, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            // The picture is laid over a plate of the tile's own size: one
            // that fills is wider than its cell, and must not widen it.
            shape.fill(Palette.ink.opacity(0.06))
                .frame(height: Self.height)
                .frame(maxWidth: .infinity)
                .overlay { FilePicture(path: item.path, side: Self.height, fill: true) }
                .clipShape(shape)
                .overlay { if item.kind == .video { playing } }
            .overlay { shape.strokeBorder(Palette.ink.opacity(hovering ? 0.22 : 0.07), lineWidth: 1) }
            Text(item.name)
                .font(.system(size: 12))
                .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        // Taken out of the window, the file itself goes: into the Finder,
        // a message, a page that takes files.
        .onDrag { NSItemProvider.file(item.url) }
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
        .contextMenu {
            Button("Open", action: open)
            Button("Show in Finder", action: reveal)
            Button("Copy", action: copy)
        }
        .task(id: item.id) { length = await LibraryMedia.length(of: item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(item.detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
        .accessibilityAction(named: "Show in Finder", reveal)
        .accessibilityAction(named: "Copy", copy)
    }

    /// Over a video's picture: a play mark in its middle, and how long it
    /// runs in its corner once that is known.
    @ViewBuilder private var playing: some View {
        Symbol("play.fill", size: 12)
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.black.opacity(0.32)))
        if let length {
            Text(length)
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(Capsule().fill(Color.black.opacity(0.45)))
                .padding(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }
}

/// Settings › General's row for it, beside the downloads': the same switch
/// the section's button turns on.
struct LibraryMediaSetting: View {
    static let anchor = "library-media"

    var body: some View {
        let media = LibraryMediaSwitch.shared
        let on = media.drawn
        SettingsSwitch("Media in the Library", isOn: Binding(get: { on }, set: { media.on = $0 }))
            // Written out, as SettingsAnchorTests reads the sources for it.
            .settingsAnchor("library-media")
    }
}

// MARK: - the bench

extension Bench {
    /// What Media lists, as its section draws it, for `bench library state`.
    @MainActor static func libraryMedia(_ browser: Browser) -> [String: Any] {
        let shelf = LibraryMediaShelf.shared.shown
        let listed = browser.libraryMediaRows
        return [
            "on": LibraryMediaSwitch.shared.on,
            "folders": browser.libraryMediaPlaces.map(\.url.path),
            "reading": shelf.reading, "read": shelf.read, "found": shelf.items.count,
            "searching": listed.searching,
            "rows": listed.items.prefix(60).map { item in
                ["name": item.name, "kind": item.kind.rawValue, "detail": item.detail, "path": item.path,
                 "at": item.date.timeIntervalSince1970] as [String: Any]
            },
        ]
    }

    /// `bench library do media.…`: the offer's button, the switch back off,
    /// and what a picture's click and menu do. A picture is its place in
    /// `state`'s rows. Answers an error's words, or nil when it was done.
    @MainActor static func libraryMediaDo(_ browser: Browser, _ what: String, _ value: String) -> String? {
        func picture(_ act: (LibraryMediaItem) -> Void) -> String? {
            let items = browser.libraryMediaRows.items
            guard let at = Int(value), items.indices.contains(at) else { return "no such picture in Media: \(value)" }
            act(items[at])
            return nil
        }
        switch what {
        case "media.on": browser.showMedia()
        case "media.off": browser.hideMedia()
        case "media.read": browser.readMedia()
        case "media.open": return picture(browser.openMedia)
        case "media.reveal": return picture(browser.revealMedia)
        case "media.copy": return picture { browser.copyMedia($0) }
        default: return "library do media.on, media.off, media.read, media.open|reveal|copy N"
        }
        return nil
    }
}
