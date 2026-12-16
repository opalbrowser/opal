import AppKit
import QuartzCore

/// Where the launch light lands while the welcome is up: the welcome's
/// stone at rest (LaunchStoneTiming). The shader closes the light's frame
/// onto the stone's outline; here, over the light, the stone's own picture
/// blooms from its middle and a lavender glow peaks round it. The carrier
/// draws that picture on exactly the pixels the welcome draws it on, so the
/// welcome's stone takes over at the window cue with nothing moving.
@MainActor
final class LaunchStoneLanding {
    /// The welcome mark's 168-point box on screen, at the stage's scale.
    let box: CGRect
    private let picture: CGImage
    private let overlay = NSView()
    private let stone = CALayer()
    private let reveal = CAGradientLayer()
    private let glow = CAGradientLayer()

    /// The stone's width in its outline's units (Waves.metal, stoneOutline).
    private static let width: CGFloat = 114.9

    init?(window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        guard let hero = HeroView.shown, hero.window === window, let rest = hero.restingMark(),
              rest.frame.width > 1 else { return nil }
        box = rest.frame
        picture = rest.picture
    }

    /// Points per unit of the stone's outline at rest.
    private var unit: CGFloat { box.width / HeroLayout.mark.width }
    private var stoneWidth: CGFloat { Self.width * unit }

    /// The light's centre: the stone's, from the carrier's middle, y down.
    func offset(in carrier: NSWindow) -> CGPoint {
        CGPoint(x: box.midX - carrier.frame.midX, y: carrier.frame.midY - box.midY)
    }

    /// The stone and its glow, over the light in the carrier.
    func install(in container: NSView, carrier: NSWindow) {
        overlay.frame = container.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        container.addSubview(overlay)
        guard let root = overlay.layer else { return }
        let scale = carrier.backingScaleFactor
        let rect = CGRect(x: box.minX - carrier.frame.minX, y: box.minY - carrier.frame.minY,
                          width: box.width, height: box.height)

        // As the website draws it: 3.4 times the stone's slot, gone by two
        // thirds of the way out.
        let side = stoneWidth / 0.76 * 3.4
        glow.type = .radial
        glow.colors = [NSColor(srgbRed: 0xf4 / 255.0, green: 0xf0 / 255.0, blue: 1, alpha: 1).cgColor,
                       NSColor(srgbRed: 0xdd / 255.0, green: 0xd3 / 255.0, blue: 1, alpha: 1).cgColor,
                       NSColor(srgbRed: 190 / 255.0, green: 176 / 255.0, blue: 246 / 255.0, alpha: 0.42).cgColor,
                       NSColor(srgbRed: 143 / 255.0, green: 166 / 255.0, blue: 244 / 255.0, alpha: 0).cgColor]
        glow.locations = [0, 0.14, 0.32, 0.66]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.frame = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        glow.opacity = 0
        root.addSublayer(glow)

        stone.frame = rect
        stone.contents = picture
        stone.contentsGravity = .resizeAspect
        stone.minificationFilter = .trilinear
        stone.contentsScale = scale
        stone.opacity = 0
        let reach = revealRadius(1)
        reveal.type = .radial
        reveal.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        reveal.startPoint = CGPoint(x: 0.5, y: 0.5)
        reveal.endPoint = CGPoint(x: 1, y: 1)
        reveal.frame = CGRect(x: rect.width / 2 - reach, y: rect.height / 2 - reach, width: reach * 2, height: reach * 2)
        stone.mask = reveal
        root.addSublayer(stone)
        update(nil, audioTime: 0)
    }

    /// Where the bloom's edge is: the website's radial reveal, which Waves.metal's
    /// own bloom (a round wave meeting the destination's edge) is the model for.
    private func revealRadius(_ bloom: Double) -> CGFloat {
        let slot = stoneWidth / 0.76
        return slot / 2 * sqrt(2) * CGFloat(0.32 + 0.78 * bloom)
    }

    /// At this point on the audio clock: the frame and its edge for the
    /// shader, the bloom and the glow here.
    func update(_ state: UnsafeMutablePointer<LaunchLightState>?, audioTime time: Double) {
        if let state {
            let frame = unit * CGFloat(LaunchStoneTiming.scale(time))
            // The website's mask blur, in hundredths of the stone's slot;
            // a smoothstep about twice its deviation reads the same.
            let soft = CGFloat(LaunchStoneTiming.soft(time)) / 100 * stoneWidth / 0.76
                * CGFloat(LaunchStoneTiming.scale(time)) * 2
            state.pointee.stone = SIMD4(Float(frame), Float(soft), 0, 1)
        }
        let bloom = LaunchStoneTiming.bloom(time)
        let outer = revealRadius(1)
        let edge = revealRadius(bloom)
        let feather = stoneWidth / 0.76 * 0.14
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reveal.locations = [0, NSNumber(value: Double(max(0, edge - feather) / outer)), NSNumber(value: Double(edge / outer))]
        stone.opacity = Float(min(1, bloom * 5))
        glow.opacity = Float(LaunchStoneTiming.glow(time))
        CATransaction.commit()
    }
}
