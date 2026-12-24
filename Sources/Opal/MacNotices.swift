import AppKit
import SwiftUI
import UserNotifications

// What macOS lets Opal say in Notification Center, read and never asked
// for by itself. Opal asks only where the person pressed for it: an agent's
// question that waits on it (AgentNotices.ask), a site's permission, or
// Allow… in Settings. Sites' notices (SiteNotices), agents' (AgentNotices)
// and extensions' all go by this one reading.

@MainActor
final class MacNotices: ObservableObject {
    static let shared = MacNotices(center: MacNotices.system())

    /// What macOS lets Opal do, as it last said: asked and allowed, asked
    /// and refused, or never asked.
    enum Permission: String { case allowed, denied, unasked }

    let center: MacNoticeCenter
    /// As macOS last said, read and never asked for (Allow… asks).
    @Published private(set) var permission: Permission = .unasked
    private var watching: NSObjectProtocol?

    init(center: MacNoticeCenter) {
        self.center = center
    }

    /// The Mac's notifications from the app itself; a record of them in a
    /// test world, or from a bare binary, which has none.
    static func system() -> MacNoticeCenter {
        Store.testing || !AgentNotices.possible ? Record() : MacNoticeSystem()
    }

    /// The buttons known to the Mac, and what it allows read.
    func start() {
        guard watching == nil else { return }
        center.prepare()
        Task { await refresh() }
        // Back from System Settings, maybe with them turned on.
        watching = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    /// What macOS allows now, read without asking.
    func refresh() async {
        let now = await center.permission()
        guard now != permission else { return }
        permission = now
    }

    /// Allow…: macOS asks the person, the first time; after a no, System
    /// Settings, where only they can turn them on.
    func allow() async {
        permission = await center.permission()
        switch permission {
        case .unasked:
            await center.ask()
            permission = await center.permission()
        case .denied: center.openSettings()
        case .allowed: break
        }
    }

    /// A test world's macOS saying yes, no, or nothing yet.
    func benchPermission(_ state: Permission) async {
        (center as? Record)?.state = state
        await refresh()
    }
}

/// Where the question goes: the Mac's own Notification Center, or, in a
/// test world and in tests, a record of what was asked.
@MainActor
protocol MacNoticeCenter: AnyObject {
    /// What macOS allows, read without asking.
    func permission() async -> MacNotices.Permission
    /// macOS's question: from Allow…, or once by a chat's question that
    /// waits on it (AgentNotices.ask).
    func ask() async
    /// The buttons Opal's notifications wear, told to the Mac.
    func prepare()
    /// System Settings › Notifications, where only the person can turn
    /// them on again.
    func openSettings()
}

/// The Mac's Notification Center.
@MainActor
final class MacNoticeSystem: MacNoticeCenter {
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func permission() async -> MacNotices.Permission {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied: return .denied
        default: return .unasked
        }
    }

    func ask() async { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }

    /// Setting the buttons replaces the app's whole set (AgentNotices.prepareCategories).
    func prepare() { AgentNotices.prepareCategories() }

    func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension MacNotices {
    /// A test world's Notification Center: nothing on screen, and macOS's
    /// answer is whatever the bench says.
    @MainActor
    final class Record: MacNoticeCenter {
        var state: Permission = .allowed
        private(set) var asks = 0
        private(set) var settingsOpened = 0

        func permission() async -> Permission { state }
        func ask() async {
            asks += 1
            if state == .unasked { state = .allowed }
        }
        func prepare() {}
        func openSettings() { settingsOpened += 1 }
    }
}
