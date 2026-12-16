import Foundation

/// Close Duplicate Tabs (roadmap F14): the tabs of the space on screen
/// that show a page another tab already shows, closed as one batch that
/// the corner's Undo and ⌘Z bring back. The rule is Vane's
/// (TabOrganization.selectDuplicateExtras, MIT): of the tabs on one page
/// the one that stays is the first that is held (pinned, kept, named, in
/// front), else the first; a held tab is never closed.
enum DuplicateTabs {
    struct Row: Equatable {
        var id: UUID
        /// The page, the same with or without its fragment
        /// (NativeControl.sameAddress); nil for a tab with none.
        var address: String?
        /// Never closed for being a duplicate.
        var held: Bool
    }

    /// The tabs to close, in the row's order.
    static func extras(_ rows: [Row]) -> [UUID] {
        var pages: [String: [Row]] = [:]
        for row in rows {
            if let address = row.address { pages[address, default: []].append(row) }
        }
        return rows.filter { row in
            guard !row.held, let address = row.address, let same = pages[address], same.count > 1 else { return false }
            return row.id != (same.first(where: \.held) ?? same[0]).id
        }.map(\.id)
    }

    static func words(_ count: Int) -> String {
        "Closed \(count) duplicate tab\(count == 1 ? "" : "s")"
    }
}

@MainActor
extension Browser {
    /// The duplicates Close Duplicate Tabs would close. Held: the tab in
    /// front, one you named, one sharing the window, and every tab the
    /// agent's tabs.close would refuse without being told (a pin, a kept
    /// tab, an agent's, Mail's, a live folder's).
    var duplicateTabs: [Tab] {
        let rows = tabs.filter { !$0.gone }.map { tab in
            DuplicateTabs.Row(id: tab.id, address: NativeControl.sameAddress(tab),
                              held: tab.id == activeID || tab.name != nil || pair(of: tab.id) != nil
                                  || NativeControl.closeRefusal(tab, pinned: false, in: self) != nil)
        }
        let going = Set(DuplicateTabs.extras(rows))
        return tabs.filter { going.contains($0.id) }
    }

    var canCloseDuplicates: Bool { !privateBrowsing && !duplicateTabs.isEmpty }

    func closeDuplicates() {
        guard !privateBrowsing else { return }
        let going = duplicateTabs
        guard !going.isEmpty else { return }
        let batch = UUID()
        let before = steps.count
        close(going, batch: batch)
        // ⌘Z's step and the notice's Undo are one, as tabs.close has them
        // (NativeControl): the batch back where each tab stood.
        if steps.count > before, case .closed = steps.last { steps.removeLast() }
        let step = did { [weak self] in _ = self?.bringBack(batch) }
        toaster.pop(DuplicateTabs.words(going.count), mark: "xmark", undo: { [weak self] in self?.undo(step: step) })
    }
}
