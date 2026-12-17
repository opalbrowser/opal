import Foundation

/// Samples some suites read that this repository does not hold: pages saved
/// from real calls, and a stand-in for the agy program. Without them those
/// suites skip themselves (NAMED_SKIPS, Tests/run-ci-tests.py).
enum TestSamples {
    static let zoom = evals("calls/zoom/snapshots")
    static let slack = evals("calls/slack/snapshots")
    static let agy = evals("gemini-acp/fake_agy.py")

    static func here(_ sample: URL) -> Bool { FileManager.default.fileExists(atPath: sample.path) }

    private static func evals(_ path: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("evals/" + path)
    }
}
