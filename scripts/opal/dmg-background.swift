// The disk image window's background, rendered from dmg-background.html
// with the Mac's own WebKit, so it is what the design canvas drew:
// background.png (640 x 400) and background@2x.png (1280 x 800, 144 dpi)
// in OUT, for tiffutil to make one picture Finder picks the size from.
//
//   swift scripts/opal/dmg-background.swift HTML OUT
import AppKit
import WebKit

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: dmg-background.swift HTML OUT\n".utf8))
    exit(2)
}
let page = URL(fileURLWithPath: arguments[1])
let out = URL(fileURLWithPath: arguments[2], isDirectory: true)
let size = NSSize(width: 640, height: 400)

guard let html = try? String(contentsOf: page, encoding: .utf8) else {
    FileHandle.standardError.write(Data("dmg-background: can't read \(page.path)\n".utf8))
    exit(1)
}
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

/// The snapshot drawn again at exactly `scale` times 640 x 400 pixels,
/// written as a PNG whose size in points stays 640 x 400.
func write(_ image: NSImage, scale: Int, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: url)
}

final class Render: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A moment for the blur and the fonts to settle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(origin: .zero, size: size)
            config.afterScreenUpdates = true
            // Wider than needed, then drawn down: the pixels don't depend on
            // the screen this runs beside.
            config.snapshotWidth = NSNumber(value: Double(size.width) * 2)
            webView.takeSnapshot(with: config) { image, error in
                guard let image else {
                    FileHandle.standardError.write(Data("dmg-background: \(error.map { "\($0)" } ?? "no snapshot")\n".utf8))
                    exit(1)
                }
                do {
                    try write(image, scale: 1, to: out.appendingPathComponent("background.png"))
                    try write(image, scale: 2, to: out.appendingPathComponent("background@2x.png"))
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("dmg-background: \(error)\n".utf8))
                    exit(1)
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
let web = WKWebView(frame: NSRect(origin: .zero, size: size))
window.contentView = web
let render = Render()
web.navigationDelegate = render
web.loadHTMLString(html, baseURL: page.deletingLastPathComponent())
DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
    FileHandle.standardError.write(Data("dmg-background: the page didn't load in 30 seconds\n".utf8))
    exit(1)
}
app.run()
