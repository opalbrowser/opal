import SwiftUI

// A tab of Settings as one page (SettingsTab.swift): each page on it a
// section under its name, and the lists and editors as rows that open in a
// sheet over the tab. The sheet is drawn in the pane, not as a window's
// sheet: Settings' own cards and questions stand in windows over the pane
// (SettingsCards), and they stand over this too.

/// Where a page's rows are being drawn.
enum SettingsPlace: Equatable {
    /// A section of this tab's page.
    case tab(SettingsTab)
    /// In the sheet over a tab.
    case sheet
    /// Anywhere else: a probe's own form.
    case alone
}

extension EnvironmentValues {
    @Entry var settingsPlace: SettingsPlace = .alone
    /// The pages drawn as sections of the tab these rows are on: a row
    /// that only leads to one of them is left out, the section being there.
    @Entry var settingsSections: Set<SettingsPage> = []
}

extension SettingsPage {
    /// A sheet page whose row is drawn by the page it is reached from, on
    /// the same tab (Appearance's App icon, General's Backups, AI's Memory),
    /// so the tab draws none of its own for it.
    var rowOnParent: Bool {
        switch self {
        case .bringIn, .backups, .appIcon, .commands, .agentRoutines, .agentMemory, .agentSkills, .credits, .bestFriend,
             .fieldShows, .searchSites, .reading, .notificationSites: return true
        default: return false
        }
    }
}

/// A section's name on a tab, over its rows.
struct SettingsSectionTitle: View {
    let page: SettingsPage

    var body: some View {
        Text(page.title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A page's one switch as the first row of its section: Agents' on AI.
struct SettingsMasterRow: View {
    let page: SettingsPage
    @ObservedObject var model: SettingsModel
    @ObservedObject var prefs: Preferences

    var body: some View {
        if let about = LibrarySettings.master(page, model, prefs) {
            Section {
                SettingsRow(about.title) {
                    Toggle(SettingsWords.text(about.title), isOn: Binding(get: { prefs[keyPath: about.key] }, set: { prefs[keyPath: about.key] = $0 }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }
}

/// The row that opens a list or an editor in a sheet, the same wherever it
/// stands: what it is, how much is in it, its switch where it has one, and
/// Open….
struct SettingsSheetRow: View {
    let page: SettingsPage
    /// The row's own name where it isn't the page's.
    var title: String?
    /// How much it holds or how it is set, as data. Never what it is for.
    let data: String?
    @ObservedObject var model: SettingsModel
    @ObservedObject var prefs: Preferences
    @Environment(\.settingsSpot) private var spot

    var body: some View {
        let title = title.map { SettingsWords.text($0) } ?? page.title
        HStack(alignment: .center, spacing: 10) {
            if let picture = SettingsPicture(list: page) {
                SettingsPictureView(picture: picture)
            } else {
                SettingsCategoryIconView(page: page, side: 28).frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                SettingsText(title, size: 13)
                if let data {
                    Text(data)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let about = LibrarySettings.master(page, model, prefs) {
                Toggle(SettingsWords.text(about.title), isOn: Binding(get: { prefs[keyPath: about.key] }, set: { prefs[keyPath: about.key] = $0 }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .keyTip(SettingsWords.text(about.title))
            }
            SettingsOpenButton(page: page, model: model)
        }
        .settingsAnchor(page.openAnchor)
        // A search's row inside the list lights the list's row until
        // Return opens it.
        .environment(\.settingsSpot, model.spot?.page == page ? page.openAnchor : spot)
    }

    /// How much the list holds, as data: "3 spaces". Nil where there is
    /// nothing to count.
    @MainActor static func summary(_ page: SettingsPage, browser: Browser) -> String? {
        func count(_ n: Int, _ one: String, _ many: String) -> String? {
            n == 0 ? nil : SettingsWords.format(n == 1 ? one : many, [String(n)])
        }
        switch page {
        case .spaces: return browser.prefs.usesSpaces ? count(browser.spaces.count, "%@ space", "%@ spaces") : nil
        case .profiles: return count(browser.profiles.count, "%@ profile", "%@ profiles")
        case .liveFolders: return browser.prefs.usesLiveFolders ? count(LiveFolderSummary.all(in: browser).count, "%@ folder", "%@ folders") : nil
        case .boosts: return count(Boosts.shared.records.count + Userscripts.shared.records.count, "%@ boost", "%@ boosts")
        case .snippets: return count(MailSnippets.shared.all.count, "%@ snippet", "%@ snippets")
        case .fieldShows: return offWords(fieldOff(browser.prefs))
        case .searchSites: return count(Scopes.all.count, "%@ site", "%@ sites")
        case .reading: return ReaderStyle.shared.prefs.spec.name
        case .notificationSites: return count(SiteNotices.sites().count, "%@ site", "%@ sites")
        case .engine: return count(EngineRulesModel.shared.own.count, "%@ site", "%@ sites")
        case .extensions: return count(Extensions.shared.installed.count, "%@ installed", "%@ installed")
        case .backups: return SettingsWords.format("Kept for %@ days", [String(BackupDays.saved.rawValue)])
        case .agentMemory: return browser.prefs.agentsRemember ? count(MemoryShelf.shared.notes.count, "%@ note", "%@ notes") : SettingsWords.text("Off")
        default: return nil
        }
    }

    static func offWords(_ off: Int) -> String? { off == 0 ? nil : SettingsWords.format("%@ off", [String(off)]) }

    /// How many of the Field's rows are switched off, of those its page has
    /// a switch for now.
    @MainActor static func fieldOff(_ prefs: Preferences) -> Int {
        let under = FieldUnder.shared
        var off = FieldSections.shared.off.count + under.off.count
        off += [under.tabs, under.pages, under.commands, !under.firstRow, under.tabAsks].filter { !$0 }.count
        if prefs.engine != .custom, !prefs.searchSuggest { off += 1 }
        if !Hints.shared.suggesting { off += 1 }
        return off + QuickActions.shared.actions.filter { !$0.enabled }.count
    }
}

/// Open…, at the end of a row whose page opens in a sheet.
struct SettingsOpenButton: View {
    let page: SettingsPage
    let model: SettingsModel

    var body: some View {
        Button(SettingsWords.text("Open…")) { model.openSheet(page) }
            .settingsButton()
            .accessibilityLabel(SettingsWords.format("Open %@", [page.title]))
    }
}

/// The sheet over a tab: a bar with Back, the page's name, its tools, its
/// switch and Done, and the page under it.
struct SettingsSheetView<Content: View>: View {
    let page: SettingsPage
    let browser: Browser
    @ObservedObject var model: SettingsModel
    @ObservedObject var prefs: Preferences
    @ViewBuilder let content: Content

    /// VoiceOver comes to the sheet as it opens, not left on the row under it.
    @AccessibilityFocusState private var named: Bool

    static var width: CGFloat { 560 }
    static var height: CGFloat { 640 }
    static var bar: CGFloat { 48 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if model.canSheetBack {
                    Button { model.sheetBack() } label: { Symbol("chevron.left", size: 13, weight: .medium) }
                        .buttonStyle(.opal(.quiet, .regular, icon: .square))
                        .accessibilityLabel(SettingsWords.text("Back"))
                        .keyTip("Back")
                }
                Text(page.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($named)
                Spacer(minLength: 8)
                SettingsPageTools(page: page, browser: browser, model: model)
                if model.opened == nil, let about = LibrarySettings.master(page, model, prefs) {
                    Toggle(SettingsWords.text(about.title), isOn: Binding(get: { prefs[keyPath: about.key] }, set: { prefs[keyPath: about.key] = $0 }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .keyTip(SettingsWords.text(about.title))
                }
                Button(SettingsWords.text("Done")) { model.closeSheet() }
                    .settingsButton(.primary)
            }
            .padding(.horizontal, 16)
            .frame(height: Self.bar)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            content
                .environment(\.settingsPlace, .sheet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Each thing opened in it starts at its top.
                .id("\(page.rawValue)/\(model.opened ?? "")")
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.floating, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1) } // design: a sheet's page runs to its edges under its bar, so no card inset
        .shadow(color: .black.opacity(Double(Shadow.card.opacity)), radius: Shadow.card.radius, y: Shadow.card.y) // design: the card's shadow, on a frame cardFrame() would inset
        .onAppear { named = true }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(page.title)
    }
}
