import AppKit
import Foundation
import Testing
@testable import Opal

/// Every tile that was drawn with a pen is a system symbol in white on a
/// solid rounded tile of its tint, as Settings' category icons are: each
/// name a caller hands a tile resolves to a system symbol that exists, the
/// drawing Settings shares chooses as Settings chose, and no traced
/// artwork is left in the source.
@MainActor
struct SymbolTileTests {
    /// The repository's root, from this file's place in it.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift source under `Sources`, with its path.
    private static func sources() throws -> [(path: String, text: String)] {
        let base = root.appendingPathComponent("Sources")
        let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
        var found: [(String, String)] = []
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            found.append((url.path.replacingOccurrences(of: base.path + "/", with: ""), try String(contentsOf: url, encoding: .utf8)))
        }
        return found
    }

    /// Names handed to a tile as a literal: a symbol tile, a feature's tile
    /// or row, a welcome import card's mark.
    private static func literals() throws -> Set<String> {
        let calls = [#"SymbolTileView\(symbol:\s*""#, #"SymbolTile\(symbol:\s*""#,
                     #"FeatureTile\(icon:\s*""#, #"FeatureRow\("[^"]*",\s*icon:\s*""#, #"Mark\(symbol:\s*""#, #"\.init\(symbol:\s*""#]
        let pattern = try NSRegularExpression(pattern: "(?:" + calls.joined(separator: "|") + #")([A-Za-z0-9.\-]+)""#)
        var names = Set<String>()
        for (_, text) in try sources() {
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { names.insert(String(text[range])) }
            }
        }
        return names
    }

    @Test func everyNameATileIsHandedIsASystemSymbol() throws {
        var names = try Self.literals()
        #expect(names.count > 20, "the scan finds the tiles' names")
        names.formUnion(SettingsPage.allCases.map(\.icon))
        names.formUnion(SettingsPage.allCases.map(\.rawValue))
        names.formUnion(Pictures.kinds.values.map(\.ink))
        names.formUnion(WelcomeSite.allCases.map(\.icon))
        names.formUnion(KnowPage.drawings.map(\.key))
        names.formUnion(TileArt.symbols.keys)
        names.formUnion(["watch", "community", "feedback", "now"])
        for name in names.sorted() {
            let symbol = try #require(TileArt.resolved(name), "\(name) resolves to nothing")
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(name) resolves to \(symbol), which is no system symbol")
        }
        #expect(NSImage(systemSymbolName: TileArt.fallback, accessibilityDescription: nil) != nil)
        #expect(TileArt.symbol(for: "no.such.name.anywhere") == TileArt.fallback)
        for page in SettingsPage.allCases {
            let symbol = SettingsCategoryIcon.tile(for: page).symbol
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(page) draws \(symbol)")
        }
    }

    /// The drawing Settings shares chooses as Settings chose before it was
    /// shared: General on the neutral gray, a feature on its tint blended
    /// toward black, Snippets' ink dark.
    @Test func settingsChoosesItsTilesAsBefore() throws {
        let neutral = NSColor(white: 0.40, alpha: 1)
        let general = SettingsCategoryIcon.tile(for: .general)
        #expect(general.symbol == "slider.horizontal.3")
        #expect(general.tint == nil)
        #expect(general.ink == .white)
        #expect(TileArt.fill(general.tint) == neutral)

        let privacy = SettingsCategoryIcon.tile(for: .privacy)
        let tint = try #require(SettingsPage.privacy.tint)
        #expect(privacy.symbol == SettingsPage.privacy.icon)
        #expect(privacy.tint == tint)
        #expect(TileArt.fill(privacy.tint) == tint.blended(withFraction: 0.22, of: .black))

        #expect(SettingsCategoryIcon.tile(for: .snippets).ink == NSColor(white: 0.08, alpha: 1))
        #expect(SettingsCategoryIcon.tile(for: .about).tint == nil)
        #expect(SettingsCategoryIcon.tile(for: .agents).symbol == "face.dashed")
    }

    /// No table of traced drawings is left in the source: no entry whose
    /// value is an SVG string.
    @Test func noTracedArtworkIsLeft() throws {
        let entry = try NSRegularExpression(pattern: #"^\s*"[^"]+":\s*#*"<svg"#, options: .anchorsMatchLines)
        var left: [String] = []
        for (path, text) in try Self.sources() {
            let count = entry.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            if count > 0 { left.append("\(path): \(count)") }
        }
        #expect(left.isEmpty, "traced drawings left: \(left)")
    }
}
