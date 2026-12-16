import Foundation

/// A damaged index must not hide every healthy row beside it. Recovery only
/// runs when the index is missing or cannot decode, never over a valid list.
/// Unknown sign-in ownership stays isolated rather than borrowing another
/// space's cookies. The untouched damaged index is kept before any repair.
enum SpaceRecovery {
    static func read(at file: URL, excluding: Set<UUID> = []) -> [Space]? {
        let manager = FileManager.default
        let data: Data?
        do { data = try Data(contentsOf: file) }
        catch {
            // An unreadable existing file is not evidence of a missing index.
            guard !manager.fileExists(atPath: file.path) else { return nil }
            data = nil
        }
        if let data, let saved = decode(data) { return saved }

        // The list as it last read (LastGood), one write old at most: whole,
        // with every name, look and sign-in choice, where the rows alone
        // would only say that a space was there. Less any space that write
        // deleted (`store`): a copy must not bring one back.
        let last = (LastGood.read(previousOf: file, health: health)).flatMap(decode)
        var recovered: [Space] = []
        if let data, let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for row in rows {
                guard let bytes = try? JSONSerialization.data(withJSONObject: row) else { continue }
                if let space = try? JSONDecoder().decode(Space.self, from: bytes) {
                    recovered.append(space)
                    continue
                }
                // A malformed look or a new optional field must not discard
                // the space's identity, name and known sign-in ownership.
                let core = row.filter { ["id", "name", "icon", "ownSignIns", "origin", "brought", "signedInAs", "signInWith"].contains($0.key) }
                if let bytes = try? JSONSerialization.data(withJSONObject: core),
                   var space = try? JSONDecoder().decode(Space.self, from: bytes) {
                    // What this row still says wins; what it lost, its look
                    // and the rest, is as the last good copy had it.
                    if let before = last?.first(where: { $0.id == space.id }) {
                        space.paint = before.paint
                        space.mutedSites = before.mutedSites
                        space.search = before.search
                        space.searchCustom = before.searchCustom
                        space.iconChoice = before.iconChoice
                        space.iconChoiceID = before.iconChoiceID
                    }
                    recovered.append(space)
                }
            }
        }
        // Not one row of it reads, or it is gone: the last good copy whole.
        // A space made since has its row, and comes back below.
        if recovered.isEmpty, let last { recovered = last }
        var known = Set<UUID>()
        recovered = recovered.filter { !excluding.contains($0.id) && known.insert($0.id).inserted }
        let folder = file.deletingLastPathComponent()
        let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for row in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = row.lastPathComponent
            let id: UUID?
            if name == "session.json" { id = Space.firstID }
            else if name.hasPrefix("session-"), name.hasSuffix(".json") {
                id = UUID(uuidString: String(name.dropFirst(8).dropLast(5)))
            } else { id = nil }
            guard let id, !excluding.contains(id), !known.contains(id),
                  let bytes = try? Data(contentsOf: row),
                  let shape = Session.decode(bytes),
                  shape.tabs.contains(where: { entry in
                      URL(string: entry.url).map { Session.writes($0, pinned: entry.pin != nil) } == true
                  }) else { continue }
            known.insert(id)
            recovered.append(Space(id: id, name: id == Space.firstID ? "Personal" : "Recovered Space " + String(id.uuidString.suffix(6)),
                                   icon: id == Space.firstID ? "🏠" : "📁", ownSignIns: id != Space.firstID))
        }
        guard !recovered.isEmpty else {
            // Still preserve an index that cannot be reconstructed before
            // the ordinary empty-profile fallback can be saved over it.
            if data != nil { _ = preserveInvalid(at: file) }
            return nil
        }
        guard preserveInvalid(at: file), let bytes = try? JSONEncoder().encode(recovered),
              (try? bytes.write(to: file, options: .atomic)) != nil else { return recovered }
        return recovered
    }

    /// Before writing a list, keep any undecodable original under a unique
    /// name. If that copy fails, callers must leave the original alone.
    static func preserveInvalid(at file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        guard let data = try? Data(contentsOf: file) else { return false }
        guard decode(data) == nil else { return true }
        let aside = file.deletingLastPathComponent().appendingPathComponent("spaces.unreadable-\(UUID().uuidString).json")
        do { try data.write(to: aside, options: .atomic); return true }
        catch { return false }
    }

    /// What a list's bytes are worth (LastGood): one of no spaces never
    /// takes the place of a last good copy that has some.
    static func health(_ data: Data) -> LastGood.Health {
        decode(data).map { .good(hollow: $0.isEmpty) } ?? .damaged
    }

    /// One list written at a time, a retry never under a newer one: how
    /// many times each file has been written, which a retry checks, and
    /// the list each file is still owed, its write having failed.
    private static let saving = NSLock()
    private static var saved: [URL: Int] = [:]
    private static var owed: [URL: (spaces: [Space], data: Data, put: (Data, URL) throws -> Void)] = [:]

    /// A list on its way to the disk (Spaces.write): the one it replaces
    /// kept beside it as the last good copy, and a write that fails tried
    /// again, after a second and then twice as long each time up to a
    /// minute, until it lands, a newer list is written, or a quit asks
    /// for it now (`flush`). `going`: called first when a space listed on
    /// disk is not in `spaces`, while its row and the list that names it
    /// are still there (Backups.beforeRemoval). The caller has kept a list
    /// that does not read (`preserveInvalid`).
    @discardableResult
    static func save(_ spaces: [Space], _ data: Data, at file: URL, going: (() -> Void)? = nil,
                     put: @escaping (Data, URL) throws -> Void = LastGood.atomic) -> Bool {
        if let going, let before = (try? Data(contentsOf: file)).flatMap(decode),
           before.contains(where: { old in !spaces.contains { $0.id == old.id } }) { going() }
        saving.lock()
        let mine = (saved[file] ?? 0) + 1
        saved[file] = mine
        let done = store(spaces, data, at: file, put: put)
        owed[file] = done ? nil : (spaces, data, put)
        saving.unlock()
        if !done { retry(file, as: mine, after: 1) }
        return done
    }

    private static func retry(_ file: URL, as mine: Int, after wait: TimeInterval) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) {
            saving.lock()
            // A newer list has been written, or this one has landed since
            // (`flush`).
            guard saved[file] == mine, let list = owed[file] else { return saving.unlock() }
            let done = store(list.spaces, list.data, at: file, put: list.put)
            if done { owed[file] = nil }
            saving.unlock()
            if !done { retry(file, as: mine, after: min(wait * 2, 60)) }
        }
    }

    /// The list a file is still owed, tried now and not when its retry
    /// comes round: as the browser quits, a list waiting out its minute
    /// would otherwise never be written.
    static func flush(_ file: URL) {
        saving.lock()
        defer { saving.unlock() }
        guard let list = owed[file], store(list.spaces, list.data, at: file, put: list.put) else { return }
        owed[file] = nil
    }

    /// Under `saving`: the list in the file's place, the one before it
    /// kept as the last good copy (LastGood), and a space this write takes
    /// off the list taken off that copy too. The copy is what a list that
    /// stops reading comes back from (`read`), and a deleted space must not
    /// come back with it, an empty space where its row was erased with it.
    /// Not when the new list is empty: nobody deletes every space, and the
    /// copy is then the only list there is.
    private static func store(_ spaces: [Space], _ data: Data, at file: URL, put: (Data, URL) throws -> Void) -> Bool {
        let listed = Set(spaces.map(\.id))
        let gone = Set(((try? Data(contentsOf: file)).flatMap(decode) ?? []).map(\.id)).subtracting(listed)
        guard LastGood.write(data, to: file, health: health, keepsDamaged: false, put: put) else { return false }
        let previous = LastGood.previous(of: file)
        if !gone.isEmpty, !spaces.isEmpty, let before = (try? Data(contentsOf: previous)).flatMap(decode),
           before.contains(where: { gone.contains($0.id) }) {
            do {
                try put(JSONEncoder().encode(before.filter { !gone.contains($0.id) }), previous)
                LastGood.own(previous)
            } catch {
                NSLog("Opal: a deleted space is still in %@: %@", previous.lastPathComponent, String(describing: error))
            }
        }
        return true
    }

    private static func decode(_ data: Data) -> [Space]? {
        guard let spaces = try? JSONDecoder().decode([Space].self, from: data),
              Set(spaces.map(\.id)).count == spaces.count else { return nil }
        return spaces
    }
}
