import AppKit
import SwiftUI
import Testing
@testable import Opal

/// The production picker in an owned native window: headings must leave
/// the fixed viewport intact, and its last group must remain reachable.
@MainActor
@Suite(.serialized)
struct SpaceIconPickerPresentationTests {
    private func descendants<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { descendants($0, of: type) }
    }

    private func settle(_ host: NSView) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }

    private func save(_ host: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["OPAL_ICON_PROOF_DIR"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @Test(arguments: [false, true], [false, true])
    func groupedIconsKeepTheViewportAndLastGroupPickable(dark: Bool, folder: Bool) async throws {
        _ = NSApplication.shared
        let screen = try #require(TestScreen.screen)
        var picked: String?
        let nest = folder ? Nest(name: "Work") : nil
        let picker = IconPicker(mark: folder ? "space:star.fill" : "star.fill", folder: nest,
                                space: folder ? nil : [], pick: { picked = $0 }, close: {})
        let host = NSHostingView(rootView: picker
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false, screen: screen)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 32, y: screen.visibleFrame.minY + 32))
        window.orderFront(nil)
        defer { window.close() }
        try await settle(host)

        #expect(abs(host.bounds.width - 280) < 1)
        let scroll = try #require(descendants(host, of: NSScrollView.self).first { $0.documentView != nil })
        #expect(abs(scroll.contentView.bounds.height - 209) < 1)
        let name = "\(folder ? "folder" : "space")-\(dark ? "dark" : "light")"
        try save(host, name: name + "-first")

        let document = try #require(scroll.documentView)
        let bottom = max(0, document.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? bottom : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle(host)
        #expect(document.bounds.height > scroll.contentView.bounds.height)
        try save(host, name: name + "-last")

        // Dog is column eight in the last row: the grid has 12 pt side
        // insets, 32 pt cells and 6 pt below its final row. Convert from
        // document coordinates so both flipped and ordinary hosts work.
        let dog = NSPoint(x: document.bounds.minX + 12 + 7 * 32 + 16,
                          y: document.isFlipped ? document.bounds.maxY - 6 - 16 : document.bounds.minY + 6 + 16)
        let inClip = document.convert(dog, to: scroll.contentView)
        try #require(scroll.contentView.bounds.contains(inClip), "The final icon is visible before clicking")
        let inWindow = document.convert(dog, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: inWindow,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
        }
        try await settle(host)
        #expect(picked == (folder ? "space:dog.fill" : "dog.fill"))
    }
}
