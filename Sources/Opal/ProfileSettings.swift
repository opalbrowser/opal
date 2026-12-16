import AppKit
import SwiftUI

// Settings › Profiles: every profile with the spaces in it, and a page for
// each where it is renamed, its spaces moved, its sites signed out and the
// profile deleted. What the pages say is worked out in ProfilePages, which
// the tests read without a window; the views below only draw it.
//
// The list's rows, with a profile's spaces under its name, and the name
// card with "Work" in gray and Create, follow the earlier Opal's
// (search/Sources/Search/Profiles.swift, MIT); "1 space" counting and a new
// profile landing on its own page follow Vane's (vane/Sources/Vane/
// Profiles.swift, MIT); the chips for a profile's spaces follow lilo's
// card (lilo/Lilo/Profiles, MIT). Modeled on them, nothing copied.

// MARK: - what the pages say

enum ProfilePages {
    struct Chip: Equatable, Identifiable {
        let id: UUID
        let name: String
        let icon: String
    }

    /// One profile in the list.
    struct Row: Equatable, Identifiable {
        let id: UUID
        let name: String
        let count: String
        let chips: [Chip]
    }

    /// Somewhere a space can move to.
    struct Move: Equatable {
        let title: String
        let id: UUID
    }

    /// What a profile's page lists under "Kept in this profile".
    enum Kept: Equatable {
        case signIns, history, extensions, boosts
    }

    /// The values a profile menu sends that are not a profile's id.
    static let new = "new"
    static let manage = "manage"

    static func rows(_ listed: [Profiles.Listed]) -> [Row] {
        listed.map { profile in
            Row(id: profile.id, name: profile.name, count: Profiles.count(profile.spaces.count),
                chips: profile.spaces.map { Chip(id: $0.id, name: $0.name, icon: $0.icon) })
        }
    }

    /// Every profile but the one the space is in.
    static func moves(for space: UUID, in listed: [Profiles.Listed]) -> [Move] {
        listed.filter { profile in !profile.spaces.contains { $0.id == space } }
            .map { Move(title: $0.name, id: $0.id) }
    }

    /// Never the first: Mail and every space without its own sign-ins use it.
    static func canDelete(_ profile: Profiles.Listed) -> Bool { !profile.isFirst }

    /// History, extensions and boosts are reached through a space: with
    /// none in the profile there is nothing to open them on.
    static func kept(_ profile: Profiles.Listed) -> [Kept] {
        profile.spaces.isEmpty ? [.signIns] : [.signIns, .history, .extensions, .boosts]
    }

    /// "Pages visited in Work and Clients."
    static func visited(in spaces: [String]) -> String {
        guard let last = spaces.last else { return "Pages visited in this profile." }
        let before = spaces.dropLast().joined(separator: ", ")
        return "Pages visited in " + (before.isEmpty ? last : before + " and " + last) + "."
    }

    static let erased = "Its sign-ins and extensions are erased from this Mac a day later."

    /// What the Delete card says before it is pressed, and the question after.
    static func deletion(_ profile: Profiles.Listed, first: String) -> String {
        profile.spaces.isEmpty ? erased : "Its spaces move to \(first). " + erased
    }

    static func question(deleting profile: Profiles.Listed, first: String) -> Question {
        Question(title: "Delete the \(profile.name) profile?", detail: deletion(profile, first: first),
                 glyph: "person.crop.circle.badge.minus", yes: "Delete Profile", danger: true, place: .settings)
    }

    static func question(signingOut profile: Profiles.Listed) -> Question {
        Question(title: "Sign out of every site in \(profile.name)?",
                 detail: "This clears \(profile.name)'s cookies and site data on this Mac. Its history and extensions stay.",
                 glyph: "person.badge.key", yes: "Sign Out", danger: true, place: .settings)
    }

    static func question(moving space: Space, to name: String, well: SpaceWell? = nil) -> Question {
        Question(title: "Move \(space.name) to \(name)?",
                 detail: "Its tabs, pins and look stay. Its sign-ins, extensions and history become \(name)'s.",
                 glyph: "person.crop.circle", space: well, yes: "Move", place: .settings)
    }

    /// A new profile's name: on its own, or for a space that moves into it.
    static func question(naming field: Question.Field, for space: Space?, well: SpaceWell? = nil) -> Question {
        guard let space else {
            return Question(title: "New Profile", detail: "It starts signed out of every site, with no extensions.",
                            glyph: "person.crop.circle.badge.plus", yes: "Create", place: .settings, field: field)
        }
        return Question(title: "Move \(space.name) to a new profile?",
                        detail: "Its tabs, pins and look stay. It starts signed out of every site, with no extensions.",
                        glyph: "person.crop.circle.badge.plus", space: well, yes: "Move", place: .settings, field: field)
    }

    // MARK: a space's Profile menu

    struct MenuLine: Equatable {
        let title: String
        let value: String
        let checked: Bool
    }

    /// Every profile, the space's own checked; then the two ways on. A
    /// space not made yet with no profile chosen gets one made with it.
    static func menu(chosen: UUID?, in listed: [Profiles.Listed]) -> [MenuLine] {
        listed.map { MenuLine(title: $0.name, value: $0.id.uuidString, checked: $0.id == chosen) } + [
            MenuLine(title: "New Profile…", value: new, checked: chosen == nil),
            MenuLine(title: "Manage Profiles…", value: manage, checked: false),
        ]
    }

    /// What the menu says closed.
    static func face(chosen: UUID?, in listed: [Profiles.Listed]) -> String {
        listed.first { $0.id == chosen }?.name ?? "New profile"
    }

    // MARK: asked and done

    /// A space sent to a profile from a menu: `value` a profile's id, or
    /// `new` for one made now and named in the card. Asked first, since
    /// the space is signed in or out of everything and its tabs open again.
    @MainActor @discardableResult
    static func move(_ space: Space, to value: String, browser: Browser) async -> Bool {
        let from = space.profileID
        let well = space.well(browser.prefs)
        /// Still there, and where it was, once the card is answered.
        func standing() -> Bool { browser.spaces.first { $0.id == space.id }?.profileID == from }
        if value == new {
            let field = Question.Field(Profiles.freeName(space.name, taken: browser.profiles.map(\.name)), prompt: "Work")
            guard await Questions.shared.ask(question(naming: field, for: space, well: well)), standing(),
                  let made = browser.makeProfile(named: field.trimmed) else { return false }
            return browser.moveSpace(space.id, toProfile: made)
        }
        guard let target = UUID(uuidString: value), target != from,
              let name = browser.profiles.first(where: { $0.id == target })?.name,
              await Questions.shared.ask(question(moving: space, to: name, well: well)), standing() else { return false }
        return browser.moveSpace(space.id, toProfile: target)
    }

    /// Sign Out…: asked, then every site's cookies and data cleared.
    @MainActor @discardableResult
    static func signOut(_ profile: Profiles.Listed, browser: Browser) async -> Bool {
        guard await Questions.shared.ask(question(signingOut: profile)) else { return false }
        browser.signOut(profile: profile.id)
        return true
    }

    /// Delete…: asked, then its spaces moved and its store put on the day's list.
    @MainActor
    static func delete(_ profile: Profiles.Listed, browser: Browser) async -> Bool {
        let first = browser.profiles.first?.name ?? "Personal"
        guard await Questions.shared.ask(question(deleting: profile, first: first)) else { return false }
        return browser.deleteProfile(profile.id)
    }

    /// New Profile…: named in the card, made, and its id handed back.
    @MainActor
    static func make(browser: Browser) async -> UUID? {
        let field = Question.Field("", prompt: "Work")
        guard await Questions.shared.ask(question(naming: field, for: nil)) else { return nil }
        return browser.makeProfile(named: field.trimmed)
    }
}

// MARK: - the list

struct ProfilesPage: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var model: SettingsModel

    /// The names file, read when the page comes up and when it changes:
    /// not on every drawing.
    @State private var saved = Profiles.saved()

    var body: some View {
        Group {
            if let opened = model.opened {
                // Its own state for each profile's page, never the last one's.
                ProfilePage(browser: browser, prefs: prefs, model: model, id: UUID(uuidString: opened), saved: saved)
                    .id(opened)
            } else {
                PageHero(page: .profiles)
                    .settingsAnchor("profiles")
                Section {
                    ForEach(ProfilePages.rows(Profiles.listed(browser.spaces, saved: saved))) { row in
                        ProfileListRow(row: row, color: color) { model.open(profile: row.id.uuidString) }
                    }
                    NewProfileRow {
                        Task { @MainActor in
                            if let made = await ProfilePages.make(browser: browser) { model.open(profile: made.uuidString) }
                        }
                    }
                    .settingsAnchor("new-profile")
                } footer: {
                    SettingsNote("A new profile starts signed out of every site. To change which profile a space uses, open the space in Spaces.")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Profiles.changed).receive(on: RunLoop.main)) { _ in
            saved = Profiles.saved()
        }
    }

    private func color(_ space: UUID) -> SpacePaint {
        browser.spaces.first { $0.id == space }?.paint ?? SpacePaint(prefs)
    }
}

/// A profile: its name, how many spaces, and each of them on its color.
private struct ProfileListRow: View {
    let row: ProfilePages.Row
    let color: (UUID) -> SpacePaint
    let open: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.name).fontWeight(.medium).lineLimit(1)
                        Text(row.count).font(.callout).foregroundStyle(.secondary)
                    }
                    if !row.chips.isEmpty {
                        ChipFlow(spacing: 6) {
                            ForEach(row.chips) { chip in
                                SpaceChip(chip: chip, color: Color(nsColor: color(chip.id).color(dark: scheme == .dark)))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingsChevron()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.name)
        .accessibilityValue(([row.count] + row.chips.map(\.name)).joined(separator: ", "))
        .accessibilityHint(SettingsWords.format("Opens %@", [row.name]))
    }
}

private struct SpaceChip: View {
    let chip: ProfilePages.Chip
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            SpaceMark(icon: chip.icon, size: 10)
            Text(chip.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .padding(.horizontal, 9) // design: the approved picture's chip, nine in from each end
        .frame(height: 22) // design: the approved picture's chip
        .background(color, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
    }
}

/// Chips in a line, onto the next when the row is full.
private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = place(subviews, in: width)
        return CGSize(width: width.isFinite ? width : rows.wide, height: rows.tall)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = place(subviews, in: bounds.width)
        for (subview, at) in zip(subviews, rows.points) {
            subview.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), proposal: ProposedViewSize(width: min(bounds.width, subview.sizeThatFits(.unspecified).width), height: nil))
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> (points: [CGPoint], wide: CGFloat, tall: CGFloat) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, wide: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            wide = max(wide, x - spacing)
        }
        return (points, wide, y + line)
    }
}

/// The way to a new one, under the last: as Add Space is.
private struct NewProfileRow: View {
    let act: () -> Void

    var body: some View {
        Button(action: act) {
            HStack(spacing: 10) {
                Symbol("plus", size: 11)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.06), in: Circle())
                Text(SettingsWords.text("New Profile…"))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .benchSpot("profile-new")
    }
}

// MARK: - one profile

private struct ProfilePage: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var model: SettingsModel
    let id: UUID?
    /// The names file as the list last read it.
    let saved: [BrowsingProfile]

    @State private var name = ""
    @FocusState private var naming: Bool
    @Environment(\.colorScheme) private var scheme

    private var listed: [Profiles.Listed] { Profiles.listed(browser.spaces, saved: saved) }
    private var profile: Profiles.Listed? { listed.first { $0.id == id } }

    var body: some View {
        if let profile {
            Section {} header: {
                Text(profile.name)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .textCase(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            Section {
                SettingsRow("Name") {
                    TextField(SettingsWords.text("Name"), text: $name, prompt: Text(profile.name))
                        .labelsHidden()
                        .frame(width: 180)
                        .focused($naming)
                        .onSubmit { rename(profile) }
                        .benchSpot("profile-name")
                }
                .settingsAnchor("profile-name")
            }
            .onAppear { name = profile.name }
            .onDisappear { rename(profile) }
            // Out of the field, the name is kept; one that changed under
            // it, on another Mac, is shown.
            .onChange(of: naming) { _, inside in if !inside { rename(profile) } }
            .onChange(of: profile.name) { _, now in if !naming { name = now } }
            if profile.spaces.isEmpty {
                Section { SettingsNote("No space uses this profile. Pick it from a space's Profile menu.") }
            } else {
                Section {
                    ForEach(profile.spaces) { space in spaceRow(space) }
                } header: {
                    Text(SettingsWords.text("Spaces in this profile")).settingsAnchor("profile-spaces")
                } footer: {
                    SettingsNote("A space that moves keeps its tabs, pins and look. Its sign-ins, extensions and history become the other profile's.")
                }
            }
            Section {
                ForEach(ProfilePages.kept(profile), id: \.self) { kept in keptRow(kept, profile) }
            } header: {
                Text(SettingsWords.text("Kept in this profile"))
            }
            if ProfilePages.canDelete(profile) {
                Section {
                    SettingsRow("Delete this profile", detail: ProfilePages.deletion(profile, first: listed.first?.name ?? "Personal")) {
                        // The red of what cannot be undone, as a space's Delete… is.
                        Button("Delete…") { delete(profile) }
                            .buttonStyle(.opal(.secondary, .regular, tint: ButtonCSS.danger))
                            .benchSpot("profile-delete")
                    }
                    .settingsAnchor("profile-delete")
                }
            }
        } else {
            // Deleted, here or on another Mac, while its page was up.
            Section { SettingsNote("This profile is gone.") }
        }
    }

    // MARK: its spaces

    private func spaceRow(_ space: Space) -> some View {
        let paint = space.paint ?? SpacePaint(prefs)
        var options = ProfilePages.moves(for: space.id, in: listed).map { DropOption(title: $0.title, value: $0.id.uuidString) }
        options.append(DropOption(title: "New Profile…", value: ProfilePages.new))
        return HStack(spacing: 10) {
            SpaceMark(icon: space.icon, size: 12)
                .frame(width: 24, height: 24)
                .background(Color(nsColor: paint.color(dark: scheme == .dark)), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            Text(space.name).lineLimit(1)
            Spacer(minLength: 8)
            DropMenu("Move \(space.name) to", options: options, selection: Binding(
                get: { "" },
                set: { value in Task { @MainActor in await ProfilePages.move(space, to: value, browser: browser) } }
            ), divideBefore: options.count > 1 ? ProfilePages.new : nil, trailing: true, faceTitle: SettingsWords.text("Move to"))
            .fixedSize()
        }
    }

    // MARK: what it keeps

    @ViewBuilder
    private func keptRow(_ kept: ProfilePages.Kept, _ profile: Profiles.Listed) -> some View {
        switch kept {
        case .signIns:
            FeatureRow("Sign-ins and cookies", icon: "key", tint: .systemBlue,
                       detail: "Signing out clears this profile's cookies and site data on this Mac.") {
                Button("Sign Out…") { signOut(profile) }
                    .buttonStyle(.opal(.secondary, .regular, tint: ButtonCSS.danger))
                    .benchSpot("profile-sign-out")
            }
            .settingsAnchor("profile-sign-ins")
        case .history:
            FeatureRow("History", icon: "clock", tint: .systemOrange, detail: ProfilePages.visited(in: profile.spaces.map(\.name)),
                       open: { history(profile) }) { SettingsChevron() }
        case .extensions:
            further(.extensions, detail: "Installed for this profile's spaces only.") {
                model.extensionsSpace = profile.spaces.first?.id
                model.go(.extensions)
            }
        case .boosts:
            further(.boosts, detail: "Site changes kept for this profile's spaces.") {
                model.boostsSpace = profile.spaces.first?.id
                model.go(.boosts)
            }
        }
    }

    /// A row that opens another Settings page on this profile, dressed as
    /// that page.
    private func further(_ page: SettingsPage, detail: String, open: @escaping () -> Void) -> some View {
        var row = FeatureRow(page.title, icon: page.icon, tint: page.tint ?? .systemGray, detail: detail, open: open) { SettingsChevron() }
        row.pen = page
        return row
    }

    /// The Library's History, on this profile's pages.
    private func history(_ profile: Profiles.Listed) {
        let list = browser.library.history
        // Come up once, so the window's own profile is not picked over
        // this one as the section first appears.
        list.start(in: browser.spaceID)
        list.pick(profile: profile.id)
        browser.openLibrary(at: .history)
    }

    // MARK: done to it

    private func rename(_ profile: Profiles.Listed) {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { name = profile.name; return }
        guard typed != profile.name else { return }
        browser.renameProfile(profile.id, to: typed)
    }

    private func signOut(_ profile: Profiles.Listed) {
        Task { @MainActor in await ProfilePages.signOut(profile, browser: browser) }
    }

    private func delete(_ profile: Profiles.Listed) {
        Task { @MainActor in
            if await ProfilePages.delete(profile, browser: browser) { model.leave(profile.id.uuidString, to: .profiles) }
        }
    }
}
