import AppKit
import Foundation
import SwiftUI

// Snippets (docs/snippets.md): words kept to write again, one list for all
// of Opal on this Mac, put into a page's box (PageSnippets). Each has a
// name, its words, a key of its own if given one, and how often it was
// used, the order they are offered in. {date} and {clipboard} are filled
// as it goes in; {{…}} marks a place to fill by hand.
//
// Kept in mail/snippets.noindex/snippets.json (out of Spotlight): the
// folder is where they were kept while Opal had a mail client, and they
// stay there so none is lost. A handful of small records read once and
// written whole when one changes, as Commands keep commands.json.

/// A snippet: words kept to write again.
struct MailSnippet: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var body: String
    /// How often it was put in, and when last: the order it is
    /// offered in.
    var uses = 0
    var used: Date?
    var made = Date()
    /// Its own key, as Hotkey keeps one ("" for none): typed into the box
    /// the caret is in (PageSnippets.take).
    var hotkey = ""

    init(id: String = UUID().uuidString.lowercased(), name: String, body: String, uses: Int = 0, used: Date? = nil, made: Date = Date(),
         hotkey: String = "") {
        self.id = id
        self.name = name
        self.body = body
        self.uses = uses
        self.used = used
        self.made = made
        self.hotkey = hotkey
    }

    /// Read leniently: a field a later Opal added, or one an earlier left
    /// out, takes its default rather than losing the snippet. What an
    /// older Opal kept for a mail (whom it is to, a subject, files, "in
    /// Mail only") is passed over: the words stay, and work everywhere.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        uses = try c.decodeIfPresent(Int.self, forKey: .uses) ?? 0
        used = try c.decodeIfPresent(Date.self, forKey: .used)
        made = try c.decodeIfPresent(Date.self, forKey: .made) ?? Date()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? ""
    }

    /// Its first words, on one line, as a row says them.
    var gist: String {
        let line = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return line.count > 90 ? String(line.prefix(89)) + "…" : line
    }
}

@MainActor
final class MailSnippets: ObservableObject {
    static let shared = MailSnippets()

    /// Every snippet, in the order they were made.
    @Published private(set) var all: [MailSnippet] = []
    /// mail/snippets.noindex/snippets.json.
    let file: URL

    /// Where Opal keeps them: in a folder Spotlight leaves out, so their
    /// words never turn up in a search of the Mac. An older Opal's
    /// mail/snippets.json moves in the first time.
    nonisolated static var home: URL {
        let mail = Store.folder.appendingPathComponent("mail", isDirectory: true)
        let folder = mail.appendingPathComponent("snippets.noindex", isDirectory: true)
        let file = folder.appendingPathComponent("snippets.json")
        let fm = FileManager.default
        let old = mail.appendingPathComponent("snippets.json")
        if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: file.path) {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fm.moveItem(at: old, to: file)
        }
        return file
    }

    init(file: URL = MailSnippets.home) {
        self.file = file
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: file) else { all = []; return }
        // Dates as Foundation keeps them, so they read back exactly.
        guard let read = try? JSONDecoder().decode([MailSnippet].self, from: data) else {
            // Set aside rather than written over at the next change.
            Store.quarantine(file)
            all = []
            return
        }
        all = read
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(all) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: - finding them

    /// Most used first; of as many uses, the one used last; then by name.
    var ordered: [MailSnippet] {
        all.sorted { a, b in
            if a.uses != b.uses { return a.uses > b.uses }
            if a.used != b.used { return (a.used ?? .distantPast) > (b.used ?? .distantPast) }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func snippet(_ id: String) -> MailSnippet? { all.first { $0.id == id } }

    /// The one of this name, whatever its case.
    func named(_ name: String) -> MailSnippet? {
        let wanted = MailSnippets.folded(name)
        return wanted.isEmpty ? nil : all.first { MailSnippets.folded($0.name) == wanted }
    }

    /// Those whose name the words begin, or one of its words, in their
    /// order of use; those that only hold them after. All, for no words.
    func matching(_ words: String) -> [MailSnippet] {
        let needle = MailSnippets.folded(words)
        let list = ordered
        guard !needle.isEmpty else { return list }
        var starts: [MailSnippet] = [], holds: [MailSnippet] = []
        for snippet in list {
            let name = MailSnippets.folded(snippet.name)
            if name.hasPrefix(needle) || name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(needle) }) {
                starts.append(snippet)
            } else if name.contains(needle) {
                holds.append(snippet)
            }
        }
        return starts + holds
    }

    /// A name as the picker compares it: case and accents off, spaces
    /// trimmed.
    nonisolated static func folded(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: - keeping them

    /// A new one; one of the same name has its place taken, and keeps
    /// its uses.
    @discardableResult
    func add(name: String, body: String, hotkey: String = "") -> MailSnippet {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var snippet = MailSnippet(name: name, body: body, hotkey: hotkey)
        if let old = named(name) {
            snippet.id = old.id
            snippet.uses = old.uses
            snippet.used = old.used
            snippet.made = old.made
            if hotkey.isEmpty { snippet.hotkey = old.hotkey }
        }
        if let at = all.firstIndex(where: { $0.id == snippet.id }) { all[at] = snippet } else { all.append(snippet) }
        save()
        return snippet
    }

    /// Changed in Settings: its words, its name, its key.
    func change(_ snippet: MailSnippet) {
        guard let at = all.firstIndex(where: { $0.id == snippet.id }) else { return }
        var now = snippet
        now.name = now.name.trimmingCharacters(in: .whitespacesAndNewlines)
        all[at] = now
        save()
    }

    /// Another app's snippets as they would come in (SnippetSources.swift):
    /// one already here word for word is left unticked, and a name taken
    /// here or earlier in the list gets a number after it.
    func planned(_ found: [FoundSnippet]) -> [FoundSnippet] {
        var taken = Set(all.map { MailSnippets.folded($0.name) })
        return found.map { one in
            var one = one
            if let same = named(one.name), same.body == one.body {
                one.take = false
                one.note = "Already here"
                one.odd = false
                return one
            }
            let wanted = one.name
            var number = 2
            while taken.contains(MailSnippets.folded(one.name)) {
                one.name = wanted + String(number)
                number += 1
            }
            if one.name != wanted, !one.odd {
                one.note = ";\(wanted) is taken"
            }
            taken.insert(MailSnippets.folded(one.name))
            return one
        }
    }

    /// The ticked ones kept, written once; their ids, for the list to light.
    @discardableResult
    func bringIn(_ found: [FoundSnippet]) -> [String] {
        var taken = Set(all.map { MailSnippets.folded($0.name) })
        var ids: [String] = []
        for one in found where one.take {
            let wanted = one.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wanted.isEmpty, !one.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var name = wanted
            var number = 2
            while taken.contains(MailSnippets.folded(name)) {
                name = wanted + String(number)
                number += 1
            }
            taken.insert(MailSnippets.folded(name))
            let snippet = MailSnippet(name: name, body: one.body)
            all.append(snippet)
            ids.append(snippet.id)
        }
        if !ids.isEmpty { save() }
        return ids
    }

    func remove(_ id: String) {
        all.removeAll { $0.id == id }
        save()
    }

    /// Deleted, and the way back for ⌘Z: the snippet where it stood.
    func removeUndoably(_ id: String) -> () -> Void {
        guard let at = all.firstIndex(where: { $0.id == id }) else { return {} }
        let snippet = all[at]
        all.remove(at: at)
        save()
        return { [weak self] in
            guard let self, !all.contains(where: { $0.id == id }) else { return }
            all.insert(snippet, at: min(at, all.count))
            save()
        }
    }

    /// Put in once more (`by` 1), or taken back out (-1).
    func used(_ id: String, by: Int = 1, at: Date = Date()) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].uses = max(0, all[index].uses + by)
        if by > 0 { all[index].used = at }
        save()
    }
}

// MARK: - the words

extension MailSnippets {
    /// What a snippet's words may say, filled as it goes in.
    nonisolated static let variables = ["date", "clipboard"]

    /// A place to fill by hand, {{…}}, and a variable, {date}: the
    /// first is matched before the second, so {{date}} stays a place.
    private nonisolated static let marks = try! NSRegularExpression(pattern: "\\{\\{[^{}\\n]{1,80}\\}\\}|\\{(" + variables.joined(separator: "|") + ")\\}",
                                                                     options: [.caseInsensitive])

    /// The words as they go into a page's box: {date} and {clipboard}
    /// filled.
    nonisolated static func fillPage(_ text: String, date: Date, clipboard: String? = nil, locale: Locale = AppDates.locale,
                                     zone: TimeZone = .current) -> String {
        fill(text, with: ["date": said(date, locale: locale, zone: zone), "clipboard": clipboard ?? board(for: text)])
    }

    /// The clipboard, read only for words that ask for it.
    private nonisolated static func board(for text: String) -> String {
        text.range(of: "{clipboard}", options: .caseInsensitive) == nil ? "" : pasteboard()
    }

    /// A date as {date} says it: "October 1, 2026", as `locale` writes one.
    nonisolated static func said(_ date: Date, locale: Locale, zone: TimeZone) -> String {
        let format = DateFormatter()
        format.locale = locale
        format.timeZone = zone
        format.setLocalizedDateFormatFromTemplate("MMMMdyyyy")
        return format.string(from: date)
    }

    /// The text on the clipboard now, for {clipboard}: none from a
    /// password manager's copy (Clips.concealed).
    nonisolated static func pasteboard() -> String {
        let board = NSPasteboard.general
        if Clips.concealed((board.types ?? []).map(\.rawValue)) { return "" }
        return board.string(forType: .string) ?? ""
    }

    /// Each variable from `filled`; one with
    /// nothing to fill it becomes a place to fill by hand.
    private nonisolated static func fill(_ text: String, with filled: [String: String]) -> String {
        let whole = text as NSString
        var out = ""
        var at = 0
        for match in marks.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            out += whole.substring(with: NSRange(location: at, length: match.range.location - at))
            at = match.range.location + match.range.length
            // A place to fill by hand stays as it is.
            guard match.range(at: 1).location != NSNotFound else {
                out += whole.substring(with: match.range)
                continue
            }
            let variable = whole.substring(with: match.range(at: 1)).lowercased()
            let value = filled[variable] ?? ""
            out += value.isEmpty ? "{{" + variable + "}}" : value
        }
        return out + whole.substring(from: at)
    }
}
