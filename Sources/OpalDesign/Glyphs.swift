import SwiftUI

// The app's icons, by name.
//
// Upstream draws its interface with the Central Icon System, whose license
// does not allow the artwork outside upstream (THIRD_PARTY_NOTICES.md). Opal
// (FORK.md) draws Apple's SF Symbols instead. Call sites are unchanged: a
// name that is a system symbol's own ("gearshape") is drawn by the system,
// and a name Opal coined ("opal.gear", "copy") is looked up in `symbols`
// below and drawn from the system symbol it names, in the same 24-point
// square Opal's artwork had, so every size and inset still holds.

public enum Glyphs {
    /// How much bigger than a symbol's point size the square is drawn.
    public static let scale: CGFloat = 1.35

    private static var made: [String: NSImage] = [:]

    /// The icon for a name Opal coined, as a template image in a 24-point
    /// square, or nil when the name is a system symbol's own and the system
    /// draws it.
    public static func art(_ name: String) -> NSImage? {
        if let hit = made[name] { return hit }
        guard let image = drawn(name, weight: .medium) else { return nil }
        made[name] = image
        return image
    }

    /// The icon with its line about `stroke` points wide when drawn `side`
    /// points across: a system symbol has weights, not widths, so this picks
    /// the nearest one.
    public static func art(_ name: String, stroke: CGFloat, side: CGFloat) -> NSImage? {
        let width = stroke * 24 / side
        let weight: NSFont.Weight = width < 1.6 ? .regular : width < 2.4 ? .medium : .semibold
        let key = "\(name) \(weight.rawValue)"
        if let hit = made[key] { return hit }
        guard let image = drawn(name, weight: weight) else { return nil }
        made[key] = image
        return image
    }

    /// Any icon by name as a template image in the 24-point square: a
    /// coined name's, or a system symbol's own drawn the same way. For the
    /// places that draw only an image, never `Image(systemName:)`: given
    /// `art`, which leaves a system name to the system, they drew nothing
    /// for one (the Copy URL button, the drop lists' pictures, the back
    /// arrow, a playing tab's notes).
    public static func mark(_ name: String) -> NSImage? {
        if let coined = art(name) { return coined }
        let key = "system " + name
        if let hit = made[key] { return hit }
        guard let image = drawn(name, symbol: name, weight: .medium) else { return nil }
        made[key] = image
        return image
    }

    /// A coined name's system symbol, set in the middle of a 24-point
    /// square with the room round it that Opal's artwork kept.
    private static func drawn(_ name: String, weight: NSFont.Weight) -> NSImage? {
        symbols[name].flatMap { drawn(name, symbol: $0, weight: weight) }
    }

    private static func drawn(_ name: String, symbol: String, weight: NSFont.Weight) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                  .withSymbolConfiguration(.init(pointSize: 15, weight: weight)) else { return nil }
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
            let size = base.size
            guard size.width > 0, size.height > 0 else { return true }
            let fit = min(19 / size.width, 19 / size.height, 1.15)
            let width = size.width * fit, height = size.height * fit
            base.draw(in: NSRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
            return true
        }
        image.isTemplate = true
        return image
    }

    /// For AppKit: the icon at the size a symbol set at `size` points would
    /// take, or the system symbol itself when there is no icon for it.
    public static func image(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        guard art(name) != nil else {
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size, weight: weight))
        }
        return image(name, side: (size * scale).rounded())
    }

    /// For AppKit: the icon drawn in a square exactly `side` points across,
    /// a coined name's or a system symbol's (`mark`).
    public static func image(_ name: String, side: CGFloat) -> NSImage? {
        guard let art = mark(name) else { return nil }
        let sized = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            art.draw(in: rect)
            return true
        }
        sized.isTemplate = true
        return sized
    }

    /// For AppKit drawing that can't tint a template: the icon at a symbol's
    /// size, filled with `color`, a coined name's or a system symbol's (`mark`).
    public static func image(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        guard let art = mark(name) else { return nil }
        let side = (size * scale).rounded()
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            art.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// The system symbol a name Opal coined is drawn from, nil for any
    /// other name.
    public static func symbol(_ name: String) -> String? { symbols[name] }

    /// Opal handed its SVG text to pages the app draws in HTML. System
    /// symbols have none to hand over, so such a page goes without.
    static func svg(_ name: String, side: Int, class kind: String? = nil) -> String? { nil }

    /// The names Opal coined, and the system symbol each is drawn from.
    /// Where Opal had a compound (a folder with an arrow, a globe with a
    /// pen) and the system has no such symbol, the plain one stands in.
    private static let symbols: [String: String] = [
        "opal.key.pen": "key",
        "opal.globe.pen": "globe",
        "opal.clock.plus": "clock.badge",
        "application.database": "cylinder",
        "application.table": "tablecells",
        "application.frame": "macwindow",
        "application.transfer": "arrow.up.arrow.down",
        "application.cloud": "cloud",
        "visual.intelligence": "sparkle.magnifyingglass",
        "sticker": "face.smiling",
        "square.cursor": "cursorarrow.square",
        "devices": "laptopcomputer.and.iphone",
        "cursor.click": "cursorarrow.click",
        "page.text": "doc.text",
        "user": "person",
        "robot": "cpu",
        "browser.tabs": "square.on.square",
        "paperclip.central": "paperclip",
        "capture.screen": "camera.viewfinder",
        "square.arrow.out": "arrow.up.right.square",
        "copy": "doc.on.doc",
        "cloud.upload": "icloud.and.arrow.up",
        "arrow.rotate": "arrow.clockwise",
        "cursor": "cursorarrow",
        "window.cursor": "macwindow.and.cursorarrow",
        "brand.claude": "sparkle",
        "brand.apple.intelligence": "apple.intelligence",
        "brand.cursor": "cursorarrow.rays",
        "brand.gemini": "sparkles",
        "brand.openai": "circle.hexagongrid",
        "agent.face": "face.dashed",
        "sidebar.left.round": "sidebar.left",
        "sidebar.right.round": "sidebar.right",
        "incognito": "eyeglasses",
        "bubble.sparkle": "text.bubble",
        "text.shorter": "text.badge.minus",
        "text.longer": "text.badge.plus",
        "summary": "text.alignleft",
        "calendar.add": "calendar.badge.plus",
        "music.note.2": "music.note",
        "address.bar": "rectangle.and.text.magnifyingglass",
        "colorpalette": "paintpalette",
        "gobackward.arrow": "gobackward",
        "goforward.arrow": "goforward",
        "skip.15": "goforward.15",
        "speaker.body.fill": "speaker.fill",
        "speaker.wave.inner.fill": "speaker.wave.1.fill",
        "speaker.wave.outer.fill": "speaker.wave.2.fill",
        "speaker.xmark": "speaker.slash",
        "speaker.body": "speaker",
        "speaker.wave.inner": "speaker.wave.1",
        "speaker.wave.outer": "speaker.wave.2",
        "speaker.cross": "speaker.slash",
        "slider.horizontal.2": "slider.horizontal.3",
        "plus.tab": "plus.rectangle.on.rectangle",
        "spark": "sparkle",
        "feedback": "bubble.left",
        "hand": "hand.raised",
        "screen.share": "rectangle.inset.filled.and.person.filled",
        "screen.share.stop": "rectangle.badge.xmark",
        "opal.threads": "list.bullet.indent",
        "calendar.today": "calendar",
        "calculator.operations": "plus.forwardslash.minus",
        "calculator": "plus.forwardslash.minus",
        "markdown": "doc.plaintext",
        "bookmark.check": "bookmark",
        "folder.bookmark": "folder",
        "envelope.checkmark": "envelope.badge",
        "broom": "paintbrush",
        "person.key": "person.badge.key",
        "cookie": "circle.dotted",
        "notes": "note.text",
        "script.ai": "wand.and.stars",
        "book.open": "book",
        "book.pin": "book.closed",
        "circle.grid.2x3": "circle.grid.3x3",
        "door": "door.left.hand.open",
        "creditcard.2": "creditcard",
        "brand.blobplus": "person.crop.circle.badge.plus",
        "brand.charm": "sparkles",
        "menu.bars": "line.3.horizontal",
        "funnel": "line.3.horizontal.decrease",
        "arrow.up.from.line": "arrow.up.to.line",
        "split.view": "rectangle.split.2x1",
        "anchor": "pin",
        "opal.anchor": "pin",
        "opal.archive": "archivebox",
        "opal.archive.down": "square.and.arrow.down",
        "opal.archive.up": "tray.and.arrow.up",
        "opal.arrowout": "arrow.up.right",
        "opal.at": "at",
        "opal.back": "chevron.left",
        "opal.bell.slash": "bell.slash",
        "opal.bold": "bold",
        "opal.book": "book.closed",
        "opal.bookmark.dl": "bookmark",
        "opal.bookmark.plus": "bookmark",
        "opal.bookmark.right": "bookmark",
        "opal.bookmark.search": "bookmark",
        "opal.bookopen": "book",
        "opal.bug": "ladybug",
        "opal.calculator": "plus.forwardslash.minus",
        "opal.calendar.check": "calendar.badge.checkmark",
        "opal.calendar.plus": "calendar.badge.plus",
        "opal.calendar.question": "calendar.badge.exclamationmark",
        "opal.calendar.right": "calendar",
        "opal.calendar.x": "calendar.badge.minus",
        "opal.card": "creditcard",
        "opal.card.dl": "creditcard",
        "opal.card.plus": "creditcard",
        "opal.case": "textformat",
        "opal.case.lower": "textformat.abc",
        "opal.case.upper": "textformat",
        "opal.chat": "bubble.left",
        "opal.chat.dot": "ellipsis.bubble",
        "opal.chat.right": "arrowshape.turn.up.right",
        "opal.chat.spark": "text.bubble",
        "opal.chat.x": "bubble.left",
        "opal.check": "checkmark",
        "opal.checklist": "checklist",
        "opal.chevdown": "chevron.down",
        "opal.chevleft": "chevron.left",
        "opal.chevup": "chevron.up",
        "opal.chevupdown": "chevron.up.chevron.down",
        "opal.clip": "paperclip",
        "opal.clipboard": "doc.on.clipboard",
        "opal.clipboard.right": "doc.on.clipboard",
        "opal.clipboard.x": "clipboard",
        "opal.clock": "clock",
        "opal.clock.pen": "clock",
        "opal.clock.right": "clock.arrow.circlepath",
        "opal.clock.trash": "clock",
        "opal.clock.up": "clock",
        "opal.clock.x": "clock.badge.xmark",
        "opal.cmd.plus": "command",
        "opal.code": "chevron.left.forwardslash.chevron.right",
        "opal.code.spark": "chevron.left.forwardslash.chevron.right",
        "opal.cookie": "circle.dotted",
        "opal.copy": "doc.on.doc",
        "opal.copyframe.at": "at",
        "opal.copyframe.calendar": "calendar",
        "opal.copyframe.card": "creditcard",
        "opal.copyframe.code": "chevron.left.forwardslash.chevron.right",
        "opal.copyframe.doc": "doc",
        "opal.copyframe.folder": "folder",
        "opal.copyframe.hash": "number",
        "opal.copyframe.home": "house",
        "opal.copyframe.image": "photo",
        "opal.copyframe.key": "key",
        "opal.copyframe.link": "link",
        "opal.copyframe.lock": "lock",
        "opal.copyframe.person": "person",
        "opal.copyframe.quote": "quote.opening",
        "opal.copyframe.smile": "face.smiling",
        "opal.copyframe.text": "textformat",
        "opal.doc.check": "doc",
        "opal.doc.dl": "arrow.down.doc",
        "opal.doc.plus": "doc.badge.plus",
        "opal.doc.right": "doc",
        "opal.doc.spark": "doc.text",
        "opal.down": "arrow.down",
        "opal.download": "arrow.down.circle",
        "opal.element": "square.dashed",
        "opal.element.slash": "square.slash",
        "opal.eye": "eye",
        "opal.eye.slash": "eye.slash",
        "opal.folder.open": "folder",
        "opal.folder.closed": "folder",
        "opal.folder.bolt": "folder",
        "opal.folder.down": "folder",
        "opal.folder.minus": "folder.badge.minus",
        "opal.folder.pause": "folder",
        "opal.folder.plus": "folder.badge.plus",
        "opal.folder.refresh": "folder",
        "opal.folder.right": "folder",
        "opal.folder.search": "folder",
        "opal.folder.up": "folder",
        "opal.fork": "arrow.triangle.branch",
        "opal.forward": "chevron.right",
        "opal.fwdmail": "arrowshape.turn.up.right",
        "opal.game": "gamecontroller",
        "opal.gear": "gearshape",
        "opal.globe": "globe",
        "opal.globe.check": "globe",
        "opal.globe.dl": "globe",
        "opal.globe.right": "globe",
        "opal.globe.sleep": "moon.zzz",
        "opal.globe.trash": "globe",
        "opal.globe.x": "globe",
        "opal.hash": "number",
        "opal.heartchat": "heart",
        "opal.home.plus": "house",
        "opal.inbox.check": "tray",
        "opal.inbox.left": "tray.and.arrow.down",
        "opal.inbox.plus": "tray",
        "opal.inbox.right": "tray.and.arrow.up",
        "opal.iphone": "iphone",
        "opal.iphone.right": "iphone",
        "opal.italic": "italic",
        "opal.keyboard": "keyboard",
        "opal.label": "tag",
        "opal.laptop": "laptopcomputer",
        "opal.laptop.right": "laptopcomputer",
        "opal.list": "list.bullet",
        "opal.mail": "envelope",
        "opal.mail.dot": "envelope.badge",
        "opal.mail.minus": "envelope",
        "opal.mail.plus": "envelope",
        "opal.mail.right": "envelope",
        "opal.mail.search": "envelope",
        "opal.map": "map",
        "opal.mic.slash": "mic.slash",
        "opal.next": "forward.end",
        "opal.numlist": "list.number",
        "opal.page": "doc",
        "opal.page.left": "doc",
        "opal.page.pen": "square.and.pencil",
        "opal.page.search": "doc.text.magnifyingglass",
        "opal.page.trash": "doc",
        "opal.pause": "pause",
        "opal.pen": "pencil",
        "opal.person.check": "person.crop.circle.badge.checkmark",
        "opal.person.left": "person",
        "opal.person.minus": "person.badge.minus",
        "opal.person.plus": "person.badge.plus",
        "opal.person.spark": "person",
        "opal.person.x": "person.slash",
        "opal.phone": "phone",
        "opal.pip": "pip",
        "opal.play": "play",
        "opal.previous": "backward.end",
        "opal.printer": "printer",
        "opal.puzzle.plus": "puzzlepiece.extension",
        "opal.qrcode": "qrcode",
        "opal.redo": "arrow.uturn.forward",
        "opal.reload": "arrow.clockwise",
        "opal.ruler": "ruler",
        "opal.reload.bolt": "arrow.clockwise",
        "opal.reload.spark": "arrow.clockwise",
        "opal.reload.up": "arrow.clockwise",
        "opal.reply": "arrowshape.turn.up.left",
        "opal.replyall": "arrowshape.turn.up.left.2",
        "opal.screen": "display",
        "opal.send": "paperplane",
        "opal.send.clock": "paperplane",
        "opal.send.x": "paperplane",
        "opal.share": "square.and.arrow.up",
        "opal.shield.check": "checkmark.shield",
        "opal.shield.search": "shield",
        "opal.sidebar": "sidebar.left",
        "opal.snap": "camera",
        "opal.sleepa": "moon.zzz",
        "opal.smile": "face.smiling",
        "opal.spark": "sparkle",
        "opal.sparkles.minus": "sparkles",
        "opal.sparkles.slash": "sparkles",
        "opal.speaker": "speaker.wave.2",
        "opal.speakeroff": "speaker.slash",
        "opal.split.plus": "rectangle.split.2x1",
        "opal.split.slash": "rectangle.split.2x1.slash",
        "opal.star": "star",
        "opal.star.minus": "star.slash",
        "opal.stop": "stop",
        "opal.suitcase.plus": "suitcase",
        "opal.anchor.slash": "pin.slash",
        "opal.window.undo": "macwindow",
        "circle.lefthalf": "circle.lefthalf.filled",
        "opal.suitcase": "suitcase",
        "opal.sun": "sun.max",
        "opal.tab.down": "rectangle",
        "opal.tab.left": "rectangle",
        "opal.tab.plus": "plus.rectangle",
        "opal.tab.right": "rectangle",
        "opal.tab.undo": "arrow.uturn.backward",
        "opal.tab.x": "xmark.rectangle",
        "opal.tabs": "square.on.square",
        "opal.tabs.check": "square.on.square",
        "opal.tabs.down": "square.on.square",
        "opal.tabs.out": "square.on.square",
        "opal.tabs.plus": "plus.square.on.square",
        "opal.tabs.up": "square.on.square",
        "opal.tabs.x": "square.on.square",
        "opal.terminal": "terminal",
        "opal.text": "textformat",
        "opal.text.check": "text.badge.checkmark",
        "opal.text.minus": "text.badge.minus",
        "opal.text.plus": "text.badge.plus",
        "opal.text.question": "text.magnifyingglass",
        "opal.text.right": "text.alignright",
        "opal.text.spark": "text.badge.star",
        "opal.translate": "translate",
        "opal.underline": "underline",
        "opal.undo": "arrow.uturn.backward",
        "opal.up": "arrow.up",
        "opal.video.dl": "arrow.down.circle",
        "opal.audio.dl": "arrow.down.circle",
        "opal.video.out": "pip.exit",
        "opal.video.slash": "video.slash",
        "opal.bar.hide": "menubar.rectangle",
        "opal.bar.show": "menubar.rectangle",
        "opal.window": "macwindow",
        "opal.window.out": "macwindow",
        "opal.window.plus": "macwindow.badge.plus",
        "opal.window.right": "macwindow",
        "opal.x": "xmark",
        "opal.zoomin": "plus.magnifyingglass",
        "opal.zoomout": "minus.magnifyingglass",
    ]
}

/// A menu line in the app's own drawing: its title, and beside it the mark
/// the same action wears in ⌘K, at the size a menu's symbol takes. With
/// none, a variant of the line above it, the title keeps the titles' column
/// all the same, as in the Mac's own menus.
extension Button where Label == SwiftUI.Label<Text, Image> {
    @MainActor public init(_ title: String, mark: String?, action: @escaping () -> Void) {
        self.init(action: action) { MenuMark.label(title, mark) }
    }

    @MainActor public init(_ title: String, mark: String?, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(role: role, action: action) { MenuMark.label(title, mark) }
    }
}

extension Menu where Label == SwiftUI.Label<Text, Image> {
    @MainActor public init(_ title: String, mark: String?, @ViewBuilder content: () -> Content) {
        self.init(content: content) { MenuMark.label(title, mark) }
    }
}

/// The marks menu lines wear, and seeing that they show.
///
/// A line with no picture is drawn from the menu's edge while the others'
/// titles stand past their pictures, so one without a mark wears nothing as
/// wide as a mark, and its title keeps the column.
///
/// Stamped with the 26 SDK (Package.swift), the app gets its menu lines'
/// pictures drawn. From the 27 SDK on, macOS decides for itself and mostly
/// hides them unless a line asks (NSMenuItem.preferredImageVisibility), so
/// every line here asks now. An AppKit menu's lines ask as they are dressed
/// (PageView.dress); SwiftUI's menus have no way to, so theirs are asked
/// the moment SwiftUI adds them, before the menu is drawn: by the time it
/// begins tracking it is too late. SwiftUI hands the menu the very image it
/// was given, so a mark is known by being one of these, and no other
/// picture in any menu is touched.
@MainActor
public enum MenuMark {
    private static var made: [String: NSImage] = [:]
    private static var ours = Set<ObjectIdentifier>()

    /// A mark, or with none, nothing as wide as one.
    public static func image(_ mark: String?) -> NSImage {
        _ = watching
        let key = mark ?? ""
        if let hit = made[key] { return hit }
        let image = mark.flatMap(drawn)
            ?? NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in true }
        image.isTemplate = true
        made[key] = image
        ours.insert(ObjectIdentifier(image))
        return image
    }

    private static var sites: [ObjectIdentifier: (source: NSImage, small: NSImage)] = [:]

    /// A site's own picture, a favicon, on a menu line: drawn in a mark's
    /// square and shown as the marks are, where macOS 27 would hide it.
    public static func picture(_ icon: NSImage) -> NSImage {
        _ = watching
        let key = ObjectIdentifier(icon)
        if let hit = sites[key], hit.source === icon { return hit.small }
        if sites.count > 64 {
            for kept in sites.values { ours.remove(ObjectIdentifier(kept.small)) }
            sites.removeAll()
        }
        let small = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        sites[key] = (icon, small)
        ours.insert(ObjectIdentifier(small))
        return small
    }

    /// A mark's square: 16 points, a favicon's in a menu, in the icons' own
    /// 2-point pen: thinned to 1.5, a mark went grey and soft at 1x and its
    /// corner verb blurred (the Linear comparison, 2026-10-21).
    public static let side: CGFloat = 16

    private static func drawn(_ mark: String) -> NSImage? {
        guard let art = Glyphs.art(mark) else {
            return NSImage(systemSymbolName: mark, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            art.draw(in: rect)
            return true
        }
    }

    public static func label(_ title: String, _ mark: String?) -> SwiftUI.Label<Text, Image> {
        SwiftUI.Label { Text(title) } icon: { Image(nsImage: image(mark)) }
    }

    /// A line of an AppKit menu in a mark, or in the blank, and shown.
    public static func put(_ mark: String?, on item: NSMenuItem) {
        item.image = image(mark)
        show(item)
    }

    /// Asks that a line's picture be drawn, where macOS 27 would hide it.
    public static func show(_ item: NSMenuItem) {
        #if compiler(>=6.4) // macOS 27's SDK (Xcode 27); Xcode 26 has no such ask
        guard #available(macOS 27, *), item.image != nil else { return }
        item.preferredImageVisibility = .visible
        #endif
    }

    private static let watching: Void = {
        NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu,
                      let index = note.userInfo?["NSMenuItemIndex"] as? Int,
                      index < menu.numberOfItems, let item = menu.item(at: index),
                      let image = item.image, ours.contains(ObjectIdentifier(image))
                else { return }
                show(item)
            }
        }
    }()
}

/// A minus and a cross as one shape, so the one can turn into the other: the
/// minus is the cross folded flat, its two strokes lying on each other, and
/// `open` swings them apart to ±45°, from 15 of the 24 to 19. Stroke it a
/// twelfth of its side with round caps, as the icons are drawn.
public struct MinusCross: Shape {
    /// 0 a minus, 1 a cross.
    public var open: CGFloat

    public init(open: CGFloat) { self.open = open }

    public var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    public func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        let half = (7.5 + 2 * open) * unit
        let turn = Double.pi / 4 * Double(open)
        let dx = CGFloat(cos(turn)) * half, dy = CGFloat(sin(turn)) * half
        var path = Path()
        for sign: CGFloat in [1, -1] {
            path.move(to: CGPoint(x: rect.midX - dx, y: rect.midY - sign * dy))
            path.addLine(to: CGPoint(x: rect.midX + dx, y: rect.midY + sign * dy))
        }
        return path
    }
}

/// A symbol by name, drawn from `Glyphs` when there is an icon for it and by
/// the system otherwise. `size` is the point size the symbol would have been
/// set in; the color is the foreground style, as with any symbol.
public struct Symbol: View {
    let name: String
    var size: CGFloat
    var weight: Font.Weight = .medium
    /// The square it is drawn in, where not the one `size` gives.
    var side: CGFloat?
    /// Its line's width in points, where not the icon's own (Glyphs.art).
    var stroke: CGFloat?

    public init(_ name: String, size: CGFloat, weight: Font.Weight = .medium, side: CGFloat? = nil, stroke: CGFloat? = nil) {
        self.name = name
        self.size = size
        self.weight = weight
        self.side = side
        self.stroke = stroke
    }

    public var body: some View {
        let side = self.side ?? (size * Glyphs.scale).rounded()
        if let art = stroke.flatMap({ Glyphs.art(name, stroke: $0, side: side) }) ?? Glyphs.art(name) {
            Image(nsImage: art)
                .renderingMode(.template)
                .resizable()
                .frame(width: side, height: side)
        } else {
            Image(systemName: name).font(.system(size: size, weight: weight))
        }
    }
}
