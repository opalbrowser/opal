import Foundation

/// Counts and timing for the latest Tidy request. No page metadata, topic
/// names, prompts or provider responses are retained here. Each request is one
/// logical classify/merge prompt and its final outcome, not every provider
/// attempt made while finding an answer. Provider identifies the final responder.
@MainActor
final class TidyDiagnostics {
    private let eligibleTabs: Int
    private let targetFolders: Int
    private let startedAt = Date()
    private var updatedAt = Date()
    var status = "running" { didSet { updatedAt = Date() } }
    var proposedGroups = 0
    var proposedTabs = 0
    var appliedGroups = 0
    var appliedTabs = 0
    /// Of those, the folders of today's that took tabs, and the tabs they took.
    var joinedFolders = 0
    var joinedTabs = 0
    /// IDs left out of answers: out of range, outside the batch, repeated.
    private var droppedIds = 0
    private var requestCount = 0
    private var classifyRequests = 0
    private var mergeRequests = 0
    private var acceptedClassifyRecords = 0
    private var failedRequests = 0
    private var emptyRequests = 0
    private var requests: [[String: Any]] = []

    init(eligibleTabs: Int, targetFolders: Int = 0) {
        self.eligibleTabs = max(0, eligibleTabs)
        self.targetFolders = max(0, targetFolders)
    }

    func record(stage: String, provider: String, records: Int, groups: [TidyTabs.Group]?, dropped: Int = 0) {
        let stage = ["classify", "merge"].contains(stage) ? stage : "unknown"
        let provider = provider.lowercased() == "mac" ? "apple" : provider.lowercased()
        let known = ["claude", "codex", "apple", "stand", "test", "custom", "local", "fixture"]
        let providerName = known.contains(provider) ? provider : "unknown"
        let records = max(0, records)
        let assignedRecords = Set((groups ?? []).flatMap(\.tabs).filter { $0 >= 0 && $0 < eligibleTabs }).count
        let outcome = groups.map { $0.isEmpty ? "empty" : "groups" } ?? "failed"
        requestCount += 1
        if stage == "classify" {
            classifyRequests += 1
            if groups != nil { acceptedClassifyRecords += records }
        }
        if stage == "merge" { mergeRequests += 1 }
        droppedIds += max(0, dropped)
        if groups == nil { failedRequests += 1 }
        else if groups?.isEmpty == true { emptyRequests += 1 }
        updatedAt = Date()
        requests.append(["stage": stage, "provider": providerName, "records": records,
                         "groups": groups?.count ?? 0, "assignedRecords": assignedRecords, "droppedIds": max(0, dropped), "outcome": outcome,
                         "at": updatedAt.ISO8601Format()])
        if requests.count > 128 { requests.removeFirst(requests.count - 128) }
    }

    var snapshot: [String: Any] {
        ["status": status, "startedAt": startedAt.ISO8601Format(), "updatedAt": updatedAt.ISO8601Format(),
         "eligibleTabs": eligibleTabs, "requestCount": requestCount,
         "classifyRequests": classifyRequests, "mergeRequests": mergeRequests,
         "acceptedClassifyRecords": acceptedClassifyRecords, "failedRequests": failedRequests,
         "emptyRequests": emptyRequests, "proposedGroups": max(0, proposedGroups),
         "proposedTabs": max(0, proposedTabs), "appliedGroups": max(0, appliedGroups),
         "appliedTabs": max(0, appliedTabs), "targetFolders": targetFolders, "joinedFolders": max(0, joinedFolders),
         "joinedTabs": max(0, joinedTabs), "droppedIds": droppedIds, "modelUnassignedTabs": max(0, eligibleTabs - proposedTabs),
         "notAppliedTabs": max(0, proposedTabs - appliedTabs), "requests": requests]
    }
}
