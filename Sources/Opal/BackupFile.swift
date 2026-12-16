import Compression
import Foundation

// A backup as one file: a dated copy of the sidebar (Backups.swift) zipped to
// where its owner said, and such a file taken in as one more copy in the
// list, to be restored the way any copy is (Backups.restoreAtLaunch). The
// file is a plain zip of the copy's folder, its files at the top and nothing
// else in it.
//
// A file from outside is anybody's. It is taken only when it is no larger
// than `limit`, zipped or unzipped, and when every file in it is a plain
// file under a name a copy may hold (Backups.keeps): no folder, no link, no
// path. That is asked of the list at the end of the zip before anything is
// unzipped, and again of what was unzipped, in a folder of its own that is
// removed whatever happens, before any of it is copied. What the files say
// is read too (`check`): windows by the thousand or a count no Opal wrote
// would meet every launch after a restore.
//
// Zipped with ditto, as an extension's package is (Crx.unpack). Unzipped
// here, from the bytes that were read once and judged: each file written as
// a plain file under its listed name, and never one byte more of it than the
// list said, so a file that holds more than it says, a link, or a file
// changed after it was looked at has no way in.

enum BackupFile {
    static let ext = "opalbackup"
    /// The most a file may be, and the most it may unzip to. The sidebars
    /// there are come to well under a megabyte.
    static let limit = 8 * 1024 * 1024

    enum Refused: Error, Equatable {
        /// No zip, or one that holds what no copy does, or no row that reads.
        case notABackup
        case tooLarge
    }

    // MARK: out

    /// A copy of the files as they are now (Backups.take, one the same as
    /// the newest is not made twice), zipped to `url`. Throws when there
    /// was nothing to copy or the file could not be written, and then
    /// leaves `url` as it was, a file already there included. `place`:
    /// the zip put where it was asked for.
    static func export(to url: URL, from folder: URL = Store.folder, into backups: URL = Backups.folder,
                       now: Date = Date(), scratch: URL = FileManager.default.temporaryDirectory,
                       place: (_ zip: URL, _ url: URL) throws -> Void = { zip, url in
                           // Over a file already there in one step, never by removing it first.
                           if FileManager.default.fileExists(atPath: url.path) {
                               _ = try FileManager.default.replaceItemAt(url, withItemAt: zip)
                           } else {
                               try FileManager.default.moveItem(at: zip, to: url)
                           }
                       }) throws {
        Backups.settle(folder)
        guard let point = Backups.take(.export, from: folder, into: backups, now: now) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let files = FileManager.default
        let work = try room(in: scratch)
        defer { try? files.removeItem(at: work) }
        let zip = work.appendingPathComponent("backup.zip")
        // The files and nothing of this Mac's about them: no attributes,
        // which ditto would zip as files of their own beside them.
        guard ditto(["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", point.path, zip.path]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try place(zip, url)
    }

    // MARK: in

    /// A file taken in as a copy in `backups`, named for now: returned, its
    /// folder's name. Refused, with nothing copied, when it is over
    /// `limit`, is no zip, holds anything but a copy's own files, or holds
    /// no row that reads.
    @discardableResult
    static func take(_ url: URL, into backups: URL = Backups.folder, now: Date = Date(),
                     scratch: URL = FileManager.default.temporaryDirectory) throws -> String {
        let files = FileManager.default
        // Its size first: one too large is never read. Asked of the disk,
        // not of the URL, which answers with what it was told before.
        guard let about = try? files.attributesOfItem(atPath: url.path), about[.type] as? FileAttributeType == .typeRegular,
              let size = (about[.size] as? NSNumber)?.intValue else { throw Refused.notABackup }
        guard size <= limit else { throw Refused.tooLarge }
        // What it says it holds, before any of it is written anywhere.
        // Read once: what is judged here is what is unzipped below.
        guard let bytes = try? Data(contentsOf: url), let listed = entries(in: [UInt8](bytes)),
              !listed.isEmpty, listed.count <= most, listed.allSatisfy({ allowed($0.name) }),
              Set(listed.map { $0.name.lowercased() }).count == listed.count else { throw Refused.notABackup }
        guard listed.reduce(0, { $0 + $1.size }) <= limit else { throw Refused.tooLarge }

        let work = try room(in: scratch)
        defer { try? files.removeItem(at: work) }
        let out = work.appendingPathComponent("out", isDirectory: true)
        try files.createDirectory(at: out, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for entry in listed {
            guard let data = unzipped(entry, from: bytes) else { throw Refused.notABackup }
            try data.write(to: out.appendingPathComponent(entry.name))
        }
        try check(out)
        try plain(out)
        guard let point = Backups.take(.imported, from: out, into: backups, now: now, fresh: true) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return point.lastPathComponent
    }

    /// A name a copy may hold, and a name only: `keeps` lets a row's name
    /// have anything in its middle, a path out included.
    private static func allowed(_ name: String) -> Bool {
        Backups.keeps(name) && !name.contains("/")
    }

    /// The most files a copy from outside may hold: a row for each space
    /// in each window, and no sidebar has hundreds.
    static let most = 512
    /// The most windows its list may name, open and closed.
    static let mostWindows = 64
    /// The most tabs one row may hold: each is a tab made at launch.
    static let mostTabs = 5000
    /// The most a tab may say it was visited.
    static let mostVisits = 1_000_000

    /// A folder of files unzipped, before any of it is copied: every one a
    /// plain file under a copy's own name (a link is where it points, and
    /// a folder is more files), no more of them than `limit`, among them a
    /// row that reads, and nothing in them that no Opal wrote (`sane`).
    static func check(_ folder: URL) throws {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: folder.path), !names.isEmpty, names.count <= most else {
            throw Refused.notABackup
        }
        var total = 0
        for name in names {
            // Of the name itself, never of what a link points to.
            guard allowed(name), let about = try? files.attributesOfItem(atPath: folder.appendingPathComponent(name).path),
                  about[.type] as? FileAttributeType == .typeRegular else { throw Refused.notABackup }
            total += (about[.size] as? NSNumber)?.intValue ?? 0
        }
        guard total <= limit else { throw Refused.tooLarge }
        guard Backups.holds(folder) != nil, names.allSatisfy({ sane($0, in: folder) }) else { throw Refused.notABackup }
    }

    /// What a file says, where saying it wrongly would meet every launch
    /// after a restore: the list of windows no longer than a person's, a
    /// row of no more tabs than a person keeps, and each of them at an address a row is written with
    /// (Session.writes) and visited a number of times that can be counted
    /// past. A row that does not read at all is the launch's to set aside.
    private static func sane(_ name: String, in folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return false }
        if name == "windows.json" {
            guard let list = try? JSONDecoder().decode([String: [UUID]].self, from: data) else { return false }
            return list.values.reduce(0, { $0 + $1.count }) <= mostWindows
        }
        guard name.hasPrefix("session"), let row = Session.decode(data) else { return true }
        return row.tabs.count <= mostTabs && row.tabs.allSatisfy { tab in
            (0...mostVisits).contains(tab.visits ?? 0)
                && URL(string: tab.url).map { Session.writes($0, pinned: tab.pin != nil) } == true
        }
    }

    /// The list of spaces in a folder unzipped, with what a file may not
    /// say for its owner taken out: a results page of a space's own, which
    /// would send every search in it to the file's choice of site. The
    /// space searches as Settings › Search says until it is set again.
    private static func plain(_ folder: URL) throws {
        let file = folder.appendingPathComponent("spaces.json")
        guard let data = try? Data(contentsOf: file), var spaces = try? JSONDecoder().decode([Space].self, from: data),
              spaces.contains(where: { $0.search == Engine.custom.rawValue || $0.searchCustom != nil }) else { return }
        for at in spaces.indices where spaces[at].search == Engine.custom.rawValue || spaces[at].searchCustom != nil {
            if spaces[at].search == Engine.custom.rawValue { spaces[at].search = nil }
            spaces[at].searchCustom = nil
        }
        try JSONEncoder().encode(spaces).write(to: file)
    }

    /// What a zip says it holds, from the list at its end: each file's
    /// name and its size unzipped. Nil when it is no zip, or one of more
    /// than four gigabytes or sixty-five thousand files, whose list is
    /// kept another way.
    static func listed(in zip: Data) -> [(name: String, size: Int)]? {
        entries(in: [UInt8](zip))?.map { ($0.name, $0.size) }
    }

    /// One file of a zip, as its list tells of it: how it is packed (0 as
    /// it is, 8 deflated), how long packed and unpacked, and where it
    /// starts.
    struct Listed {
        let name: String
        let size: Int
        let packed: Int
        let method: Int
        let at: Int
        let locked: Bool
        /// A file and nothing else: not a link or a folder, which a zip
        /// names in the same list with a kind of their own.
        let plain: Bool
    }

    static func entries(in bytes: [UInt8]) -> [Listed]? {
        func two(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func four(_ at: Int) -> Int { two(at) | two(at + 2) << 16 }
        // The end record: 22 bytes and a comment of up to 65535 after them.
        guard bytes.count >= 22 else { return nil }
        var end = bytes.count - 22
        let first = max(0, end - 65_535)
        while end >= first, four(end) != 0x0605_4b50 { end -= 1 }
        guard end >= first else { return nil }
        let count = two(end + 10)
        var at = four(end + 16)
        var listed: [Listed] = []
        for _ in 0..<count {
            guard at + 46 <= bytes.count, four(at) == 0x0201_4b50 else { return nil }
            let length = two(at + 28)
            guard at + 46 + length <= bytes.count,
                  let name = String(bytes: bytes[(at + 46)..<(at + 46 + length)], encoding: .utf8) else { return nil }
            // The kind, where the zip was made on a Mac or another Unix:
            // the high bits of its mode, 0o10 for a file. None said is a file.
            let kind = Int(bytes[at + 5]) == 3 ? (four(at + 38) >> 28) & 0xf : 0
            listed.append(Listed(name: name, size: four(at + 24), packed: four(at + 20), method: two(at + 10),
                                 at: four(at + 42), locked: two(at + 8) & 1 == 1, plain: kind == 0 || kind == 0o10))
            at += 46 + length + two(at + 30) + two(at + 32)
        }
        return listed
    }

    /// A listed file's bytes, unpacked here: exactly as many as the list
    /// said, or nil. One packed some other way, locked with a password, or
    /// holding more or fewer bytes than it says is not read.
    static func unzipped(_ entry: Listed, from zip: Data) -> Data? {
        func two(_ at: Int) -> Int { Int(zip[zip.startIndex + at]) | Int(zip[zip.startIndex + at + 1]) << 8 }
        guard !entry.locked, entry.plain, entry.at >= 0, entry.at + 30 <= zip.count,
              zip[zip.startIndex + entry.at] == 0x50, zip[zip.startIndex + entry.at + 1] == 0x4b,
              zip[zip.startIndex + entry.at + 2] == 3, zip[zip.startIndex + entry.at + 3] == 4 else { return nil }
        let start = entry.at + 30 + two(entry.at + 26) + two(entry.at + 28)
        guard entry.packed >= 0, entry.size >= 0, entry.size <= limit, start + entry.packed <= zip.count else { return nil }
        let packed = zip.subdata(in: (zip.startIndex + start)..<(zip.startIndex + start + entry.packed))
        switch entry.method {
        case 0: return entry.packed == entry.size ? packed : nil
        case 8:
            guard !packed.isEmpty else { return nil }
            // Room for one byte more than it says: a file that fills it holds more.
            var out = Data(count: entry.size + 1)
            let wrote = out.withUnsafeMutableBytes { (to: UnsafeMutableRawBufferPointer) -> Int in
                packed.withUnsafeBytes { (from: UnsafeRawBufferPointer) -> Int in
                    guard let to = to.bindMemory(to: UInt8.self).baseAddress, let from = from.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                    return compression_decode_buffer(to, entry.size + 1, from, packed.count, nil, COMPRESSION_ZLIB)
                }
            }
            return wrote == entry.size ? out.prefix(entry.size) : nil
        default: return nil
        }
    }

    // MARK: pieces

    /// A folder of its own in `scratch`, for this account only.
    private static func room(in scratch: URL) throws -> URL {
        let work = scratch.appendingPathComponent("opal-backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return work
    }

    /// ditto run and waited for, saying nothing: true when it ended well.
    private static func ditto(_ arguments: [String]) -> Bool {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = arguments
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        guard (try? ditto.runValidated()) != nil else { return false }
        ditto.waitUntilExit()
        return ditto.terminationStatus == 0
    }
}
