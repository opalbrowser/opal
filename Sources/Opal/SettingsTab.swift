import AppKit

// Settings in nine tabs
// (docs/superpowers/specs/2026-12-17-settings-tabs-design.md). A tab is one
// scrolling page: each `SettingsPage` on it is a section, or a row that
// opens the page in a sheet over the tab. Pages keep their names, so every
// link, search row and agent action that names a page still lands on it.

/// One line of Settings' list.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, browsing, ai, privacy, sync, shortcuts, extensions, about

    var id: String { rawValue }

    /// Its sections, in the order they are drawn.
    var pages: [SettingsPage] {
        switch self {
        case .general: return [.general, .smallWindow, .bringIn, .backups]
        case .appearance: return [.appearance, .tabs, .appIcon]
        case .browsing: return [.spaces, .profiles, .liveFolders, .boosts, .snippets, .search, .fieldShows, .searchSites, .websites, .reading, .notificationSites]
        case .ai: return [.ai, .models, .whileYouBrowse, .agents, .siteButtons, .assistants, .commands, .agentRoutines, .agentMemory, .agentSkills]
        case .privacy: return [.privacy, .passwords, .autofill, .history]
        case .sync: return [.sync]
        case .shortcuts: return [.shortcuts]
        case .extensions: return [.extensions, .developers, .engine]
        case .about: return [.about, .inviteFriends, .experimental, .credits, .bestFriend]
        }
    }

    var title: String { SettingsWords.text(englishTitle) }

    /// Stable English text remains a search alias in every language.
    var englishTitle: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .browsing: return "Browsing"
        case .ai: return "AI"
        case .privacy: return "Privacy"
        case .sync: return "Sync"
        case .shortcuts: return "Shortcuts"
        case .extensions: return "Extensions"
        case .about: return "About"
        }
    }

    /// The page whose tile the tab wears in the list.
    var lead: SettingsPage { self == .browsing ? .websites : pages[0] }

    /// The sections there are now: a page that is not available hides its own.
    var shownPages: [SettingsPage] { pages.filter(\.available) }

    /// A tab with nothing to show is left out of the list.
    var available: Bool { !shownPages.isEmpty }

    static var shown: [SettingsTab] { allCases.filter(\.available) }

    /// The section the tab opens on: its first that is drawn on the tab.
    var first: SettingsPage { shownPages.first { !$0.inSheet } ?? shownPages.first ?? pages[0] }

    /// What stands at the head of its page, a list's row where the lists
    /// lead (Browsing): the section to show for the tab itself, picked.
    var top: SettingsPage { shownPages.first ?? pages[0] }
}

extension SettingsPage {
    private static let homes: [SettingsPage: SettingsTab] = {
        var found: [SettingsPage: SettingsTab] = [:]
        for tab in SettingsTab.allCases { for page in tab.pages { found[page] = tab } }
        return found
    }()

    /// The tab the page is a section of.
    var tab: SettingsTab { Self.homes[self] ?? .general }

    /// A list or an editor: a row on its tab that opens the page in a sheet.
    var inSheet: Bool {
        switch self {
        case .bringIn, .backups, .appIcon, .searchSites, .notificationSites, .spaces, .profiles, .liveFolders, .boosts, .snippets,
             .commands, .agentRoutines, .agentMemory, .agentSkills, .extensions, .engine, .credits, .bestFriend, .fieldShows, .reading:
            return true
        default:
            return false
        }
    }

    /// What its section wears on the tab, for the tab to scroll to.
    var sectionAnchor: String { "section-" + rawValue }
}

extension SettingsPage {
    /// The row a list is opened from where the page it is reached from
    /// draws it (`rowOnParent`): what a search's row inside the list lights
    /// and scrolls to while the list is closed.
    var rowAnchor: String? {
        switch self {
        case .bringIn: return "bring-in"
        case .backups: return "backups"
        case .appIcon: return "app-icon"
        case .commands: return "ai-commands"
        case .agentRoutines: return "agents-routines"
        case .agentMemory: return "agents-memory"
        case .agentSkills: return "agents-skills"
        case .credits: return "credits"
        case .bestFriend: return "best-friend"
        case .reading: return "reading-mode"
        default: return nil
        }
    }

    /// What the row that opens the page wears, whoever draws it.
    var openAnchor: String { (rowOnParent ? rowAnchor : nil) ?? sectionAnchor }
}

extension SettingsTab {
    /// How AI's way in shows while no plan is connected.
    enum AIWay: Equatable {
        /// Not at all: the tab is its sections.
        case none
        /// At the head of the tab, the open sections after it.
        case leads
        /// The whole tab: Connect, once begun, until it is done.
        case whole
    }

    /// `page`: the one asked for. `shown`: the sections open without a plan
    /// (`aiPages`). `aiShows`: whether AI's own rows are among them.
    static func aiWay(page: SettingsPage, arriving: Bool, connecting: Bool, aiShows: Bool, shown: [SettingsPage]) -> AIWay {
        guard arriving else { return .none }
        if connecting { return .whole }
        // Nothing of AI's own to set, or a page that needs a plan (Agents).
        return !aiShows || (page != .ai && !shown.contains(page)) ? .leads : .none
    }
}
