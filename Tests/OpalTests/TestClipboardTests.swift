import AppKit
import Testing
import TestClipboard

/// A test's clipboard is its process's own, never the Mac's (TestClipboard.m).
@MainActor
struct TestClipboardTests {
    @Test func copyingInATestLeavesTheMacsClipboardAlone() {
        let mac = NSPasteboard(name: NSPasteboard.Name.general), count = mac.changeCount
        #expect(NSPasteboard.general.name != .general)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("a test's own", forType: .string)
        #expect(NSPasteboard.general.string(forType: .string) == "a test's own")
        #expect(mac.changeCount == count)
    }
}
