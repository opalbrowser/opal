import AppKit
import SwiftUI

// The Library's Downloads: every file that came in, as the window's list of
// them keeps it (Loot.swift), and above them the ones still coming
// (Hoard.swift) with how far each has got. All of them, the images or the
// documents; searched by name or by the site a file came from; a file
// opened, shown in the Finder, copied, moved to the Trash, or carried out
// of the window as itself. One whose file has gone from the disk is drawn
// faint, and only taken off the list.
//
// This file is the section as drawn and the window's side of it. A file's
// kind, the line under its name, the sizes and what the words find are
// LibraryDownloadsModel.swift.
//
// The section follows the Archive's (LibraryArchive.swift, ported from
// the earlier Opal: search-browser/Sources/Opal/LibraryArchive.swift and
// LibraryDownloads.swift, the kinds over the list, the ones under way
// first, a row lit under the pointer with what it offers; (c) 2026 Office
// Commun, MIT), redrawn to this browser's design.

/// A kept download says for itself what a row of Downloads asks.
extension Keep: LibraryDownload {}

/// What Downloads says around its rows, and what it reads of a file.
enum LibraryDownloads {
    /// The chips over the list. "Other" is a kind (LibraryDownloadKind),
    /// not a chip: the design offers these three.
    static let chips: [LibraryDownloadKind] = [.all, .images, .documents]

    /// What the disk says of a file, read as its row comes into sight.
    struct Facts: Equatable {
        /// Still where it was downloaded to.
        var there: Bool
        var size: Int64?
    }

    static func facts(_ path: String) -> Facts {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return Facts(there: false, size: nil) }
        return Facts(there: true, size: (attributes[.size] as? NSNumber)?.int64Value)
    }

    /// The site a file is said to be from: the address it came from, or
    /// the page it was downloaded on.
    static func host(_ keep: Keep) -> String {
        keep.from.isEmpty ? keep.page?.host() ?? "" : keep.from
    }

    /// The line under a file's name: its kind and its site, and that it
    /// has gone when it has.
    static func detail(_ keep: Keep, there: Bool, now: Date = Date()) -> String {
        var said = LibraryDownloadsModel.describe(name: keep.name, host: host(keep))
        // Named by Tidy Downloads today: what the site called it, as the
        // card over the column's button said it (HoardStack, KeptCard).
        if there, renamed(keep, now: now), let was = keep.was { said += ", renamed from " + was }
        return there ? said : said + ", moved or deleted"
    }

    /// Named by Tidy Downloads today: its row offers the name back.
    static func renamed(_ keep: Keep, now: Date = Date()) -> Bool {
        keep.was != nil && keep.renamed.map { Calendar.current.isDate($0, inSameDayAs: now) } == true
    }

    /// The line under one still coming: stopped, failed, or how much of
    /// how much and how fast, "214 of 345 MB, 12 MB a second". Nothing new
    /// for a while: "Stalled, 214 of 345 MB" (Hoard.stallAfter).
    static func said(_ fetch: Hoard.Fetch, step: Hoard.Step, now: Date = Date()) -> String {
        if fetch.paused { return "Paused" }
        if fetch.failed { return "Couldn’t download" }
        if fetch.stalled {
            return step.got > 0 || step.total > 0
                ? "Stalled, " + LibraryDownloadsModel.progress(received: step.got, total: step.total) : "Stalled"
        }
        guard step.got > 0 || step.total > 0 else { return "Starting…" }
        let progress = LibraryDownloadsModel.progress(received: step.got, total: step.total)
        let spent = now.timeIntervalSince(fetch.started)
        guard spent >= 1, step.got > 0, step.got < step.total || step.total <= 0 else { return progress }
        return progress + ", " + LibraryDownloadsModel.bytes(Int64(Double(step.got) / spent)) + " a second"
    }

    /// What the section says with nothing listed: no downloads at all, or
    /// none of the kind picked. A search that found nothing says what every
    /// section says (LibrarySectionView.empty).
    static func empty(kind: LibraryDownloadKind, searching: Bool, barren: Bool) -> (title: String, detail: String) {
        if searching || barren { return LibrarySectionView.empty(.downloads, searching: searching) }
        switch kind {
        case .images: return ("No images", "")
        case .documents: return ("No documents", "")
        case .other: return ("No other files", "")
        case .all: return LibrarySectionView.empty(.downloads, searching: false)
        }
    }

    /// A file to the Trash, and where it landed there. The Finder's own;
    /// a test moves it somewhere of its own instead.
    @MainActor static var trash: (URL) throws -> URL? = { file in
        var landed: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &landed)
        return landed as URL?
    }
}

extension Browser {
    /// What Downloads lists now: the ones still coming and the files kept,
    /// of the kind picked, or while searching, whatever the words find.
    var libraryDownloadRows: (fetches: [Hoard.Fetch], kept: [Keep], searching: Bool) {
        let query = library.search(in: .downloads).trimmingCharacters(in: .whitespacesAndNewlines)
        let kind: LibraryDownloadKind = query.isEmpty ? library.drawnDownloadKind : .all
        let fetches = hoard.fetches.filter {
            kind.keeps(name: $0.name) && LibraryDownloadsModel.matches(name: $0.name, host: $0.from, query: query)
        }
        return (fetches, LibraryDownloadsModel.kept(loot.kept, kind: kind, query: query), !query.isEmpty)
    }

    /// A row clicked: the file opened, if it is still there.
    func openDownload(_ keep: Keep) {
        guard keep.stillThere else { return }
        loot.open(keep)
    }

    /// Copy: the file itself on the clipboard, as the cards over the
    /// column's button put it there (HoardStack, KeptCard).
    func copyDownload(_ keep: Keep, to board: NSPasteboard = .general) {
        board.clearContents()
        board.writeObjects([keep.url as NSURL])
    }

    /// Copy Path: where the file is, as words.
    func copyDownloadPath(_ keep: Keep, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(keep.path, forType: .string)
    }

    /// Move to Trash: the file to the Trash and its row off the list, with
    /// ⌘Z or the corner's Undo to put both back.
    func trashDownload(_ keep: Keep) {
        let landed: URL?
        do {
            landed = try LibraryDownloads.trash(keep.url)
        } catch {
            announce("Couldn’t move \(keep.name) to the Trash", mark: "exclamationmark.triangle")
            return
        }
        let gone = loot.forget([keep])
        undoable("Moved to Trash", mark: "trash") { [weak self] in
            if let landed, !FileManager.default.fileExists(atPath: keep.path) {
                try? FileManager.default.moveItem(at: landed, to: keep.url)
            }
            self?.loot.putBack(gone)
        }
    }

    /// A file that has gone, taken off the list; ⌘Z puts its row back.
    func forgetDownload(_ keep: Keep) {
        let gone = loot.forget([keep])
        undoable("Removed 1 download", mark: "xmark") { [weak self] in self?.loot.putBack(gone) }
    }

    /// Clear all: asked as the field's Downloads asks it, and then the
    /// list emptied. The files stay.
    func askClearDownloads() {
        Task { @MainActor [weak self] in
            let yes = await Questions.shared.ask(Question(
                title: "Clear the list of downloads?", detail: "The files stay where they are, in the Finder.",
                glyph: "arrow.down.circle", yes: "Clear List"
            ))
            if yes { self?.loot.forgetAll() }
        }
    }
}

/// The Downloads section: its header and search, the chips, the ones still
/// coming, and the files under their days.
struct LibraryDownloadsView: View {
    let browser: Browser
    let state: LibraryState
    @ObservedObject private var loot: Loot
    @ObservedObject private var hoard: Hoard
    @Environment(\.colorScheme) private var scheme

    init(browser: Browser, state: LibraryState) {
        self.browser = browser
        self.state = state
        loot = browser.loot
        hoard = browser.hoard
    }

    var body: some View {
        let section = LibrarySection.downloads
        let kind = state.drawnDownloadKind
        let listed = browser.libraryDownloadRows
        let barren = loot.kept.isEmpty && hoard.fetches.isEmpty
        let nothing = listed.fetches.isEmpty && listed.kept.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader(title: section.title, subtitle: section.subtitle) {
                LibrarySearch(text: Binding(get: { state.search(in: section) }, set: { state.queries[section] = $0 }),
                              prompt: "Search " + section.title.lowercased())
            }
            .padding(.bottom, 12)
            if listed.searching {
                // Nothing found says so in the middle of the section, once.
                if !nothing {
                    Text(LibraryArchive.count(listed.fetches.count + listed.kept.count))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.muted)
                }
            } else if !barren {
                HStack(spacing: 6) {
                    ForEach(LibraryDownloads.chips, id: \.self) { each in
                        LibraryChip(each.title, on: kind == each) { state.downloadKind = each }
                    }
                    Spacer(minLength: 8)
                    if !loot.kept.isEmpty {
                        LibraryChip("Clear all", on: false) { browser.askClearDownloads() }
                    }
                }
            }
            if nothing {
                let words = LibraryDownloads.empty(kind: kind, searching: listed.searching, barren: barren)
                LibraryEmpty(symbol: section.symbol, title: words.title, detail: words.detail)
            } else {
                list(listed.fetches, listed.kept)
            }
        }
        // Looked at: a file that came in while the section is open does
        // not go on waiting by the foot's button (Hoard.seen).
        .onAppear { hoard.seen() }
        .onChange(of: hoard.landed) { _, landed in if landed { hoard.seen() } }
        .onChange(of: hoard.unseen) { _, unseen in if unseen { hoard.seen() } }
    }

    private func list(_ fetches: [Hoard.Fetch], _ kept: [Keep]) -> some View {
        let now = Date()
        // The headings in the app's own dates (AppDates), as the Archive's.
        let days = LibraryBuckets.grouped(kept, by: \.date, now: now, locale: AppDates.locale)
        let accent = LibraryInk.accent(browser.prefs, dark: scheme == .dark, private: browser.windowPurpose == .privateOnly)
        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !fetches.isEmpty {
                    LibraryLabel("In progress")
                        .padding(.horizontal, 10)
                        .padding(.top, 16)
                        .padding(.bottom, 6)
                    VStack(spacing: 4) {
                        ForEach(fetches) { fetch in
                            FetchLine(hoard: hoard, meter: hoard.meter, fetch: fetch, accent: accent)
                        }
                    }
                }
                ForEach(Array(days.enumerated()), id: \.element.title) { _, day in
                    LibraryLabel(day.title)
                        .padding(.horizontal, 10)
                        .padding(.top, 16)
                        .padding(.bottom, 6)
                    ForEach(day.items) { keep in
                        DownloadLine(keep: keep, time: LibraryArchive.time(keep.date, now: now),
                                     open: { browser.openDownload(keep) },
                                     reveal: { browser.loot.reveal(keep) },
                                     copy: { browser.copyDownload(keep) },
                                     trash: { browser.trashDownload(keep) },
                                     forget: { browser.forgetDownload(keep) },
                                     path: { browser.copyDownloadPath(keep) },
                                     folder: { NSWorkspace.shared.open(browser.currentDownloadFolder) },
                                     unname: LibraryDownloads.renamed(keep, now: now) ? { browser.hoard.undoName(keep) } : nil)
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }
}

/// One still coming: its kind's icon, its name, a thin bar for how far it
/// has got and the same in words, and Cancel; one that stopped offers to go
/// on, or to be taken off the list. There is no Pause: the browser's own
/// downloads stop only for good (Hoard.cancel).
struct FetchLine: View {
    let hoard: Hoard
    /// The numbers, ten times a second, watched by this line alone.
    @ObservedObject var meter: Hoard.Meter
    let fetch: Hoard.Fetch
    let accent: Color

    static let height: CGFloat = 60

    var body: some View {
        let step = meter.steps[fetch.id] ?? Hoard.Step()
        let fraction = LibraryDownloadsModel.fraction(received: step.got, total: step.total) ?? step.fraction
        HStack(spacing: 12) {
            FilePicture(path: fetch.name, side: DownloadLine.tile)
                .frame(width: DownloadLine.tile, height: DownloadLine.tile)
            VStack(alignment: .leading, spacing: 4) {
                Text(fetch.name)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Capsule()
                    .fill(Palette.ink.opacity(0.12))
                    .frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { room in
                            Capsule()
                                .fill(fetch.failed ? Palette.faint : accent)
                                .frame(width: room.size.width * (fraction ?? 0))
                        }
                    }
                    .accessibilityHidden(true)
                Text(LibraryDownloads.said(fetch, step: step))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if fetch.failed {
                    Button(fetch.paused ? "Resume" : "Try Again") { hoard.retry(fetch) }
                        .buttonStyle(.opal(.secondary, .small))
                    Button("Remove") { hoard.dismiss(fetch) }
                        .buttonStyle(.opal(.secondary, .small))
                } else {
                    Button("Cancel") { hoard.cancel(fetch) }
                        .buttonStyle(.opal(.secondary, .small))
                }
            }
            .fixedSize()
        }
        .frame(height: Self.height)
        .libraryRow(lit: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fetch.name)
    }
}

/// One file: its picture or its kind's icon, its name over its kind and
/// where it came from, how big it is and when it came; under the pointer,
/// what can be done with it where the size and the time were. A click
/// anywhere else on it opens the file, and the line is carried out of the
/// window as the file itself. One whose file has gone is faint, opens
/// nothing, and offers only to leave the list.
///
/// Not a button, as an Archive line is: a line that is dragged out takes
/// its click as a tap, as the cards over the column's button do (HoardStack).
struct DownloadLine: View {
    let keep: Keep
    let time: String
    let open: () -> Void
    let reveal: () -> Void
    let copy: () -> Void
    let trash: () -> Void
    let forget: () -> Void
    /// The menu's own, as the cards over the column's button had them:
    /// the file's path copied, the downloads' folder opened, and Tidy
    /// Downloads' name taken back while it is today's.
    let path: (() -> Void)?
    let folder: (() -> Void)?
    let unname: (() -> Void)?
    @State private var hovering: Bool
    /// What the disk said as the line came into sight, or under the pointer.
    @State private var read: LibraryDownloads.Facts?
    /// What it is told the disk says, for a picture of it.
    private let told: LibraryDownloads.Facts?

    static let height: CGFloat = 52
    static let tile: CGFloat = 34

    /// `hot`: drawn as under the pointer from the start, and `facts` what
    /// the disk would say, for a picture of it.
    init(keep: Keep, time: String, hot: Bool = false, facts: LibraryDownloads.Facts? = nil,
         open: @escaping () -> Void, reveal: @escaping () -> Void, copy: @escaping () -> Void,
         trash: @escaping () -> Void, forget: @escaping () -> Void,
         path: (() -> Void)? = nil, folder: (() -> Void)? = nil, unname: (() -> Void)? = nil) {
        self.keep = keep
        self.time = time
        self.open = open
        self.reveal = reveal
        self.copy = copy
        self.trash = trash
        self.forget = forget
        self.path = path
        self.folder = folder
        self.unname = unname
        _hovering = State(initialValue: hot)
        told = facts
    }

    var body: some View {
        let facts = told ?? read ?? LibraryDownloads.facts(keep.path)
        let there = facts.there
        ZStack(alignment: .trailing) {
            HStack(spacing: 12) {
                mark
                VStack(alignment: .leading, spacing: 2) {
                    Text(keep.name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(LibraryDownloads.detail(keep, there: there))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if hovering {
                    // Their room, kept in the line: they stand over it.
                    actions(there).hidden()
                } else {
                    Text(facts.size.map(LibraryDownloadsModel.bytes) ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(width: 70, alignment: .trailing)
                    Text(time)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(width: 64, alignment: .trailing)
                }
            }
            .frame(height: Self.height)
            .opacity(there ? 1 : 0.45)
            .libraryRow(lit: hovering)
            .onTapGesture { if there { open() } }
            // Taken out of the window, the file itself goes: into the
            // Finder, a message, a page that takes files.
            .onDrag { there ? NSItemProvider.file(keep.url) : NSItemProvider() }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(label(there, size: facts.size))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if there { open() } }
            if hovering {
                actions(there).padding(.horizontal, 10)
            }
        }
        // Asked of the disk again under the pointer: what is offered is
        // what can still be done.
        .onHover { over in
            if over, told == nil { read = LibraryDownloads.facts(keep.path) }
            hovering = over
        }
        .onAppear { if told == nil { read = LibraryDownloads.facts(keep.path) } }
        .contextMenu {
            if there {
                Button("Open", action: open)
                Button("Show in Finder", action: reveal)
                Button("Copy", action: copy)
                if let path { Button("Copy Path", action: path) }
                if let unname { Button("Undo Rename", action: unname) }
                Divider()
                Button("Move to Trash", action: trash)
            } else {
                Button("Remove from List", action: forget)
            }
            if let folder {
                Divider()
                Button("Open Downloads Folder", action: folder)
            }
        }
    }

    /// A picture's own look on a small tile; any other file's icon, since a
    /// page of text or a PDF that small is a blank white square.
    @ViewBuilder private var mark: some View {
        if LibraryDownloadKind.of(name: keep.name) == .images {
            FilePicture(path: keep.path, side: Self.tile, fill: true)
                .frame(width: Self.tile, height: Self.tile)
                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        } else {
            Image(nsImage: Thumbs.shared.icon(for: keep.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: Self.tile, height: Self.tile)
                .accessibilityHidden(true)
        }
    }

    private func actions(_ there: Bool) -> some View {
        HStack(spacing: 6) {
            if there {
                Button("Open", action: open)
                    .buttonStyle(.opal(.primary, .small))
                Button("Show in Finder", action: reveal)
                    .buttonStyle(.opal(.secondary, .small))
                Button("Copy", action: copy)
                    .buttonStyle(.opal(.secondary, .small))
                Button("Move to Trash", action: trash)
                    .buttonStyle(.opal(.secondary, .small))
            } else {
                Button("Remove", action: forget)
                    .buttonStyle(.opal(.secondary, .small))
                    .accessibilityLabel("Remove from List")
            }
        }
        .fixedSize()
    }

    private func label(_ there: Bool, size: Int64?) -> String {
        [keep.name, LibraryDownloads.detail(keep, there: there), size.map(LibraryDownloadsModel.bytes) ?? "", time]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
