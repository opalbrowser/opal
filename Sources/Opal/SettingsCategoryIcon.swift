import AppKit
import SwiftUI

/// Settings category art, using the native symbols and colored tiles approved
/// for the sidebar. Larger headers scale the same 20-point drawing.
final class SettingsCategoryIcon: NSView {
    var page: SettingsPage {
        didSet { if page != oldValue { needsDisplay = true } }
    }
    var side: CGFloat {
        didSet {
            if side != oldValue {
                invalidateIntrinsicContentSize()
                needsDisplay = true
            }
        }
    }

    init(page: SettingsPage, side: CGFloat) {
        self.page = page
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let tile = Self.tile(for: page)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            TileArt.drawTile(tile.symbol, tint: tile.tint, ink: tile.ink, in: bounds)
        }
    }

    /// A page's tile: its symbol, its tint (none for the neutral gray of
    /// the basics and About), and the symbol's ink.
    nonisolated static func tile(for page: SettingsPage) -> (symbol: String, tint: NSColor?, ink: NSColor) {
        let plain: Set<SettingsPage> = [.general, .search, .appearance, .websites, .tabs, .sync, .shortcuts]
        let tint: NSColor? = plain.contains(page.top) || page == .about ? nil : page.tint ?? NSColor(white: 0.40, alpha: 1)
        let ink = page == .snippets ? NSColor(white: 0.08, alpha: 1) : .white
        return (symbol(for: page), tint, ink)
    }

    /// A page's symbol: its own icon key, or the system symbol for one
    /// that is not Apple's. Feature tiles for a page draw it too (SymbolTile).
    nonisolated static func symbol(for page: SettingsPage) -> String {
        switch page {
        case .general: return "slider.horizontal.3"
        case .search: return "text.magnifyingglass"
        case .appearance: return "circle.lefthalf.filled"
        case .tabs: return "rectangle.on.rectangle"
        case .snippets: return "text.quote"
        case .spaces: return "square.grid.2x2"
        case .liveFolders: return "folder.badge.gearshape"
        case .autofill: return "rectangle.and.pencil.and.ellipsis"
        default:
            switch page.icon {
            case "agent.face": return "face.dashed"
            case "book.open": return "book"
            case "notes": return "note.text"
            case "script.ai": return "wand.and.stars"
            case "brand.blobplus": return "person.crop.circle.badge.plus"
            case "brand.charm": return "sparkles"
            default: return page.icon
            }
        }
    }
}

/// The same category drawing in SwiftUI headers and rows.
struct SettingsCategoryIconView: NSViewRepresentable {
    let page: SettingsPage
    var side: CGFloat = 56

    func makeNSView(context: Context) -> SettingsCategoryIcon {
        SettingsCategoryIcon(page: page, side: side)
    }

    func updateNSView(_ view: SettingsCategoryIcon, context: Context) {
        view.page = page
        view.side = side
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SettingsCategoryIcon, context: Context) -> CGSize? {
        CGSize(width: side, height: side)
    }
}
