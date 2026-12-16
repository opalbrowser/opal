import AppKit
import Foundation
import Testing
@testable import Opal

@MainActor
@Suite(.serialized)
struct TidyDiagnosticsTests {
    @Test func validEmptyClassificationCountsAsProcessedButFailureDoesNot() throws {
        let diagnostic = TidyDiagnostics(eligibleTabs: 120)
        diagnostic.record(stage: "classify", provider: "codex", records: 60, groups: [])
        diagnostic.record(stage: "classify", provider: "claude", records: 60, groups: nil)
        let value = diagnostic.snapshot
        #expect(value["requestCount"] as? Int == 2)
        #expect(value["classifyRequests"] as? Int == 2)
        #expect(value["acceptedClassifyRecords"] as? Int == 60)
        #expect(value["emptyRequests"] as? Int == 1)
        #expect(value["failedRequests"] as? Int == 1)
        let requests = try #require(value["requests"] as? [[String: Any]])
        #expect(requests.compactMap { $0["outcome"] as? String } == ["empty", "failed"])
    }

    @Test func snapshotsContainOnlyMetadataAndNormalizeProviders() throws {
        let diagnostic = TidyDiagnostics(eligibleTabs: 8)
        diagnostic.record(stage: "merge", provider: "mac", records: 4,
                          groups: [.init(name: "Secret title https://private.invalid/path", tabs: [0, 1, 1])])
        diagnostic.record(stage: "https://private.invalid/stage", provider: "Secret provider title", records: 2, groups: nil)
        let value = diagnostic.snapshot
        let requests = try #require(value["requests"] as? [[String: Any]])
        #expect(Set(value.keys) == ["status", "startedAt", "updatedAt", "eligibleTabs", "requestCount",
                                   "classifyRequests", "mergeRequests", "acceptedClassifyRecords",
                                   "failedRequests", "emptyRequests", "proposedGroups", "proposedTabs",
                                   "appliedGroups", "appliedTabs", "targetFolders", "joinedFolders", "joinedTabs",
                                   "droppedIds", "modelUnassignedTabs", "notAppliedTabs", "requests"])
        #expect(requests[0]["provider"] as? String == "apple")
        #expect(requests[0]["assignedRecords"] as? Int == 2)
        #expect(requests[1]["stage"] as? String == "unknown")
        #expect(requests[1]["provider"] as? String == "unknown")
        #expect(Set(requests[0].keys) == ["stage", "provider", "records", "groups", "assignedRecords", "droppedIds", "outcome", "at"])
        let encoded = String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        #expect(!encoded.contains("Secret"))
        #expect(!encoded.contains("private.invalid"))
        #expect(!encoded.contains("https"))
        #expect(value["startedAt"] as? String != nil)
        #expect(value["updatedAt"] as? String != nil)
    }

    @Test func boundedHistoryPreservesAllCountersAndFinalOutcomeCounts() throws {
        let diagnostic = TidyDiagnostics(eligibleTabs: 200)
        for _ in 0..<140 { diagnostic.record(stage: "classify", provider: "codex", records: 3, groups: []) }
        diagnostic.proposedGroups = 3
        diagnostic.proposedTabs = 12
        diagnostic.appliedGroups = 2
        diagnostic.appliedTabs = 8
        diagnostic.status = "completed"
        let value = diagnostic.snapshot
        #expect((value["requests"] as? [[String: Any]])?.count == 128)
        #expect(value["requestCount"] as? Int == 140)
        #expect(value["acceptedClassifyRecords"] as? Int == 420)
        #expect(value["proposedGroups"] as? Int == 3)
        #expect(value["appliedGroups"] as? Int == 2)
        #expect(value["appliedTabs"] as? Int == 8)
        #expect(value["modelUnassignedTabs"] as? Int == 188)
        #expect(value["notAppliedTabs"] as? Int == 4)
        #expect(value["status"] as? String == "completed")
        diagnostic.proposedTabs = 250
        diagnostic.appliedTabs = 300
        #expect(diagnostic.snapshot["modelUnassignedTabs"] as? Int == 0)
        #expect(diagnostic.snapshot["notAppliedTabs"] as? Int == 0)
    }

    @Test func joinsAndDroppedIdsAreCountedWithoutNames() throws {
        let diagnostic = TidyDiagnostics(eligibleTabs: 10, targetFolders: 3)
        diagnostic.record(stage: "classify", provider: "codex", records: 10,
                          groups: [.init(name: "Barware Shopping", tabs: [0])], dropped: 2)
        diagnostic.record(stage: "merge", provider: "codex", records: 4, groups: [], dropped: -5)
        diagnostic.joinedFolders = 1
        diagnostic.joinedTabs = 1
        let value = diagnostic.snapshot
        #expect(value["targetFolders"] as? Int == 3)
        #expect(value["joinedFolders"] as? Int == 1)
        #expect(value["joinedTabs"] as? Int == 1)
        #expect(value["droppedIds"] as? Int == 2)
        let requests = try #require(value["requests"] as? [[String: Any]])
        #expect(requests.compactMap { $0["droppedIds"] as? Int } == [2, 0])
        let encoded = String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        #expect(!encoded.contains("Barware"))
    }

    @Test func tidySectionIsInTheNativeReadSchema() throws {
        let tool = try #require(Mcp.pageTools.first { $0.name == "native_context" })
        let section = try #require(tool.properties["section"] as? [String: Any])
        #expect((section["enum"] as? [String])?.contains("tidy") == true)
    }

    @Test func nativeTidyReadIsMinimalAndDoesNotSynchronizePreferences() throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let browser = Browser(windowID: UUID())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tidy-diagnostics-" + UUID().uuidString)
        let session = Agents.shared.attach(name: "Synthetic diagnostics read")
        let control = NativeControl(file: folder.appendingPathComponent("operations.json"))
        let savedLook = Store.settings.object(forKey: "look")
        browser.prefs.look = .light
        Store.settings.set("dark", forKey: "look")
        defer {
            Store.settings.set(savedLook, forKey: "look")
            Agents.shared.detach(session.id)
            browser.dismiss(); browser.letGo()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            if let id = browser.windowID {
                Store.settings.removeObject(forKey: "window.\(id.uuidString).space")
                try? FileManager.default.removeItem(at: Store.file("session-window-\(id.uuidString).json"))
            }
            try? FileManager.default.removeItem(at: folder)
        }
        var result: [String: Any] = [:]
        control.handle("agent-native-context", request: ["session": session.id, "section": "tidy"], browser: browser) { result = $0 }
        #expect(Set(result.keys) == ["build", "windowId", "activeSpaceId", "tidy"])
        #expect(browser.prefs.look == .light)
        let tidy = try #require(result["tidy"] as? [String: Any])
        #expect(tidy["status"] as? String == "not-run")
        #expect(tidy["currentEligibleTabs"] as? Int == 0)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("operations.json").path))
    }
}
