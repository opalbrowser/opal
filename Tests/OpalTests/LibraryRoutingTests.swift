import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Opal

// The window's side of the Library's Routing (LibraryRouting.swift): one
// view over the link rules Settings edits (LinkRoutes), not a list of its
// own. A rule made in Settings, or brought from Arc, is listed here; one
// made or removed here is made or removed there; the card it is made in is
// Settings' own; Escape takes the card down before the Library; and what
// the bench reads and presses (Bench.libraryRouting, routing.* verbs).
//
// The rules are the test world's, put back as they were after each test.
@Suite(.serialized)
@MainActor
struct LibraryRoutingTests {
    /// A window with its Library open on Routing, the rules and the default
    /// space emptied for the test and put back after it.
    private func world(private shy: Bool = false, _ body: (Browser, LinkRoutes) throws -> Void) throws {
        try #require(Store.testing)
        _ = NSApplication.shared
        let saved = Store.settings.object(forKey: LibraryState.key)
        let routes = LinkRoutes.shared
        let had = (rules: routes.routes, fallback: routes.defaultSpace)
        routes.restore([], defaultSpace: nil)
        let window = UUID()
        let browser = Browser(windowID: window, purpose: shy ? .privateOnly : .normal)
        defer {
            LinkRouteEditing.shared.close()
            routes.restore(had.rules, defaultSpace: had.fallback)
            browser.closeLibrary()
            browser.dozing?.invalidate(); browser.stuck.timer?.invalidate(); browser.pressure?.cancel()
            browser.letGo(); browser.dropSpare()
            try? FileManager.default.removeItem(at: Store.file("session-window-\(window.uuidString).json"))
            if let saved { Store.settings.set(saved, forKey: LibraryState.key) }
            else { Store.settings.removeObject(forKey: LibraryState.key) }
        }
        browser.openLibrary(at: .routing)
        try body(browser, routes)
    }

    private func site(_ name: String) -> String { "\(name)-\(UUID().uuidString.lowercased().prefix(8)).invalid" }

    // MARK: - one store

    @Test func aRuleMadeInSettingsIsListedInTheLibrary() throws {
        try world { browser, routes in
            #expect(browser.libraryRoutes.isEmpty)
            let made = site("settings")
            // As Settings' card saves one (LinkRouteCard.save).
            LinkRouteEditing.shared.open(spaces: browser.spaces, space: browser.spaceID)
            LinkRouteEditing.shared.save(site: made, to: browser.spaceID, opensInMain: false)
            LinkRouteEditing.shared.close()
            #expect(browser.libraryRoutes.map(\.id) == [made])
            #expect(browser.libraryRoutes.first?.space == browser.spaceID)
            // And one changed there is changed here: no copy is kept.
            routes.set(made, to: LinkRoutes.recentSpaceID)
            #expect(browser.libraryRoutes.first?.space == LinkRoutes.recentSpaceID)
            routes.remove(made)
            #expect(browser.libraryRoutes.isEmpty)
        }
    }

    @Test func aRuleBroughtFromArcIsListedWithItsWindow() throws {
        try world { browser, routes in
            // As the import writes one (ArcImportRoutes.bring): the store's
            // own set, then its window choice.
            let brought = site("arc") + "/standup"
            routes.set(brought, to: browser.spaceID)
            routes.setMainWindow(brought, enabled: true)
            let line = try #require(browser.libraryRoutes.first)
            #expect(line.id == brought)
            #expect(line.how == .under)
            #expect(line.main)
        }
    }

    @Test func aRuleMadeInTheLibraryIsTheOneSettingsLists() throws {
        try world { browser, routes in
            // Add rule: Settings' own card, for a new rule, in this space.
            browser.newRouteRule()
            let draft = try #require(LinkRouteEditing.shared.draft)
            #expect(draft.site == nil)
            #expect(draft.space == browser.spaceID)
            let made = site("library")
            LinkRouteEditing.shared.save(site: made, to: browser.spaceID, opensInMain: false)
            LinkRouteEditing.shared.close()
            #expect(routes.route(site: made)?.space == browser.spaceID, "what Settings › Spaces lists")
            let data = try #require(Store.settings.data(forKey: LinkRoutes.key))
            #expect(try JSONDecoder().decode([LinkRoute].self, from: data).map(\.site) == [made], "and what is kept")

            // A row clicked: the same card, with the rule in it.
            browser.editRouteRule(made)
            #expect(LinkRouteEditing.shared.draft?.site == made)
            LinkRouteEditing.shared.close()

            // Its chip: another space for the same rule, in its place.
            browser.sendRouteRule(made, to: LinkRoutes.recentSpaceID)
            #expect(routes.routes == [LinkRoute(site: made, space: LinkRoutes.recentSpaceID)])
        }
    }

    @Test func aRuleRemovedInTheLibraryIsGoneFromTheStoreUntilUndone() throws {
        try world { browser, routes in
            let kept = site("kept"), gone = site("gone")
            routes.set(kept, to: browser.spaceID)
            routes.set(gone, to: browser.spaceID)
            routes.setMainWindow(gone, enabled: true)
            browser.removeRouteRule(gone)
            #expect(routes.routes.map(\.site) == [kept])
            #expect(browser.libraryRoutes.map(\.id) == [kept])
            #expect(browser.toaster.undo != nil, "with an Undo in the corner")
            #expect(browser.undoWindow())
            #expect(Set(routes.routes.map(\.site)) == [kept, gone])
            #expect(routes.route(site: gone)?.opensInMain == true, "as it was, its window too")
        }
        // One that is not there: nothing, and nothing to take back.
        try world { browser, routes in
            browser.removeRouteRule(site("never"))
            #expect(routes.routes.isEmpty)
            #expect(browser.toaster.undo == nil)
        }
    }

    @Test func theDefaultSpaceIsTheOneSettingsKeeps() throws {
        try world { browser, routes in
            #expect(browser.libraryRouteFallback.kind == .current)
            browser.setRouteFallback(LinkRoutes.recentSpaceID)
            #expect(routes.defaultSpace == LinkRoutes.recentSpaceID)
            #expect(browser.libraryRouteFallback.kind == .recent)
            routes.setDefaultSpace(browser.spaceID)
            #expect(browser.libraryRouteFallback.kind == .space)
            browser.setRouteFallback(nil)
            #expect(routes.defaultSpace == nil)
        }
    }

    // MARK: - the card and the keys

    @Test func escapeTakesTheCardDownBeforeTheLibrary() throws {
        try world { browser, _ in
            browser.newRouteRule()
            #expect(LinkRouteEditing.shared.draft != nil)
            browser.escapeLibrary()
            #expect(LinkRouteEditing.shared.draft == nil, "the card first")
            #expect(browser.library.section == .routing, "the Library still up")
            browser.escapeLibrary()
            #expect(browser.library.section == nil)
        }
    }

    // MARK: - a private window

    @Test func aPrivateWindowHasNoRouting() throws {
        try world(private: true) { browser, _ in
            #expect(!browser.libraryRail.contains(.routing))
            #expect(browser.library.section != .routing, "asked for, it opens where it can")
        }
    }

    // MARK: - the bench

    @Test func theBenchReadsAndPressesWhatTheSectionDoes() throws {
        try world { browser, routes in
            @MainActor func press(_ what: String, _ value: String = "") -> String? {
                Bench.libraryDo(browser, ["what": what, "value": value])
            }
            let space = try #require(browser.spaces.first { $0.id == browser.spaceID })
            let first = site("bench"), second = site("bench")
            #expect(press("routing.add", "\(first) \(space.name)") == nil)
            #expect(press("routing.add", "\(second)/docs recent") == nil)
            #expect(press("routing.add", "megatron \(space.name)") == nil)
            #expect(routes.routes.map(\.site) == [first, second + "/docs", "*megatron*"])
            #expect(press("routing.add", "not a site \(space.name)") != nil)
            #expect(press("routing.add", "\(first) nowhere-\(UUID().uuidString)") != nil)

            let said = Bench.libraryRouting(browser)
            let rows = try #require(said["rows"] as? [[String: Any]])
            #expect(rows.map { $0["how"] as? String } == ["is on", "is under", "contains"])
            #expect(rows.map { $0["what"] as? String } == [first, second + "/docs", "megatron"])
            #expect(rows.map { $0["space"] as? String } == [space.name, "Recent space", space.name])
            #expect(said["fallback"] as? String == "Current space")
            #expect(said["barren"] as? Bool == false)
            #expect(said["card"] as? Bool == false)

            #expect(press("routing.space", "0 recent") == nil)
            #expect(routes.route(site: first)?.space == LinkRoutes.recentSpaceID)
            #expect(press("routing.default", "recent") == nil)
            #expect(routes.defaultSpace == LinkRoutes.recentSpaceID)
            #expect(press("routing.default", "none") == nil)
            #expect(routes.defaultSpace == nil)

            #expect(press("routing.edit", "1") == nil)
            #expect(LinkRouteEditing.shared.draft?.site == second + "/docs")
            #expect(Bench.libraryRouting(browser)["card"] as? Bool == true)
            #expect(press("routing.cancel") == nil)
            #expect(LinkRouteEditing.shared.draft == nil)
            #expect(press("routing.new") == nil)
            #expect(LinkRouteEditing.shared.draft != nil && LinkRouteEditing.shared.draft?.site == nil)
            #expect(press("routing.cancel") == nil)

            #expect(press("routing.remove", "1") == nil)
            #expect(routes.routes.map(\.site) == [first, "*megatron*"])
            #expect(press("routing.remove", "7") != nil)
            #expect(press("routing.nonsense") != nil)
            #expect(press("routing.remove", "0") == nil)
            #expect(press("routing.remove", "0") == nil)
            #expect(Bench.libraryRouting(browser)["barren"] as? Bool == true)
        }
    }
}
