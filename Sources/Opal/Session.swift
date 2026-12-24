import Foundation

// What was open last time. A list of addresses and their names, and which one
// you were looking at, nothing else, because everything else is either on the
// page or in the history file next door.

enum Session {
    struct Entry: Codable {
        var url: String
        var title: String
        var pin: String?
        /// What you called the tab yourself, if anything. Missing from
        /// sessions written before a tab could be named.
        var name: String?
        /// When it was last looked at, in seconds since 1970, so a tab left
        /// alone overnight is still known to have been, after a relaunch.
        /// Missing from sessions written before it was kept.
        var seen: Double?
        /// Kept above the line (Kept.swift), and the folder of yours it is
        /// in: the folder's id, its name and whether it was open, on each of
        /// its tabs, there being no list of folders apart from them.
        var kept: Bool? = nil
        var folder: String? = nil
        var folderName: String? = nil
        var folderOpen: Bool? = nil
        /// The folders that folder is in, from the top down (Nest.path), on
        /// each of its tabs too; missing for one at the top of the kept, and
        /// from sessions written before a folder could be in another.
        var folderPath: [Step]? = nil
        /// For a search's folder, among today's tabs: the words searched.
        var folderSearch: String? = nil
        /// For a folder you made of today's tabs, among them (Nest.fleeting).
        var folderToday: Bool? = nil
        var folderOrdinaryToday: Bool? = nil
        /// For one a ⌘-click or a ⌥⇧-click made (Nest.linked): its mark is
        /// its site's, or its emoji. Missing from sessions written before.
        var folderLinked: Bool? = nil
        /// A live folder's source, on each of its tabs, and a tab it
        /// brought, what it is (Live.swift).
        var folderLive: Live? = nil
        var live: LiveMark? = nil
        var customMark: String? = nil
        var folderMark: String? = nil
        var folderColor: String? = nil
        /// How many times it has been on screen (Tab.visits), so a tab you
        /// keep coming back to stays awake after a relaunch too.
        var visits: Int? = nil
        /// The tab's own id, the same after a relaunch, which is what sync
        /// knows it by (PLAN-sync.md). Missing from sessions written before.
        var id: String? = nil
        /// How far down the page it was read (Tab.depth).
        var depth: Double? = nil
        /// A pin's or a kept tab's home, the address it was pinned or kept
        /// at, and that page's title (PinnedHome.swift). Missing from
        /// sessions written before: the address it is at.
        var home: String? = nil
        var homeTitle: String? = nil
        /// In a window other than the first: a kept tab or a pin of the
        /// space as every window has it (KeptEverywhere.swift), its id the
        /// list's, read again from the list rather than from here. Missing
        /// from a window's own, and from sessions written before.
        var shared: Bool? = nil
        /// Missing in older sessions means WebKit. Unknown future names are
        /// retained as text and resolve to WebKit in this version.
        var engine: String? = nil
        /// Its address had a sign-in in it, cut from here: two such are two
        /// accounts', however alike.
        var signed: Bool? = nil
        var engineKind: PageEngineKind { engine.flatMap(PageEngineKind.init(rawValue:)) ?? .webKit }
        /// The engine this entry's tab comes back on.
        @MainActor var restoredEngine: PageEngineKind {
            EngineRules.restored(saved: engineKind, url: URL(string: url), standard: PageEngineFactory.requestedEngine)
        }
    }

    /// Two tabs side by side, by where each stands in `tabs`.
    struct Pair: Codable {
        var first: Int
        var second: Int
        var share: Double
    }

    struct Shape: Codable {
        var tabs: [Entry]
        var active: Int
        /// Missing from sessions written before two tabs could share the
        /// window.
        var pairs: [Pair]? = nil
        /// Left with no tab in front, the field over the page: it comes back
        /// so, as a space does in Arc, never on its first pin or folder tab.
        /// `active` is 0 beside it, which is all an Opal from before reads.
        /// Missing from a row left on a tab, and from sessions written before.
        var nothingInFront: Bool? = nil
    }

    /// Whether a tab at this address is written down: a web page, or a page
    /// on this Mac, as a start page of your own pinned (feedback #214),
    /// which Arc keeps and syncs as it is. Never about:blank, a data: or
    /// one of Opal's own pages.
    static func writes(_ url: URL) -> Bool { writes(url, pinned: false) }

    static func writes(_ url: URL, pinned: Bool) -> Bool {
        url.scheme?.hasPrefix("http") == true || url.isFileURL
    }

    /// The address the built-in mail page had, opal://mail. A row written
    /// before it was removed may still name it, loose or as a pin: it is
    /// never restored, and the row comes back without it.
    static func retiredMail(_ url: URL) -> Bool {
        url.scheme == DiaryPage.scheme && url.host() == "mail"
    }

    /// The first space's is the session there always was; another space's
    /// is a file of its own beside it (Spaces.swift).
    private static func file(_ space: UUID?, window: UUID? = nil) -> URL {
        if let window {
            let suffix = space.flatMap { $0 == Space.firstID ? nil : "-\($0.uuidString)" } ?? ""
            return Store.file("session-window-\(window.uuidString)\(suffix).json")
        }
        guard let space, space != Space.firstID else { return Store.file("session.json") }
        return Store.file("session-\(space.uuidString).json")
    }

    /// The row as last written: a row written a moment ago reads back as
    /// written, from memory while its write is still queued, without
    /// waiting for it, and from the disk once it has landed.
    static func read(space: UUID? = nil, window: UUID? = nil) -> Shape {
        MainBudget.chunk("session.read") {
            let file = file(space, window: window)
            if let queued = queued(file) { return queued }
            return readFile(file)
        }
    }

    /// The last shape asked to be written to each file whose write has not
    /// landed yet, and how many of its writes are still queued.
    private static let pendingLock = NSLock()
    private static var pending: [URL: (shape: Shape, count: Int)] = [:]
    /// The last row whose write failed, for each file with none landed
    /// since: read from here as a queued one is, and tried again (`again`).
    /// `done`: what its landing tells, as when it was first asked.
    private static var unwritten: [URL: (shape: Shape, done: () -> Void)] = [:]

    private static func queued(_ file: URL) -> Shape? {
        pendingLock.lock(); defer { pendingLock.unlock() }
        return pending[file]?.shape ?? unwritten[file]?.shape
    }

    private static func asked(_ file: URL, _ shape: Shape) {
        pendingLock.lock(); defer { pendingLock.unlock() }
        pending[file] = (shape, (pending[file]?.count ?? 0) + 1)
    }

    /// A write off the queue. `failed`: the row it could not write, kept
    /// until one for the file lands; nil clears what an earlier one left.
    private static func landed(_ file: URL, failed: (shape: Shape, done: () -> Void)? = nil) {
        pendingLock.lock(); defer { pendingLock.unlock() }
        unwritten[file] = failed
        guard let entry = pending[file] else { return }
        pending[file] = entry.count > 1 ? (entry.shape, entry.count - 1) : nil
    }

    private static func readFile(_ file: URL) -> Shape {
        // No row yet, a new space's or one an import is filling: none in
        // front, so what is put in it is not woken for it either.
        guard let data = try? Data(contentsOf: file) else { return Shape(tabs: [], front: nil) }
        // One tab that cannot be read loses that tab, not the row (`salvage`).
        if let shape = decode(data) { return shape }
        // A file that's there but won't decode is not the same as no
        // file: something wrote it, and overwriting it on the next save
        // without a trace is how yesterday's tabs actually disappear.
        return mend(file)
    }

    /// A row whose bytes did not read, mended in the queue with the
    /// writes, so none lands in the middle. Read again first: a write may
    /// have landed since those bytes were read, and a row that reads now
    /// is the row. One that still does not is kept under a name of its
    /// own, a copy and not a move, and then the row as it last read
    /// (LastGood) takes its place with one write, for whatever reads the
    /// file itself. At no moment is there no row: if the copy cannot go
    /// back, the damaged row stays where it is and the next launch mends
    /// it again, where a row moved away and not replaced would open empty
    /// with its tabs in the copy beside it.
    static func mend(_ file: URL) -> Shape {
        writes.sync {
            let empty = Shape(tabs: [], front: nil)
            guard let data = try? Data(contentsOf: file) else { return empty }
            if let shape = decode(data) { return shape }
            guard let last = LastGood.read(previousOf: file, health: health), let shape = decode(last) else {
                // Nothing to put in its place: set aside, as it always was.
                Store.quarantine(file)
                return empty
            }
            do {
                try put(data, LastGood.aside(file))
                try put(last, file)
            } catch {
                NSLog("Opal: %@ does not read, and its last good copy could not take its place: %@",
                      file.lastPathComponent, String(describing: error))
            }
            return shape
        }
    }

    /// Every write goes through this queue, one after another, so a later
    /// one never lands under an earlier one. On the main thread a write is
    /// queued and the thread goes on: encoding a row of 150 tabs and the
    /// atomic write are no work for the window. Reads wait for what is
    /// queued (`read`, `settle`). Quitting doesn't wait for a background
    /// queue, and a session handed to one on the way out may never reach
    /// the disk, so what is written inside `land` (the way out) is on disk
    /// before it returns, with everything queued before it.
    private static let writes = DispatchQueue(label: "opal.session", qos: .utility)

    /// How a row's bytes reach the disk: whole or not at all. A test of a
    /// write that fails puts its own in the way; nothing else sets it.
    static var put: (Data, URL) throws -> Void {
        get { pendingLock.lock(); defer { pendingLock.unlock() }; return putting }
        set { pendingLock.lock(); defer { pendingLock.unlock() }; putting = newValue }
    }
    private static var putting: (Data, URL) throws -> Void = LastGood.atomic

    /// How a retry waits its turn: in the queue, after `wait`. A test of
    /// the waits puts its own in the way; nothing else sets it.
    static var later: (TimeInterval, @escaping () -> Void) -> Void {
        get { pendingLock.lock(); defer { pendingLock.unlock() }; return waiting }
        set { pendingLock.lock(); defer { pendingLock.unlock() }; waiting = newValue }
    }
    private static var waiting: (TimeInterval, @escaping () -> Void) -> Void = { wait, work in
        writes.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Inside `land`: writes asked for with `now` wait for the disk.
    /// Touched on the main thread only.
    private static var landing = 0

    /// Every write asked for so far, on disk, one that failed tried once
    /// more: a quit gets a second go at a row the disk refused.
    static func settle() {
        writes.sync {
            pendingLock.lock()
            let failed = Array(unwritten.keys)
            pendingLock.unlock()
            for file in failed { again(file) }
        }
    }

    /// A row on its way to the disk, in the queue. One that cannot be
    /// encoded, or would not read back whole, replaces nothing: the row
    /// before it stays. Otherwise what it replaces is kept first (LastGood).
    private enum Stored { case written, failed, refused }

    private static func store(_ shape: Shape, in file: URL) -> Stored {
        guard let data = try? JSONEncoder().encode(shape),
              let back = try? JSONDecoder().decode(Shape.self, from: data), back.tabs.count == shape.tabs.count else {
            NSLog("Opal: %@ could not be encoded and was not written", file.lastPathComponent)
            return .refused
        }
        guard (try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )) != nil, LastGood.write(data, to: file, health: health, put: { try put($0, $1) }) else { return .failed }
        return .written
    }

    /// The files with a retry of their own waiting. Touched in the queue only.
    private static var retrying: Set<URL> = []
    /// How long after a failed write it is first tried again, and the
    /// longest between two tries: the wait doubles in between.
    static let retries: (first: TimeInterval, longest: TimeInterval) = (1, 60)

    /// In the queue: a file whose write failed, tried again by itself, for
    /// as long as it fails and nothing newer has landed.
    private static func retry(_ file: URL, after wait: TimeInterval = retries.first) {
        guard retrying.insert(file).inserted else { return }
        later(wait) {
            retrying.remove(file)
            if !again(file) { retry(file, after: min(wait * 2, retries.longest)) }
        }
    }

    /// In the queue: the row a file is still owed, tried once. False only
    /// when it failed again.
    @discardableResult
    private static func again(_ file: URL) -> Bool {
        pendingLock.lock()
        let owed = unwritten[file]
        pendingLock.unlock()
        guard let owed else { return true }
        let stored = store(owed.shape, in: file)
        guard stored != .failed else { return false }
        pendingLock.lock()
        unwritten[file] = nil
        pendingLock.unlock()
        if stored == .written { owed.done() }
        return true
    }

    /// `work`, its writes on disk before this returns, as a quit or a
    /// closing window needs them, and every write queued before them.
    static func land(_ work: () -> Void) {
        landing += 1
        defer {
            landing -= 1
            settle()
        }
        work()
    }

    /// Whether a write asked for `now` from this thread waits for the disk:
    /// on the way out, or off the main thread, where waiting holds up no
    /// window and the caller may be about to exit.
    static func waits(now: Bool, main: Bool, landing: Int) -> Bool {
        now && (landing > 0 || !main)
    }

    /// Posted on the main thread after the first window's row of a space is
    /// on disk, the space as the object: what sync listens for.
    static let written = Notification.Name("opal.session.written")

    /// A recovery can clear its old row only after the destination is on
    /// disk. Both writes use the same queue; an interrupted clear leaves
    /// both copies for the recovery's identity merge on the next launch.
    static func write(now: Bool = false, space: UUID? = nil, window: UUID? = nil, clearing source: UUID? = nil, _ shape: Shape) {
        let file = Session.file(space, window: window)
        let old = source.map { Session.file($0) }.flatMap { $0 == file ? nil : $0 }
        let empty = Shape(tabs: [], active: 0)
        asked(file, shape)
        // What a landed row tells: the source of a recovery cleared, then
        // the row itself.
        let done = {
            // Do not publish an empty pending source. Until the copy has
            // landed it is still readable, and a newer queued source write
            // must keep its own pending value rather than be masked here.
            if let old, store(empty, in: old) == .written, let source {
                DispatchQueue.main.async { NotificationCenter.default.post(name: written, object: source) }
            }
            if window == nil {
                DispatchQueue.main.async { NotificationCenter.default.post(name: written, object: space ?? Space.firstID) }
            }
        }
        let put = { MainBudget.chunk("session.write") {
            let stored = store(shape, in: file)
            // A row the disk refused is still what a read answers, and is
            // tried again: by itself, and once more whenever writes settle.
            landed(file, failed: stored == .failed ? (shape, done) : nil)
            switch stored {
            case .written: done()
            case .failed: retry(file)
            case .refused: break
            }
        } }
        // One after another, in the order they were asked for: a later write
        // never lands under an earlier one, however long each takes. `now`
        // means no debounce; it waits for the disk only on the way out.
        if waits(now: now, main: Thread.isMainThread, landing: landing) {
            writes.sync(execute: put)
        } else {
            writes.async(execute: put)
        }
    }

    /// A deleted space's, gone with it.
    /// In the queue with the writes: one still queued for the space lands
    /// before it, not after, over a space already gone.
    static func erase(space: UUID) {
        guard space != Space.firstID else { return }
        let row = file(space), folder = Store.folder
        writes.sync {
            // Its last good copy too, and a write of it still owed: neither
            // brings back a space that is gone.
            var gone = [row]
            if let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                gone += files.filter { $0.lastPathComponent.hasPrefix("session-window-")
                    && $0.lastPathComponent.hasSuffix("-\(space.uuidString).json") }
            }
            pendingLock.lock()
            for file in gone { unwritten[file] = nil }
            pendingLock.unlock()
            for file in gone {
                try? FileManager.default.removeItem(at: file)
                LastGood.forget(file)
            }
        }
    }
}

extension Session.Shape {
    /// A row with `front` in front, its place in `tabs`, below zero for one
    /// of the shared pins (SharedPins.swift), nil for none at all.
    init(tabs: [Session.Entry], front: Int?, pairs: [Session.Pair]? = nil) {
        self.init(tabs: tabs, active: front ?? 0, pairs: pairs, nothingInFront: front == nil ? true : nil)
    }

    /// The place of the tab in front, below zero for a shared pin, nil when
    /// the row was left with none.
    var front: Int? { nothingInFront == true ? nil : active }
}
