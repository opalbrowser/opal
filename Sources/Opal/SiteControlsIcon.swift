import SwiftUI
import OpalDesign

/// The round icon of a This site row (SiteControlsView.SettingRow), turning
/// on and off as picked (artifact MFf4zT9rJxTJtuHnwwcJiL, B): the ink fill
/// fades in and the glyph says what happened. The shield's tick draws
/// itself, or its cross; the moon swings in; the small window of Picture
/// in Picture flies out to its corner; the code brackets open. Turning off
/// the glyph only nods back inward, since it is the same glyph.
/// Other symbols keep the fill and stay still.
struct SiteControlsIcon: View {
    let symbol: String
    let on: Bool
    var live = false

    /// The shield's tick and cross, drawn as strokes so they can draw
    /// themselves. The one going fades out, and is put back undrawn after.
    @State private var tick: CGFloat
    @State private var tickShown: Double
    @State private var cross: CGFloat
    @State private var crossUp: CGFloat
    @State private var crossShown: Double
    @State private var turns = 0

    init(symbol: String, on: Bool, live: Bool = false) {
        self.symbol = symbol
        self.on = on
        self.live = live
        _tick = State(initialValue: on ? 1 : 0)
        _tickShown = State(initialValue: on ? 1 : 0)
        _cross = State(initialValue: on ? 0 : 1)
        _crossUp = State(initialValue: on ? 0 : 1)
        _crossShown = State(initialValue: on ? 0 : 1)
    }

    private static let side = (11 * Glyphs.scale).rounded()
    /// Fill and glyph color, both ways: short, the row is pressed often.
    private static let fade = Animation.easeInOut(duration: 0.18)
    /// The glyph's way out, with a little give: it happens once per press.
    private static let give = Spring(response: 0.29, dampingRatio: 0.62)
    /// Turning off, the glyph's nod inward and back, no give.
    private static let nod = Spring(response: 0.16, dampingRatio: 1)
    private static let lean: TimeInterval = 0.11
    /// On, the glyph waits where it sets off from for this long, so both
    /// ways have the same three keyframes: the builders take no if/else,
    /// which Xcode 27.1 refuses in a KeyframeTrack (no buildEither). The
    /// spring after it starts from rest: it would inherit a speed worked out
    /// over this one millisecond, and throw the part far out of its circle.
    private static let held: TimeInterval = 0.001

    private var glyph: SiteGlyph? {
        switch symbol {
        case "checkmark.shield", "xmark.shield": .shield
        case "moon": .moon
        case "pip": .pip
        case "chevron.left.forwardslash.chevron.right": .code
        default: nil
        }
    }

    private var color: Color { live ? .red : on ? Palette.ground : Palette.muted }

    var body: some View {
        ZStack {
            Circle().fill(live ? Color.red.opacity(0.14) : Palette.wash)
            Circle().fill(Palette.ink).opacity(on && !live ? 1 : 0)
            if let glyph {
                drawn(glyph).frame(width: Self.side, height: Self.side)
            } else {
                Symbol(symbol, size: 11, weight: .medium)
            }
        }
        .foregroundStyle(color)
        .frame(width: 28, height: 28)
        .animation(Self.fade, value: on)
        .onChange(of: on) { _, on in
            if glyph == .shield { turnShield(on) }
        }
    }

    private func turnShield(_ on: Bool) {
        turns += 1
        let turn = turns
        let out = Animation.easeOut(duration: 0.08)
        if on {
            tickShown = 1
            withAnimation(out) { crossShown = 0 } completion: {
                guard turns == turn else { return }
                cross = 0
                crossUp = 0
            }
            withAnimation(.easeOut(duration: 0.2).delay(0.07)) { tick = 1 }
        } else {
            crossShown = 1
            withAnimation(out) { tickShown = 0 } completion: {
                guard turns == turn else { return }
                tick = 0
            }
            withAnimation(.easeOut(duration: 0.11).delay(0.06)) { cross = 1 }
            withAnimation(.easeOut(duration: 0.11).delay(0.15)) { crossUp = 1 }
        }
    }

    private var line: StrokeStyle {
        StrokeStyle(lineWidth: Self.side / 12, lineCap: .round, lineJoin: .round)
    }

    @ViewBuilder
    private func drawn(_ glyph: SiteGlyph) -> some View {
        let unit = Self.side / 24
        switch glyph {
        case .shield:
            ZStack {
                SiteGlyphPart(part: .shield).stroke(style: line)
                SiteGlyphPart(part: .tick).trim(from: 0, to: tick).stroke(style: line)
                    .opacity(tickShown)
                Group {
                    SiteGlyphPart(part: .crossDown).trim(from: 0, to: cross).stroke(style: line)
                    SiteGlyphPart(part: .crossUp).trim(from: 0, to: crossUp).stroke(style: line)
                }
                .opacity(crossShown)
            }
        case .moon:
            SiteGlyphPart(part: .moon).stroke(style: line)
                .keyframeAnimator(initialValue: Swing(), trigger: on) { moon, swing in
                    moon.scaleEffect(swing.scale).rotationEffect(.degrees(swing.turn))
                } keyframes: { _ in
                    KeyframeTrack(\.turn) {
                        MoveKeyframe(on ? -60 : 0)
                        CubicKeyframe(on ? -60 : -16, duration: on ? Self.held : Self.lean)
                        SpringKeyframe(0, duration: on ? 0.44 : Self.lean, spring: on ? Self.give : Self.nod, startVelocity: on ? 0 : nil)
                    }
                    KeyframeTrack(\.scale) {
                        MoveKeyframe(on ? 0.7 : 1)
                        CubicKeyframe(on ? 0.7 : 1, duration: on ? Self.held : Self.lean)
                        SpringKeyframe(1, duration: on ? 0.44 : Self.lean, spring: on ? Self.give : Self.nod, startVelocity: on ? 0 : nil)
                    }
                }
        case .pip:
            ZStack {
                SiteGlyphPart(part: .window).stroke(style: line)
                SiteGlyphPart(part: .smallWindow).stroke(style: line)
                    .keyframeAnimator(initialValue: Swing(), trigger: on) { small, swing in
                        small.scaleEffect(swing.scale, anchor: UnitPoint(x: 16.8 / 24, y: 17 / 24))
                            .offset(x: swing.shift * unit, y: swing.shift * unit)
                            .opacity(swing.shown)
                    } keyframes: { _ in
                        KeyframeTrack(\.shift) {
                            MoveKeyframe(on ? -6 : 0)
                            CubicKeyframe(on ? -6 : -1.8, duration: on ? Self.held : Self.lean)
                            SpringKeyframe(0, duration: on ? 0.4 : Self.lean, spring: on ? Self.give : Self.nod, startVelocity: on ? 0 : nil)
                        }
                        KeyframeTrack(\.scale) {
                            MoveKeyframe(on ? 0.45 : 1)
                            CubicKeyframe(on ? 0.45 : 0.9, duration: on ? Self.held : Self.lean)
                            SpringKeyframe(1, duration: on ? 0.4 : Self.lean, spring: on ? Self.give : Self.nod, startVelocity: on ? 0 : nil)
                        }
                        KeyframeTrack(\.shown) {
                            MoveKeyframe(on ? 0 : 1)
                            LinearKeyframe(1, duration: 0.12)
                        }
                    }
            }
        case .code:
            ZStack {
                SiteGlyphPart(part: .bracketLeft).stroke(style: line)
                    .keyframeAnimator(initialValue: Swing(), trigger: on) { bracket, swing in
                        bracket.offset(x: -swing.shift * unit)
                    } keyframes: { _ in
                        KeyframeTrack(\.shift) {
                            MoveKeyframe(on ? -3.5 : 0)
                            CubicKeyframe(on ? -3.5 : -1.6, duration: on ? Self.held : Self.lean)
                            SpringKeyframe(0, duration: on ? 0.38 : Self.lean, spring: on ? Self.give : Self.nod, startVelocity: on ? 0 : nil)
                        }
                    }
                SiteGlyphPart(part: .bracketRight).stroke(style: line)
                    .keyframeAnimator(initialValue: Swing(), trigger: on) { bracket, swing in
                        bracket.offset(x: swing.shift * unit)
                    } keyframes: { _ in
                        KeyframeTrack(\.shift) {
                            MoveKeyframe(on ? -3.5 : 0)
                            CubicKeyframe(on ? -3.5 : -1.6, duration: on ? Self.held : Self.lean)
                            SpringKeyframe(0, duration: on ? 0.38 : Self.lean, spring: on ? Self.give : Self.nod, startVelocity: on ? 0 : nil)
                        }
                    }
            }
        }
    }
}

private enum SiteGlyph { case shield, moon, pip, code }

/// What a glyph's parts are doing; every way ends where it began.
private struct Swing {
    var turn: Double = 0
    var scale: CGFloat = 1
    var shift: CGFloat = 0
    var shown: Double = 1
}

/// The shield, the moon, Picture in Picture's two windows and the code
/// brackets, each in the parts that move, on a 24-point grid. Opal's own
/// drawings, from lines, arcs and rounded corners.
private struct SiteGlyphPart: Shape {
    enum Part { case shield, tick, crossDown, crossUp, moon, window, smallWindow, bracketLeft, bracketRight }
    let part: Part

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        /// An open line through `points`, its corners rounded by `radius`.
        func bent(_ points: [CGPoint], _ radius: CGFloat) -> Path {
            var path = Path()
            path.move(to: points[0])
            for i in 1..<(points.count - 1) {
                path.addArc(tangent1End: points[i], tangent2End: points[i + 1], radius: radius * unit)
            }
            path.addLine(to: points[points.count - 1])
            return path
        }
        var path = Path()
        switch part {
        case .shield:
            // Flat across the top, its sides straight and then in to a point.
            path.move(to: p(12, 3.2))
            path.addLine(to: p(17.4, 3.2))
            path.addQuadCurve(to: p(20, 5.8), control: p(20, 3.2))
            path.addLine(to: p(20, 11))
            path.addCurve(to: p(12, 21), control1: p(20, 15.6), control2: p(15.6, 18.8))
            path.addCurve(to: p(4, 11), control1: p(8.4, 18.8), control2: p(4, 15.6))
            path.addLine(to: p(4, 5.8))
            path.addQuadCurve(to: p(6.6, 3.2), control: p(4, 3.2))
            path.closeSubpath()
        case .tick:
            path.move(to: p(8.7, 12))
            path.addLine(to: p(11.1, 14.4))
            path.addLine(to: p(15.3, 9.6))
        case .crossDown:
            path.move(to: p(9.6, 9.5))
            path.addLine(to: p(14.4, 14.3))
        case .crossUp:
            path.move(to: p(14.4, 9.5))
            path.addLine(to: p(9.6, 14.3))
        case .moon:
            // One circle with another, nearly its size, bitten out of its right.
            let disc = (x: 11.2, y: 12.0, r: 9.0), bite = (x: 16.6, y: 9.6, r: 7.8)
            let apart = hypot(bite.x - disc.x, bite.y - disc.y)
            let toward = atan2(bite.y - disc.y, bite.x - disc.x)
            let a = acos((apart * apart + disc.r * disc.r - bite.r * bite.r) / (2 * apart * disc.r))
            let b = acos((apart * apart + bite.r * bite.r - disc.r * disc.r) / (2 * apart * bite.r))
            path.addArc(center: p(disc.x, disc.y), radius: disc.r * unit,
                        startAngle: .radians(toward + a), endAngle: .radians(toward - a + 2 * .pi), clockwise: false)
            path.addArc(center: p(bite.x, bite.y), radius: bite.r * unit,
                        startAngle: .radians(toward + .pi + b), endAngle: .radians(toward + .pi - b), clockwise: true)
            path.closeSubpath()
        case .window:
            path = bent([p(8.6, 18), p(2.8, 18), p(2.8, 4.6), p(20, 4.6), p(20, 10)], 2.8)
        case .smallWindow:
            path.addRoundedRect(in: CGRect(origin: p(12.4, 13.8), size: CGSize(width: 8.8 * unit, height: 6.4 * unit)),
                                cornerSize: CGSize(width: 1.8 * unit, height: 1.8 * unit))
        case .bracketLeft:
            path = bent([p(8, 6.6), p(2.8, 12), p(8, 17.4)], 1)
        case .bracketRight:
            path = bent([p(16, 6.6), p(21.2, 12), p(16, 17.4)], 1)
        }
        return path
    }
}
