import AppKit
import Metal
import Testing
@testable import Opal

struct LaunchArrivalTests {
    @Test func cleanPreviewCentersOnTheChosenScreenAndFitsSmallerDisplays() {
        let main = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let centered = LaunchArrivalPreview.frame(screen: main, visible: CGRect(x: 0, y: 50, width: 1728, height: 1040))
        #expect(centered.size == CGSize(width: 1180, height: 780))
        #expect(centered.midX == main.midX)
        #expect(centered.midY == main.midY)
        let external = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        let there = LaunchArrivalPreview.frame(screen: external, visible: external.insetBy(dx: 0, dy: 30))
        #expect(there.midX == external.midX)
        #expect(there.midY == external.midY)
        let small = CGRect(x: 100, y: 80, width: 900, height: 650)
        let fitted = LaunchArrivalPreview.frame(screen: small, visible: small.insetBy(dx: 0, dy: 25))
        #expect(fitted == small.insetBy(dx: 0, dy: 25))
    }

    @Test func originalAudioCueRevealsTheWindow() {
        #expect(LaunchArrivalTiming.shaderTime(audioTime: 5.55) < LaunchArrivalTiming.handoff)
        #expect(abs(LaunchArrivalTiming.shaderTime(audioTime: 5.56) - LaunchArrivalTiming.handoff) < 0.000001)
        #expect(LaunchArrivalTiming.dimming(audioTime: 5.56) == 0)
        #expect(LaunchArrivalTiming.shaderTime(audioTime: 8) == LaunchArrivalTiming.end)
        var previous = 0.0
        for frame in 0 ... 600 {
            let time = LaunchArrivalTiming.shaderTime(audioTime: Double(frame) / 60)
            #expect(time >= previous)
            #expect(time <= LaunchArrivalTiming.end)
            previous = time
        }
    }

    @Test func failedAndBackwardsAudioCannotStrandTheWindow() {
        var progress = LaunchArrivalProgress()
        progress.advance(wallTime: 5.7, audioTime: 5.5)
        #expect(progress.revealsWindow)
        #expect(!progress.finished) // The healthy audio clock owns the handoff.
        progress.advance(wallTime: 5.8, audioTime: 5.65)
        #expect(progress.revealsWindow)
        progress.advance(wallTime: 5.9, audioTime: 5.4)
        #expect(progress.revealsWindow)
        progress.advance(wallTime: 8, audioTime: 0) // A stopped output device.
        #expect(progress.finished)
        progress.advance(wallTime: .nan, audioTime: .infinity)
        #expect(progress.finished)
        var silent = LaunchArrivalProgress()
        silent.advance(wallTime: 5.56, audioTime: nil)
        #expect(silent.revealsWindow)
        silent.advance(wallTime: 8, audioTime: nil)
        #expect(silent.finished)
    }

    @Test func approvedHandoffCrossfadesBothSurfacesOnTheSameAudioClock() {
        var previous = 0.0
        for frame in 0 ... 420 {
            let time = Double(frame) / 60
            var progress = LaunchArrivalProgress()
            progress.advance(wallTime: time, audioTime: time)
            #expect(progress.windowOpacity >= previous)
            #expect(progress.windowOpacity + progress.lightOpacity == 1)
            if time <= 5.36 { #expect(progress.windowOpacity == 0) }
            if time >= 5.66 {
                #expect(progress.windowOpacity == 1)
                #expect(progress.lightOpacity == 0)
                #expect(progress.finished)
            }
            previous = progress.windowOpacity
        }
        #expect(abs(LaunchArrivalTiming.windowOpacity(audioTime: 5.51) - 0.5) < 0.000001)
        #expect(abs(LaunchArrivalTiming.revealEnd - LaunchArrivalTiming.revealStart - 0.30) < 0.000001)
    }

    @Test func onlyAnOrdinaryFirstForegroundWindowPlays() {
        #expect(LaunchArrivalEligibility().plays)
        #expect(!LaunchArrivalEligibility(primary: false).plays)
        #expect(!LaunchArrivalEligibility(offered: true).plays)
        #expect(!LaunchArrivalEligibility(headless: true).plays)
        #expect(!LaunchArrivalEligibility(hidden: true).plays)
        #expect(!LaunchArrivalEligibility(reduceMotion: true).plays)
        #expect(!LaunchArrivalEligibility(testing: true).plays)
        #expect(!LaunchArrivalEligibility(overrideValue: "0").plays)
        #expect(!LaunchArrivalEligibility(seen: true).plays)
        #expect(LaunchArrivalEligibility(seen: true, overrideValue: "1").plays)
        #expect(LaunchArrivalEligibility(testing: true, overrideValue: "first").plays)
        #expect(!LaunchArrivalEligibility(testing: true, seen: true, overrideValue: "first").plays)
        #expect(LaunchArrivalEligibility(testing: true, overrideValue: "1").plays)
        #expect(!LaunchArrivalEligibility(headless: true, testing: true, overrideValue: "1").plays)
        #expect(!LaunchArrivalEligibility(reduceMotion: true, overrideValue: "1").plays)
    }

    @Test @MainActor func accentUsesLinearRadianceAndGraphiteStaysNeutral() {
        let palette = LaunchLightPalette.resolve(accent: NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        #expect(abs(palette.middle.x - 0.203339) < 0.00001)
        #expect(palette.middle.x == palette.middle.y)
        #expect(palette.middle.y == palette.middle.z)
        #expect(palette.low.x < palette.middle.x)
        #expect(palette.middle.x < palette.high.x)
        #expect(palette.high.x < palette.core.x)
        #expect(MemoryLayout<LaunchLightUniforms>.stride == 80)
        #expect(MemoryLayout<LaunchLightPalette>.stride == 96)
        #expect(MemoryLayout<LaunchLightEmitter>.stride == 96)
    }

    /// Compile the real shipped shader, draw it through the production encoder,
    /// and inspect pixels. A renamed/missing entry point or a Metal ABI mismatch
    /// must fail the shared check, rather than silently falling back in the app.
    @Test @MainActor func shaderRendersTheAccentAndLeavesNoFinalOverlay() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/LaunchArrival/Waves.metal")
        let red = try LaunchLightRenderer(device: device,
            palette: .resolve(accent: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),
            surface: SIMD4(0.1, 0.1, 0.1, 0.18), sourceURL: source)
        let blue = try LaunchLightRenderer(device: device,
            palette: .resolve(accent: NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)),
            surface: SIMD4(0.1, 0.1, 0.1, 0.18), sourceURL: source)
        func pixels(_ renderer: LaunchLightRenderer, at time: Float) throws -> [UInt8] {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: 160, height: 120, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .shared
            let target = try #require(device.makeTexture(descriptor: descriptor))
            let command = try #require(renderer.commandQueue.makeCommandBuffer())
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            renderer.state.elapsed = time
            renderer.state.variant = 703
            renderer.state.targetSize = CGSize(width: 160, height: 120)
            try renderer.encode(pass: pass, command: command, width: 160, height: 120, scale: 1)
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed)
            var bytes = [UInt8](repeating: 0, count: 160 * 120 * 4)
            bytes.withUnsafeMutableBytes {
                target.getBytes($0.baseAddress!, bytesPerRow: 160 * 4,
                                from: MTLRegionMake2D(0, 0, 160, 120), mipmapLevel: 0)
            }
            return bytes
        }
        #expect(try pixels(red, at: 0).allSatisfy { $0 == 0 })
        let redPixels = try pixels(red, at: 1.5), bluePixels = try pixels(blue, at: 1.5)
        func sum(_ pixels: [UInt8], _ channel: Int) -> Int {
            stride(from: channel, to: pixels.count, by: 4).reduce(0) { $0 + Int(pixels[$1]) }
        }
        #expect(sum(redPixels, 3) > 0)
        #expect(sum(redPixels, 2) > sum(redPixels, 0))
        #expect(sum(bluePixels, 0) > sum(bluePixels, 2))
        for time: Float in [2.05, 2.4, 2.88] {
            let frame = try pixels(red, at: time)
            for pixel in stride(from: 0, to: frame.count, by: 4) {
                #expect(frame[pixel] <= frame[pixel + 3])
                #expect(frame[pixel + 1] <= frame[pixel + 3])
                #expect(frame[pixel + 2] <= frame[pixel + 3])
            }
        }
        #expect(try pixels(red, at: 2.88).allSatisfy { $0 == 0 })
        // The carrier contains light only, never a solid window-coloured
        // plate. Its alpha is its brightest emitted channel, within dither.
        for time: Float in [1.8, 2.05, 2.4] {
            let frame = try pixels(red, at: time)
            for pixel in stride(from: 0, to: frame.count, by: 4) {
                let peak = max(frame[pixel], frame[pixel + 1], frame[pixel + 2])
                #expect(Int(frame[pixel + 3]) - Int(peak) <= 1)
            }
        }
        // The production handoff override wins even while radiance is at
        // its peak: the fully revealed native window has zero light over it.
        red.state.rayOpacityOverride = 0
        #expect(try pixels(red, at: 1.5).allSatisfy { $0 == 0 })
    }

    @Test func stoneFrameClosesOntoTheStoneAndSharpensBeforeTheCue() {
        // Wide open before it starts closing, the stone itself once landed.
        #expect(LaunchStoneTiming.scale(0) == LaunchStoneTiming.open)
        #expect(LaunchStoneTiming.scale(2.4) == LaunchStoneTiming.open)
        #expect(abs(LaunchStoneTiming.scale(5.0) - 1) < 0.0001)
        #expect(LaunchStoneTiming.scale(3.7) < LaunchStoneTiming.open && LaunchStoneTiming.scale(3.7) > 1)
        // Sharp, and the stone's color all there, before the 300 ms reveal.
        #expect(LaunchStoneTiming.soft(5.1) == 0)
        #expect(LaunchStoneTiming.soft(3.5) == LaunchStoneTiming.softest)
        #expect(LaunchStoneTiming.bloom(3.9) == 0 && LaunchStoneTiming.bloom(5.2) == 1)
        #expect(5.2 <= LaunchArrivalTiming.revealStart)
        // The glow is gone once the window has taken over.
        #expect(LaunchStoneTiming.glow(LaunchArrivalTiming.revealEnd) == 0)
        #expect(LaunchStoneTiming.glow(4.6) > 0)
        // The CSS curves the website used, at their ends and in between.
        #expect(LaunchStoneTiming.ease(0.5, 0, 1, 0.42, 0, 0.58, 1) == 0.5 || abs(LaunchStoneTiming.ease(0.5, 0, 1, 0.42, 0, 0.58, 1) - 0.5) < 0.0001)
        #expect(LaunchStoneTiming.ease(-1, 0, 1, 0.55, 0, 0.25, 1) == 0)
        #expect(LaunchStoneTiming.ease(2, 0, 1, 0.55, 0, 0.25, 1) == 1)
    }

    @Test func landingBringsTheWindowInUnderTheDimmerAndTheLightLeavesOnTheCue() {
        var progress = LaunchArrivalProgress()
        progress.landing = true
        progress.advance(wallTime: 3.4, audioTime: 3.4)
        #expect(progress.windowOpacity == 0)
        #expect(!progress.revealsWindow)
        // In while the dimmer is at its darkest, before it lifts.
        progress.advance(wallTime: 3.9, audioTime: 3.9)
        #expect(progress.revealsWindow)
        #expect(progress.lightOpacity == 1)
        #expect(LaunchArrivalTiming.dimming(audioTime: 3.9) > 0.7)
        progress.advance(wallTime: 4.3, audioTime: 4.3)
        #expect(progress.windowOpacity == 1)
        // Then the dimmer lifts off the welcome, gone by 5.3 s.
        #expect(LaunchArrivalTiming.dimming(audioTime: 5.3) < 0.001)
        // The light still leaves on the original cue, over 300 ms.
        progress.advance(wallTime: LaunchArrivalTiming.revealStart, audioTime: LaunchArrivalTiming.revealStart)
        #expect(progress.lightOpacity == 1)
        progress.advance(wallTime: LaunchArrivalTiming.revealEnd, audioTime: LaunchArrivalTiming.revealEnd)
        #expect(progress.lightOpacity == 0)
        #expect(progress.finished)
    }

    /// Landed on the stone, the light is the stone's shape: nothing outside
    /// its outline, light inside it.
    @Test @MainActor func shaderKeepsTheLandedLightInsideTheStone() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/LaunchArrival/Waves.metal")
        let renderer = try LaunchLightRenderer(device: device, palette: .opal,
            surface: SIMD4(0.1, 0.1, 0.1, 0.18), sourceURL: source)
        let side = 300
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try #require(device.makeTexture(descriptor: descriptor))
        let command = try #require(renderer.commandQueue.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        renderer.state.elapsed = 1.5
        renderer.state.variant = 703
        renderer.state.targetSize = CGSize(width: 1180, height: 780)
        // A 168-point mark box in the middle: one point per outline unit,
        // landed and sharp.
        renderer.state.stone = SIMD4(1, 0, 0, 1)
        try renderer.encode(pass: pass, command: command, width: side, height: side, scale: 1)
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        bytes.withUnsafeMutableBytes {
            target.getBytes($0.baseAddress!, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        }
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * side + x) * 4 + 3] }
        // The outline reaches about 63 points from the middle at most: well
        // outside it, at the corners and edges, no light at all.
        for (x, y) in [(5, 5), (294, 5), (5, 294), (294, 294), (150, 2), (2, 150), (297, 150), (150, 297)] {
            #expect(alpha(x, y) == 0)
        }
        // Inside, the light.
        var inside = 0
        for y in 120 ..< 180 { for x in 120 ..< 180 { inside += Int(alpha(x, y)) } }
        #expect(inside > 0)
    }

    @Test @MainActor func opalLightIsTheStonesFiresNotTheAccent() {
        let palette = LaunchLightPalette.opal
        // Sapphire in the thin light: more blue than red.
        #expect(palette.low.z > palette.low.x)
        // Brighter towards the core, which is nearly white.
        #expect(palette.low.x + palette.low.y + palette.low.z < palette.middle.x + palette.middle.y + palette.middle.z)
        #expect(min(palette.core.x, palette.core.y, palette.core.z) > 0.85)
    }

    /// A welcome hero laid out at the light's window size, its own intro
    /// started. At layer level: no window, no light, no sound.
    @MainActor private func laidOutHero() -> HeroView {
        _ = NSApplication.shared
        let hero = HeroView(risen: false, animated: true)
        hero.frame = CGRect(x: 0, y: 0, width: 1180, height: 780)
        hero.layout()
        return hero
    }

    /// Handed over by the light, the welcome's stone is held by its real
    /// opacity, not by a delayed animation: an animation shorter than a
    /// frame left the hidden frame on screen.
    @MainActor @Test func theLightHoldsTheStoneByItsRealOpacity() {
        let hero = laidOutHero()
        hero.replay(handedOverAfter: 1.5)
        #expect(hero.group.opacity == 0)
        #expect(hero.holdsStone)
        #expect(hero.group.animationKeys()?.contains("arrive.handover") != true)
        hero.settle()
    }

    /// At the cue the stone is shown by its real opacity.
    @MainActor @Test func theHandOverShowsTheStone() async throws {
        let hero = laidOutHero()
        hero.replay(handedOverAfter: 0.05)
        #expect(hero.group.opacity == 0)
        for _ in 0 ..< 100 where hero.holdsStone { try await Task.sleep(for: .milliseconds(10)) }
        #expect(hero.group.opacity == 1)
        #expect(!hero.holdsStone)
    }

    /// A light cancelled before it has handed the stone over (Escape, a
    /// click in another app): the welcome's own stone, held back for the
    /// hand-over, stands at once, and nothing of the intro is still to come.
    @MainActor @Test func aCancelledLightLeavesTheStoneStanding() {
        let hero = laidOutHero()
        hero.replay(handedOverAfter: 1.5)
        #expect(!hero.arriving.isEmpty)
        hero.settle()
        #expect(hero.group.opacity == 1)
        #expect(!hero.holdsStone)
        #expect(hero.arriving.isEmpty)
    }

    /// The light's visuals finished while the stone is still held: the
    /// finish path shows it, so no stone stays unseen after the light.
    @MainActor @Test func theLightsFinishShowsAStoneStillHeld() {
        let hero = laidOutHero()
        hero.replay(handedOverAfter: 1.5)
        #expect(hero.group.opacity == 0)
        hero.lightGone()
        #expect(hero.group.opacity == 1)
        #expect(!hero.holdsStone)
    }

    /// A replay without the light after a held one shows the stone, and the
    /// old hand-over, cancelled, never fires into a later hold.
    @MainActor @Test func aReplayWithoutTheLightShowsTheStoneAndDropsTheOldHandOver() async throws {
        let hero = laidOutHero()
        hero.replay(handedOverAfter: 0.05)
        hero.replay()
        #expect(hero.group.opacity == 1)
        #expect(!hero.holdsStone)
        hero.replay(handedOverAfter: 10)
        try await Task.sleep(for: .milliseconds(300))
        #expect(hero.group.opacity == 0)
        #expect(hero.holdsStone)
        hero.settle()
        #expect(hero.group.opacity == 1)
    }
}
