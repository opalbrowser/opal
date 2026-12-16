import AppKit
import Foundation
import Testing
@testable import Opal

// The rule's tests are ported from Cra,
// Packages/CraCore/Tests/CraCoreTests/LittleWindowArchiveTests.swift,
// (c) 2026 Victor Kildahl, MIT. Never is Opal's.

/// Arc's "Archive Little Arcs after:" (Settings ▸ Links, Arc 1.172.1): 1 hour, 6 hours (default), 12 hours.
struct LinkWindowArchiveRuleTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func archivesOnceTheTimeIsUp() {
        let a = LittleWindowArchive.sixHours
        #expect(!a.expired(lastUsed: start, now: start.addingTimeInterval(6 * 3600 - 1), isKey: false))
        #expect(a.expired(lastUsed: start, now: start.addingTimeInterval(6 * 3600), isKey: false))
    }

    @Test func neverTheOneInUse() {
        #expect(!LittleWindowArchive.oneHour.expired(lastUsed: start, now: start.addingTimeInterval(86400), isKey: true))
    }

    @Test func neverIsNever() {
        #expect(!LittleWindowArchive.never.expired(lastUsed: start, now: start.addingTimeInterval(365 * 86400), isKey: false))
    }

    @Test func arcsChoicesAndDefault() throws {
        #expect(LittleWindowArchive.allCases.map(\.title) == ["1 hour", "6 hours", "12 hours", "Never"])
        let suite = "app.opal.browser.test.little-idle-" + UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        #expect(LittleWindowArchive.saved(in: store) == .sixHours)
        store.set("twelveHours", forKey: LittleWindowArchive.key)
        #expect(LittleWindowArchive.saved(in: store) == .twelveHours)
    }
}

/// A small window left alone past Settings › Small Window's time is
/// closed, never the one in use, and its page goes to the Archive as the
/// tidy-up's do (ARC_SPEC rule 124).
@MainActor
@Suite(.serialized)
struct LinkWindowIdleTests {
    @Test func leftAloneItIsClosedAndArchived() async throws {
        try await LinkWindowArcHabitsTests.withBrowser { browser in
            let was = browser.prefs.smallIdle
            defer { browser.prefs.smallIdle = was }
            browser.prefs.smallIdle = .sixHours
            let url = URL(string: "https://little-idle.invalid/\(UUID().uuidString)")!
            defer { LinkWindowArcHabitsTests.forget(url) }
            let link = try LinkWindowArcHabitsTests.shown(url, for: browser)
            let used = link.lastUsed
            @MainActor func open() -> Bool { LinkWindow.all.contains { $0 === link } }

            LinkWindow.archiveIdle(now: used.addingTimeInterval(6 * 3600 - 60), key: nil)
            #expect(open(), "closed before its time")
            LinkWindow.archiveIdle(now: used.addingTimeInterval(6 * 3600 + 60), key: link.window)
            #expect(open(), "the key window is in use")
            browser.prefs.smallIdle = .never
            LinkWindow.archiveIdle(now: used.addingTimeInterval(30 * 86400), key: nil)
            #expect(open(), "Never closed it")
            #expect(LinkWindowArcHabitsTests.archived(url).isEmpty)

            browser.prefs.smallIdle = .oneHour
            LinkWindow.archiveIdle(now: used.addingTimeInterval(3600 + 60), key: nil)
            await LinkWindowArcHabitsTests.turn()
            #expect(!open(), "left alone past its hour")
            let entries = LinkWindowArcHabitsTests.archived(url)
            #expect(entries.count == 1)
            #expect(entries.first?.reason == .auto)
        }
    }

    /// Used again, its clock starts over.
    @Test func becomingKeyIsUse() async throws {
        try await LinkWindowArcHabitsTests.withBrowser { browser in
            let url = URL(string: "https://little-used.invalid/\(UUID().uuidString)")!
            defer { LinkWindowArcHabitsTests.forget(url) }
            let link = try LinkWindowArcHabitsTests.shown(url, for: browser)
            let first = link.lastUsed
            try await Task.sleep(for: .milliseconds(20))
            link.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: link.window))
            #expect(link.lastUsed > first)
        }
    }
}
