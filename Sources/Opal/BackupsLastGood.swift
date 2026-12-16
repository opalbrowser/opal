import Foundation

// The last good copy of a file that says what is where: a space's row of
// tabs, the list of spaces. One bad write must not cost somebody their
// sidebar, so a file is never simply written over:
//
//   - a file that reads is kept beside its replacement as <name>.previous,
//     the last good copy, what a read goes back to when the file itself has
//     stopped reading. When that copy cannot be kept the write goes on all
//     the same: the file it would be a copy of reads, what is about to
//     replace it is newer, and a row that waited for its copy would never
//     be written at all;
//   - a file that does not read is kept under a name of its own (`aside`,
//     as Store.quarantine names them) before anything takes its place, and
//     when that copy cannot be made nothing is written at all;
//   - a file that holds nothing, a row of no tabs or a list of no spaces,
//     never takes the place of a last good copy that holds something.
//
// The name ends in .previous, not .json, so nothing that looks through the
// folder for rows (SpaceRecovery, Spaces.on, sync's snapshot, a build from
// before there was such a copy) takes it for one.
//
// The rules are Vane's RecoverySnapshots (MIT, Copyright (c) 2026 Nuh Naci
// Kusculu; THIRD_PARTY_NOTICES.md), with the rule about nothing added.

enum LastGood {
    /// What a file's bytes are worth.
    enum Health: Equatable {
        /// They read whole. `hollow`: and hold nothing.
        case good(hollow: Bool)
        /// They do not read, or not all of them.
        case damaged
    }

    /// Where a file's last good copy is kept.
    static func previous(of file: URL) -> URL { file.appendingPathExtension("previous") }

    /// The name a file that does not read is kept under, beside it and its
    /// own, the way Store.quarantine names the ones it moves: several can
    /// be found within a second, and an older one is never replaced.
    static func aside(_ file: URL) -> URL {
        let stamp = Int(Date().timeIntervalSince1970)
        return file.deletingLastPathComponent()
            .appendingPathComponent("\(file.deletingPathExtension().lastPathComponent).unreadable-\(stamp)-\(UUID().uuidString).json")
    }

    /// Whole or not at all, as every file here is written.
    static let atomic: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }

    /// `data` in `file`'s place, what was there kept first: as the last
    /// good copy if it reads, under a name of its own if it does not
    /// (`keepsDamaged`, off for a caller that has kept it already). False
    /// when nothing was written: a file that does not read could not be
    /// kept, or the write itself failed. What was there is then still there.
    @discardableResult
    static func write(_ data: Data, to file: URL, health: (Data) -> Health, keepsDamaged: Bool = true,
                      put: (Data, URL) throws -> Void = atomic) -> Bool {
        do {
            let original: Data?
            do { original = try Data(contentsOf: file) }
            catch {
                // There and unreadable is not the same as not there.
                guard !FileManager.default.fileExists(atPath: file.path) else { throw error }
                original = nil
            }
            if original == data { return true }
            if let original {
                switch health(original) {
                case .good(let hollow):
                    // Nothing never takes the place of something.
                    if !hollow || !holdsSomething(previous(of: file), health: health) {
                        do {
                            try put(original, previous(of: file))
                            own(previous(of: file))
                        } catch {
                            NSLog("Opal: the last good copy of %@ could not be kept: %@",
                                  file.lastPathComponent, String(describing: error))
                        }
                    }
                case .damaged:
                    if keepsDamaged { try put(original, aside(file)) }
                }
            }
            try put(data, file)
            return true
        } catch {
            NSLog("Opal: %@ was not written: %@", file.lastPathComponent, String(describing: error))
            return false
        }
    }

    /// For this account only: a copy written whole is anybody's to read
    /// otherwise, and it holds what its row or list does (Store.harden
    /// for ones from before).
    static func own(_ file: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// The last good copy's bytes, when there is one and it reads.
    static func read(previousOf file: URL, health: (Data) -> Health) -> Data? {
        guard let data = try? Data(contentsOf: previous(of: file)), case .good = health(data) else { return nil }
        return data
    }

    /// A file gone for good, a deleted space's row: its copy with it.
    static func forget(_ file: URL) {
        try? FileManager.default.removeItem(at: previous(of: file))
    }

    private static func holdsSomething(_ file: URL, health: (Data) -> Health) -> Bool {
        guard let data = try? Data(contentsOf: file) else { return false }
        return health(data) == .good(hollow: false)
    }
}
