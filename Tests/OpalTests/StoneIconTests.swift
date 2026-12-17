import AppKit
import OpalStore
import Testing
@testable import Opal

@Suite(.serialized)
struct StoneIconTests {
    /// The color in the middle of the stone, or at a point of the plate.
    private func color(_ image: NSImage?, _ x: CGFloat, _ y: CGFloat) throws -> NSColor {
        let cg = try #require(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cg)
        return try #require(rep.colorAt(x: Int(x * CGFloat(cg.width)), y: Int(y * CGFloat(cg.height))))
    }

    @Test func everyPickReadsBackAsItself() {
        #expect(StoneDraw.Pick.all.count == 45)
        for pick in StoneDraw.Pick.all { #expect(StoneDraw.Pick(id: pick.id) == pick) }
        for bad in ["", "opal", "opal-", "opal-auto-x", "ruby-night", "opal-Night", "original"] { #expect(StoneDraw.Pick(id: bad) == nil) }
    }

    @MainActor @Test func everyStoneIsDrawnOnItsPlate() throws {
        let stones = try #require(StoneIcons.stones)
        for pick in StoneDraw.Pick.all {
            let image = StoneDraw.image(pick, dark: true, stones: stones)
            let plate = try color(image, 0.14, 0.5), hex = pick.plate.shown(dark: true).hex
            #expect(abs(plate.redComponent - CGFloat(hex >> 16) / 255) < 0.03, "\(pick.id)")
            #expect(abs(plate.blueComponent - CGFloat(hex & 0xFF) / 255) < 0.03, "\(pick.id)")
            #expect(try color(image, 0.01, 0.01).alphaComponent == 0)
            #expect(try color(image, 0.5, 0.5).alphaComponent == 1)
        }
    }

    @MainActor @Test func monoIsDarkOnLightPlatesAndWhiteOnTheRest() throws {
        let stones = try #require(StoneIcons.stones)
        for plate in StoneDraw.Plate.allCases {
            for dark in [true, false] {
                let middle = try color(StoneDraw.image(.init(stone: .mono, plate: plate), dark: dark, stones: stones), 0.5, 0.5)
                let light = plate.shown(dark: dark) == .snow || plate == .sand
                #expect(light ? middle.redComponent < 0.15 : middle.redComponent > 0.98, "\(plate) dark \(dark)")
            }
        }
    }

    @Test func thePickSyncsAndTheOwnPictureDoesNot() {
        #expect(SyncShapes.syncs(StoneDraw.pickKey))
        #expect(!SyncShapes.syncs(StoneDraw.ownKey))
        #expect(!SyncShapes.syncs(StoneDraw.ownPathKey))
    }

    @MainActor @Test func aPictureOfYourOwnIsWornKeptAndRemoved() throws {
        let before = Store.settings.string(forKey: StoneDraw.pickKey)
        defer {
            StoneIcons.removeOwn()
            Store.settings.set(before, forKey: StoneDraw.pickKey)
        }
        StoneIcons.wear(.init(stone: .fire, plate: .night))
        #expect(StoneIcons.title == "Fire opal")
        // A wide red photo fills the plate; its corners are cut to the icon's.
        let photo = try #require(StoneDraw.canvas(300))
        photo.setFillColor(StoneDraw.color(0xFF0000))
        photo.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        let cg = try #require(photo.makeImage())
        try StoneIcons.take(try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])))
        #expect(StoneIcons.wearsOwn)
        #expect(try color(StoneIcons.dockImage(dark: true), 0.5, 0.5).redComponent > 0.9)
        #expect(try color(StoneIcons.dockImage(dark: true), 0.11, 0.11).alphaComponent < 0.3)
        // Something else isn't taken, and what was worn stays.
        #expect(throws: (any Error).self) { try StoneIcons.take(Data("not a picture".utf8)) }
        #expect(StoneIcons.wearsOwn)
        // A stone takes its place without losing it; removing it goes back to the stone.
        StoneIcons.wear(.init(stone: .moon, plate: .sky))
        #expect(!StoneIcons.wearsOwn && StoneIcons.hasOwn)
        StoneIcons.wearOwn()
        StoneIcons.removeOwn()
        #expect(!StoneIcons.hasOwn && StoneIcons.title == "Moonstone")
    }

    /// Already cut out: kept whole, not put on a white plate.
    @Test func aCutOutPictureKeepsItsShape() throws {
        let context = try #require(StoneDraw.canvas(200))
        context.setFillColor(StoneDraw.color(0x00FF00))
        context.fillEllipse(in: CGRect(x: 60, y: 60, width: 80, height: 80))
        let icon = StoneDraw.own(try #require(context.makeImage()))
        #expect(try color(icon, 0.5, 0.5).greenComponent > 0.9)
        #expect(try color(icon, 0.5, 0.12).greenComponent > 0.9)
        #expect(try color(icon, 0.15, 0.15).alphaComponent < 0.1)
    }

    @MainActor @Test func theDefaultLeavesTheIconToMacOS() {
        let before = Store.settings.string(forKey: StoneDraw.pickKey)
        defer { Store.settings.set(before, forKey: StoneDraw.pickKey) }
        for saved in [nil, "opal-auto", "from-a-newer-opal"] {
            Store.settings.set(saved, forKey: StoneDraw.pickKey)
            #expect(StoneIcons.dockImage(dark: false) == nil)
        }
    }
}
