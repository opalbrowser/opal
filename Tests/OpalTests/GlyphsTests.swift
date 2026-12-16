import AppKit
import Foundation
import Testing
import OpalDesign
@testable import Opal

/// Every icon the app asks for by name draws something. When the licensed artwork
/// gave way to SF Symbols (Glyphs.swift), `Glyphs.art` kept the names Opal
/// coined and left a system symbol's own name ("link") to the system; the
/// paths that took only `art` drew nothing for one: the Copy URL button,
/// the drop lists' pictures, the back arrow, a playing tab's notes.
@MainActor
struct GlyphsTests {
    /// The repository's root, from this file's place in it.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Each name given as a literal to the app's icon calls, with where.
    static func names() throws -> [String: [String]] {
        let calls = [#"Glyphs\.(?:image|art|mark)\(\s*""#, #"\bSymbol\(\s*""#, #"\bDoor\(icon:\s*""#,
                     #"SymbolTileView\(symbol:\s*""#, #"Image\(systemName:\s*""#, #"NSImage\(systemSymbolName:\s*""#]
        let pattern = try NSRegularExpression(pattern: "(?:" + calls.joined(separator: "|") + #")([A-Za-z0-9.\-]+)""#)
        var found: [String: [String]] = [:]
        for folder in ["Sources/Opal", "Sources/OpalDesign"] {
            let dir = root.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".swift") {
                let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
                let whole = NSRange(text.startIndex..., in: text)
                for match in pattern.matches(in: text, range: whole) {
                    guard let range = Range(match.range(at: 1), in: text) else { continue }
                    let line = text[..<range.lowerBound].reduce(into: 1) { if $1 == "\n" { $0 += 1 } }
                    found[String(text[range]), default: []].append("\(file):\(line)")
                }
            }
        }
        return found
    }

    /// A system symbol's own name draws where only an image is drawn: the
    /// 24-point template `mark`, and both AppKit images. `art` still leaves
    /// it to the system, which `Symbol` and ArtifactCard choose their way by.
    @Test(arguments: ["link", "music.note", "magnifyingglass", "arrow.left", "key", "globe", "line.3.horizontal.decrease"])
    func aSystemNameDrawsWhereOnlyAnImageIs(_ name: String) throws {
        let mark = try #require(Glyphs.mark(name), "\(name) draws nothing")
        #expect(mark.size == NSSize(width: 24, height: 24))
        #expect(mark.isTemplate)
        #expect(Glyphs.image(name, side: 16)?.size == NSSize(width: 16, height: 16))
        #expect(Glyphs.image(name, size: 13, color: .black) != nil)
        #expect(Glyphs.art(name) == nil, "a system name stays the system's for Symbol")
    }

    @Test func aCoinedNameIsItsOwnArt() throws {
        let art = try #require(Glyphs.art("opal.fork"))
        #expect(Glyphs.mark("opal.fork") === art)
        #expect(Glyphs.mark("no.such.symbol.anywhere") == nil)
    }

    /// Every name the app gives its icon calls draws something: a coined
    /// name, a system symbol, or a tile's name TileArt maps to one.
    @Test func everyNameTheAppAsksForDraws() throws {
        let names = try Self.names()
        #expect(names.count > 100, "the scan finds the app's icon calls")
        let blank = names.filter { name, _ in Glyphs.mark(name) == nil && TileArt.resolved(name) == nil }
        #expect(blank.isEmpty, "draw nothing: \(blank.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value.joined(separator: ", ")))" })")
    }

    /// With OPAL_GLYPH_SHEET set to a PNG's path: every name the app asks
    /// for, drawn the way the drop lists and AppKit layers draw it
    /// (`Glyphs.image(_:side:)`), with its name under it, to look at before
    /// and after a change.
    @Test func sheetOfEveryName() throws {
        guard let path = ProcessInfo.processInfo.environment["OPAL_GLYPH_SHEET"] else { return }
        let names = try Self.names().keys.sorted()
        let columns = 6, cell = NSSize(width: 150, height: 52)
        let rows = (names.count + columns - 1) / columns
        let size = NSSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.darkGray]
        for (index, name) in names.enumerated() {
            let x = CGFloat(index % columns) * cell.width, y = size.height - CGFloat(index / columns + 1) * cell.height
            if let image = Glyphs.image(name, size: 13, color: .black) {
                image.draw(in: NSRect(x: x + (cell.width - 18) / 2, y: y + 20, width: 18, height: 18))
            } else {
                NSColor(red: 1, green: 0.85, blue: 0.85, alpha: 1).setFill()
                NSRect(x: x + 4, y: y + 4, width: cell.width - 8, height: cell.height - 8).fill()
            }
            NSString(string: name).draw(at: NSPoint(x: x + 6, y: y + 6), withAttributes: label)
        }
        NSGraphicsContext.restoreGraphicsState()
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
