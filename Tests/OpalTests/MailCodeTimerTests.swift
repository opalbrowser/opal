import AppKit
import Testing
@testable import Opal

@MainActor @Suite(.serialized)
struct MailCodeTimerTests {
    @Test func aPageStartingOrStoppingToWaitForACodeRedrawsTheCards() async {
        // A card's "Fill on site" button reads the tab's waiting field, which isn't observed.
        let state = MailCodeState(), tab = Tab(shy: true)
        defer { tab.close() }
        let before = state.revision
        tab.waitingCode = Tab.WaitingCode(document: "d", field: "f", request: CodeRequest(), address: URL(string: "https://bank.test/")!)
        await turn()
        // At least once: other suites' tabs share the signal.
        #expect(state.revision != before)
        let waited = state.revision
        tab.waitingCode = nil
        await turn()
        #expect(state.revision != waited)
    }

    @Test func aTabThatWasntWaitingStillIsntMovesNothing() {
        let box = Tab.WaitingCode(document: "d", field: "f", request: CodeRequest(), address: URL(string: "https://bank.test/")!)
        #expect(!Tab.codeBoxMoves(from: nil, to: nil))
        #expect(Tab.codeBoxMoves(from: nil, to: box))
        #expect(Tab.codeBoxMoves(from: box, to: nil))
        // Forms sets the same box again on every field message: nothing moved.
        #expect(!Tab.codeBoxMoves(from: box, to: box))
        let elsewhere = Tab.WaitingCode(document: "d", field: "g", request: CodeRequest(), address: URL(string: "https://bank.test/")!)
        #expect(Tab.codeBoxMoves(from: box, to: elsewhere))
    }

    /// A turn of the main loop, for what is told on the next one.
    private func turn() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
}
