import Foundation
import Testing
@testable import Opal

/// An options page asked for again brings its open tab forward, as a Chromium browser's
/// singleton tab does, whatever its fragment (feedback #322).
@Suite struct ExtensionOptionsPageTests {
    private let page = URL(string: "opal-extension://abc/options/options.html")!

    @Test func theSamePageWhateverItsFragment() {
        #expect(Extensions.samePage(page, page))
        #expect(Extensions.samePage(URL(string: "opal-extension://abc/options/options.html#sites")!, page))
    }

    @Test func anotherPageOrExtensionIsNot() {
        #expect(!Extensions.samePage(URL(string: "opal-extension://abc/options/popup.html")!, page))
        #expect(!Extensions.samePage(URL(string: "opal-extension://xyz/options/options.html")!, page))
        #expect(!Extensions.samePage(URL(string: "opal-extension://abc/options/options.html?tab=2")!, page))
    }
}
