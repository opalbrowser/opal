import AppKit
import UniformTypeIdentifiers

// Bench.agentCommand's verbs (AgentBench). Files: what came to this Mac
// through Opal and what left it, for agents (files_search, files_read).
// Downloads and what you gave sites are History's kind of thing and need
// no card.

extension Bench {
    static let shelfVerbs: [String: AgentHandler] = [
        "agent-files-search": { $0.handleAgentFilesSearch($1) },
        "agent-files-read": { $0.handleAgentFilesReadShowing($1) },
    ]

    func handleAgentFilesSearch(_ c: AgentCall) {
        let request = c.request
        let from = (request["from"] as? String)?.lowercased()
        if let session = c.session { c.agents.touch(session, "files") }
        let shelf = FileShelf.shared
        let hits = shelf.search(request["query"] as? String ?? "", from: from, loot: c.browser.loot.kept,
                                limit: min(50, max(1, Int(request["limit"] as? Double ?? 20))))
        c.answer(["text": FileShelf.describe(hits)])
    }

    func handleAgentFilesRead(_ c: AgentCall) {
        let id = (c.request["id"] as? String ?? c.request["path"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { c.answer(["error": "files_read needs an id or a path from files_search"]); return }
        let shelf = FileShelf.shared
        if let session = c.session { c.agents.touch(session, "files") }
        let answer = c.answer
        let loot = c.browser.loot.kept
        Task { @MainActor in answer(await shelf.give(id, loot: loot)) }
    }
}

extension FileShelf {
    /// One file of Files, as an agent is told of it.
    struct Hit {
        let id: String
        let name: String
        let source: String
        let date: Date
        let size: Int
        let path: String?
        /// The words around what was looked for, when found inside it.
        let line: String?
    }

    /// What Files lists, newest first, kept to `from` (downloaded, sent) and to the words, which are looked for in the names, where
    /// each came from and the words inside.
    func search(_ query: String, from: String?, loot: [Keep], limit: Int) -> [Hit] {
        let terms = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        var all: [Hit] = []
        if from == nil || from == "downloaded" {
            for keep in loot {
                let source = "Downloaded from " + (keep.page?.host() ?? keep.from) + (keep.pageTitle.map { " · " + $0 } ?? "")
                all.append(Hit(id: keep.path, name: keep.name, source: source, date: keep.date,
                               size: Int(keep.stillThere ? PlacePreview.size(keep.path) : 0), path: keep.stillThere ? keep.path : nil, line: nil))
            }
        }
        if from == nil || from == "sent" {
            for one in sentFiles { all.append(Hit(id: one.path ?? one.id, name: one.name, source: one.said, date: one.date, size: one.size, path: one.path, line: nil)) }
        }
        var out: [Hit] = []
        for hit in all.sorted(by: { $0.date > $1.date }) {
            if terms.isEmpty { out.append(hit) } else {
                let said = (hit.name + " " + hit.source).lowercased()
                if terms.allSatisfy({ said.contains($0) }) {
                    out.append(hit)
                } else if let path = hit.path, let line = found(path, terms: terms) {
                    out.append(Hit(id: hit.id, name: hit.name, source: hit.source, date: hit.date, size: hit.size, path: hit.path, line: line))
                }
            }
            if out.count >= limit { break }
        }
        return out
    }

    static func describe(_ hits: [Hit]) -> String {
        guard !hits.isEmpty else { return "No files found." }
        let day = DateFormatter()
        day.dateFormat = "MMM d, yyyy"
        day.locale = Locale(identifier: "en_US")
        return hits.enumerated().map { index, hit in
            var line = "\(index + 1). \(hit.name) · \(hit.source) · \(day.string(from: hit.date))"
            if hit.size > 0 { line += " · " + ByteCountFormatter.string(fromByteCount: Int64(hit.size), countStyle: .file) }
            line += "\n   id: \(hit.id)"
            line += hit.path.map { "\n   path: \($0)" } ?? "\n   (no longer on this Mac)"
            if let words = hit.line { line += "\n   inside: \(words)" }
            return line
        }.joined(separator: "\n") + "\n(Give a path to upload; files_read gives a file's path and its words.)"
    }

    /// files_read: a file of Files by its id or path, as an agent is given
    /// it: its path on this Mac, and its words
    /// when it has some, a picture's read in it. A video, a sound or
    /// anything else wordless answers its path alone.
    func give(_ id: String, loot: [Keep]) async -> [String: Any] {
        guard let (url, name) = await locate(id, loot: loot) else {
            return ["error": "\(id) isn't in Files: give an id or path files_search listed"]
        }
        var words = await Task.detached(priority: .userInitiated) { FileShelf.read(url) }.value
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        if words == nil, type.conforms(to: .image) { words = await Bench.pictureWords(url) }
        return Bench.fileGiven(url, head: "File \(name).", words: words)
    }

    /// A file of Files by its id or path, on this Mac. Nil for anything
    /// Files doesn't list.
    func locate(_ id: String, loot: [Keep]) async -> (URL, String)? {
        let path = (id as NSString).expandingTildeInPath
        if let keep = loot.first(where: { $0.path == path }), keep.stillThere { return (keep.url, keep.name) }
        if let one = uploads.first(where: { $0.path == path }), FileManager.default.fileExists(atPath: path) {
            return (URL(fileURLWithPath: path), one.name)
        }
        return nil
    }
}
