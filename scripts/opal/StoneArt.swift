import CoreGraphics
import CoreImage
import Foundation

// Opal's mark: an uncut opal, polished, its fire run together — drawn, not
// exported, as the design canvas has it (its Brand row). A rounded pebble;
// inside it, colour in eleven cells, blurred until no edge between them
// survives; over that a polish: darker at the rim, two highlights, a thin
// white rim. The icon puts the stone on Apple's plate.
//
// Plain CoreGraphics and Core Image, nothing of the app's: the app draws its
// marks with it, and build.sh draws the icon with it too (Icon/icon.swift is
// run with this file in front of it). One stone, two places.

enum StoneArt {
    /// The fire's colours: five for the cells, then the ground under them.
    struct Fire {
        let name: String
        let hex: [UInt32]
    }

    static let fires: [Fire] = [
        Fire(name: "Opal", hex: [0x8FA6F4, 0xF4ABD2, 0x97E2CB, 0xC7B5F6, 0xFFDCAE, 0xE9EBF8]),
        Fire(name: "Dusk", hex: [0x8A6AD6, 0xE07FAE, 0x5B74D6, 0x3A2D5C, 0xF0A56B, 0x2C2246]),
        Fire(name: "Sea", hex: [0x63CBE0, 0x3D78C9, 0x8FE0D0, 0x1F4F7A, 0xC4F2E6, 0x2A6290]),
        Fire(name: "Moss", hex: [0xA6C060, 0xE0CC6C, 0x6F9A4A, 0x4D5F2A, 0xF0E2A0, 0x5E7434]),
        Fire(name: "Ember", hex: [0xF79A6A, 0xF8C862, 0xF06D6D, 0xE0703F, 0xFFE0A8, 0xEA8650]),
        Fire(name: "Ink", hex: [0x5A6A8E, 0x2F3850, 0x8A96BA, 0x1B2030, 0xA9BDF0, 0x232A3D]),
    ]

    static func fire(named name: String) -> Fire { fires.first { $0.name == name } ?? fires[0] }

    /// The stone's outline, in its own 100 × 100 space, y down: start, then
    /// (control, end) for each quadratic curve.
    static let outline: (start: CGPoint, curves: [(CGPoint, CGPoint)]) = (
        CGPoint(x: 52, y: 10),
        [(CGPoint(x: 74, y: 8), CGPoint(x: 83.5, y: 24)), (CGPoint(x: 93, y: 40), CGPoint(x: 88.5, y: 60)),
         (CGPoint(x: 84, y: 80), CGPoint(x: 64, y: 86.5)), (CGPoint(x: 44, y: 93), CGPoint(x: 27, y: 77.5)),
         (CGPoint(x: 10, y: 62), CGPoint(x: 20, y: 37)), (CGPoint(x: 30, y: 12), CGPoint(x: 52, y: 10))]
    )

    /// The cells, past the stone's edge so the clip finds colour everywhere,
    /// each with the fire colour it takes.
    static let cells: [(points: [(CGFloat, CGFloat)], colour: Int)] = [
        ([(-15, -15), (23.9, -15), (39.4, 28.4), (11.3, 46.2), (-15, 44)], 0),
        ([(23.9, -15), (73.8, -15), (63.2, 24.9), (48.3, 32.3), (39.4, 28.4)], 4),
        ([(73.8, -15), (115, -15), (115, 31.7), (82.8, 40.6), (63.2, 24.9)], 1),
        ([(11.3, 46.2), (39.4, 28.4), (48.3, 32.3), (50.3, 46), (42.8, 59.6), (34.2, 63.4)], 3),
        ([(50.3, 46), (48.3, 32.3), (63.2, 24.9), (82.8, 40.6), (74, 54.9)], 2),
        ([(115, 31.7), (115, 88.2), (74, 66.2), (74, 54.9), (82.8, 40.6)], 0),
        ([(-15, 101), (-15, 44), (11.3, 46.2), (34.2, 63.4), (32, 79.3)], 1),
        ([(32, 79.3), (34.2, 63.4), (42.8, 59.6), (64.2, 73), (55.1, 98.2)], 4),
        ([(115, 88.2), (115, 115), (59.5, 115), (55.1, 98.2), (64.2, 73), (74, 66.2)], 2),
        ([(59.5, 115), (-15, 115), (-15, 101), (32, 79.3), (55.1, 98.2)], 3),
        ([(42.8, 59.6), (50.3, 46), (74, 54.9), (74, 66.2), (64.2, 73)], 1),
    ]

    static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }

    /// The outline as a path in the 100 space.
    static var outlinePath: CGPath {
        let path = CGMutablePath()
        path.move(to: outline.start)
        for (control, end) in outline.curves { path.addQuadCurve(to: end, control: control) }
        path.closeSubpath()
        return path
    }

    private static func bitmap(_ pixels: Int) -> CGContext? {
        CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// The stone alone, `pixels` square, on nothing: the fire run together,
    /// clipped to the outline, then the polish and the rim. `dark`: the
    /// polish for a dark ground.
    static func stone(pixels: Int, fire: Fire = fires[0], dark: Bool = false) -> CGImage? {
        guard pixels > 0, let ctx = bitmap(pixels) else { return nil }
        let unit = CGFloat(pixels) / 100
        // The 100 space, y down.
        ctx.translateBy(x: 0, y: CGFloat(pixels))
        ctx.scaleBy(x: unit, y: -unit)

        // The cells, run together: drawn larger than the stone, blurred with
        // their edges held, so the rim keeps its colour.
        if let fireImage = cellsImage(pixels: pixels, fire: fire) {
            ctx.saveGState()
            ctx.addPath(outlinePath)
            ctx.clip()
            // The image covers −15…115 in the 100 space.
            ctx.translateBy(x: -15, y: 115)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(fireImage, in: CGRect(x: 0, y: 0, width: 130, height: 130))
            ctx.restoreGState()
        }

        // The polish: lighter near the top left, darker at the rim.
        ctx.saveGState()
        ctx.addPath(outlinePath)
        ctx.clip()
        if let shade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [white(0.18), white(0), color(0x0A0A28, 0.34)] as CFArray,
                                  locations: [0, 0.55, 1]) {
            ctx.drawRadialGradient(shade, startCenter: CGPoint(x: 42, y: 36), startRadius: 0,
                                   endCenter: CGPoint(x: 42, y: 36), endRadius: 70, options: [.drawsAfterEndLocation])
        }
        highlight(ctx, centre: CGPoint(x: 40, y: 25), radii: CGSize(width: 24, height: 8.5), angle: -14, alpha: dark ? 0.45 : 0.7)
        highlight(ctx, centre: CGPoint(x: 70, y: 74), radii: CGSize(width: 9, height: 3.5), angle: -38, alpha: dark ? 0.25 : 0.4)
        ctx.restoreGState()

        // The rim.
        ctx.addPath(outlinePath)
        ctx.setStrokeColor(white(dark ? 0.22 : 0.5))
        ctx.setLineWidth(0.9)
        ctx.strokePath()
        return ctx.makeImage()
    }

    /// The cells over the fire's ground, −15…115 in the 100 space, blurred
    /// with σ 7 units and their edges clamped.
    private static func cellsImage(pixels: Int, fire: Fire) -> CGImage? {
        let side = Int((CGFloat(pixels) * 1.3).rounded(.up))
        guard let ctx = bitmap(side) else { return nil }
        let unit = CGFloat(side) / 130
        ctx.translateBy(x: 0, y: CGFloat(side))
        ctx.scaleBy(x: unit, y: -unit)
        ctx.translateBy(x: 15, y: 15)
        ctx.setFillColor(color(fire.hex[5]))
        ctx.fill(CGRect(x: -20, y: -20, width: 140, height: 140))
        for cell in cells {
            guard let first = cell.points.first else { continue }
            ctx.move(to: CGPoint(x: first.0, y: first.1))
            for point in cell.points.dropFirst() { ctx.addLine(to: CGPoint(x: point.0, y: point.1)) }
            ctx.closePath()
            ctx.setFillColor(color(fire.hex[cell.colour]))
            ctx.fillPath()
        }
        guard let sharp = ctx.makeImage() else { return nil }
        let input = CIImage(cgImage: sharp)
        let blurred = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 7 * unit])
            .cropped(to: input.extent)
        return CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
            .createCGImage(blurred, from: input.extent)
    }

    /// A soft white ellipse: a radial falloff squeezed and turned.
    private static func highlight(_ ctx: CGContext, centre: CGPoint, radii: CGSize, angle: CGFloat, alpha: CGFloat) {
        guard let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                    colors: [white(alpha), white(alpha), white(0)] as CFArray,
                                    locations: [0, 0.55, 1]) else { return }
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.rotate(by: angle * .pi / 180)
        ctx.scaleBy(x: radii.width, y: radii.height)
        ctx.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1.25, options: [])
        ctx.restoreGState()
    }

    /// The icon: the stone on Apple's plate (824 of 1024, corners 22.37%),
    /// the plate pale so the Dock's light and dark do the work. `dev`: a
    /// yellow plate, so a build from a worktree is told apart at a glance.
    static func icon(pixels: Int, fire: Fire = fires[0], dark: Bool = false, dev: Bool = false) -> CGImage? {
        guard let ctx = bitmap(pixels) else { return nil }
        let s = CGFloat(pixels) / 1024
        let plate = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
        let shape = CGPath(roundedRect: plate, cornerWidth: 824 * 0.2237 * s, cornerHeight: 824 * 0.2237 * s, transform: nil)
        let stops: [UInt32] = dev ? [0xFFE27A, 0xFFCC33] : dark ? [0x2A2834, 0x111017] : [0xFFFFFF, 0xE9EBF4]

        // The plate's shadow, then the plate, lighter at its top left.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12 * s), blur: 36 * s,
                      color: dark ? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45) : color(0x141E3C, 0.18))
        ctx.addPath(shape)
        ctx.setFillColor(color(stops[1]))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        if let wash = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: [color(stops[0]), color(stops[1])] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(wash, start: CGPoint(x: plate.minX + plate.width * 0.33, y: plate.maxY),
                                   end: CGPoint(x: plate.maxX - plate.width * 0.33, y: plate.minY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // A line of light along its top edge.
        ctx.addPath(shape)
        ctx.setStrokeColor(white(dark ? 0.12 : 0.9))
        ctx.setLineWidth(max(1, 8 * s))
        ctx.clip(to: CGRect(x: plate.minX, y: plate.maxY - plate.height * 0.12, width: plate.width, height: plate.height * 0.12))
        ctx.addPath(shape)
        ctx.strokePath()
        ctx.restoreGState()

        // The stone, 0.84 of the plate, on its own shadow.
        let side = plate.width * 0.84
        let box = CGRect(x: plate.midX - side / 2, y: plate.midY - side / 2, width: side, height: side)
        if let stone = stone(pixels: Int(side.rounded()), fire: fire, dark: dark) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.03), blur: side * 0.045,
                          color: color(0x0A0F28, dark ? 0.55 : 0.22))
            ctx.draw(stone, in: box)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}
