import AppKit

// Words typed wrong ("lawers") are read as the spell checker would mend
// them. docs/field-requests.md, "Roles and typos".

@MainActor
enum FieldRoles {
    /// Words the spell checker reads as typed wrong, each with its mended
    /// form: "lawers" is "lawyers". Never a site from
    /// your own: "deel" stays Deel.
    static func mended(_ words: [String]) -> [String: String] {
        let checker = NSSpellChecker.shared
        var out: [String: String] = [:]
        for word in words where word.count >= 4 {
            guard History.current.host(named: word) == nil else { continue }
            let language = word.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } ? "ru" : "en"
            let range = NSRange(location: 0, length: (word as NSString).length)
            let wrong = checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                              inSpellDocumentWithTag: 0, wordCount: nil)
            guard wrong.location != NSNotFound,
                  let fix = checker.correction(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0)?.lowercased(),
                  fix != word, !fix.contains(" ")
            else { continue }
            out[word] = fix
        }
        return out
    }
}
