import AppKit
import SwiftUI

// The New Space panel, in the column's place (G5): what Settings › Spaces'
// New Space page asks, on the same model (SpaceForm) and with the same
// controls (IconPicker, LookPicker, DropMenu, EngineField), laid out as the
// approved boards have it (design-newspace). The page is never covered or
// dimmed: the panel stands where the column's rows were, between the
// lights and the foot.
//
// It comes from the swipe past the last space (SpaceAddSwipe.swift) and
// from every New Space… there was: the foot's plus, the space menu, the
// tray's last row. Where there is no docked column to put it in, those
// still open Settings › Spaces' page.

/// Over the column: the hint while two fingers bring it, the panel once
/// they let go far enough. Only this reads how far the fingers are.
struct SpaceAddLayer: View {
    @ObservedObject private var browser: Browser
    @ObservedObject private var add: SpaceAdd
    @ObservedObject private var prefs: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.tone) private var tone

    init(browser: Browser) {
        _browser = ObservedObject(wrappedValue: browser)
        _add = ObservedObject(wrappedValue: SpaceAdd.of(browser))
        _prefs = ObservedObject(wrappedValue: browser.prefs)
    }

    var body: some View {
        ZStack {
            if add.hinting {
                SpaceAddHint(fill: add.fill, ready: add.ready)
                    .transition(.opacity)
            }
            if let form = add.form {
                NewSpacePanel(browser: browser, prefs: prefs, add: add, form: form)
                    // Its words in the ink of the color the window wears
                    // for the draft, the column's own until it wears one.
                    .toned(add.tone ?? tone)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Under the lights, over the foot.
        .padding(.top, Metrics.strip)
        .padding(.bottom, SideBar.footHeight)
        // The draft belongs to the column as it stood: another space on
        // screen, the Library over it, or the column put away drops it.
        .onChange(of: browser.spaceID) { _, _ in add.cancel() }
        .onChange(of: add.available) { _, can in if !can { add.cancel() } }
        // On a color or off it, light or dark: what the window wears of
        // the draft follows, once the app is in the new look.
        .onChange(of: prefs.backdrop) { _, _ in add.looked() }
        .onChange(of: scheme) { _, _ in DispatchQueue.main.async { add.looked() } }
    }
}

/// The column's own rows and its address, out of sight while the panel
/// stands in their place.
struct SpaceAddHush: ViewModifier {
    @ObservedObject var add: SpaceAdd

    func body(content: Content) -> some View {
        content
            .opacity(add.isOpen ? 0 : 1)
            .allowsHitTesting(!add.isOpen)
            .accessibilityHidden(add.isOpen)
            .animation(LibraryMotion.reduced ? nil : Motion.settle, value: add.isOpen)
    }
}

/// The hint that comes in from the column's edge with the fingers: a ring
/// round a plus that fills as they go, full and solid once letting go
/// makes the panel.
struct SpaceAddHint: View {
    let fill: CGFloat
    let ready: Bool

    /// The ring's line, and its box: the boards' 21 point circle.
    private static let line: CGFloat = 3
    private static let box: CGFloat = 45

    var body: some View {
        GeometryReader { room in
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(ready ? Color.accentColor : Color.clear)
                    Circle().strokeBorder(Color.accentColor.opacity(0.22), lineWidth: Self.line)
                    Circle().inset(by: Self.line / 2)
                        .trim(from: 0, to: fill)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Symbol("plus", size: 16, weight: .semibold)
                        .foregroundStyle(ready ? Color.white : Color.accentColor)
                }
                .frame(width: Self.box, height: Self.box)
                Text(ready ? "Release to create" : "New Space")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            // With Reduce Motion it does not travel: where it would rest.
            .position(x: room.size.width - SpaceAddSwipe.hintCenter(LibraryMotion.reduced ? 1 : fill),
                      y: room.size.height / 2)
            .opacity(SpaceAddSwipe.hintFade(fill))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The space being made, after the spaces in the foot: a hollow dot.
struct SpaceAddDot: View {
    let width: CGFloat

    var body: some View {
        Circle()
            .strokeBorder(Color.accentColor, lineWidth: 1.5)
            .frame(width: 7, height: 7)
            .frame(width: width, height: Door.side)
            .accessibilityLabel("New space")
    }
}

/// Escape and Return while the panel is open, asked by the window's key
/// monitor (ContentView.take) after the Library's.
@MainActor
enum NewSpaceKeys {
    static func take(_ event: NSEvent, browser: Browser) -> Bool {
        guard event.type == .keyDown else { return false }
        let add = SpaceAdd.of(browser)
        // Only the panel's own window: a menu or a picker over it has its keys.
        guard add.isOpen, let window = event.window, window === BrowserWindows.shared.window(for: browser) else { return false }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        // The page is not covered: keys typed into it are the page's.
        if let page = browser.active?.builtPage, let view = window.firstResponder as? NSView, view.isDescendant(of: page) { return false }
        // A name still being composed keeps its keys.
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        switch event.keyCode {
        case 53:
            if !event.isARepeat { add.cancel() }
            return true
        case 36, 76:
            if !event.isARepeat { add.create() }
            return true
        default:
            return false
        }
    }
}

struct NewSpacePanel: View {
    let browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var add: SpaceAdd
    @ObservedObject var form: SpaceForm

    @FocusState private var naming: Bool
    @State private var picking = false
    @State private var looking = false
    @Environment(\.tone) private var tone

    /// The five colors one press away: the boards' blue, coral, green,
    /// violet and amber, in this browser's own swatches.
    static let quick: [Swatch] = [.sky, .coral, .sage, .lavender, .peach]

    private var plate: Color { Palette.wash(on: tone) }
    private var muted: Color { Palette.muted(on: tone) }
    private var shownName: String { form.name.isEmpty ? add.offeredName : form.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            head
            name
            look
            choices
            Spacer(minLength: 0)
            foot
        }
        .padding(.horizontal, CardFrame.inset)
        .padding(.top, 4) // design: the boards' air under the lights
        .padding(.bottom, 6) // design: the boards' air over the foot
        .contentShape(Rectangle())
        .onAppear { DispatchQueue.main.async { naming = true } }
        // Escape is the window's key monitor's (NewSpaceKeys): an exit
        // command here was also given the Escape that closes a picker
        // over the panel, and dropped the draft with it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New Space")
    }

    // MARK: the head, the name

    private var head: some View {
        HStack(spacing: 8) {
            Text("New Space")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
            Button { add.cancel() } label: {
                Symbol("xmark", size: 10, weight: .semibold)
                    .foregroundStyle(muted)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Cancel")
            .benchSpot("newspace-close")
        }
    }

    private var name: some View {
        HStack(spacing: 8) {
            Button { picking.toggle() } label: {
                SpaceMark(icon: form.icon, size: 18)
                    .frame(width: CardFrame.well, height: CardFrame.well)
                    .background(plate, in: RoundedRectangle(cornerRadius: Radius.surface, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Choose an icon")
            .benchSpot("newspace-icon")
            .popover(isPresented: $picking, arrowEdge: .trailing) {
                // Settings › Spaces' own picker: this space's offered first.
                IconPicker(mark: form.icon, space: offered, pick: { mark in
                    guard let mark else { return }
                    form.icon = mark
                    form.iconByHand = true
                    picking = false
                }, close: { picking = false })
            }
            TextField("Name", text: $form.name, prompt: Text(add.offeredName))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(Palette.ink)
                .focused($naming)
                .padding(.horizontal, CardFrame.inset)
                .frame(height: CardFrame.well)
                .background(plate, in: RoundedRectangle(cornerRadius: Radius.surface, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.surface, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: naming ? 2 : 0)
                }
                .onSubmit { add.create() }
                // The emoji and the color follow the name until either is
                // picked by hand, as in Settings.
                .onChange(of: form.name) { _, _ in form.heard() }
                .accessibilityLabel("Name")
                .accessibilityIdentifier("newspace-name")
        }
    }

    private var offered: [String] {
        var seen = Set<String>()
        let guess = SpaceDraft.guess(form.name)
        return ([form.icon] + guess.more + Spaces.icons + SpaceDraft.all).filter { seen.insert($0).inserted }.prefix(42).map { $0 }
    }

    // MARK: the look

    private var look: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Look")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(muted)
            // As drawn where there is room; closer in a narrower column.
            ViewThatFits(in: .horizontal) {
                dots(side: 28, gap: 10)
                dots(side: 26, gap: 6)
                dots(side: 22, gap: 4)
            }
            .padding(.leading, 3) // design: the boards' inset of the row of colors
        }
    }

    /// One of the five is the look: picked, and nothing over it.
    private func wears(_ swatch: Swatch) -> Bool {
        add.chosen && form.swatch == swatch && form.colors.isEmpty
    }

    private func dots(side: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(Self.quick, id: \.self) { swatch in
                Button {
                    form.swatch = swatch
                    form.colors = []
                    form.swatchByHand = true
                } label: {
                    SwatchDot(swatch: swatch, ownPicked: false, custom: form.custom, dark: false)
                        .frame(width: side, height: side)
                        .overlay { ring(on: wears(swatch)) }
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(swatch.title)
                .accessibilityAddTraits(wears(swatch) ? .isSelected : [])
                .benchSpot("newspace-swatch-\(swatch.rawValue)")
            }
            // The rest: the look card's own controls, color and texture.
            let other = add.chosen && !Self.quick.contains { wears($0) }
            Button { looking = true } label: {
                Group {
                    if other {
                        LookDot(swatch: form.swatch, custom: form.custom, colors: form.colors)
                    } else {
                        SwatchDot(swatch: .custom, ownPicked: false, custom: form.custom, dark: false)
                            .mask { Circle().strokeBorder(lineWidth: side * 5 / 28) }
                    }
                }
                .frame(width: side, height: side)
                .overlay { ring(on: other) }
                .contentShape(Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("More colors and texture")
            .benchSpot("newspace-look")
            .background {
                LookPicker(paint: Binding(get: { form.paint }, set: { form.paint = $0 }),
                           named: Spaces.isEmoji(form.icon) ? "\(form.icon) \(shownName)" : shownName,
                           asked: $looking, dotless: true)
            }
        }
    }

    /// The ring a picked color wears, a hair off the dot. The boards draw
    /// it in the dot's own color, deeper than the column's tint of it;
    /// here the column wears the swatch itself, so the ring is the ink's,
    /// which shows on every one of them.
    @ViewBuilder private func ring(on: Bool) -> some View {
        if on {
            Circle().strokeBorder(Palette.strong(on: tone), lineWidth: 2).padding(-4) // design: the boards' ring, two points off the dot
        }
    }

    // MARK: search, sign-ins, downloads

    /// Each choice's name and its menu on one line, as drawn, where every
    /// one of them fits; in a narrower column all three menus under their
    /// names, so the card reads one way.
    private var choices: some View {
        ViewThatFits(in: .horizontal) {
            card(stacked: false)
            card(stacked: true)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, CardFrame.inset)
        .background(plate, in: RoundedRectangle(cornerRadius: Radius.surface, style: .continuous))
    }

    private func card(stacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Search with", stacked: stacked) { searchMenu }
            if form.search == Engine.custom.rawValue {
                EngineField(text: Binding(get: { form.searchCustom ?? "" }, set: { form.searchCustom = $0 }),
                            fallback: EngineChoice.global.name, anchor: "newspace-search-custom")
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
                    .padding(.bottom, 10) // design: a row's own air under it
            }
            line
            row("Sign-ins", note: peer.map { "Shares sign-ins, extensions and history with \($0.name)." }
                ?? "Signs in separately; its own extensions and history.", stacked: stacked) { signInsMenu }
            line
            row("Save downloads to", note: (form.downloadFolder ?? prefs.downloads).path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                + (form.downloadFolder == nil ? ", from General" : ""), stacked: stacked) { downloadsMenu }
        }
    }

    private var line: some View {
        Rectangle().fill(Palette.ink.opacity(0.08)).frame(height: 1)
    }

    /// A choice: its name, its menu, and a line of what it means.
    private func row<Menu: View>(_ title: String, note: String? = nil, stacked: Bool, @ViewBuilder menu: () -> Menu) -> some View {
        let label = Text(title).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
        let face = menu().fixedSize()
        return VStack(alignment: .leading, spacing: 3) {
            if stacked {
                VStack(alignment: .leading, spacing: 0) {
                    label
                    // Its words on the name's own line.
                    face.padding(.leading, -Self.face)
                }
            } else {
                HStack(spacing: 8) {
                    label
                    Spacer(minLength: 0)
                    face
                }
            }
            if let note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(muted)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    // As wide as the card, and no say in how wide that is.
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10) // design: the boards' row
    }

    /// From a menu's edge to its words: close, so they end at the card's.
    private static let face: CGFloat = 4

    private static let usual = "default"

    private var searchMenu: some View {
        // Settings › Search's engine, named, so "Default" says which it is.
        let options = [(title: "Default (\(EngineChoice.global.name))", value: Self.usual)]
            + Engine.allCases.map { (title: $0.title, value: $0.rawValue) }
        return DropMenu("Search with", options: options, selection: Binding(
            get: { form.search ?? Self.usual },
            set: { value in
                form.search = value == Self.usual ? nil : value
                if value != Engine.custom.rawValue { form.searchCustom = nil }
            }), inset: Self.face, divideBefore: Engine.allCases.first?.rawValue, trailing: true)
    }

    private var peer: Space? { browser.spaces.first { $0.id == form.profile } }

    private var signInsMenu: some View {
        var options = [DropOption(title: "Its own", value: "own")]
        for space in browser.spaces {
            let picture = ImageRenderer(content: SpaceMark(icon: space.icon, size: 12)).nsImage
            picture?.isTemplate = !Spaces.isEmoji(space.icon)
            options.append(DropOption(title: space.name, value: space.id.uuidString, picture: picture,
                                      head: options.count == 1 ? "Same sign-ins as" : nil))
        }
        return DropMenu("Sign-ins", options: options, selection: Binding(
            get: { peer?.id.uuidString ?? "own" },
            set: { form.profile = UUID(uuidString: $0) }
        ), inset: Self.face, trailing: true, faceTitle: peer.map { "Same as \($0.name)" } ?? "Its own", showsCheck: true)
    }

    private var downloadsMenu: some View {
        let options = [(title: "Default location", value: "default")]
            + (form.downloadFolder.map { [(title: $0.lastPathComponent, value: "custom")] } ?? [])
            + [(title: "Choose folder…", value: "choose")]
        return DropMenu("Save downloads to", options: options, selection: Binding(
            get: { form.downloadFolder == nil ? "default" : "custom" },
            set: { value in
                if value == "default" {
                    form.downloadFolder = nil
                } else if value == "choose" {
                    DownloadFolder.chooseFolder(starting: form.downloadFolder ?? prefs.downloads) { form.downloadFolder = $0 }
                }
            }), inset: Self.face, trailing: true)
    }

    // MARK: the foot

    private var foot: some View {
        VStack(spacing: 10) {
            if let shortcut = add.shortcut {
                Text(shortcut)
                    .font(.system(size: 11.5))
                    .foregroundStyle(muted)
                    .frame(maxWidth: .infinity)
            }
            // Cancel, and Create Space half as wide again, as drawn.
            GeometryReader { room in
                let share = max(0, room.size.width - 8) / 2.4
                HStack(spacing: 8) {
                    Button { add.cancel() } label: { words("Cancel") }
                        .buttonStyle(.opal(.secondary, .large, cornerRadius: Radius.surface))
                        .frame(width: share)
                        .benchSpot("newspace-cancel")
                    Button { add.create() } label: { words("Create Space", short: "Create") }
                        .buttonStyle(.opal(.primary, .large, cornerRadius: Radius.surface))
                        .disabled(!add.creates)
                        .frame(width: share * 1.4)
                        .accessibilityLabel("Create Space")
                        .benchSpot("newspace-create")
                }
            }
            .frame(height: ButtonSize.large.height)
        }
    }

    /// A button's words across the share of the row it was given: into
    /// the room a large button keeps at its sides, which in a column is
    /// most of a button, and the shorter word where even that is too little.
    private func words(_ long: String, short: String? = nil) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(long).fixedSize()
            if let short { Text(short).fixedSize() }
            Text(short ?? long)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Self.brim - ButtonSize.large.padding)
    }

    /// What a button keeps at each side of its words in a column.
    private static let brim: CGFloat = 6
}
