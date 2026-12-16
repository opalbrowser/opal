import Foundation

/// The earlier app's Ray/Flow pacing, in shader seconds. Audio remains at its
/// original speed. The approved 300 ms handoff straddles its 5.56 s cue.
enum LaunchArrivalTiming {
    static let windowCue = 5.56
    static let revealStart = 5.36
    static let revealDuration = 0.30
    static let revealEnd = revealStart + revealDuration
    static let handoff = 2.05
    static let end = 2.88
    static let clockScale = 4.25 / windowCue

    struct Key {
        let real: Double
        let shader: Double
        let speed: Double
    }

    static let pacing: [Key] = [
        .init(real: 0, shader: 0, speed: 0),
        .init(real: 1, shader: 0.06, speed: 0.15),
        .init(real: 2.40, shader: 0.52, speed: 0.30),
        .init(real: 3.20, shader: 1, speed: 0.55),
        .init(real: 4, shader: 1.75, speed: 0.80),
        .init(real: 4.25, shader: 2.05, speed: 1.30),
        .init(real: 5.60, shader: 3.15, speed: 0.55),
    ]

    static func smooth(_ a: Double, _ b: Double, _ time: Double) -> Double {
        let t = min(1, max(0, (time - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    static func shaderTime(audioTime: Double) -> Double {
        let real = audioTime * clockScale
        guard real.isFinite, real > 0 else { return 0 }
        guard real < pacing.last!.real else { return end }
        let index = pacing.lastIndex { $0.real <= real }!
        let a = pacing[index], b = pacing[index + 1]
        let h = b.real - a.real, t = (real - a.real) / h
        let t2 = t * t, t3 = t2 * t
        let value = (2 * t3 - 3 * t2 + 1) * a.shader + (t3 - 2 * t2 + t) * h * a.speed
            + (-2 * t3 + 3 * t2) * b.shader + (t3 - t2) * h * b.speed
        return min(end, max(a.shader, min(b.shader, value)))
    }

    static func dimming(audioTime: Double) -> Double {
        let real = audioTime * clockScale
        return 0.72 * smooth(0, 1.1, real) * (1 - smooth(3.30, 4.05, real))
    }

    /// One clock drives both surfaces: no blank proxy and no light tail
    /// over the fully revealed native window.
    static func windowOpacity(audioTime: Double) -> Double {
        smooth(revealStart, revealEnd, audioTime)
    }

    /// Landing on the welcome's stone, the window comes in under the dimmer
    /// while it is still at its darkest, so the dimmer lifts off the welcome
    /// rather than off the desktop (the website's plate, which lifts from
    /// 4.3 s); its stone is held back under the carrier's until the hand-off,
    /// and the light still leaves on the cue above.
    static let landingRevealStart = 3.4
    static let landingRevealEnd = 4.3

    static func landingWindowOpacity(audioTime: Double) -> Double {
        smooth(landingRevealStart, landingRevealEnd, audioTime)
    }
}

/// A device disappearing or a backwards audio reading cannot strand a hidden
/// window. A healthy audio clock wins; a stalled one falls back to wall time.
struct LaunchArrivalProgress {
    private(set) var audioTime = 0.0
    /// Landing on the welcome's stone rather than on the window.
    var landing = false
    var shaderTime: Double { LaunchArrivalTiming.shaderTime(audioTime: audioTime) }
    var windowOpacity: Double {
        landing ? LaunchArrivalTiming.landingWindowOpacity(audioTime: audioTime)
            : LaunchArrivalTiming.windowOpacity(audioTime: audioTime)
    }
    var lightOpacity: Double { 1 - LaunchArrivalTiming.windowOpacity(audioTime: audioTime) }
    var revealsWindow: Bool { windowOpacity > 0 }
    var finished: Bool { audioTime >= LaunchArrivalTiming.revealEnd }

    mutating func advance(wallTime: Double, audioTime reading: Double?) {
        guard wallTime.isFinite, wallTime >= 0 else { return }
        let valid = reading.flatMap { value -> Double? in
            guard value.isFinite, value >= 0, abs(value - wallTime) <= 0.25 else { return nil }
            return value
        }
        audioTime = max(audioTime, valid ?? wallTime)
    }
}

struct LaunchArrivalEligibility {
    var primary = true
    var offered = false
    var headless = false
    var hidden = false
    var reduceMotion = false
    var testing = false
    /// Played once already, or this Mac has been welcomed: the opening
    /// belongs to the first launch only, and to Show Again (`replay`).
    var seen = false
    /// nil is the normal launch; 1 opts an isolated visual probe in, 0 opts out.
    /// "first" lets a test world launch as a person's Mac would, once
    /// (evals/launch-arrival/first_launch.py).
    var overrideValue: String?

    var plays: Bool {
        primary && !offered && !headless && !hidden && !reduceMotion
            && overrideValue != "0" && (!testing || overrideValue == "1" || overrideValue == "first")
            && (!seen || overrideValue == "1")
    }
}

/// Landing on the welcome's stone, on the same audio clock as the window's
/// reveal: option 1 of the splash lab (website, `/splash#option-1`), the
/// owner's pick on the brand canvas, 2026-12-09. The light's frame is the
/// stone's outline, closing from far outside the window onto the stone;
/// its soft edge sharpens as it lands; the stone's own color blooms from
/// its middle to meet that edge; a lavender glow peaks as it closes. The
/// welcome's stone then takes over on the same pixels at the window cue.
enum LaunchStoneTiming {
    /// How many times the stone the frame stands at first.
    static let open = 22.0
    /// The edge's blur at first, in hundredths of the stone's width.
    static let softest = 3.2

    /// The frame closing, 0 to 1: 2.4 s for 2.6 s.
    static func frame(_ time: Double) -> Double { ease(time, 2.4, 2.6, 0.55, 0, 0.25, 1) }
    /// The frame's size against the stone's: 22 at first, the stone at the end.
    static func scale(_ time: Double) -> Double { pow(open, 1 - frame(time)) }
    /// The edge's blur, in hundredths of the stone's width: gone by 5.1 s.
    static func soft(_ time: Double) -> Double { softest * (1 - ease(time, 3.5, 1.6, 0.4, 0, 0.2, 1)) }
    /// The stone's color from its middle out, 0 to 1: 3.9 s for 1.3 s.
    static func bloom(_ time: Double) -> Double { LaunchArrivalTiming.smooth(3.9, 5.2, time) }
    /// The glow round the stone as the frame closes, gone at the window cue.
    static func glow(_ time: Double) -> Double {
        let light = ease(time, 0.25, 2.4, 0.3, 0, 0.2, 1)
        let closing = max(0, (frame(time) - 0.45) / 0.55)
        return 0.85 * light * closing * (1 - LaunchArrivalTiming.windowOpacity(audioTime: time))
    }

    /// A CSS cubic-bezier easing over `start ..< start + duration`.
    static func ease(_ time: Double, _ start: Double, _ duration: Double,
                     _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        let x = min(1, max(0, (time - start) / duration))
        guard x > 0, x < 1 else { return x }
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        // Solve x(t) = x by bisection: monotonic in t for x1, x2 in 0...1.
        var low = 0.0, high = 1.0, t = x
        for _ in 0 ..< 40 {
            t = (low + high) / 2
            if bezier(t, x1, x2) < x { low = t } else { high = t }
        }
        return bezier(t, y1, y2)
    }
}
