import AppKit
import Testing
@testable import Opal

/// The actual stack timer and its actual child ActionMenu, with owned
/// offscreen windows and inert commands. No global input or Finder action.
@MainActor @Suite(.serialized)
struct HoardActionMenuTests {
    private final class Count { var value = 0 }
    private final class Command: NSObject {
        var run: () -> Void = {}
        @objc func take(_ sender: Any?) { run() }
    }

    /// Until `done` holds, or `seconds` pass: what the stack and its menu do
    /// on the main thread's next turns, waited for instead of guessed at.
    private func until(_ seconds: Double = 10, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
        return done()
    }

    private func world(_ check: (HoardStack, NSWindow, Command, NSMenu, Count) async throws -> Void) async throws {
        _ = NSApplication.shared
        // The button is the Mac's own: someone at it may be clicking.
        for _ in 0..<200 where NSEvent.pressedMouseButtons != 0 { try await Task.sleep(for: .milliseconds(50)) }
        try #require(NSEvent.pressedMouseButtons == 0, "fixture requires no global mouse button held")
        ActionMenu.close()
        let id = UUID(), browser = Browser(windowID: UUID())
        let hoard = browser.hoard
        hoard.pretend(name: "menu-owner.txt", from: "fixture.invalid", got: 1, total: 2)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 800, height: 650),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let closed = Count(), opened = Count()
        let stack = HoardStack(hoard: hoard, loot: browser.loot, browser: browser,
                               fits: { 4 }, heightChanged: { _ in })
        stack.present(over: window, from: NSRect(x: -30_000, y: -30_000, width: 28, height: 28),
                      left: -30_000, width: 220, held: true, ready: { opened.value += 1 }) { closed.value += 1 }
        let target = Command(), menu = NSMenu()
        menu.autoenablesItems = false
        let item = menu.addItem(withTitle: "Show in Finder", action: #selector(Command.take(_:)), keyEquivalent: "")
        item.target = target
        defer {
            ActionMenu.close()
            stack.dismiss()
            stack.close()
            hoard.forgetPretended()
            window.close()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            if let windowID = browser.windowID {
                try? FileManager.default.removeItem(at: Store.file("session-window-\(windowID.uuidString).json"))
                Store.settings.removeObject(forKey: "window.\(windowID.uuidString).space")
            }
        }
        // The stack says when its rows are up (HoardStack.rowsMounted). A
        // fixed 40 ms was too short beside other suites on the main thread.
        try #require(await until { opened.value > 0 }, "fixture stack must have completed its opening turn")
        try #require(stack.isVisible && stack.phase.out, "fixture stack must have completed its opening turn")
        try #require(!NSScreen.screens.contains { $0.frame.intersects(stack.frame) }, "fixture must remain offscreen")
        print("HOARD_MENU_FIXTURE \(id) stack=\(stack.windowNumber) offscreen=true")
        try await check(stack, window, target, menu, closed)
    }

    @Test func ownMenuKeepsStackAcrossLeavingAndCommandDispatch() async throws {
        try await world { stack, _, target, menu, closed in
            ActionMenu.show(menu, in: stack, at: NSPoint(x: -30_000, y: -30_000), up: false)
            try #require(ActionMenu.isOpen(in: stack))
            stack.release()
            try await Task.sleep(for: .milliseconds(140))
            #expect(closed.value == 0, "the stack must not dismiss while its own menu is being used")
            #expect(stack.isVisible && stack.phase.out)
            var performed = false, ownerPresent = false
            target.run = {
                performed = true
                ownerPresent = closed.value == 0 && stack.phase.out
            }
            ActionMenu.bench(type: nil, take: "Show in Finder", key: nil)
            #expect(performed && ownerPresent, "the command keeps its original owner through menu dispatch")
            #expect(await until { closed.value == 1 }, "after the menu closes, ordinary pointer departure still dismisses")
        }
    }

    @Test func unrelatedMenuDoesNotHoldThisStack() async throws {
        try await world { stack, window, _, menu, closed in
            ActionMenu.show(menu, in: window, at: NSPoint(x: -30_000, y: -30_000), up: false)
            try #require(ActionMenu.isOpen(in: window) && !ActionMenu.isOpen(in: stack))
            stack.release()
            #expect(await until { closed.value == 1 })
            #expect(!stack.phase.out)
        }
    }

    @Test func aLocalMenuPressDoesNotDismissItsOwner() async throws {
        try await world { stack, _, _, menu, closed in
            ActionMenu.show(menu, in: stack, at: NSPoint(x: -30_000, y: -30_000), up: false)
            // Its row laid out, waited for rather than given 40 ms.
            @MainActor func row() -> [CGFloat]? {
                let lines = ActionMenu.state()["lines"] as? [[String: Any]]
                let rect = lines?.first { $0["title"] as? String == "Show in Finder" }?["rowFrame"] as? [CGFloat]
                return rect.flatMap { $0.count == 4 && $0[2] > 0 && $0[3] > 0 ? $0 : nil }
            }
            try #require(await until { row() != nil }, "menu row must have real native layout")
            let rect = try #require(row())
            let number = try #require(ActionMenu.state()["window"] as? Int)
            let panel = try #require(NSApp.windows.first { $0.windowNumber == number })
            let point = CGPoint(x: rect[0] + rect[2] / 2, y: panel.frame.height - rect[1] - rect[3] / 2)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.sendEvent(event)
                #expect(closed.value == 0, "a press in the owned menu must not dismiss the underlying stack")
            }
        }
    }
}
