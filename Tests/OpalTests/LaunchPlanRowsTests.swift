import Foundation
import Testing
@testable import Opal

/// 0.13.0's rows in Settings: each is found by Settings search under the
/// anchor its row sets, and each is classified for agents (NativeActions).
/// The two choices are theirs to change as a person would; the homepage,
/// an address every new window opens, is the person's alone.
@MainActor @Suite(.serialized)
struct LaunchPlanRowsTests {
    private func item(_ id: String) throws -> SettingsItem { try #require(SettingsItem.all.first { $0.id == id }) }
    private func setting(_ id: String) throws -> NativeSetting { try #require(NativeSetting.all.first { $0.id == id }) }

    private func keeping(_ keys: [String], _ body: () throws -> Void) rethrows {
        let store = Store.settings
        let was = keys.map { ($0, store.object(forKey: $0)) }
        defer { for (key, value) in was { store.set(value, forKey: key) } }
        try body()
    }

    @Test func archiveAtQuitIsInSettingsSearch() throws {
        let row = try item("archive-at-quit")
        #expect(row.page == .tabs && row.title == "Archive today's tabs when Opal quits")
        for query in ["archive", "quit", "today", "one window"] { #expect(row.score(query) != nil, "\(query)") }
        #expect(NativeActions.classification(row) == "read_write")
        try keeping([LaunchPlan.atQuitKey, LaunchPlan.stampKey]) {
            let prefs = Preferences()
            try setting("archive-at-quit").write(prefs, .bool(true))
            #expect(prefs.archivesAtQuit && Store.settings.bool(forKey: LaunchPlan.atQuitKey))
            #expect(try setting("archive-at-quit").read(prefs) == .bool(true))
            #expect(throws: NativeFailure.self) { try setting("archive-at-quit").write(prefs, .string("yes")) }
            // Off again, by an agent as by the row: the quit's time goes at once.
            LaunchPlan.quit(archives: true, in: Store.settings)
            try setting("archive-at-quit").write(prefs, .bool(false))
            #expect(Store.settings.object(forKey: LaunchPlan.stampKey) == nil)
            #expect(try setting("archive-at-quit").saved == .bool(false))
        }
    }

    @Test func theChoiceIsInSettingsSearch() throws {
        let row = try item("after-crash")
        #expect(row.page == .general && row.title == "If Opal didn't quit cleanly")
        for query in ["crash", "quit", "start fresh", "continue", "ask"] { #expect(row.score(query) != nil, "\(query)") }
        #expect(AfterCrash.allCases.map(\.title) == ["Continue where I left off", "Start fresh", "Ask me"])
        #expect(NativeActions.classification(row) == "read_write")
        try keeping([AfterCrash.key]) {
            let prefs = Preferences()
            try setting("after-crash").write(prefs, .string("ask"))
            #expect(prefs.afterCrash == .ask && Store.settings.string(forKey: AfterCrash.key) == "ask")
            #expect(try setting("after-crash").read(prefs) == .string("ask"))
            #expect(try setting("after-crash").saved == .string("ask"))
            #expect(throws: NativeFailure.self) { try setting("after-crash").write(prefs, .string("resume")) }
            #expect(prefs.afterCrash == .ask)
        }
    }

    @Test func theHomepageIsInSettingsSearch() throws {
        let row = try item("homepage")
        #expect(row.page == .general && row.title == "Homepage")
        for query in ["homepage", "home page", "start page", "new window"] { #expect(row.score(query) != nil, "\(query)") }
        // An address every new window opens is not an agent's to set.
        #expect(NativeActions.classification(row) == "user_only")
        #expect(!NativeSetting.all.contains { $0.id == "homepage" })
    }
}
