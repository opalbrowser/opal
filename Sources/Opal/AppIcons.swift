import AppKit
import Combine
import SwiftUI
import SyncKit

/// The icon shown in the Dock. The app bundle keeps its signed, built-in icon.
enum AppIconStyle: String, CaseIterable, Identifiable {
    case original
    case standard = "opal-standard"
    // Halloween 2026 (Halloween.swift): here until November 2, then only
    // the ones worn by then.
    case pumpkin = "16-halloween-pumpkin"
    case ghost = "17-halloween-ghost"
    case mummy = "18-halloween-mummy"
    case witch = "19-halloween-witch"
    case flat = "07-flat"
    case watercolorGlass = "08-watercolor-glass"
    // Keep the stored identifiers so existing icon selections survive the refresh.
    case prismaticFrost = "01-prismatic-frost"
    // From a post on X (PostReward): one a post, a surprise until it opens.
    case chrome = "02-liquid-mercury"
    case amber = "04-prism-spectral"
    case redEnamel = "06-ember"
    /// Stands for those three in App Icon while any is still to win; never worn.
    case surprise
    // From friends (Invites): locked until enough of them open Opal with
    // your link, and the best friend charm, drawn as it is right now.
    case waxSeal = "11-wax-seal"
    case bracelet = "12-friendship-bracelet"
    case ticket = "13-golden-ticket"
    case yearbook = "14-yearbook"
    case charm
    // For finishing Opal Wrapped (Wrapped.swift).
    case arcade = "15-arcade"
    // A personal thank-you for early feedback, hidden until received.
    case firstEdition = "20-first-edition"

    static let key = "appearance.appIcon"

    /// Shown once yours: a post's icons, and the surprise while any is left.
    @MainActor static var choices: [Self] {
        // Opal ships one icon: upstream's alternates are upstream's marks
        // (TRADEMARKS.md) and are not in this tree (Icon/Alternates).
        Brand.upstreamLinks ? earned : [.original]
    }

    /// Upstream's rule for which of its icons are yours, kept whole and tested
    /// as it was, for the day Opal has alternates of its own.
    @MainActor static var earned: [Self] {
        allCases.filter { style in
            if style == .standard { return Store.development }
            if style == .firstEdition { return style.unlocked }
            if style.halloween { return style.unlocked }
            // Arcade is Opal Wrapped's prize: not shown at all until it is won.
            if style == .arcade { return style.unlocked }
            if PostReward.icons.contains(style) { return style.unlocked }
            if style == .surprise { return !PostReward.icons.allSatisfy(\.unlocked) }
            return true
        }
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return Store.development ? "Dev" : "Default"
        case .standard: return "Default"
        case .surprise: return "Surprise Icon"
        default: return AppIconCatalog(rawValue: rawValue)?.title ?? rawValue
        }
    }

    /// One of Halloween's, which come and go with it.
    var halloween: Bool { [.pumpkin, .ghost, .mummy, .witch].contains(self) }

    /// Where the compiled icons and the charm's halves are: the app's
    /// Resources, or a development build's for a SwiftPM run.
    static var resources: URL? {
        if Bundle.main.bundleIdentifier != nil { return Bundle.main.resourceURL }
        return SourceTree.file("build/Opal.app/Contents/Resources")
    }

    /// Whether this one can be worn: friends' icons only once unlocked.
    @MainActor var unlocked: Bool {
        if let icon = AppIconCatalog(rawValue: rawValue), Store.settings.bool(forKey: icon.grantKey) {
            return true
        }
        if self == .firstEdition { return FirstEdition.owned }
        if self == .arcade { return Wrapped.finished }
        if self == .surprise { return false }
        if halloween { return Halloween.on || Halloween.worn.contains(rawValue) }
        if PostReward.icons.contains(self) { return PostReward.shared.owns(self) }
        return Invites.shared.unlocks(self)
    }

    /// The one worn, as saved.
    static var saved: Self { Store.settings.string(forKey: key).flatMap(Self.init) ?? .original }

    /// An open picker also shows awards that were already visible but locked.
    @MainActor static func sharedSettingsChanged(_ keys: Set<String>) {
        if keys.contains(StoneDraw.pickKey) {
            applySaved()
            announce()
        }
        let palette = !keys.isDisjoint(with: SyncShapes.charmPaletteKeys)
        guard palette || keys.contains(where: { AppIconGrants.icon(for: $0) != nil }) else { return }
        Invites.shared.objectWillChange.send()
        if palette, saved == .charm {
            Self.charm.apply()
            announce()
        }
    }

    /// What a locked one takes, in words under its name.
    @MainActor var takes: String? {
        guard !unlocked else { return nil }
        if self == .charm { return "Comes with a best friend. Joined while you're both in Opal." }
        if self == .arcade { return "For finishing Opal Wrapped." }
        if self == .firstEdition { return "A thank-you for helping shape Opal." }
        if self == .surprise || PostReward.icons.contains(self) { return PostReward.shared.takes }
        guard let need = Invites.ladder.first(where: { $0.style == self })?.friends else { return nil }
        let have = Invites.shared.joined
        return need == 1 ? "Comes with your first friend. They get it too." : "From \(need) friends. \(have) of \(need) so far."
    }

    /// Worn now: saved, put in the Dock and told to the Dock's tile.
    @MainActor func choose() {
        guard unlocked else { return }
        Store.settings.set(rawValue, forKey: Self.key)
        if halloween { Halloween.wore(rawValue) }
        apply()
        Self.announce()
    }

    func image(dark: Bool) -> NSImage? {
        if self == .surprise { return PostReward.surprisePicture(dark: dark) }
        if self == .charm {
            guard let resources = Self.resources else { return nil }
            let charm = Self.charmNow
            return CharmDraw.image(resources: resources, left: charm.left, right: charm.right, apart: charm.apart)
        }
        let relativePath: String
        if self == .original, !dark {
            relativePath = "opal.icns"
        } else {
            let name = self == .original ? "opal-dark" : rawValue + (dark ? "-dark" : "")
            relativePath = "AppIcons/\(name).icns"
        }

        if let resources = Bundle.main.resourceURL,
           let image = NSImage(contentsOf: resources.appendingPathComponent(relativePath)) {
            return image
        }

        // SwiftPM runs have no app bundle. Reuse compiled icon previews if a
        // development build exists, but never show the unmasked source art.
        guard Bundle.main.bundleIdentifier == nil else { return nil }
        guard let resources = SourceTree.file("build/Opal.app/Contents/Resources") else { return nil }
        return NSImage(contentsOf: resources.appendingPathComponent(relativePath))
    }

    @MainActor
    func apply() {
        if self == .original {
            // Nil restores the bundle's Icon Composer icon, including the
            // light, dark, tinted and clear versions chosen by macOS.
            NSApplication.shared.applicationIconImage = Bundle.main.bundleIdentifier == nil
                ? Links.dockIcon() : nil
        } else if let image = image(dark: Self.systemDark) {
            NSApplication.shared.applicationIconImage = image
        }
    }

    /// Tells the Dock's plug-in (DockTile/) the choice changed, so the tile
    /// keeps it once Opal quits: macOS forgets applicationIconImage then.
    static func announce() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("\(id).appIconChanged"), object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Light or dark as macOS is, which the Dock is, not as Opal's own Theme
    /// sets its windows: NSApp's appearance is the Theme's, which a Light
    /// Theme would keep light on a dark Mac.
    static var systemDark: Bool {
        dark(interfaceStyle: UserDefaults.standard.string(forKey: "AppleInterfaceStyle"))
    }

    /// macOS writes "Dark" while dark, Auto included, and nothing while light.
    static func dark(interfaceStyle: String?) -> Bool {
        interfaceStyle?.caseInsensitiveCompare("Dark") == .orderedSame
    }

    /// The Mac turned light or dark, the same note Browser.relook hears.
    static let systemChanged = Notification.Name("AppleInterfaceThemeChangedNotification")

    @MainActor
    static func applySaved() {
        // Opal's own icons come first (StoneIcons). Below is upstream's way,
        // which puts the app's own icon back when nothing else is worn.
        if let image = StoneIcons.dockImage(dark: systemDark) {
            NSApplication.shared.applicationIconImage = image
            return
        }
        let saved = Store.settings.string(forKey: key)
        var choice = saved.flatMap(Self.init) ?? .original
        // An award can arrive with its choice or later in the same sync.
        // Until this device has it, keep the default in the Dock.
        if !choice.unlocked { choice = .original }
        if saved != nil, saved != choice.rawValue {
            Store.settings.set(choice.rawValue, forKey: key)
        }
        choice.apply()
    }
}

extension AppIconStyle {
    /// The Mac turning light or dark, heard once macOS has written it down.
    static var systemChangedLate: AnyPublisher<Notification, Never> {
        DistributedNotificationCenter.default().publisher(for: systemChanged)
            .delay(for: .seconds(0.3), scheduler: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// What the charm is drawn from, as the Dock's tile reads it: each
    /// half's color and whether they are apart (Invites.charmChanged).
    static var charmNow: (left: String, right: String?, apart: Bool) {
        let settings = Store.settings
        return (settings.string(forKey: "invite.charm.left") ?? "mint", settings.string(forKey: "invite.charm.right"),
                settings.bool(forKey: "invite.charm.apart"))
    }

    /// The whole picture the Dock draws, room for its shadow included, read
    /// once a look and drawn at whatever size it is asked for.
    @MainActor private static var kept: [String: NSImage] = [:]
    /// The charm as last drawn, and what it was drawn from.
    @MainActor private static var keptCharm: (from: String, image: NSImage)?

    @MainActor static func picture(_ style: AppIconStyle, dark: Bool) -> NSImage {
        let key = style.rawValue + (dark ? "-dark" : "")
        // The charm is drawn as it is right now: its colors and whether
        // the halves are apart change while Opal runs. Kept until they do:
        // a new image each time it was asked for was drawn again, at its
        // full size on the main thread, in every pass of App Icon's row.
        if style == .charm {
            let charm = charmNow
            let from = "\(charm.left)|\(charm.right ?? "")|\(charm.apart)"
            if let keptCharm, keptCharm.from == from { return keptCharm.image }
            let image = style.image(dark: dark) ?? NSImage()
            keptCharm = (from, image)
            return image
        }
        if let image = kept[key] { return image }
        let image = style.image(dark: dark) ?? NSImage()
        kept[key] = image
        return image
    }
}
