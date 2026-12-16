import AppKit
import QuartzCore
import SwiftUI
import SyncKit

// A step's mark: one small drawing for each kind of work an agent does,
// the lens for a search, the open book for a file it reads, the pencil on
// its line for an edit, the plug for another server's tool. While the step
// runs, the mark makes one gesture of that work on the Glint's beat (0.6 s
// into every 4), so the light over the verb and the mark move together; a
// step done stands still; a tick is written once as it lands, a failure
// shakes once, a request to you waves once and waits.
//
// The drawings and gestures are Opal's own, built here from lines, circles,
// boxes and rounded corners on a 24-point grid in a 2 pt weight. Every
// frame is geometry: a turn or a move is baked into the path, and what
// grows or shrinks moves its points, so the stroke never thins. Each kind
// is sampled once into keyframes that Core Animation plays on the render
// server, so a running step costs the main thread nothing, as the face's
// poses do (FaceLayer).

/// A cubic Bézier timing curve, solved for x, as CSS's and Lottie's are.
struct StepCurve: Equatable {
    let x1: Double, y1: Double, x2: Double, y2: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }

    func callAsFunction(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx
        let cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by
        func sx(_ t: Double) -> Double { ((ax * t + bx) * t + cx) * t }
        func sy(_ t: Double) -> Double { ((ay * t + by) * t + cy) * t }
        func dx(_ t: Double) -> Double { (3 * ax * t + 2 * bx) * t + cx }
        var t = x
        for _ in 0..<8 {
            let error = sx(t) - x
            if abs(error) < 1e-6 { return sy(t) }
            let slope = dx(t)
            if abs(slope) < 1e-6 { break }
            t -= error / slope
        }
        var low = 0.0, high = 1.0
        t = x
        for _ in 0..<40 {
            let value = sx(t)
            if abs(value - x) < 1e-6 { break }
            if x > value { low = t } else { high = t }
            t = (low + high) / 2
        }
        return sy(t)
    }

    /// The standard easing curves, by the names CSS easing tables give
    /// them: ease in-out sine, out quint, in cubic, in-out cubic.
    static let both = StepCurve(0.37, 0, 0.63, 1)
    static let out = StepCurve(0.22, 1, 0.36, 1)
    static let inward = StepCurve(0.32, 0, 0.67, 0)
    static let heavy = StepCurve(0.65, 0, 0.35, 1)
}

/// The value at frame `f` of keys (frame, value, the curve of the part
/// that starts there); before the first and after the last, held.
func stepKey(_ f: Double, _ keys: [(Double, [Double], StepCurve?)]) -> [Double] {
    guard let first = keys.first else { return [] }
    if f <= first.0 { return first.1 }
    for index in 0..<(keys.count - 1) {
        let (f0, v0, curve) = keys[index]
        let (f1, v1, _) = keys[index + 1]
        if f <= f1 {
            let p = f1 > f0 ? (f - f0) / (f1 - f0) : 1
            let q = curve.map { $0(p) } ?? p
            return zip(v0, v1).map { $0 + ($1 - $0) * q }
        }
    }
    return keys[keys.count - 1].1
}

func stepKey(_ f: Double, _ keys: [(Double, Double, StepCurve?)]) -> Double {
    stepKey(f, keys.map { ($0.0, [$0.1], $0.2) }).first ?? 0
}

// MARK: - geometry

/// The plain shapes the marks are built from.
enum StepPaths {
    /// A turn by `degrees` about a point, clockwise as the grid is drawn.
    static func turn(_ degrees: Double, _ x: Double, _ y: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: -x, y: -y)
            .concatenating(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .concatenating(CGAffineTransform(translationX: x, y: y))
    }

    static func move(_ x: Double, _ y: Double) -> CGAffineTransform { CGAffineTransform(translationX: x, y: y) }

    static func moved(_ path: CGPath, _ transform: CGAffineTransform) -> CGPath {
        var transform = transform
        return path.copy(using: &transform) ?? path
    }

    /// A polygon's corners rounded: each cut back its radius
    /// (at most half each side) and joined by a quarter circle's curve.
    static func rounded(_ points: [CGPoint], _ radii: [CGFloat], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        let n = points.count
        guard n > 1 else { return path }
        let k: CGFloat = 0.5523
        func corner(_ i: Int) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
            let v = points[i], a = points[(i - 1 + n) % n], b = points[(i + 1) % n]
            let da = CGPoint(x: a.x - v.x, y: a.y - v.y), db = CGPoint(x: b.x - v.x, y: b.y - v.y)
            let la = max(1e-6, hypot(da.x, da.y)), lb = max(1e-6, hypot(db.x, db.y))
            let c = min(radii[i % radii.count], la / 2, lb / 2)
            let ua = CGPoint(x: da.x / la, y: da.y / la), ub = CGPoint(x: db.x / lb, y: db.y / lb)
            func at(_ u: CGPoint, _ s: CGFloat) -> CGPoint { CGPoint(x: v.x + u.x * s, y: v.y + u.y * s) }
            return (at(ua, c), at(ua, c * (1 - k)), at(ub, c * (1 - k)), at(ub, c))
        }
        if closed {
            path.move(to: corner(0).3)
            for i in 1...n {
                let c = corner(i % n)
                path.addLine(to: c.0)
                path.addCurve(to: c.3, control1: c.1, control2: c.2)
            }
            path.closeSubpath()
        } else {
            path.move(to: points[0])
            for i in 1..<(n - 1) {
                let c = corner(i)
                path.addLine(to: c.0)
                path.addCurve(to: c.3, control1: c.1, control2: c.2)
            }
            path.addLine(to: points[n - 1])
        }
        return path
    }

    /// The first `g` (0...1) of a polyline: a tick being written. Always
    /// as many segments, the ones not reached yet folded onto its tip, so
    /// one frame's path eases into the next's.
    static func partial(_ points: [CGPoint], _ g: Double) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = lengths.reduce(0, +) * CGFloat(max(0, min(1, g)))
        var tip = first
        for (i, length) in lengths.enumerated() {
            if left > 0 {
                let q = min(1, left / max(length, 1e-6))
                let a = points[i], b = points[i + 1]
                tip = CGPoint(x: a.x + (b.x - a.x) * q, y: a.y + (b.y - a.y) * q)
                left -= length
            }
            path.addLine(to: tip)
        }
        return path
    }

    static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, turned degrees: Double = 0) -> CGPath {
        let path = CGPath(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2), transform: nil)
        return degrees == 0 ? path : moved(path, turn(degrees, cx, cy))
    }

    static func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Part of a circle, clockwise as the grid is drawn, 0 to the right.
    static func arc(_ cx: Double, _ cy: Double, _ r: Double, _ from: Double, _ to: Double) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: from * .pi / 180, endAngle: to * .pi / 180, clockwise: false)
        return path
    }

    static func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x1, y: y1))
        path.addLine(to: CGPoint(x: x2, y: y2))
        return path
    }
}

/// One stroke of a mark at one frame, on the 24-point grid.
struct StepStroke: Equatable {
    var path: CGPath
    var opacity: Double = 1
    /// Filled rather than stroked: the face's eyes, the typing dots.
    var fill = false
}

// MARK: - the marks

// The marks themselves are SyncKit's (StepArt), the iPhone's too; how each
// moves and is drawn is the Mac's.
extension StepArt {
    /// The gesture's length, in frames at 60 a second.
    var frames: Double {
        switch self {
        case .command, .wait: return 120
        case .readFile: return 88
        case .open: return 72
        case .hand: return 56
        case .search, .history, .eye: return 48
        case .fail: return 26
        case .done: return 24
        case .think: return 16
        default: return 40
        }
    }

    /// Plays once, as it lands, rather than on every beat: a tick, a
    /// failure, a request to you.
    var once: Bool { self == .done || self == .fail || self == .hand }

    /// Where it rests: the start of its gesture, or the end of one that
    /// plays once (a tick written).
    var rest: Double { self == .done || self == .fail ? frames : 0 }

    @MainActor func draw(_ f: Double) -> [StepStroke] {
        typealias P = StepPaths
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        let both = StepCurve.both, out = StepCurve.out, inward = StepCurve.inward
        /// Out to 1 at `peak` and back by the end: a press, a dip, a nod.
        func there(_ peak: Double, _ first: StepCurve = .out, _ back: StepCurve = .both) -> Double {
            stepKey(f, [(0, 0, first), (peak, 1, back), (frames, 0, nil)])
        }
        /// Taken back, then written again, starting `late` frames after the rest.
        func written(_ late: Double, _ length: Double = 18) -> Double {
            stepKey(f, [(0, 1, inward), (9, 0, nil), (10 + late, 0, out), (10 + late + length, 1, nil)])
        }
        func shown(_ g: Double) -> Double { g > 0.03 ? 1 : 0 }

        switch self {
        case .search:
            // The glass goes once round over what it looks at.
            let turn = stepKey(f, [(0, 0, both), (frames, 2 * .pi, nil)])
            let carry = P.move(1.7 * sin(turn), 1.7 * (cos(turn) - 1))
            return [StepStroke(path: P.moved(P.ellipse(10.5, 11, 6.6, 6.6), carry)),
                    StepStroke(path: P.moved(P.line(15.4, 15.9, 20.4, 20.9), carry))]
        case .history:
            // The long hand runs back once round.
            let back = stepKey(f, [(0, 0, both), (frames, -360, nil)])
            return [StepStroke(path: P.arc(12.4, 12, 8.4, 208, 508)),
                    StepStroke(path: P.rounded([pt(4.6, 3.6), pt(4.6, 8.2), pt(9.2, 8.2)], [0, 0.6, 0], closed: false)),
                    StepStroke(path: P.line(12.4, 12.2, 15.4, 14)),
                    StepStroke(path: P.moved(P.line(12.4, 12.2, 12.4, 7.4), P.turn(back, 12.4, 12.2)))]
        case .edit:
            // The pencil runs along and leaves a line behind it.
            let along = there(22, both)
            let wag = stepKey(f, [(0, 0, both), (7, 5, both), (15, -4, both), (22, 0, nil)])
            let pencil = P.rounded([pt(3.6, 17.2), pt(4.7, 12.6), pt(13.3, 4), pt(16.8, 7.5), pt(8.2, 16.1)], [0.5, 0.9, 1.5, 1.5, 0.9], closed: true)
            return [StepStroke(path: P.moved(pencil, P.turn(wag, 3.6, 17.2).concatenating(P.move(3.6 * along, 0)))),
                    StepStroke(path: P.line(4 + 5 * (1 - along), 21, 20.2, 21))]
        case .type:
            return [5.0, 12, 19].enumerated().map { i, x in
                // One after another, each a hop: up quickly, down slower.
                let late = Double(i) * 5
                let y = stepKey(f, [(late, 0, out), (late + 10, -3.6, both), (late + 30, 0, nil)])
                return StepStroke(path: P.ellipse(x, 12 + y, 1.8, 1.8), fill: true)
            }
        case .skill:
            // Two books stand, the third is tipped out and put back.
            let tip = there(16)
            return [StepStroke(path: P.box(3, 4, 4.6, 16.5, 1.3)), StepStroke(path: P.box(7.6, 8.5, 4, 12, 1.3)),
                    StepStroke(path: P.moved(P.box(15.4, 6, 4.4, 14.5, 1.3), P.turn(-9 + 13 * tip, 19.8, 20.5)))]
        case .mcp:
            // The plug pulls back and goes home.
            let pull = 2.4 * there(16, both, inward)
            let body = CGMutablePath()
            body.move(to: pt(6.4, 8.2)); body.addLine(to: pt(17.6, 8.2)); body.addLine(to: pt(17.6, 10.6))
            body.addArc(center: pt(12, 10.6), radius: 5.6, startAngle: 0, endAngle: .pi, clockwise: false)
            body.closeSubpath()
            let carry = P.move(0, pull)
            return [StepStroke(path: P.moved(P.line(9.2, 3.2, 9.2, 8.2), carry)), StepStroke(path: P.moved(P.line(14.8, 3.2, 14.8, 8.2), carry)),
                    StepStroke(path: P.moved(body, carry)), StepStroke(path: P.line(12, 16.2 + pull, 12, 21.2))]
        case .folder:
            // A sheet slips down into the pocket and comes back.
            let down = 2.6 * there(16)
            return [StepStroke(path: P.rounded([pt(4, 10.5), pt(4, 4.2), pt(9.8, 4.2), pt(12, 6.9), pt(20, 6.9), pt(20, 10.5)], [0, 1.7, 0.9, 0.9, 1.7, 0], closed: false)),
                    StepStroke(path: P.rounded([pt(2.8, 10.8), pt(21.2, 10.8), pt(19.8, 20), pt(4.2, 20)], [1.1, 1.1, 1.9, 1.9], closed: true)),
                    StepStroke(path: P.line(9, 10.8 + down * 2, 15, 10.8 + down * 2), opacity: min(1, down))]
        case .readFile:
            /// One page from the spine: `side` 1 flat on the right, -1 on the left.
            func page(_ side: Double, lift: Double = 0) -> CGPath {
                let path = CGMutablePath(), edge = 12 + 9 * side, bend = 12 + 4.6 * side
                path.move(to: pt(12, 7))
                path.addQuadCurve(to: pt(edge, 5.6 - lift), control: pt(bend, 4 - lift))
                path.addLine(to: pt(edge, 17.6 - lift))
                path.addQuadCurve(to: pt(12, 19.6), control: pt(bend, 16.4 - lift))
                return path
            }
            var strokes = [StepStroke(path: page(1)), StepStroke(path: page(-1)), StepStroke(path: P.line(12, 7, 12, 19.6))]
            // Two pages go over, one after the other; out of its turn a page
            // lies flat and unseen in the same shape, so frames ease.
            for start in [0.0, 44] {
                let p = stepKey(f, [(start, 0, both), (start + 40, 1, nil)])
                strokes.append(StepStroke(path: page(cos(p * .pi), lift: 2.4 * sin(p * .pi)), opacity: f <= start || f >= start + 40 ? 0 : 1))
            }
            return strokes
        case .command:
            let blink = stepKey(f, [(0, 1, nil), (26, 1, both), (32, 0, nil), (56, 0, both), (62, 1, nil), (86, 1, both), (92, 0, nil), (112, 0, both), (118, 1, nil)])
            return [StepStroke(path: P.rounded([pt(4.2, 6.4), pt(9.8, 12), pt(4.2, 17.6)], [0, 0.8, 0], closed: false)),
                    StepStroke(path: P.line(12.6, 18, 20, 18), opacity: blink)]
        case .wait:
            let over = P.turn(stepKey(f, [(0, 0, StepCurve.heavy), (frames, 180, nil)]), 12, 12)
            let glass = P.rounded([pt(7.2, 3.4), pt(16.8, 3.4), pt(16.8, 7.4), pt(12.9, 12), pt(16.8, 16.6), pt(16.8, 20.6), pt(7.2, 20.6), pt(7.2, 16.6), pt(11.1, 12), pt(7.2, 7.4)],
                                  [0, 0, 1.6, 0.5, 1.6, 0, 0, 1.6, 0.5, 1.6], closed: true)
            return [StepStroke(path: P.moved(glass, over)), StepStroke(path: P.moved(P.line(5, 3.4, 19, 3.4), over)),
                    StepStroke(path: P.moved(P.line(5, 20.6, 19, 20.6), over))]
        case .readPage:
            return [StepStroke(path: P.box(4.4, 2.8, 15.2, 18.4, 3))] + [(7.8, 15.4), (12, 15.4), (16.2, 12.4)].enumerated().map { i, line in
                let g = written(Double(i) * 4, 16)
                return StepStroke(path: P.line(8.6, line.0, 8.6 + (line.1 - 8.6) * g, line.0), opacity: shown(g))
            }
        case .pdf:
            return [StepStroke(path: P.rounded([pt(4.8, 2.8), pt(13.4, 2.8), pt(19.2, 8.6), pt(19.2, 21.2), pt(4.8, 21.2)], [2.6, 0.8, 0.8, 2.6, 2.6], closed: true)),
                    StepStroke(path: P.rounded([pt(13, 3.4), pt(13, 9), pt(18.6, 9)], [0, 1.2, 0], closed: false))] + [(13.2, 15.2), (17, 12.4)].enumerated().map { i, line in
                let g = written(Double(i) * 5, 17)
                return StepStroke(path: P.line(8.8, line.0, 8.8 + (line.1 - 8.8) * g, line.0), opacity: shown(g))
            }
        case .open:
            // The globe turns: its one meridian swings through and back.
            let turn = stepKey(f, [(0, 0, both), (frames, 2 * .pi, nil)])
            return [StepStroke(path: P.ellipse(12, 12, 9, 9)),
                    StepStroke(path: P.line(4, 9, 20, 9)), StepStroke(path: P.line(4, 15, 20, 15)),
                    StepStroke(path: P.ellipse(12, 12, max(0.05, 4 * abs(cos(turn))), 9))]
        case .click:
            let press = there(7, both)
            let arrow = P.rounded([pt(9.2, 9.2), pt(21, 13.4), pt(15.7, 15.7), pt(13.4, 21)], [0.9, 0.9, 0.6, 0.9], closed: true)
            return [StepStroke(path: P.moved(arrow, P.move(-1.1 * press, -1.1 * press)))] + [(0.0, -1.0), (-0.75, -0.75), (-1.0, 0.0)].enumerated().map { i, way in
                // Rays off the tip, thrown out after the press.
                let g = written(Double(i) * 2, 20)
                let near = 4.2 + 1.2 * (1 - g), far = near + 2.4 * g
                return StepStroke(path: P.line(9.2 + way.0 * near, 9.2 + way.1 * near, 9.2 + way.0 * far, 9.2 + way.1 * far), opacity: shown(g))
            }
        case .point:
            let go = 1.8 * there(12)
            return [StepStroke(path: P.moved(P.rounded([pt(3.8, 3.8), pt(20.4, 9.8), pt(13, 13), pt(9.8, 20.4)], [1.3, 1.3, 0.8, 1.3], closed: true), P.move(go, go)))]
        case .scroll:
            let roll = there(16)
            return [StepStroke(path: P.box(6.4, 2.8, 11.2, 18.4, 5.6)),
                    StepStroke(path: P.line(12, 6.8 + 4 * roll, 12, 9.6 + 4 * roll), opacity: 1 - 0.6 * roll)]
        case .shot:
            // The shutter closes and opens.
            let shut = there(9, both)
            return [StepStroke(path: P.rounded([pt(2.8, 6.6), pt(7.6, 6.6), pt(9.2, 3.8), pt(14.8, 3.8), pt(16.4, 6.6), pt(21.2, 6.6), pt(21.2, 19.6), pt(2.8, 19.6)], [2.4, 0.6, 0.9, 0.9, 0.6, 2.4, 2.4, 2.4], closed: true)),
                    StepStroke(path: P.ellipse(12, 12.8, 3.7 - 2.7 * shut, 3.7 - 2.7 * shut))]
        case .mail:
            let lift = there(13)
            let carry = P.turn(-4 * lift, 12, 12).concatenating(P.move(0, -1.4 * lift))
            return [StepStroke(path: P.moved(P.box(2.6, 4.8, 18.8, 14.4, 3), carry)),
                    StepStroke(path: P.moved(P.rounded([pt(6.6, 9), pt(12, 13.2 - 1.6 * lift), pt(17.4, 9)], [0, 1.4, 0], closed: false), carry))]
        case .send:
            // Off to the upper right, and the next one in from below.
            let away = f < 17 ? stepKey(f, [(0, 0, inward), (17, 8, nil)]) : stepKey(f, [(17, -8, out), (40, 0, nil)])
            let seen = f < 17 ? stepKey(f, [(0, 1, inward), (17, 0, nil)]) : stepKey(f, [(17, 0, out), (34, 1, nil)])
            let carry = P.move(away, -away)
            return [StepStroke(path: P.moved(P.rounded([pt(3, 10.4), pt(21, 3), pt(13.6, 21), pt(10.6, 13.4)], [1, 1.2, 1, 0.6], closed: true), carry), opacity: seen),
                    StepStroke(path: P.moved(P.line(10.8, 13.2, 14.6, 9.4), carry), opacity: seen)]
        case .hand:
            let wave = stepKey(f, [(0, 0, both), (12, -16, both), (26, 13, both), (40, -7, both), (frames, 0, nil)])
            let palm = CGMutablePath()
            func finger(_ x: Double, _ top: Double) {
                palm.addLine(to: pt(x, top))
                palm.addArc(center: pt(x + 1.75, top), radius: 1.75, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
            }
            palm.move(to: pt(8, 14)); finger(8, 6.4); palm.addLine(to: pt(11.5, 11.4))
            palm.move(to: pt(11.5, 11.4)); finger(11.5, 4.8); palm.addLine(to: pt(15, 11.4))
            palm.move(to: pt(15, 11.4)); finger(15, 6.8); palm.addLine(to: pt(18.5, 14.4))
            palm.addCurve(to: pt(12.6, 21.2), control1: pt(18.5, 18.4), control2: pt(16, 21.2))
            palm.addCurve(to: pt(6.4, 17.6), control1: pt(9.8, 21.2), control2: pt(7.8, 20))
            palm.addLine(to: pt(4.2, 13.8))
            palm.addCurve(to: pt(6.8, 12.2), control1: pt(3.2, 12), control2: pt(5.6, 10.6))
            palm.addLine(to: pt(8, 14))
            return [StepStroke(path: P.moved(palm, P.turn(wave, 12, 21)))]
        case .key:
            // Turned in its lock and back, about its own ring.
            let turn = P.turn(-28 * there(18, .heavy, .heavy), 7.4, 11)
            return [StepStroke(path: P.moved(P.ellipse(7.4, 11, 4.5, 4.5), turn)),
                    StepStroke(path: P.moved(P.rounded([pt(11.9, 11), pt(20.8, 11), pt(20.8, 15)], [0, 0.8, 0], closed: false), turn)),
                    StepStroke(path: P.moved(P.line(16.4, 11, 16.4, 14), turn))]
        case .eye:
            let shut = stepKey(f, [(0, 0, nil), (34, 0, both), (40, 1, both), (frames, 0, nil)])
            let look = stepKey(f, [(0, 0, both), (11, 2, both), (25, -2, both), (34, 0, nil)])
            let lid = CGMutablePath(), open = 11 * (1 - shut) + 0.6 * shut
            lid.move(to: pt(2.4, 12))
            lid.addCurve(to: pt(21.6, 12), control1: pt(7.4, 12 - open * 0.85), control2: pt(16.6, 12 - open * 0.85))
            lid.addCurve(to: pt(2.4, 12), control1: pt(16.6, 12 + open * 0.85), control2: pt(7.4, 12 + open * 0.85))
            lid.closeSubpath()
            return [StepStroke(path: lid), StepStroke(path: P.ellipse(12 + look, 12, 2.7, 2.7), opacity: 1 - shut)]
        case .robot:
            let nod = P.turn(stepKey(f, [(0, 0, both), (13, 7, both), (27, -5, both), (40, 0, nil)]), 12, 20)
            let wink = stepKey(f, [(16, 1, both), (20, 0.05, both), (25, 1, nil)])
            return [StepStroke(path: P.moved(P.box(4.4, 8, 15.2, 12, 4), nod)),
                    StepStroke(path: P.moved(P.line(12, 8, 12, 3.6), nod)),
                    StepStroke(path: P.moved(P.line(9, 14 - wink, 9, 14 + wink), nod)),
                    StepStroke(path: P.moved(P.line(15, 14 - wink, 15, 14 + wink), nod))]
        case .memory:
            // A ribbon slipped in to keep the place.
            let drop = stepKey(f, [(0, 0, inward), (10, -3, out), (26, 0.8, both), (40, 0, nil)])
            return [StepStroke(path: P.moved(P.rounded([pt(6, 3.4), pt(18, 3.4), pt(18, 20.6), pt(12, 16), pt(6, 20.6)], [2.6, 2.6, 0.9, 0.8, 0.9], closed: true), P.move(0, drop)))]
        case .download, .upload:
            let down = self == .download
            let d = 2.2 * there(13, out, inward) * (down ? 1 : -1)
            let tip = (down ? 14.6 : 3.4) + d, tail = (down ? 3.4 : 14.6) + (down ? 0 : d), wing = down ? -4.2 : 4.2
            return [StepStroke(path: P.rounded([pt(3.6, 15.6), pt(3.6, 20.4), pt(20.4, 20.4), pt(20.4, 15.6)], [0, 2.4, 2.4, 0], closed: false)),
                    StepStroke(path: P.line(12, tail, 12, tip)),
                    StepStroke(path: P.rounded([pt(7.8, tip + wing), pt(12, tip), pt(16.2, tip + wing)], [0, 0.5, 0], closed: false))]
        case .code:
            let apart = 1.6 * there(14)
            return [StepStroke(path: P.moved(P.rounded([pt(7.6, 7), pt(2.8, 12), pt(7.6, 17)], [0, 0.8, 0], closed: false), P.move(-apart, 0))),
                    StepStroke(path: P.line(13.8, 5, 10.2, 19)),
                    StepStroke(path: P.moved(P.rounded([pt(16.4, 7), pt(21.2, 12), pt(16.4, 17)], [0, 0.8, 0], closed: false), P.move(apart, 0)))]
        case .fill:
            // A field, and the words going into it.
            let g = written(0, 26)
            return [StepStroke(path: P.box(2.6, 6.6, 18.8, 10.8, 3)),
                    StepStroke(path: P.line(6.8, 12, 6.8 + 7 * g, 12), opacity: shown(g))]
        case .plan:
            return [StepStroke(path: P.line(12.6, 7.4, 20.6, 7.4)), StepStroke(path: P.line(12.6, 16.8, 20.6, 16.8))] + [7.4, 16.8].enumerated().map { i, y in
                let g = written(Double(i) * 8)
                return StepStroke(path: P.partial([pt(3.2, y), pt(5.2, y + 2), pt(8.8, y - 2.4)], g), opacity: shown(g))
            }
        case .dialog:
            let carry = P.turn(-5 * there(13), 7, 21)
            return [StepStroke(path: P.moved(P.rounded([pt(2.8, 3.8), pt(21.2, 3.8), pt(21.2, 16.8), pt(12.2, 16.8), pt(7.4, 21), pt(7.4, 16.8), pt(2.8, 16.8)], [3.4, 3.4, 3.4, 0.6, 0.6, 0.4, 3.4], closed: true), carry))]
        case .close:
            let a = written(0, 14), b = written(6, 14)
            return [StepStroke(path: P.box(2.8, 4, 18.4, 16, 3.4)),
                    StepStroke(path: P.partial([pt(9.4, 9.4), pt(14.6, 14.6)], a), opacity: shown(a)),
                    StepStroke(path: P.partial([pt(14.6, 9.4), pt(9.4, 14.6)], b), opacity: shown(b))]
        case .think:
            // The agent's face (AgentFace), blinking.
            let h = stepKey(f, [(0, 4.5, both), (7, 0.8, both), (16, 4.5, nil)])
            func eye(_ x: Double) -> CGPath { P.box(x, 11 - h / 2, 2, h, min(1, h / 2)) }
            return [StepStroke(path: P.ellipse(12, 12, 9, 9)), StepStroke(path: eye(8.5), fill: true), StepStroke(path: eye(13.5), fill: true)]
        case .done:
            let g = stepKey(f, [(0, 0, out), (frames, 1, nil)])
            return [StepStroke(path: P.partial([pt(4.2, 12.6), pt(9.6, 18), pt(19.8, 6.2)], g), opacity: shown(g))]
        case .fail:
            let shake = P.move(stepKey(f, [(0, 0, both), (5, -1.9, both), (10, 1.5, both), (15, -0.9, both), (20, 0.4, both), (frames, 0, nil)]), 0)
            let a = stepKey(f, [(3, 0, out), (16, 1, nil)]), b = stepKey(f, [(9, 0, out), (22, 1, nil)])
            return [StepStroke(path: P.moved(P.ellipse(12, 12, 9, 9), shake)),
                    StepStroke(path: P.moved(P.partial([pt(8.9, 8.9), pt(15.1, 15.1)], a), shake), opacity: shown(a)),
                    StepStroke(path: P.moved(P.partial([pt(15.1, 8.9), pt(8.9, 15.1)], b), shake), opacity: shown(b))]
        }
    }

    /// Every frame of its gesture, drawn once: per stroke, its paths and
    /// opacities frame by frame, and whether it moves at all.
    struct Sampled {
        let rest: [StepStroke]
        let paths: [[CGPath]]
        let opacities: [[Double]]
        let moves: [Bool]
        let fades: [Bool]
    }

    @MainActor private static var sampled: [StepArt: Sampled] = [:]

    @MainActor var frames60: Sampled {
        if let hit = StepArt.sampled[self] { return hit }
        let count = Int(frames.rounded(.up))
        let all = (0...count).map { draw(Double($0)) }
        let rest = draw(self.rest)
        let strokes = rest.count
        let paths = (0..<strokes).map { i in all.map { i < $0.count ? $0[i].path : rest[i].path } }
        let opacities = (0..<strokes).map { i in all.map { i < $0.count ? $0[i].opacity : rest[i].opacity } }
        let made = Sampled(rest: rest, paths: paths, opacities: opacities,
                           moves: paths.map { list in list.contains { $0 != list[0] } },
                           fades: opacities.map { list in list.contains { $0 != list[0] } })
        StepArt.sampled[self] = made
        return made
    }
}

// MARK: - on screen

/// When the beat began for a step: its gesture and the light over its verb
/// both count from here, 0.6 s in and every 4 s after.
enum StepBeat {
    static let period: CFTimeInterval = 4
    static let offset: CFTimeInterval = 0.6

    /// A layer's time as if it had started at `anchor`.
    static func begin(_ layer: CALayer, anchor: Date?) -> CFTimeInterval {
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        guard let anchor else { return now }
        return now - max(0, Date().timeIntervalSince(anchor))
    }
}

/// A step's mark: still, or making its gesture while its step runs.
struct StepMark: NSViewRepresentable {
    let art: StepArt
    var size: CGFloat = 14
    var tint: Color = Palette.muted
    /// Its step is running: the gesture on every beat.
    var live = false
    /// When the step began, which the beat counts from.
    var anchor: Date? = nil
    /// A mark that plays once (a tick, a failure, a request to you) and
    /// has just landed: it plays now. Otherwise it rests.
    var fresh = false

    @Environment(\.accessibilityReduceMotion) private var still

    func makeNSView(context: Context) -> StepMarkView { StepMarkView() }

    func updateNSView(_ view: StepMarkView, context: Context) {
        view.update(art: art, side: size, ink: tint.resolve(in: context.environment).cgColor,
                    live: live && !still, anchor: anchor, fresh: fresh && !still)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: StepMarkView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class StepMarkView: NSView {
    private let canvas = CALayer()
    private var shapes: [CAShapeLayer] = []
    private var art: StepArt?
    private var live = false
    private var played = false
    private var anchor: Date?
    private var side: CGFloat = 14

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        // Drawn top down, as the grid is.
        canvas.isGeometryFlipped = true
        layer?.addSublayer(canvas)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        place()
    }

    /// The 24-point grid scaled to the mark's box, a little over it, as a
    /// Symbol draws its art (Glyphs.scale), and centered.
    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.frame = bounds
        canvas.sublayerTransform = StepMarkView.grid(side, in: bounds.size)
        CATransaction.commit()
    }

    /// The grid's transform for a box of `size`. Core Animation hangs a
    /// sublayer transform from the layer's anchor, its middle, not its
    /// corner: the grid's middle is moved onto it. Taken from the corner,
    /// every mark sat 2.5 points right of and under its box's middle, off
    /// the words beside it.
    static func grid(_ side: CGFloat, in size: CGSize) -> CATransform3D {
        let scale = side * 1.1 / 24
        return CATransform3DConcat(
            CATransform3DMakeScale(scale, scale, 1),
            CATransform3DMakeTranslation(scale * (size.width / 2 - 12), scale * (size.height / 2 - 12), 0))
    }

    @MainActor func update(art: StepArt, side: CGFloat, ink: CGColor, live: Bool, anchor: Date?, fresh: Bool) {
        let sampled = art.frames60
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let changed = art != self.art
        if changed {
            shapes.forEach { $0.removeFromSuperlayer() }
            shapes = sampled.rest.map { _ in
                let shape = CAShapeLayer()
                shape.lineWidth = 2
                shape.lineJoin = .round
                canvas.addSublayer(shape)
                return shape
            }
            self.art = art
            played = false
        }
        for (shape, stroke) in zip(shapes, sampled.rest) {
            shape.path = stroke.path
            shape.opacity = Float(stroke.opacity)
            shape.lineCap = .round
            shape.fillColor = stroke.fill ? ink : nil
            shape.strokeColor = stroke.fill ? nil : ink
        }
        if self.side != side { self.side = side; place() }
        CATransaction.commit()

        if art.once {
            // Played once as it lands, never again as the row is drawn anew.
            if fresh, !played { played = true; play(sampled, repeating: false) }
            return
        }
        guard changed || live != self.live || anchor != self.anchor else { return }
        self.live = live
        self.anchor = anchor
        shapes.forEach { $0.removeAnimation(forKey: "gesture") }
        if live { play(sampled, repeating: true) }
    }

    private func play(_ sampled: StepArt.Sampled, repeating: Bool) {
        let length = CFTimeInterval((sampled.paths.first?.count ?? 1) - 1) / 60
        let begin = StepBeat.begin(canvas, anchor: repeating ? anchor : nil)
        for (i, shape) in shapes.enumerated() {
            var parts: [CAAnimation] = []
            if sampled.moves[i] {
                let move = CAKeyframeAnimation(keyPath: "path")
                move.values = sampled.paths[i]
                move.calculationMode = .linear
                parts.append(move)
            }
            if sampled.fades[i] {
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = sampled.opacities[i].map { NSNumber(value: $0) }
                fade.calculationMode = .linear
                parts.append(fade)
            }
            guard !parts.isEmpty else { continue }
            for part in parts {
                part.duration = length
                part.beginTime = repeating ? StepBeat.offset : 0
            }
            let group = CAAnimationGroup()
            group.animations = parts
            group.duration = repeating ? max(StepBeat.period, StepBeat.offset + length) : length
            group.repeatCount = repeating ? .infinity : 1
            group.beginTime = begin
            group.fillMode = .both
            group.isRemovedOnCompletion = true
            shape.add(group, forKey: "gesture")
        }
    }
}
