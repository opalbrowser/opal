import Foundation
import Testing
@testable import Opal

@MainActor
@Suite(.serialized)
struct TidyFamilyTests {
    @Test func siblingsAndDescendantsShareTheirEarliestMemberLabel() {
        let tabs = (0..<5).map { _ in Tab() }
        defer { tabs.forEach { $0.close() } }
        tabs[0].linkedFrom = tabs[2].id
        tabs[1].opener = tabs[2].id
        tabs[3].from = tabs[1].id
        #expect(TidyFamilies.labels(for: tabs) == [0, 0, 0, 0, 4])
    }

    @Test func cyclesAndMissingParentsStayBounded() {
        let tabs = (0..<4).map { _ in Tab() }
        defer { tabs.forEach { $0.close() } }
        tabs[0].linkedFrom = tabs[1].id
        tabs[1].opener = tabs[0].id
        tabs[2].from = UUID()
        tabs[3].opener = tabs[3].id
        #expect(TidyFamilies.labels(for: tabs) == [0, 0, 2, 3])
    }

    @Test func anExcludedFolderParentCannotJoinItsChildren() {
        let parent = Tab(), first = Tab(), second = Tab()
        defer { [parent, first, second].forEach { $0.close() } }
        parent.nest = Nest(name: "Already filed")
        first.linkedFrom = parent.id
        second.linkedFrom = parent.id
        #expect(TidyFamilies.labels(for: [first, second]) == [0, 1])
    }

    @Test func placementParentTakesPrecedenceOverOtherAncestry() {
        let tabs = (0..<3).map { _ in Tab() }
        defer { tabs.forEach { $0.close() } }
        tabs[0].linkedFrom = tabs[1].id
        tabs[0].opener = tabs[2].id
        tabs[1].linkedFrom = UUID()
        tabs[1].from = tabs[2].id
        #expect(TidyFamilies.labels(for: tabs) == [0, 0, 2])
    }

    @Test func emptyRowsHaveNoLabels() {
        #expect(TidyFamilies.labels(for: []).isEmpty)
    }
}
