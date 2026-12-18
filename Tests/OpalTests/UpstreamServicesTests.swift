import Foundation
import OpalStore
import Testing
import WebKit
@testable import Opal

/// Upstream's servers, which this fork has none of (Brand.upstreamServices,
/// roadmap E5): what would reach them is hidden or stays off, and phishing
/// protection is WebKit's own warning, said on.
@MainActor
struct UpstreamServicesTests {
    @Test func thisForkHasNoUpstreamServers() {
        #expect(!Brand.upstreamServices)
    }

    /// Sync is back as iCloud's own page (F10), with nothing of upstream's
    /// account on it; the Assistants host stays out.
    @Test func settingsLeavesOutTheAssistantsHostAndSyncIsICloudsOwn() {
        #expect(SettingsPage.sync.available)
        #expect(SettingsPage.sync.tab.available && SettingsTab.shown.contains(.sync))
        #expect(!SettingsPage.assistants.available)
        #expect(SettingsPage.general.available)
        let rows = Set(SettingsItem.all.filter { $0.page == .sync }.map(\.id))
        #expect(rows == ["sync-icloud", "sync-now", "sync-what", "sync-undo", "sync-delete"])
        #expect(!SyncCenter.shared.on || SyncCenter.shared.client == nil, "no line to upstream's server")
    }

    @Test func nothingDialsTheAssistantsHostOrThePushRelay() {
        #expect(!AssistantHost.reachable || ProcessInfo.processInfo.environment["OPAL_ASSIST_URL"] != nil)
        #expect(WebPush.base == nil || ProcessInfo.processInfo.environment["OPAL_WEBPUSH_URL"] != nil)
    }

    @Test func theStoreHasNoSiteWithoutAFeed() async {
        if Updater.site == nil { #expect(StoreCatalog.site == nil) }
        await #expect(throws: (any Error).self) { _ = try await BoostShare.download("0123456789abcdef") }
    }

    @Test func pagesWarnOfDeceptiveSites() {
        let config = Web.configuration(shy: true, extensions: false)
        #expect(config.preferences.isFraudulentWebsiteWarningEnabled)
    }
}
