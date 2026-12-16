import AppKit
import SwiftUI

// Settings in the Library: the list of pages beside the rail, a hairline,
// and the page under a header that holds what Settings' window had in its
// toolbar, back and forward, the page's name once its own has scrolled
// away, the page's switch, and the tools of Shortcuts, Engines for Sites
// and Extensions. The pages, the list and the model are Settings' own
// (SettingsWindow.swift), hosted as they are.

/// What the header says and where it ends: written by the page's hero as it
/// scrolls (SettingsWindow.heroTitle).
@MainActor @Observable
final class LibrarySettingsHead {
    /// The page's name, while its own is out of sight under the header.
    var title: String?
    /// The header's foot, down from the window's top. Written from layout.
    @ObservationIgnored var foot: CGFloat = 0
}

@MainActor
enum LibrarySettings {
    /// The list of pages.
    static let pages: CGFloat = 196
    /// The least a page is drawn in beside the list: narrower, and the list
    /// becomes a menu over the page.
    static let narrowest: CGFloat = 430
    static let header: CGFloat = 48
    /// The page's own edge: the grouped form's.
    static let edge: CGFloat = 20
    static let toolSearchID = NSUserInterfaceItemIdentifier("LibrarySettingsToolSearch")

    /// Whether `width` beside the rail holds the list and a page.
    static func wide(_ width: CGFloat) -> Bool { width >= pages + 1 + narrowest }

    /// The window the cards and questions of Settings hang over.
    private static weak var hung: NSWindow?
    private static var moves: [NSObjectProtocol] = []

    /// The Library at Settings in `browser`'s window, the window in front.
    static func present(in browser: Browser) {
        browser.openLibrary(at: .settings)
        guard let window = BrowserWindows.shared.window(for: browser) else { return }
        if !window.isKeyWindow || !NSApp.isActive {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        guard hung !== window else { return }
        hung = window
        // The page's cards and Settings' own questions stand over the window
        // Settings is in, and keep to it as it moves (SettingsCards).
        SettingsCards.shared.attach(to: window, browser: browser)
        moves.forEach(NotificationCenter.default.removeObserver)
        moves = [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { SettingsCards.shared.place() }
            }
        }
    }

    // MARK: - keys

    /// Editing keys Shortcuts' search keeps; any other press with ⌘, ⌥ or ⌃
    /// while it is focused becomes the query, so ⌘T finds what ⌘T does.
    private static let editing: Set<String> = ["⌘A", "⌘C", "⌘V", "⌘X", "⌘Z", "⇧⌘Z", "⌘⌫", "⌥⌫", "⌃⌫"]

    /// Settings' own keys while it is the section open: ⌘F goes to its
    /// search, ⌘[ and ⌘] walk its pages, and a shortcut pressed in
    /// Shortcuts' search is looked up rather than done.
    static func take(_ event: NSEvent, map: Keymap) -> Bool {
        let settings = SettingsWindow.shared
        guard let model = settings.model, let host = settings.browser?.library.panel?.host else { return false }
        if model.page == .shortcuts, let field = toolSearch(in: host), field.currentEditor() != nil,
           let key = Hotkey(event), !key.flags.intersection([.command, .option, .control]).isEmpty,
           !["←", "→", "↑", "↓", "home", "end"].contains(key.key), !editing.contains(key.text) {
            field.stringValue = key.text
            field.currentEditor()?.selectedRange = NSRange(location: (key.text as NSString).length, length: 0)
            model.shortcutFilters.search = key.text
            return true
        }
        if map.matches(event, .find) {
            settings.focusSearch()
            return true
        }
        if map.matches(event, .back) || map.matches(event, .forward) {
            model.travel(map.matches(event, .back) ? -1 : 1)
            return true
        }
        return false
    }

    // MARK: - what the header shows

    /// The page's one switch, or nil where it has none to show: Agents'
    /// only once there is one to pause, Mail's once there is mail.
    static func master(_ model: SettingsModel, _ prefs: Preferences?) -> (title: String, key: ReferenceWritableKeyPath<Preferences, Bool>)? {
        guard prefs != nil, !ownTools(model), let about = model.page.master else { return nil }
        if model.page == .spaces, model.opened == SpacePlace.new { return nil }
        if model.page.top == .ai, AgentSetupModel.shared.arriving { return nil }
        if model.page == .mail, MailArrival.shows { return nil }
        return about
    }

    /// The pages with tools of their own in the header, and no hero.
    static func ownTools(_ model: SettingsModel) -> Bool {
        model.page == .shortcuts || model.page == .engine || (model.page == .extensions && PageEngineFactory.chromiumEnabled)
    }

    /// Extensions' Import and Add, over its list.
    static func extensionTools(_ model: SettingsModel, _ browser: Browser?) -> (shown: Bool, canImport: Bool, busy: Bool) {
        guard model.page == .extensions, model.opened == nil, PageEngineFactory.chromiumEnabled, let browser,
              #available(macOS 15.4, *) else { return (false, false, false) }
        let native = ChromiumExtensions.of(browser)
        return (true, native.canImportWebKitList(browser), native.busy)
    }

    static func addExtension(_ model: SettingsModel) {
        if #available(macOS 15.4, *) { model.open(extension: ExtensionAdd.Step.arrival.rawValue) }
    }

    static func importExtensions(_ browser: Browser?) {
        guard let browser else { return }
        if #available(macOS 15.4, *) { ChromiumExtensions.of(browser).importWebKitList(browser) }
    }

    // MARK: - found in the panel, for the keys and the probes

    /// The search over the list of pages.
    static func searchField(in view: NSView?) -> NSTextField? {
        guard let view, !view.isHidden else { return nil }
        if let field = view as? NSTextField, field.isEditable, field.identifier != toolSearchID,
           field.placeholderString == SettingsWords.text("Search") { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }

    /// The page's own search in the header.
    static func toolSearch(in view: NSView?) -> NSSearchField? {
        guard let view, !view.isHidden else { return nil }
        if let field = view as? NSSearchField, field.identifier == toolSearchID { return field }
        return view.subviews.lazy.compactMap { toolSearch(in: $0) }.first
    }

    /// A menu's face in the header by its name.
    static func face(_ title: String, in view: NSView?) -> DropAnchor.Anchor? {
        guard let view else { return nil }
        if let anchor = view as? DropAnchor.Anchor, anchor.title == title { return anchor }
        return view.subviews.lazy.compactMap { face(title, in: $0) }.first
    }

    /// How the header's tools stand, for a probe.
    static func toolState(_ model: SettingsModel, in view: NSView?) -> [String: Any] {
        let field = toolSearch(in: view)
        var state: [String: Any] = [
            "searching": field != nil, "focused": field?.currentEditor() != nil,
            "noFocusRing": field?.focusRingType == NSFocusRingType.none, "fieldAttached": field?.window != nil,
        ]
        if model.page == .engine {
            state["adding"] = EngineSiteEditing.shared.draft != nil
        } else {
            state["title"] = LibrarySettingsFilters.title(model.shortcutFilters)
            state["query"] = model.shortcutFilters.search
            state["filterVisible"] = face("Shortcut filters", in: view) != nil
        }
        return state
    }
}

// MARK: - the section

/// Settings beside the rail. The list keeps to the rail's side, so on the
/// right flank it is the page that comes first.
struct LibrarySettingsView: View {
    let browser: Browser
    let right: Bool

    var body: some View {
        if let model = SettingsWindow.shared.model {
            LibrarySettingsLayout(browser: browser, model: model, right: right)
        }
    }
}

private struct LibrarySettingsLayout: View {
    let browser: Browser
    @ObservedObject var model: SettingsModel
    let right: Bool

    var body: some View {
        GeometryReader { room in
            let wide = LibrarySettings.wide(room.size.width)
            HStack(spacing: 0) {
                if wide, !right { list }
                VStack(spacing: 0) {
                    LibrarySettingsHeader(browser: browser, prefs: browser.prefs, model: model, head: SettingsWindow.shared.head)
                    if !wide { LibrarySettingsPicker(model: model) }
                    SettingsDetail(browser: browser, prefs: browser.prefs, model: model)
                }
                if wide, right { list }
            }
        }
        // A card or a question of Settings' own dims it all and holds it
        // still; the card itself is in a window over it (SettingsCards).
        .overlay { SettingsVeil().allowsHitTesting(SettingsCards.shared.up) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
    }

    @ViewBuilder private var list: some View {
        if right { line }
        SettingsSidebar(model: model)
            .frame(width: LibrarySettings.pages)
        if !right { line }
    }

    private var line: some View {
        Rectangle().fill(Palette.hairline).frame(width: 1)
    }
}

/// The list of pages where there is no room for it: a menu of them, and
/// the search, in a row over the page.
private struct LibrarySettingsPicker: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 8) {
            Picker("Page", selection: Binding(get: { model.page.top }, set: { model.pick(.page($0)) })) {
                ForEach(SettingsPage.sidebar, id: \.self) { page in
                    Text(page.title).tag(page)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            GlassSearch(model: model)
        }
        .padding(.horizontal, LibrarySettings.edge)
        .padding(.bottom, 8)
        .onChange(of: model.search) { _, search in
            // As the list does: each key picks out what now answers best.
            guard !search.isEmpty, let best = SettingsResult.search(search).best else { return }
            model.pick(best)
        }
    }
}

// MARK: - the header

/// Over the page: back and forward, the page's name once its hero has gone
/// under, the page's own tools, and its switch at the page's edge.
private struct LibrarySettingsHeader: View {
    let browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var model: SettingsModel
    let head: LibrarySettingsHead
    @ObservedObject private var agents = AgentSetupModel.shared
    @ObservedObject private var mail = MailCenter.shared

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                step("chevron.left", "Back", -1, model.canGoBack)
                step("chevron.right", "Forward", 1, model.canGoForward)
            }
            let said = model.page == .extensions && LibrarySettings.ownTools(model) ? model.page.title : head.title
            Text(said ?? "")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .opacity(said == nil ? 0 : 1)
                .animation(Motion.quick, value: said == nil)
                .accessibilityHidden(said == nil)
            Spacer(minLength: 8)
            tools
            if let about = LibrarySettings.master(model, prefs) {
                Toggle(SettingsWords.text(about.title), isOn: Binding(get: { prefs[keyPath: about.key] }, set: { prefs[keyPath: about.key] = $0 }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .keyTip(SettingsWords.text(about.title))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, LibrarySettings.edge)
        .frame(height: LibrarySettings.header)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { head.foot = $0 }
    }

    private func step(_ name: String, _ title: String, _ by: Int, _ can: Bool) -> some View {
        Button { model.travel(by) } label: { Symbol(name, size: 13, weight: .medium) }
            .buttonStyle(.opal(.quiet, .regular, icon: .square))
            .disabled(!can)
            .accessibilityLabel(title)
            .keyTip(title)
    }

    @ViewBuilder private var tools: some View {
        switch model.page {
        case .shortcuts:
            LibrarySettingsToolSearch(text: Binding(get: { model.shortcutFilters.search }, set: { model.shortcutFilters.search = $0 }),
                                      prompt: "Search by name or alias")
                .frame(minWidth: 90, idealWidth: 220, maxWidth: 220)
            LibrarySettingsFilters(selection: model.shortcutFilters)
            ShortcutPresetTools()
        case .engine:
            LibrarySettingsToolSearch(text: Binding(get: { model.engineSearch.words }, set: { model.engineSearch.words = $0 }),
                                      prompt: "Search sites")
                .frame(minWidth: 90, idealWidth: 220, maxWidth: 220)
            Button("Add Site…") { EngineSiteEditing.shared.open() }
                .settingsButton()
        case .extensions:
            let tools = LibrarySettings.extensionTools(model, browser)
            if tools.shown {
                if tools.canImport {
                    Button("Import") { LibrarySettings.importExtensions(browser) }
                        .settingsButton()
                        .disabled(tools.busy)
                        .keyTip("Import Opal Extensions")
                }
                Button("Add") { LibrarySettings.addExtension(model) }
                    .settingsButton()
                    .disabled(tools.busy)
                    .keyTip("Add Extension")
            }
        default:
            EmptyView()
        }
    }
}

/// A page's own search in the header: the system's search field, its words
/// kept by the page.
private struct LibrarySettingsToolSearch: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: LibrarySettingsToolSearch
        init(_ parent: LibrarySettingsToolSearch) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField, parent.text != field.stringValue { parent.text = field.stringValue }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.identifier = LibrarySettings.toolSearchID
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.placeholderString != prompt { field.placeholderString = prompt }
        if field.stringValue != text { field.stringValue = text }
    }
}

/// Shortcuts' Filters: a face that says what is on, and the list of states
/// and sections under it, each with a box, its icon and how many rows it
/// has. Boxes tick in place and the list stays until Esc or a press beside.
private struct LibrarySettingsFilters: View {
    @ObservedObject var selection: ShortcutFilter.Selection
    @State private var place = DropAnchor.Place()
    @State private var hovering = false

    /// What is on, states first, in the list's order.
    private static func active(_ selection: ShortcutFilter.Selection) -> [(title: String, icon: String)] {
        ShortcutFilter.Modification.allCases.filter(selection.modifications.contains).map { ($0.title, $0.icon) }
            + selection.categories.filter(selection.chosen.contains).map { ($0, ShortcutFilter.icon($0)) }
    }

    static func title(_ selection: ShortcutFilter.Selection) -> String {
        let active = active(selection)
        return active.count > 1 ? "\(active.count) Filters" : active.first?.title ?? "Filters"
    }

    var body: some View {
        let active = Self.active(selection)
        HStack(spacing: 6) {
            Symbol(active.count == 1 ? active[0].icon : "line.3.horizontal.decrease", size: 13)
            Text(Self.title(selection))
                .font(.system(size: 13))
                .lineLimit(1)
            Symbol("chevron.down", size: 8, weight: .semibold) // design: the size of DropMenu's own
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(Palette.ink.opacity(hovering ? 0.1 : 0.05))
        )
        .overlay(DropAnchor(place: place, title: "Shortcut filters", value: Self.title(selection), press: open, hover: { hovering = $0 }))
        .animation(Motion.quick, value: hovering)
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel("Shortcut filters")
        .accessibilityValue(Self.title(selection))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }

    private func open() {
        guard let button = place.view, button.window != nil else { return }
        let counts = selection.counts
        let mods = ShortcutFilter.Modification.allCases
        var lines = mods.enumerated().map { index, value in
            DropList.Line(title: value.title, picture: Glyphs.image(value.icon, side: 16),
                          head: index == 0 ? "Modifications" : nil, checked: selection.modifications.contains(value),
                          count: counts.modifications[value] ?? 0, warns: value == .conflict)
        }
        let all = selection.categories
        let parts: [(String, [String])] = [
            ("Browser", all.filter { !$0.hasPrefix("Mail") && $0 != "Snippets" && counts.extensions[$0] == nil }),
            ("Mail", all.filter { $0.hasPrefix("Mail") || $0 == "Snippets" }),
            ("Extensions", all.filter { counts.extensions[$0] != nil }),
        ]
        var titles: [String] = []
        for (head, titlesInPart) in parts {
            for (index, title) in titlesInPart.enumerated() {
                var picture = Glyphs.image(ShortcutFilter.icon(title), side: 16)
                if #available(macOS 15.4, *), let id = counts.extensions[title],
                   let icon = Extensions.here.icon(for: id, side: 16)?.copy() as? NSImage {
                    // The loader's resolution hint doesn't set the image's logical size.
                    icon.size = NSSize(width: 16, height: 16)
                    picture = icon
                }
                lines.append(DropList.Line(title: title, picture: picture, head: index == 0 ? head : nil,
                                           checked: selection.chosen.contains(title), count: counts.categories[title] ?? 0))
                titles.append(title)
            }
        }
        let list = DropList(options: lines, chosen: 0, divideBefore: nil, inset: 8, searchWords: "Search\u{2026}",
                            alwaysSearch: true, tallest: 520)
        list.ticked = { [selection] on in
            selection.modifications = Set(on.filter { $0 < mods.count }.map { mods[$0] })
            selection.chosen = Set(on.filter { $0 >= mods.count }.map { titles[$0 - mods.count] })
        }
        DropPopup.show(list, under: button, width: 300, trailing: true) { _ in }
    }
}
