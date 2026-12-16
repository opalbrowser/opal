import AppKit
import SwiftUI
import Testing
@testable import Opal

/// The welcome's corner toast, "Everything from Arc is in": laid out in a
/// chrome no window holds, at the largest window seen and the smallest a
/// browser window may be.
@MainActor
@Suite struct WelcomeToastTests {
    private static let words = "Everything from Arc is in"

    @Test(arguments: [CGSize(width: 1800, height: 1084), CGSize(width: Browser.narrowestWindow, height: Browser.leastHeight)])
    func theToastIsWhollyInsideAndClearOfSkip(_ size: CGSize) throws {
        _ = NSApplication.shared
        let chrome = WelcomeChromeView()
        chrome.frame = CGRect(origin: .zero, size: size)
        chrome.show(WelcomeChrome(words: WelcomeWords(frame: .chapter), toast: Self.words, skip: true), animated: false)
        chrome.layoutSubtreeIfNeeded()
        let toast = chrome.toastFrame
        // As wide as the plate it draws, measured on its own.
        let plate = NSHostingView(rootView: NoticePlate(words: Self.words, mark: "tray.and.arrow.down")).fittingSize
        #expect(plate.width > 0)
        #expect(toast.width >= plate.width - 0.5, "\(toast) against \(plate)")
        #expect(abs(toast.maxX - (size.width - 12)) < 0.5, "\(toast)")
        #expect(chrome.bounds.contains(toast), "\(toast) in \(chrome.bounds)")
        let skip = try #require(chrome.skipFrame)
        #expect(!toast.intersects(skip), "\(toast) against \(skip)")
    }
}
