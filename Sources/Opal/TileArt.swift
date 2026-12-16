import AppKit
import SwiftUI

/// The app's feature tiles, in the look Settings' category icons have
/// (SettingsCategoryIcon): a system symbol in white on a solid rounded tile
/// of the feature's color. Names the app coined, or that were only ever a
/// drawing's, are mapped to the plainest system symbol that says the same.
enum TileArt {
    /// A feature's color, by its page or its key.
    static let mark: [String: UInt32] = ["inviteFriends": 0xe8b33a, "bestFriend": 0xe8b33a, "ai": 0xa96be0, "mail": 0x2f8cf6, "spaces": 0x34b85a, "smallWindow": 0xe84c6c, "passwords": 0x808087, "autofill": 0x34b85a, "privacy": 0x3b82f0, "downloads": 0x2fa3b8, "extensions": 0x615fd8, "developers": 0xef9530, "experimental": 0xa26de0, "about": 0x8b6cf0,
        "bringIn": 0x808087, "history": 0xf0943a, "watch": 0x2fa3b8, "folder": 0xf0943a, "doc": 0xe8b33a, "models": 0xe5534b, "commands": 0xa96be0, "agents": 0x2f8cf6, "assistants": 0x22a88f, "agentRoutines": 0xe84c6c, "agentMemory": 0xa2845e, "agentSkills": 0x36a7d3, "credits": 0xe84c6c,
        "reading": 0x34b85a, "snippets": 0xe8b33a, "liveFolders": 0xf0943a, "boosts": 0xaf52de]

    /// Names that are not Apple's own symbols, and the system symbol each
    /// tile draws: the ones Settings' category icons map, and the keys
    /// callers and Now's kinds hand a tile.
    static let symbols: [String: String] = [
        // As SettingsCategoryIcon maps them.
        "agent.face": "face.dashed", "book.open": "book", "notes": "note.text", "script.ai": "wand.and.stars",
        "brand.blobplus": "person.crop.circle.badge.plus", "brand.charm": "sparkles",
        // Keys a caller hands a tile.
        "watch": "eye", "community": "person.2", "feedback": "bubble.left",
        // Now's kinds (Pictures).
        "reply": "arrowshape.turn.up.left", "failed": "exclamationmark.triangle", "invoice": "doc.text",
        "flight": "airplane", "stay": "bed.double", "review": "checkmark.bubble", "shopping": "bag",
        "delivery": "shippingbox", "sign": "signature", "terminal": "terminal", "lock": "lock",
        "play": "play", "now": "clock",
    ]

    /// What a name no table knows draws: never nothing.
    static let fallback = "square.dashed"

    /// The system symbol a name draws, or nil when nothing maps it: the
    /// table's, a coined name's (Glyphs), a Settings page's own, or the
    /// name itself when it is a system symbol.
    static func resolved(_ name: String) -> String? {
        if let mapped = symbols[name] ?? Glyphs.symbol(name) { return mapped }
        if let page = SettingsPage(rawValue: name) {
            let symbol = SettingsCategoryIcon.symbol(for: page)
            if let mapped = symbols[symbol] ?? Glyphs.symbol(symbol) { return mapped }
            if exists(symbol) { return symbol }
        }
        return exists(name) ? name : nil
    }

    /// The system symbol a name draws, the fallback when nothing maps it.
    static func symbol(for name: String) -> String { resolved(name) ?? fallback }

    private static func exists(_ symbol: String) -> Bool {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil
    }

    /// The color a page's tile is drawn from.
    static func name(_ page: SettingsPage) -> String {
        switch page {
        case .snippets: return "commands"
        case .reading: return "book"
        default: return page.rawValue
        }
    }

    /// A page's own color, by its page or its key.
    static func color(_ page: SettingsPage) -> NSColor? {
        (mark[page.rawValue] ?? mark[name(page)]).map(hex)
    }

    /// A watch's color, Downloads' teal.
    static var watchColor: NSColor { hex(mark["watch"] ?? 0) }

    private static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255,
                 blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// A tile's color: its tint blended a little toward black, or the
    /// neutral gray with none.
    static func fill(_ tint: NSColor?) -> NSColor {
        guard let tint else { return NSColor(white: 0.40, alpha: 1) }
        return tint.blended(withFraction: 0.22, of: .black) ?? tint
    }

    /// A tile in `rect`, in the current appearance: `fill(tint)` at a
    /// corner of 5/20 of its side, the symbol at 13/20 in `ink`, fitted to
    /// 16/20 and set on its optical middle. Settings' category icons and
    /// every feature tile draw through it.
    static func drawTile(_ symbol: String, tint: NSColor?, ink: NSColor = .white, in rect: NSRect) {
        let edge = min(rect.width, rect.height)
        guard edge > 0 else { return }
        let scale = edge / 20
        let tile = NSRect(x: rect.midX - edge / 2, y: rect.midY - edge / 2, width: edge, height: edge)
        fill(tint).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 5 * scale, yRadius: 5 * scale).fill()

        // Resolve on each draw, including dynamic feature colors. Cached
        // tinted bitmaps would retain the previous appearance's palette.
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil) else { return }
        let configuration = NSImage.SymbolConfiguration(pointSize: 13 * scale, weight: .regular)
            .applying(.init(paletteColors: [ink]))
        let symbolImage = image.withSymbolConfiguration(configuration) ?? image
        guard symbolImage.size.width > 0, symbolImage.size.height > 0 else { return }
        let fit = min(1, 16 * scale / max(symbolImage.size.width, symbolImage.size.height))
        let alignment = symbolImage.alignmentRect
        // SF Symbols carry optical alignment separately from their canvas.
        let center = alignment.isEmpty ? NSPoint(x: symbolImage.size.width / 2, y: symbolImage.size.height / 2)
                                       : NSPoint(x: alignment.midX, y: alignment.midY)
        let drawn = NSRect(x: tile.midX - center.x * fit, y: tile.midY - center.y * fit,
                           width: symbolImage.size.width * fit, height: symbolImage.size.height * fit)
        symbolImage.draw(in: drawn)
    }

    /// A tile as an image `side` points across, for what draws pictures.
    static func image(_ symbol: String, tint: NSColor?, side: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            drawTile(symbol, tint: tint, in: rect)
            return true
        }
    }

    /// Paper and a hairline round it, for a tile of words (Live Folders).
    static func paper(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 0.169, green: 0.169, blue: 0.184, alpha: 1)
             : NSColor(srgbRed: 0.984, green: 0.98, blue: 0.973, alpha: 1)
    }

    static func rim(dark: Bool) -> NSColor {
        dark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.1)
    }
}

/// A feature tile: a page's, as Settings draws it, or a symbol's on a tint.
final class SymbolTile: NSView {
    enum Source { case page(SettingsPage), symbol(String, NSColor?) }
    let source: Source

    init(page: SettingsPage) { source = .page(page); super.init(frame: .zero) }
    /// The label's color or black is ink, not a feature's: the neutral gray.
    init(symbol: String, tint: NSColor?) {
        source = .symbol(symbol, tint == .labelColor || tint == .black ? nil : tint)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch source {
            case .page(let page):
                let tile = SettingsCategoryIcon.tile(for: page)
                TileArt.drawTile(tile.symbol, tint: tile.tint, ink: tile.ink, in: bounds)
            case .symbol(let symbol, let tint):
                TileArt.drawTile(TileArt.symbol(for: symbol), tint: tint, in: bounds)
            }
        }
    }
}

/// A feature tile in SwiftUI: a page's, or a symbol's on a tint.
struct SymbolTileView: NSViewRepresentable {
    private let make: () -> SymbolTile
    var side: CGFloat = 56

    init(page: SettingsPage, side: CGFloat = 56) {
        make = { SymbolTile(page: page) }
        self.side = side
    }

    init(symbol: String, tint: NSColor?, side: CGFloat = 28) {
        make = { SymbolTile(symbol: symbol, tint: tint) }
        self.side = side
    }

    func makeNSView(context: Context) -> SymbolTile { make() }
    func updateNSView(_ view: SymbolTile, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SymbolTile, context: Context) -> CGSize? {
        CGSize(width: side, height: side)
    }
}
