// The app's icon, drawn rather than exported: Opal's stone, an uncut opal,
// polished (scripts/opal/StoneArt.swift, Opal's own, unchanged, draws it).
// Adapted from Search's Icon/icon.swift (MIT), which wrote Opal's iconset and
// its Icon Composer document; here only the documents and the mark are
// written, into the files build.sh already reads, under the names it reads
// them by:
//
//   Icon/Opal.icon                  the icon: the stone (Assets/art.png) with
//                                  Liquid Glass, on a pale plate, dark in Dark
//   Icon/Opal Dev.icon              the one an ad hoc signed ./build.sh wears
//                                  (every agent's and test build): the same
//                                  stone (Assets/blueprint.png) on a yellow
//                                  plate in both looks, told apart at a glance
//   Icon/Mark.png                  the stone without a plate (the welcome hero,
//                                  the disk image's launcher)
//
// StoneArt.swift goes in front of this file, as Opal's build.sh put it, so
// there is one stone. Run from the repository root:
//
//   cat scripts/opal/StoneArt.swift scripts/opal/make-icon.swift > "$TMPDIR/make-icon.swift"
//   swift "$TMPDIR/make-icon.swift"

import AppKit
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

func writePNG(_ image: CGImage, to url: URL) {
    guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("could not write \(url.path)")
    }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { fatalError("could not write \(url.path)") }
}

// macOS 26's Dock shows icons Light, Dark, Clear or Tinted, and does that
// well only with the plate and the mark apart. The stone is a picture (its
// fire is blurred, which no vector layer can be) with the system's own
// Liquid Glass over it; Dark turns the plate dark; Tinted and Clear are left
// to macOS. Icon Composer's canvas is the plate itself, 1024 points across,
// so the stone is sized by its own outline, not its picture (which has room
// around it): 0.70 of the plate across. Sized like StoneArt.icon's
// 824-point plate it took half, too much plate (the owner, 2026-12-08).
let across: CGFloat = 0.70
let side = Int((1024 * across * 100 / StoneArt.outlinePath.boundingBoxOfPath.width).rounded())
guard let stone = StoneArt.stone(pixels: side) else { fatalError("could not draw the stone") }

let pale = #"{ "solid" : "srgb:0.95686,0.96078,0.98039,1.00000" }"#
let dusk = #"{ "solid" : "srgb:0.11373,0.10588,0.14510,1.00000" }"#
let yellow = #"{ "solid" : "srgb:1.00000,0.84000,0.30000,1.00000" }"#

func document(_ path: String, image: String, light: String, dark: String) throws {
    let doc = root.appendingPathComponent(path)
    let assets = doc.appendingPathComponent("Assets")
    try? FileManager.default.removeItem(at: doc)
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    writePNG(stone, to: assets.appendingPathComponent(image))
    let json = """
    {
      "fill" : \(light),
      "fill-specializations" : [
        { "value" : \(light) },
        { "appearance" : "dark", "value" : \(dark) }
      ],
      "groups" : [
        {
          "layers" : [
            {
              "name" : "stone",
              "image-name" : "\(image)",
              "glass" : true
            }
          ],
          "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
          "specular" : true,
          "translucency" : { "enabled" : false, "value" : 0.5 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """
    try json.write(to: doc.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
    print("wrote \(path) (\(image), \(side)x\(side))")
}

try document("Icon/Opal.icon", image: "art.png", light: pale, dark: dusk)
try document("Icon/Opal Dev.icon", image: "blueprint.png", light: yellow, dark: yellow)

// The mark: the stone alone, 0.92 of a clear 1254-pixel square.
let canvas = 1254
let markSide = Int((CGFloat(canvas) * 0.92).rounded())
guard let mark = StoneArt.stone(pixels: markSide),
      let context = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { fatalError("could not draw the mark") }
let inset = CGFloat(canvas - markSide) / 2
context.draw(mark, in: CGRect(x: inset, y: inset, width: CGFloat(markSide), height: CGFloat(markSide)))
guard let picture = context.makeImage() else { fatalError("could not draw the mark") }
writePNG(picture, to: root.appendingPathComponent("Icon/Mark.png"))
print("wrote Icon/Mark.png (\(canvas)x\(canvas))")
