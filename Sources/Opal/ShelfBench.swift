import AppKit

// The bench's Files world (`box` seed-shelf): a file given to a site, made
// real in a test world, for probes and evals.

extension Bench {
    @MainActor static func seedShelf(_ browser: Browser) -> [String: Any] {
        let folder = Store.file("seeded-shelf")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scan = folder.appendingPathComponent("passport-scan.jpg")
        if let image = NSImage(size: NSSize(width: 600, height: 400), flipped: false, drawingHandler: { rect in
            NSColor(calibratedRed: 0.6, green: 0.75, blue: 0.9, alpha: 1).setFill()
            rect.fill()
            return true
        }).tiffRepresentation, let bitmap = NSBitmapImageRep(data: image), let jpeg = bitmap.representation(using: .jpeg, properties: [:]) {
            try? jpeg.write(to: scan)
        }
        let shelf = FileShelf.shared
        if shelf.given(to: "united.com").isEmpty { shelf.gave([scan], to: "united.com") }
        return ["ok": true, "files": shelf.uploads.count]
    }
}
