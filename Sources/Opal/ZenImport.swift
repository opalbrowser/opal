import Compression
import Foundation
import SQLite3

// Zen's sidebar, read: its spaces, what is pinned in each and in which
// folder, the Essentials above them all, and what is open. They come as
// Arc's do, as places (TabImport, SpaceImport): each space a space here,
// its pins the tabs it keeps, the Essentials the pins of the first.
//
// Zen has kept them three ways, and each is read, the newest first:
//
//  - since its window sync (December 2025), zen-sessions.jsonlz4 in the
//    profile, with copies in zen-sessions-backup for when it is torn;
//  - before that, zen_workspaces and zen_pins in places.sqlite;
//  - before those, the session store's window, and zen-workspaces.json.
//
// Adapted from Search's Sources/Search/ImportZen.swift, Copyright (c) 2026
// Office Commun, under the MIT License in THIRD_PARTY_NOTICES.md.

/// Mozilla's .jsonlz4: "mozLz40\0", the size unpacked as four bytes, then
/// one raw LZ4 block.
enum MozLz4 {
    static let magic = Array("mozLz40\0".utf8)
    /// No session is anywhere near this; a header claiming more is damaged.
    static let limit = 160 << 20

    /// What it holds, or nil when it isn't one or doesn't unpack to the size
    /// it says.
    static func decode(_ data: Data, limit: Int = limit) -> Data? {
        let data = Data(data)
        guard data.count > 12, Array(data.prefix(8)) == magic else { return nil }
        let size = data.dropFirst(8).prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard size > 0, size <= limit else { return nil }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { target -> Int in
            data.withUnsafeBytes { source -> Int in
                guard let to = target.bindMemory(to: UInt8.self).baseAddress,
                      let from = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, size, from + 12, data.count - 12, nil, COMPRESSION_LZ4_RAW)
            }
        }
        return written == size ? out : nil
    }
}

enum Zen {
    static let bundle = "app.zen-browser.zen"
    /// The most tabs taken from one profile; a file with more is damaged.
    private static let most = 5000

    /// The Zen on this Mac whose sidebar can be read, for lists of browsers:
    /// the app and its folder, nothing in it looked at.
    static var installed: Firefox.Source? {
        if Store.testing, !Firefox.standIns.isEmpty { return Firefox.standIns.first { $0.bundle == bundle } }
        return Firefox.known.first { $0.bundle == bundle }.flatMap { $0.present ? $0 : nil }
    }

    /// Every profile's spaces with something in them, the profile in use
    /// first: its spaces share Opal's sign-ins, another profile's stay apart.
    static func places(in source: Firefox.Source) throws -> [TabImport.Place] {
        var out: [TabImport.Place] = []
        for (index, profile) in source.profiles.enumerated() {
            do {
                out += try places(inProfile: profile, shared: out.isEmpty).filter { !$0.isEmpty }
            } catch {
                // The one in use is what was asked for: why it can't come is
                // said. A leftover one isn't worth losing the rest over.
                if index == 0 { throw error }
            }
        }
        guard !out.isEmpty else { throw TabImport.Trouble.missing }
        return out
    }

    /// One profile's, the newest way Zen has kept them first.
    static func places(inProfile folder: URL, shared: Bool) throws -> [TabImport.Place] {
        var trouble: Error?
        func read(_ file: URL) -> [String: Any]? {
            do { return try json(file) } catch { trouble = trouble ?? error; return nil }
        }
        for file in sessionFiles(in: folder) {
            if let top = read(file), let found = places(from: top, folder: folder, shared: shared) { return found }
        }
        if let top = tables(in: folder), let found = places(from: top, folder: folder, shared: shared) { return found }
        for name in ["sessionstore-backups/recovery.jsonlz4", "sessionstore.jsonlz4", "sessionstore-backups/recovery.baklz4"] {
            let windows = read(folder.appendingPathComponent(name))?["windows"] as? [Any] ?? []
            guard var top = windows.compactMap({ $0 as? [String: Any] }).first(where: {
                !truthy($0["isPopup"]) && !truthy($0["isPrivate"]) && !truthy($0["isTaskbarTab"])
            }) else { continue }
            if (top["spaces"] as? [Any] ?? []).isEmpty { top["spaces"] = read(folder.appendingPathComponent("zen-workspaces.json"))?["workspaces"] }
            if let found = places(from: top, folder: folder, shared: shared) { return found }
        }
        if let trouble { throw trouble }
        return []
    }

    /// Zen's own session file, else its newest good copy, in the order Zen
    /// itself recovers them.
    private static func sessionFiles(in folder: URL) -> [URL] {
        let backups = folder.appendingPathComponent("zen-sessions-backup")
        let dated = ((try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? [])
            .filter { $0.hasPrefix("zen-sessions-") && $0.hasSuffix(".jsonlz4") }
            .sorted(by: >).prefix(5)
        return [folder.appendingPathComponent("zen-sessions.jsonlz4")]
            + (["clean.jsonlz4", "recovery.baklz4"] + dated).map { backups.appendingPathComponent($0) }
    }

    /// A file's JSON, unpacked when it is packed. Nil when there is none; a
    /// link is never followed.
    private static func json(_ file: URL) throws -> [String: Any]? {
        guard let about = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
        guard about[.type] as? FileAttributeType == .typeRegular, (about[.size] as? Int ?? 0) <= MozLz4.limit,
              let data = try? Data(contentsOf: file) else { throw TabImport.Trouble.unreadable }
        guard let plain = file.pathExtension == "json" ? data : MozLz4.decode(data),
              let top = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any] else { throw TabImport.Trouble.damaged }
        return top
    }

    // MARK: - the session file's shape

    /// Zen's sidebar object, or a session window, which has the same fields:
    /// spaces, tabs (each with the space and folder it is in), folders (each
    /// with the one it is in) and groups of open tabs. Nil with no space.
    static func places(from top: [String: Any], folder: URL, shared: Bool) -> [TabImport.Place]? {
        func list(_ key: String) -> [[String: Any]] { (top[key] as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
        var order: [String] = []
        var places: [String: TabImport.Place] = [:]
        for raw in list("spaces").prefix(200) {
            guard let id = raw["uuid"] as? String, places[id] == nil else { continue }
            order.append(id)
            places[id] = place(id, raw, profile: folder.lastPathComponent, shared: shared)
        }
        guard let first = order.first else { return nil }

        var folders: [String: [String: Any]] = [:]
        for raw in list("folders") { if let id = raw["id"] as? String { folders[id] = raw } }
        var groups: [String: String] = [:]
        for raw in list("groups") { if let id = raw["id"] as? String { groups[id] = text(raw["name"]) } }

        var essentials: [TabImport.Entry] = []
        for tab in list("tabs").prefix(most) {
            guard !truthy(tab["zenIsGlance"]), !truthy(tab["zenIsEmpty"]), text(tab["zenLiveFolderItemId"]) == nil,
                  var entry = entry(tab) else { continue }
            if truthy(tab["zenEssential"]) { essentials.append(entry); continue }
            let named = text(tab["zenWorkspace"]) ?? text((tab["attributes"] as? [String: Any])?["zen-workspace-id"])
            let space = named.flatMap { places[$0] == nil ? nil : $0 } ?? first
            let group = tab["groupId"] as? String
            guard truthy(tab["pinned"]) else {
                entry.folder = group.flatMap { groups[$0] }
                places[space]?.open.append(entry)
                continue
            }
            // The folders around it, outermost first. A split view in a
            // folder is the folder's; a live folder fills itself, so what is
            // in one isn't brought. Seen ones stop a loop in a damaged file.
            var path: [String] = [], seen: Set<String> = [], live = false
            var at = group
            while let id = at, let one = folders[id], seen.count < 32, seen.insert(id).inserted {
                if truthy(one["isLiveFolder"]) { live = true }
                if !truthy(one["splitViewGroup"]) { path.insert(text(one["name"]) ?? "Folder", at: 0) }
                at = one["parentId"] as? String
            }
            guard !live else { continue }
            entry.folder = path.isEmpty ? nil : path.joined(separator: " › ")
            entry.path = path.count > 1 ? path : nil
            places[space]?.kept.append(entry)
        }
        places[first]?.pinned = essentials
        return order.compactMap { places[$0] }.map { place in
            var place = place, seen = Set<String>()
            place.pinned = TabImport.once(place.pinned, seen: &seen)
            place.kept = TabImport.once(place.kept, seen: &seen)
            place.open = TabImport.once(place.open, seen: &seen)
            return place
        }
    }

    /// A space with Zen's name, its emoji and its theme's colors. One of
    /// Zen's own pictures for an icon doesn't come: a guess from the name
    /// stands in, as for any space without one.
    private static func place(_ id: String, _ raw: [String: Any], profile: String, shared: Bool) -> TabImport.Place {
        let theme = raw["theme"] as? [String: Any]
        let dots = (theme?["gradientColors"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        // The primary dot first, as Zen leads with it.
        let colors = (dots.filter { truthy($0["isPrimary"]) } + dots.filter { !truthy($0["isPrimary"]) }).compactMap { hex($0["c"]) }
        let texture = (theme?["texture"] as? NSNumber)?.doubleValue ?? 0
        let icon = text(raw["icon"]).flatMap { $0.count <= 8 && !$0.contains(".") ? $0 : nil }
        return TabImport.Place(id: "Zen:" + id, name: text(raw["name"]) ?? "Space", emoji: icon, color: colors.first,
                               grain: colors.isEmpty ? nil : texture > 0 ? Grain.standard : 0,
                               colors: Array(colors.dropFirst().prefix(2)), profile: profile, shared: shared, pinned: [], open: [])
    }

    /// A tab's page: for a pin the one it was pinned at, which Zen keeps
    /// apart from wherever the tab has since gone, else where it is now. A
    /// name the person gave it stays its name.
    private static func entry(_ tab: [String: Any]) -> TabImport.Entry? {
        let pages = (tab["entries"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        let index = min(max((tab["index"] as? Int) ?? pages.count, 1), max(pages.count, 1)) - 1
        let now = pages.indices.contains(index) ? pages[index] : nil
        let pin = (tab["_zenPinnedInitialState"] as? [String: Any])?["entry"] as? [String: Any]
        for page in [pin, now] {
            guard let page, let url = self.page(page["url"]) else { continue }
            let title = text(page["title"]) ?? text(now?["title"]) ?? url.host() ?? ""
            var entry = TabImport.Entry(url: url, title: title)
            if let name = text(tab["zenStaticLabel"]), name != title { entry.name = name }
            return entry
        }
        return nil
    }

    /// A web page's address, a name and password in it dropped.
    private static func page(_ value: Any?) -> URL? {
        guard let address = value as? String, let entry = TabImport.entry(address, ""), entry.url.host()?.isEmpty == false,
              var parts = URLComponents(url: entry.url, resolvingAgainstBaseURL: false) else { return nil }
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    private static func text(_ value: Any?) -> String? {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    /// Zen has written its flags as booleans, numbers and "true".
    private static func truthy(_ value: Any?) -> Bool {
        (value as? String).map { $0 == "true" } ?? (value as? NSNumber).map { $0.intValue != 0 } ?? false
    }

    /// A color as Zen keeps a dot's: [r, g, b] out of 255, "#rrggbb" or
    /// "rgb(r, g, b)", as hex.
    static func hex(_ value: Any?) -> String? {
        var parts: [Double] = []
        if let list = value as? [Any] {
            parts = list.prefix(3).compactMap { ($0 as? NSNumber)?.doubleValue }
        } else if let text = text(value) {
            if text.hasPrefix("#") {
                guard text.count == 7, Int(text.dropFirst(), radix: 16) != nil else { return nil }
                return text.dropFirst().uppercased()
            }
            parts = text.split { !$0.isNumber && $0 != "." }.prefix(3).compactMap { Double($0) }
        }
        guard parts.count == 3, parts.allSatisfy({ $0 >= 0 && $0 <= 255 }) else { return nil }
        return parts.map { String(format: "%02X", Int($0.rounded())) }.joined()
    }

    // MARK: - places.sqlite, before window sync

    /// zen_workspaces and zen_pins, put in the session file's shape. Columns
    /// are read by name: they came one release at a time.
    private static func tables(in folder: URL) -> [String: Any]? {
        Firefox.withCopy(of: folder) { db -> [String: Any]? in
            func rows(_ sql: String) -> [[String: Any]] {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
                defer { sqlite3_finalize(statement) }
                var out: [[String: Any]] = []
                while sqlite3_step(statement) == SQLITE_ROW, out.count < most * 2 {
                    var row: [String: Any] = [:]
                    for column in 0..<sqlite3_column_count(statement) {
                        guard let name = sqlite3_column_name(statement, column).map({ String(cString: $0) }) else { continue }
                        switch sqlite3_column_type(statement, column) {
                        case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(statement, column))
                        case SQLITE_FLOAT: row[name] = sqlite3_column_double(statement, column)
                        case SQLITE_TEXT: row[name] = sqlite3_column_text(statement, column).map { String(cString: $0) }
                        default: break
                        }
                    }
                    out.append(row)
                }
                return out
            }
            let spaces = rows("SELECT * FROM zen_workspaces ORDER BY position ASC, created_at ASC").map { row in
                var row = row
                if let colors = (row["theme_colors"] as? String).flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) {
                    row["theme"] = ["gradientColors": colors, "texture": row["theme_texture"] ?? 0]
                }
                return row
            }
            guard !spaces.isEmpty else { return nil }
            let pins = rows("SELECT * FROM zen_pins ORDER BY position ASC")
            func value(_ any: Any?) -> Any { any ?? NSNull() }
            return [
                "spaces": spaces,
                "folders": pins.filter { truthy($0["is_group"]) }.map {
                    ["id": value($0["uuid"]), "name": value($0["title"]), "parentId": value($0["folder_parent_uuid"])]
                },
                "tabs": pins.filter { !truthy($0["is_group"]) }.map { pin -> [String: Any] in
                    ["entries": [["url": value(pin["url"]), "title": value(pin["title"])]], "index": 1, "pinned": true,
                     "zenEssential": value(pin["is_essential"]), "zenWorkspace": value(pin["workspace_uuid"]),
                     "groupId": value(pin["folder_parent_uuid"])]
                },
            ]
        }
    }
}
