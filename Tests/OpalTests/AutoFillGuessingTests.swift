import Foundation
import Testing
@testable import Opal

/// AppKit's AutoFill guessing on native fields: both keys off before macOS
/// 26.0.1, only the heuristics key from there on (so macOS's own code offer
/// stays), in the registration domain only.
struct AutoFillGuessingTests {
    private func version(_ major: Int, _ minor: Int, _ patch: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    @Test func beforeTheFixBothKeysAreOff() {
        for v in [version(15, 4, 0), version(26, 0, 0)] {
            let keys = AutoFillGuessing.off(for: v)
            #expect(keys["NSAutoFillHeuristicsEnabled"] as? Bool == false)
            #expect(keys["NSAutoFillHeuristicControllerEnabled"] as? Bool == false)
            #expect(keys.count == 2)
        }
    }

    @Test func fromTheFixOnlyTheHeuristicsKeyIsOff() {
        for v in [version(26, 0, 1), version(26, 6, 2), version(27, 0, 0)] {
            let keys = AutoFillGuessing.off(for: v)
            #expect(keys["NSAutoFillHeuristicsEnabled"] as? Bool == false)
            #expect(keys["NSAutoFillHeuristicControllerEnabled"] == nil)
            #expect(keys.count == 1)
        }
    }

    @Test func launchRegistersTheRunningSystemsKeysWithoutWritingSettings() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Opal/main.swift"), encoding: .utf8)
        #expect(source.contains("UserDefaults.standard.register(defaults: AutoFillGuessing.off(for: ProcessInfo.processInfo.operatingSystemVersion))"))
        let suite = try #require(UserDefaults(suiteName: "autofill-guessing-\(UUID().uuidString)"))
        suite.register(defaults: AutoFillGuessing.off(for: version(26, 0, 1)))
        #expect(suite.bool(forKey: "NSAutoFillHeuristicsEnabled") == false)
        #expect(suite.persistentDomain(forName: "autofill-guessing") == nil)
    }
}
