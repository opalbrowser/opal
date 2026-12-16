import CryptoKit
import Foundation
import SyncKit

// A backup put back while sync is on (Backups.restoreAtLaunch). Sync holds a
// closed tab's removal for good and never takes that tab back under the same
// id, and it reads a row a file no longer holds as closed here. Left alone,
// the first flush after a restore closed the restored tabs again and closed,
// on every Mac, whatever was opened since the backup (the 0.10.0 audit's
// third finding).
//
// So, before a window reads the restored files:
//   - a tab the journal holds as removed gets a new id, its folder and its
//     place beside another tab with it (both are written by the tab);
//   - a space made since the backup, still in the journal, stays listed;
//   - what the files said before of anything the backup doesn't hold is
//     forgotten, so it isn't closed for missing: the launch draws it back
//     from the journal (SyncCenter.drawUnshown).
// What the backup holds wins over what changed since for the things it
// holds; what it never held stays. Nothing here revives a removal or
// touches a record: the journal is only read, and told what its files hold.
enum SyncRestore {
    /// The id after `id`, the same on every Mac and at every restore, so
    /// the same backup restored twice, or on two Macs, brings one tab.
    static func next(_ id: String) -> String {
        var bytes = Array(SHA256.hash(data: Data("opal.restore/\(id)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x50
        bytes[8] = bytes[8] & 0x3F | 0x80
        return NSUUID(uuidBytes: bytes).uuidString
    }

    /// The id a restored tab goes by: its own, or the first after it that
    /// isn't removed too (restored before, and closed again).
    static func identity(_ id: String, removed: (String) -> Bool) -> String {
        var id = id
        for _ in 0..<1000 where removed(id) { id = next(id) }
        return id
    }

    /// `data`: the browser's folder, the backup's files just put in it.
    /// `was`: the copy of what was there before, when one was saved.
    static func take(in data: URL, was: URL?, journals: [Journal]) {
        guard !journals.isEmpty else { return }
        SyncShapes.register()
        let manager = FileManager.default
        func record(_ collection: String, _ id: String) -> [SyncKit.Record] {
            journals.compactMap { $0.record(.init(collection: collection, id: id)) }
        }
        func write(_ bytes: Data, to file: URL) {
            let mode = (try? manager.attributesOfItem(atPath: file.path))?[.posixPermissions]
            do { try bytes.write(to: file, options: .atomic) } catch {
                return NSLog("Opal: %@ could not be written for sync after the restore: %@", file.lastPathComponent, String(describing: error))
            }
            if let mode { try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }
        }

        var rows: [UUID: Session.Shape] = [:]
        for name in ((try? manager.contentsOfDirectory(atPath: data.path)) ?? []).sorted() where Backups.keeps(name) && name.hasPrefix("session") {
            let file = data.appendingPathComponent(name)
            guard let bytes = try? Data(contentsOf: file), var shape = try? JSONDecoder().decode(Session.Shape.self, from: bytes) else { continue }
            var changed = false
            for at in shape.tabs.indices {
                guard let id = shape.tabs[at].id else { continue }
                let now = identity(id) { id in record(SyncShapes.tab, id).contains { !$0.alive() } }
                if now != id { shape.tabs[at].id = now; changed = true }
            }
            if changed, let bytes = try? JSONEncoder().encode(shape) { write(bytes, to: file) }
            rows[UUID()] = shape
        }

        let list = data.appendingPathComponent("spaces.json")
        func spaces(_ file: URL) -> [Space]? {
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Space].self, from: $0) }
        }
        if let was, let restored = spaces(list), let before = spaces(was.appendingPathComponent("spaces.json")) {
            let held = Set(restored.map(\.id))
            let since = before.filter { space in
                !held.contains(space.id) && record(SyncShapes.space, space.id.uuidString).contains { $0.alive() }
            }
            if !since.isEmpty, let bytes = try? JSONEncoder().encode(restored + since) { write(bytes, to: list) }
        }

        let out = SyncShapes.rows(rows, orders: [:])
        for journal in journals {
            do {
                try journal.forgetShown(SyncShapes.tab) { out.tabs[$0] != nil }
                try journal.forgetShown(SyncShapes.folder) { out.folders[$0] != nil }
                // A split view of two tabs the backup doesn't hold stays; one
                // of a tab it holds gives way to how the backup has that tab.
                try journal.forgetShown(SyncShapes.pair) { id in
                    out.pairs[id] != nil || id.split(separator: "|").contains { out.tabs[String($0)] != nil }
                }
            } catch {
                NSLog("Opal: sync was not told of the restore: %@", String(describing: error))
            }
        }
    }

    private static let files = [SyncCenter.cloudJournal, "sync.sqlite"]

    /// The journals of the lines that are on, in the browser's folder.
    static func journals(in data: URL) -> [Journal] {
        files.compactMap { name in
            let file = data.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return try? Journal(path: file.path, device: SyncCenter.deviceID)
        }
    }

    /// A restore here would be one with sync on, for the question to say
    /// so before it: the same files `journals` opens, only looked for.
    static func on(in data: URL = Store.folder) -> Bool {
        files.contains { FileManager.default.fileExists(atPath: data.appendingPathComponent($0).path) }
    }
}
