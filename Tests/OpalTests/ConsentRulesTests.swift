import CryptoKit
import Foundation
import Testing
@testable import Opal

// The rules each frame is sent (ConsentRules): what autoconsent's own
// filterCompactRules would send it, as scripts/autoconsent-update recorded
// for this version, and every address pattern readable here.
struct ConsentRulesTests {
    /// Opal's filter gives each frame what autoconsent's own
    /// filterCompactRules gives it (scripts/autoconsent-update records that).
    @Test func eachFrameGetsTheRulesAutoconsentWouldGiveIt() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/autoconsent-filter.json")
        let fixture = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(cases.count > 100)
        let vendored = try String(contentsOf: try #require(Consent.folder()).appendingPathComponent("VERSION"), encoding: .utf8)
        #expect(fixture["version"] as? String == vendored.trimmingCharacters(in: .whitespacesAndNewlines))
        // The rules for any site, as the vendored file lists them: the names
        // a top frame always gets.
        let folder = try #require(Consent.folder())
        let all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("compact-rules.json"))) as? [String: Any])
        let range = try #require((all["index"] as? [String: Any])?["genericRuleRange"] as? [Int])
        let generic = Set(try #require(all["r"] as? [[Any]])[range[0]..<range[1]].compactMap { $0[1] as? String })
        #expect(generic.count > 500)
        for item in cases {
            let url = try #require(item["url"] as? String), main = try #require(item["mainFrame"] as? Bool)
            let text = try #require(ConsentRules.shared.rules(for: url, isMain: main))
            let ours = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let rules = try #require(ours["r"] as? [[Any]]), strings = try #require(ours["s"] as? [String])
            let names = rules.map { $0[1] as? String ?? "" }
            let digest = SHA256.hash(data: Data(names.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
            #expect(names.count == item["count"] as? Int, "\(url) \(main)")
            #expect(digest == item["digest"] as? String, "\(url) \(main)")
            #expect(names.filter { !generic.contains($0) } == item["own"] as? [String], "\(url) \(main)")
            #expect(strings.count == item["strings"] as? Int, "\(url) \(main)")
            #expect(strings.filter { !$0.isEmpty }.count == item["kept"] as? Int, "\(url) \(main)")
        }
    }

    /// Every site rule's address pattern is one Foundation's expressions
    /// read: one that didn't would never match, and its site go unanswered.
    @Test func everyAddressPatternReads() throws {
        #expect(ConsentRules.shared.unreadable == [])
        #expect(ConsentRules.shared.count > 1000)
    }
}

