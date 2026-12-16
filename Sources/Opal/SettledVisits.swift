import Foundation

/// A page normally has to stay for a moment to count as a visit. At clean
/// quit, admit its pending navigation first, then commit and visit metadata.
/// Callers still recheck the page's address and loading state, so a redirect
/// or a closed tab is excluded. Delayed callbacks cannot add a second visit.
@MainActor
final class SettledVisits {
    static let shared = SettledVisits()
    enum Stage: CaseIterable, Hashable { case navigation, commit, visit }
    private struct Key: Hashable {
        let tab: UUID
        let stage: Stage
    }
    private var pending: [Key: (token: UUID, visit: @MainActor () -> Void)] = [:]

    func schedule(_ tab: UUID, stage: Stage = .visit, after delay: TimeInterval = 1.5,
                  visit: @escaping @MainActor () -> Void) {
        let key = Key(tab: tab, stage: stage), token = UUID()
        pending[key] = (token, visit)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.pending[key]?.token == token else { return }
            let visit = self.pending.removeValue(forKey: key)?.visit
            visit?()
        }
    }

    func flushAtQuit() {
        // Earlier phases can enqueue a later phase, as noticeCommit calls
        // remember. Each phase is removed before invoking its callbacks.
        for stage in Stage.allCases {
            let visits = pending.filter { $0.key.stage == stage }
            for key in visits.keys { pending.removeValue(forKey: key) }
            for item in visits.values { item.visit() }
        }
    }
}
