import Foundation
import Testing
import WebKit
@testable import Opal

/// A chrome-extension:// request WebKit stops is never answered after it:
/// WebKit throws on a stopped task, and that exception, thrown through
/// Swift's async frames, crashed the main actor's next check (the first
/// launch after an update, 0.59.0-numbered build 202612082048 and 0.8.0).
@MainActor
@Suite(.serialized)
struct ChromiumDRMResourcesStopTests {
    /// A task that remembers what it was told, as WebKit's would refuse
    /// anything after a stop.
    private final class Recorder: NSObject, WKURLSchemeTask {
        let request = URLRequest(url: URL(string: "chrome-extension://abcdefghijklmnop/popup.js")!)
        var told: [String] = []
        func didReceive(_ response: URLResponse) { told.append("response") }
        func didReceive(_ data: Data) { told.append("data") }
        func didFinish() { told.append("finish") }
        func didFailWithError(_ error: Error) { told.append("fail") }
    }

    @Test func aStopIsWrittenDownTheMomentWebKitSaysIt() {
        let task = Recorder()
        let handler = ChromiumDRMResources.shared
        #expect(handler.live(task))
        handler.webView(WKWebView(), stop: task)
        #expect(!handler.live(task))
    }

    @Test func aTaskStoppedRightAfterItStartsIsNeverAnswered() async throws {
        let task = Recorder()
        let web = WKWebView()
        let handler = ChromiumDRMResources.shared
        // As WebKit does when a frame goes away at once: start, then stop,
        // before the answer's work has run.
        handler.webView(web, start: task)
        handler.webView(web, stop: task)
        for _ in 0..<50 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(task.told.isEmpty, "answered after its stop: \(task.told)")
    }
}
