import AppKit

/// Opal's app icons: one of its stones on a background, drawn when asked for.
/// Compiled into the Dock's plug-in too (DockTile/), which draws the same
/// icon while Opal isn't running. The stones are pictures (Icon/Stones), made
/// from Opal's own icon by the scripts beside them.
enum StoneDraw {
    enum Stone: String, CaseIterable, Identifiable {
        case opal, fire, black, moon, mono
        var id: String { rawValue }

        var name: String {
            switch self {
            case .opal: return "Opal"
            case .fire: return "Fire opal"
            case .black: return "Black opal"
            case .moon: return "Moonstone"
            case .mono: return "Mono"
            }
        }
    }

    enum Plate: String, CaseIterable, Identifiable {
        case auto, snow, night, sand, sky, iris, moss, amber, coral
        var id: String { rawValue }
        var name: String { rawValue.capitalized }

        /// Auto is Snow while the Mac is light and Night while it is dark.
        func shown(dark: Bool) -> Plate { self == .auto ? (dark ? .night : .snow) : self }

        /// The two a white shape would be lost on.
        var light: Bool { self == .snow || self == .sand }

        var hex: UInt32 {
            switch self {
            case .auto, .snow: return 0xF4F5FA
            case .night: return 0x1D1B25
            case .sand: return 0xE8DFCF
            case .sky: return 0x5B7FE0
            case .iris: return 0x7A5CD6
            case .moss: return 0x2F6B57
            case .amber: return 0xE9A23B
            case .coral: return 0xE56A5E
            }
        }

        var color: CGColor { StoneDraw.color(hex) }
    }

    /// One icon, kept as "fire-night".
    struct Pick: Equatable {
        var stone: Stone
        var plate: Plate

        /// Opal on Auto is the app's own icon, which macOS draws itself,
        /// clear and tinted included.
        static let standard = Pick(stone: .opal, plate: .auto)
        static let all = Stone.allCases.flatMap { stone in Plate.allCases.map { Pick(stone: stone, plate: $0) } }

        var id: String { "\(stone.rawValue)-\(plate.rawValue)" }

        init(stone: Stone, plate: Plate) {
            self.stone = stone
            self.plate = plate
        }

        init?(id: String) {
            let parts = id.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, let stone = Stone(rawValue: parts[0]), let plate = Plate(rawValue: parts[1]) else { return nil }
            self.init(stone: stone, plate: plate)
        }
    }

    // What the app keeps and the Dock's plug-in reads.
    static let pickKey = "appearance.stone"
    static let ownKey = "appearance.ownIcon"
    static let ownPathKey = "appearance.ownIcon.path"

    static func color(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// The stone as it is on that background: Mono is dark on the light ones.
    static func art(_ stone: Stone, on plate: Plate, stones: URL) -> CGImage? {
        let file = stones.appendingPathComponent("\(stone.rawValue).png") as CFURL
        guard let source = CGImageSourceCreateWithURL(file, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        guard stone == .mono, plate.light, let context = canvas(image.width) else { return image }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: all)
        context.setBlendMode(.sourceIn)
        context.setFillColor(Plate.night.color)
        context.fill(all)
        return context.makeImage()
    }

    /// How much of the picture the icon's plate takes, and how much of the
    /// plate its stone: macOS's icon grid leaves the rest for a shadow.
    static let body: CGFloat = 824.0 / 1024
    static let stoneInset: CGFloat = 0.03
    static let corner: CGFloat = 0.225

    static func image(_ pick: Pick, dark: Bool, stones: URL) -> NSImage? {
        let plate = pick.plate.shown(dark: dark)
        guard let art = art(pick.stone, on: plate, stones: stones) else { return nil }
        return onPlate(fill: plate.color) { context, body in
            context.draw(art, in: body.insetBy(dx: body.width * stoneInset, dy: body.height * stoneInset))
        }
    }

    /// The icon's shape with its shadow, and `art` drawn inside it.
    static func onPlate(fill: CGColor, art: (CGContext, CGRect) -> Void) -> NSImage? {
        let side = 512
        guard let context = canvas(side) else { return nil }
        let room = CGFloat(side) * (1 - body) / 2
        let plate = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: room, dy: room)
        let shape = outline(plate, radius: plate.width * corner)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -5), blur: 10, color: CGColor(gray: 0, alpha: 0.3))
        context.addPath(shape)
        context.setFillColor(fill)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(shape)
        context.clip()
        art(context, plate)
        // The hairline of light a dark plate needs against a dark Dock.
        context.addPath(shape)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
        context.setLineWidth(4)
        context.strokePath()
        context.restoreGState()
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    }

    static func canvas(_ side: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    /// macOS's continuous corner, by the curve measured from UIBezierPath
    /// (PaintCode, "Code for iOS 7 Rounded Rectangles"), one corner turned
    /// four ways.
    static func outline(_ rect: CGRect, radius r: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let half = rect.width / 2
        func corner(_ turn: Int) {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                // From the corner inwards, then turned about the middle.
                var point = CGPoint(x: half - x * r, y: half - y * r)
                for _ in 0..<turn { point = CGPoint(x: point.y, y: -point.x) }
                return CGPoint(x: rect.midX + point.x, y: rect.midY + point.y)
            }
            if turn == 0 { path.move(to: at(1.52866498, 0)) } else { path.addLine(to: at(1.52866498, 0)) }
            path.addCurve(to: at(0.63149379, 0.07491139), control1: at(1.08849296, 0), control2: at(0.86840694, 0))
            path.addCurve(to: at(0.07491139, 0.63149379), control1: at(0.37282383, 0.16905956), control2: at(0.16905956, 0.37282383))
            path.addCurve(to: at(0, 1.52866498), control1: at(0, 0.86840694), control2: at(0, 1.08849296))
        }
        for turn in 0..<4 { corner(turn) }
        path.closeSubpath()
        return path
    }

    /// A person's own picture as an icon (after Cra's AppIconManager, MIT): one
    /// cut out already keeps its shape, any other fills the icon's plate.
    static func own(_ picture: CGImage) -> NSImage? {
        let side: CGFloat = 512
        let seen = visible(picture)
        guard seen.cutOut, let part = seen.part else {
            return onPlate(fill: CGColor(gray: 1, alpha: 1)) { context, body in
                let scale = max(body.width / CGFloat(picture.width), body.height / CGFloat(picture.height))
                let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
                context.draw(picture, in: CGRect(x: body.midX - size.width / 2, y: body.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
        guard let context = canvas(Int(side)) else { return nil }
        let whole = CGSize(width: picture.width, height: picture.height)
        let scale = side * body / max(part.width * whole.width, part.height * whole.height)
        context.draw(picture, in: CGRect(x: side / 2 - part.midX * whole.width * scale, y: side / 2 - part.midY * whole.height * scale,
                                         width: whole.width * scale, height: whole.height * scale))
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    }

    /// Whether the picture's corners are see-through, and the part of it that
    /// can be seen, as fractions from the bottom left.
    private static func visible(_ picture: CGImage) -> (cutOut: Bool, part: CGRect?) {
        let side = 256
        guard let context = canvas(side) else { return (false, nil) }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return (false, nil) }
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[(side - 1 - y) * side * 4 + x * 4 + 3] }
        let cutOut = [(1, 1), (side - 2, 1), (1, side - 2), (side - 2, side - 2)].allSatisfy { alpha($0.0, $0.1) < 26 }
        var low = (x: side, y: side), high = (x: -1, y: -1)
        for y in 0..<side {
            for x in 0..<side where alpha(x, y) > 127 {
                low = (min(low.x, x), min(low.y, y))
                high = (max(high.x, x), max(high.y, y))
            }
        }
        guard high.x >= 0 else { return (cutOut, nil) }
        let n = CGFloat(side)
        return (cutOut, CGRect(x: CGFloat(low.x) / n, y: CGFloat(low.y) / n, width: CGFloat(high.x - low.x + 1) / n, height: CGFloat(high.y - low.y + 1) / n))
    }
}
