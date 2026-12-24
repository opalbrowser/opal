import Foundation

// `opal files search|read`: the files Opal knows from a terminal, for a
// script or an agent's shell. Each is the MCP tool of the same name called
// once (Mcp.once), so its words and its refusals are the tool's.
//
//     opal files search lease
//     opal files read ~/Downloads/lease.pdf --path

enum CliFiles {
    /// Whether `opal files …` is one of these: `search` and its words, or
    /// `read` and an id or a path files_search gave.
    static func filesWords(_ words: [String]) -> Bool {
        guard let verb = words.first?.lowercased() else { return false }
        if verb == "search" { return true }
        guard verb == "read", words.count >= 2 else { return false }
        let id = words[1]
        return id.hasPrefix("/") || id.hasPrefix("~")
    }

    /// What the call is, from the words after `files`: the tool
    /// and its arguments, whether only the path is wanted, or why not.
    static func call(_ noun: String, _ words: [String]) -> (tool: String, input: [String: Any], path: Bool)? {
        var plain: [String] = []
        var from: String?, limit: Double?
        var path = false
        var skip = false
        for (i, word) in words.enumerated() {
            if skip { skip = false; continue }
            switch word {
            case "--path": path = true
            case "--from": from = words[safe: i + 1]; skip = true
            case "--limit": limit = words[safe: i + 1].flatMap(Double.init); skip = true
            default: plain.append(word)
            }
        }
        guard let verb = plain.first?.lowercased() else { return nil }
        let rest = Array(plain.dropFirst())
        switch (noun, verb) {
        case ("files", "search"):
            var input: [String: Any] = ["query": rest.joined(separator: " ")]
            if let from { input["from"] = from }
            if let limit { input["limit"] = limit }
            return ("files_search", input, false)
        case ("files", "read"):
            guard let id = rest.first else { return nil }
            return ("files_read", ["id": id], path)
        default:
            return nil
        }
    }

    /// The path a file's answer gives on its own line ("path: …").
    static func path(in text: String) -> String? {
        text.split(separator: "\n").first { $0.hasPrefix("path: ") }.map { String($0.dropFirst(6)) }
    }

    static func run(_ noun: String, _ args: [String]) -> Never {
        let words = Cli.unsocketed(args)
        guard let (tool, input, wantsPath) = call(noun, words) else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            exit(2)
        }
        let result = Mcp.once(tool, input, args: args)
        let text = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        if result["isError"] as? Bool == true {
            FileHandle.standardError.write(Data((text + "\n").utf8))
            exit(1)
        }
        if wantsPath {
            guard let path = path(in: text) else {
                FileHandle.standardError.write(Data((text + "\n").utf8))
                exit(1)
            }
            print(path)
        } else {
            print(text)
        }
        exit(0)
    }

    static var usage: String {
        let c = AgentSetup.command
        return """
        usage: \(c) files search [WORDS] [--from downloaded|sent] [--limit N]
               \(c) files read ID|PATH [--path]      a file Files lists: its path and its words
        """
    }
}
