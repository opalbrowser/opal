import AppKit
import SwiftUI

// The Library as drawn: the panel in the column's place, a rail of its
// sections on the window's edge and the section open beside it, and the
// veil over the page it has pushed aside. One layer over the window
// (ContentView.lower), so the column under it stays as it is and comes back
// as it was.
//
// The rail and the section are ported from the earlier Opal
// (search-browser/Sources/Opal/Library.swift). The layer, its veil and how the panel comes
// and goes are this browser's own: here the page is carried by Core
// Animation (Browser.makeLibraryRoom), and so is the panel's edge
// (LibraryPanelView), in the same commit, so the two are one line all the
// way.

/// The Library over the window: nothing while it is put away.
///
/// It reads the Library's own state, not Browser's, so opening it, picking
/// a section or typing in one draws this layer again and nothing else of
/// the window (docs/state-observation.md).
struct LibraryLayer: View {
    let browser: Browser
    let state: LibraryState
    /// The strip of tabs across the window's top, when it is there: the
    /// Library stands under it, in the place a column would have.
    let top: CGFloat

    var body: some View {
        GeometryReader { room in
            let right = browser.flank == .right
            // What the panel comes out of: the column's width, where one
            // is docked, so its edge sets off from where the page's edge is.
            let from = browser.sideShown
            ZStack(alignment: right ? .trailing : .leading) {
                if let section = state.drawn.section {
                    let width = max(LibraryMetrics.width(for: section, in: room.size.width), from)
                    LibraryVeil(browser: browser, peek: browser.headPeek)
                        .transition(.opacity)
                    LibraryPanelHost(state: state, right: right, from: from) {
                        LibraryPanel(browser: browser, state: state, section: section, right: right, lights: lights)
                    }
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { state.drawnWidth = $0 }
                    // Laid out at its new width at once when the section
                    // changes: how much of it shows is the view's own to
                    // draw the way there (LibraryPanelView).
                    .animation(nil, value: width)
                    .transition(.modifier(active: LibraryLinger(gone: 1, fades: from > 0 || LibraryMotion.reduced),
                                          identity: LibraryLinger(gone: 0, fades: from > 0 || LibraryMotion.reduced)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: right ? .trailing : .leading)
            // The window resized, or the column under the panel changed
            // while it is open: the page's room follows at once, as a
            // resize lays the page out anyway.
            .onChange(of: room.size.width, initial: true) { _, width in
                state.across = width
                if state.section != nil { browser.makeLibraryRoom(animated: false) }
            }
            .onChange(of: from) { _, _ in
                if state.section != nil { browser.makeLibraryRoom(animated: false) }
            }
        }
        .padding(.top, top)
        .ignoresSafeArea()
    }

    /// The window's lights stand on the rail when the panel has the
    /// window's top left corner, where the column or the strip kept them.
    private var lights: Bool {
        browser.flank == .left && top == 0
    }
}

/// The page's veil: a dim over everything beside the panel, and a click on
/// it puts the Library away. Under the panel, so only the page shows it.
private struct LibraryVeil: View {
    let browser: Browser
    /// The band with the lights over the page, beside a column on the
    /// right (HeadBand): left clear while it is out, so the lights in it
    /// are still the window's to press.
    @ObservedObject var peek: HeadPeek

    var body: some View {
        LibraryVeilSurface { browser.closeLibrary() }
            .padding(.top, browser.headBand && peek.out ? Metrics.row : 0)
    }
}

/// The veil as a view of AppKit's: a page is one too, and takes a click
/// before anything SwiftUI draws over it would. This one is over it, and
/// keeps the click: the page under the Library never hears it.
private struct LibraryVeilSurface: NSViewRepresentable {
    let close: () -> Void

    func makeNSView(context: Context) -> LibraryVeilView {
        let veil = LibraryVeilView()
        // Under two fingers it comes up as far as they are (LibrarySwipeDrive).
        LibrarySwipeDrive.shared.made(veil)
        return veil
    }
    func updateNSView(_ view: LibraryVeilView, context: Context) { view.close = close }
}

final class LibraryVeilView: NSView {
    var close: (() -> Void)?

    /// The design's: a blue-black, a third there.
    static let dim = NSColor(srgbRed: 20 / 255, green: 24 / 255, blue: 40 / 255, alpha: 0.34)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Self.dim.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Close the Library")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { close?() }
    /// No page's menu through it either.
    override func rightMouseDown(with event: NSEvent) { close?() }
    override func accessibilityPerformPress() -> Bool {
        close?()
        return true
    }
}

/// The panel while it comes and goes. Its edge is not SwiftUI's to move
/// (LibraryPanelView); this only keeps the panel in the window until its
/// edge has gone back, and where it stands in a docked column's place, or
/// with Reduce Motion, brings it up through the column and takes it away
/// the same way rather than all at once.
private struct LibraryLinger: ViewModifier, Animatable {
    /// 0 there, 1 gone.
    var gone: Double
    let fades: Bool

    var animatableData: Double {
        get { gone }
        set { gone = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(fades ? 1 - gone : 1)
    }
}

/// The panel in a view of its own, so that how much of it shows is Core
/// Animation's: the panel stands where it will be from the first frame,
/// laid out once, and is uncovered from the window's edge as far as the
/// page has been carried, by a mask moved in the same commit and on the
/// same curve as the page (Browser.makeLibraryRoom, Reshape.slide). Moved
/// by SwiftUI, its edge started a frame or two after the page's and ran
/// behind it all the way, the window's ground showing between the two.
private struct LibraryPanelHost<Content: View>: NSViewRepresentable {
    let state: LibraryState
    let right: Bool
    /// The column's width under it: what shows of the panel before it has
    /// been told how far to open.
    let from: CGFloat
    @ViewBuilder var content: Content

    func makeNSView(context: Context) -> LibraryPanelView {
        // Made with the Library already open (the window's side changed
        // under it), it shows whole; made as it opens, only the column's
        // width until the page sets off.
        let panel = LibraryPanelView(state: state, extent: state.room > 0 ? nil : from)
        // Under two fingers it shows as far as they have it (LibrarySwipeDrive).
        LibrarySwipeDrive.shared.made(panel, in: state)
        return panel
    }

    func updateNSView(_ view: LibraryPanelView, context: Context) {
        // The panel's own points from its top left, the host's whole room,
        // for what is found on it from AppKit (Browser.libraryLanding).
        view.host.rootView = AnyView(content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(.named(LibraryPanelView.space))
            .hosted(in: context.environment).ignoresSafeArea())
        view.right = right
        view.dark = context.environment.colorScheme == .dark
    }

    /// As big as it is placed: the panel has its own frame.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LibraryPanelView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

final class LibraryPanelView: NSView {
    /// The panel's own coordinate space, its host's points from the top left.
    static let space = "library.panel"
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    /// What of the panel shows: a mask from the window's edge inward.
    private let cover = CALayer()
    /// The panel's ground carried on past its inner edge, out of sight at
    /// rest: going from Spaces to a narrower section the panel is laid out
    /// narrower at once, and its edge still has the way back to draw.
    private let ground = CALayer()
    /// How far past its own bounds the panel may show.
    private static let reach: CGFloat = 600

    /// On the window's right edge: the rail there, and the mask from there.
    var right = false {
        didSet { if right != oldValue { needsLayout = true } }
    }
    var dark = false {
        didSet { if dark != oldValue { paint() } }
    }
    /// How much shows, from the window's edge; nil for all of it.
    private(set) var extent: CGFloat?

    init(state: LibraryState, extent: CGFloat?) {
        self.extent = extent
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        cover.backgroundColor = NSColor.black.cgColor
        ground.actions = ["backgroundColor": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.insertSublayer(ground, at: 0)
        layer?.mask = cover
        paint()
        state.panel = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        host.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    private func paint() {
        (NSAppearance(named: dark ? .darkAqua : .aqua) ?? effectiveAppearance).performAsCurrentDrawingAppearance {
            ground.backgroundColor = Palette.NS.ground.cgColor
        }
    }

    /// The mask and the ground where `extent` has them. The mask grows
    /// from the window's edge, its anchor there, so one number is all that
    /// moves, whichever side the panel is on.
    private func place() {
        let room = layer?.bounds ?? bounds
        let shown = extent ?? room.width
        cover.anchorPoint = CGPoint(x: right ? 1 : 0, y: 0.5)
        cover.position = CGPoint(x: right ? room.maxX : room.minX, y: room.midY)
        cover.bounds = CGRect(x: 0, y: 0, width: max(0, shown), height: room.height)
        ground.frame = CGRect(x: right ? room.minX - Self.reach : room.minX, y: room.minY,
                              width: room.width + Self.reach, height: room.height)
    }

    /// `width` of the panel showing from the window's edge. With a pace,
    /// drawn there from `from` (or from where it shows now) on its curve by
    /// Core Animation, as the page beside it is.
    func show(_ width: CGFloat, from: CGFloat? = nil, pace: Reshape.Pace? = nil) {
        let was = from ?? cover.presentation()?.bounds.width ?? cover.bounds.width
        extent = width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
        cover.removeAnimation(forKey: "library.reveal")
        guard let pace, abs(was - width) > 0.5 else { return }
        let animation = CABasicAnimation(keyPath: "bounds.size.width")
        animation.fromValue = was
        animation.toValue = width
        animation.duration = pace.duration
        animation.timingFunction = pace.timing
        cover.add(animation, forKey: "library.reveal")
    }

    /// Its edge is still on its way, for the bench and the tests.
    var revealing: Bool { cover.animation(forKey: "library.reveal") != nil }
    /// How much shows right now, as the render server has it.
    var drawnExtent: CGFloat { cover.presentation()?.bounds.width ?? cover.bounds.width }
}

/// The panel: the rail, and the section beside it, on the window's ground.
struct LibraryPanel: View {
    let browser: Browser
    let state: LibraryState
    let section: LibrarySection
    let right: Bool
    let lights: Bool

    var body: some View {
        HStack(spacing: 0) {
            if !right { rail }
            // Settings fills its room to the edges, the list of pages
            // against the rail (LibrarySettings.swift).
            if section == .settings {
                LibrarySettingsView(browser: browser, right: right)
            } else {
                LibrarySectionView(browser: browser, state: state, section: section)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if right { rail }
        }
        .background(Palette.ground)
        // The line the page's edge meets.
        .overlay(alignment: right ? .leading : .trailing) {
            Rectangle().fill(Palette.hairline).frame(width: 1)
        }
        // A click on the panel's own ground is nobody's: it must not fall
        // through to the column under it.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library")
    }

    private var rail: some View {
        LibraryRail(browser: browser, section: section, right: right, lights: lights)
    }
}

// MARK: - the rail

/// The sections down the panel's side, and the cross that puts the Library
/// away at its foot.
struct LibraryRail: View {
    let browser: Browser
    let section: LibrarySection
    let right: Bool
    let lights: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = LibraryInk.accent(browser.prefs, dark: scheme == .dark, private: browser.windowPurpose == .privateOnly)
        VStack(spacing: 0) {
            head
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(browser.libraryRail) { each in
                        if each == .downloads {
                            // Where files in the air come down while the
                            // Library covers the foot's button, and take
                            // the dip that button took (LibraryDoor).
                            RailTab(section: each, on: each == section, accent: accent,
                                    marked: { [state = browser.library] in state.downloadsWell = $0 }) { browser.openLibrary(at: each) }
                                .modifier(RailLanding(hoard: browser.hoard))
                        } else {
                            RailTab(section: each, on: each == section, accent: accent) { browser.openLibrary(at: each) }
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            // The part of the rail in sight, for a landing on a tab
            // scrolled out of it.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(LibraryPanelView.space)) } action: { [state = browser.library] in
                state.railShown = $0
            }
            Spacer(minLength: 0)
            RailClose { browser.closeLibrary() }
                .padding(.bottom, 12)
        }
        .frame(width: LibraryMetrics.rail)
        .frame(maxHeight: .infinity)
        // The line between the rail and the section.
        .overlay(alignment: right ? .leading : .trailing) {
            Rectangle().fill(Palette.hairline).frame(width: 1)
        }
    }

    /// The rail's top: the window's own buttons where the panel has their
    /// corner, in the place the column keeps them, and the window is
    /// dragged by the air around them as by the column's band.
    @ViewBuilder
    private var head: some View {
        if lights {
            Lights(handle: true)
                .frame(width: Lights.run)
                .padding(.leading, Lights.first - Lights.lead) // design: where the column and the strip keep the lights, one side only
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Metrics.strip)
                .background(DragStrip())
                // In full screen the lights are the title bar's own.
                .opacity(browser.titleLights ? 0 : 1)
                .allowsHitTesting(!browser.titleLights)
        } else {
            DragStrip().frame(height: LibraryMetrics.top)
        }
    }

    private struct RailTab: View {
        let section: LibrarySection
        let on: Bool
        let accent: Color
        /// Told where the well stands on the panel (LibraryPanelView.space).
        var marked: ((CGRect) -> Void)? = nil
        let pick: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: pick) {
                VStack(spacing: 4) {
                    Symbol(section.symbol, size: 17, weight: .regular)
                        .foregroundStyle(on ? accent : Palette.muted)
                        .frame(width: LibraryMetrics.well, height: LibraryMetrics.well)
                        .background {
                            RoundedRectangle(cornerRadius: Radius.surface, style: .continuous)
                                .fill(on ? accent.opacity(0.18) : Palette.ink.opacity(hovering ? 0.09 : 0.05))
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(LibraryPanelView.space)) } action: { marked?($0) }
                    Text(section.title)
                        .font(.system(size: 11, weight: on ? .medium : .regular))
                        .foregroundStyle(on ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                }
                .padding(.vertical, 4)
                .frame(width: LibraryMetrics.railTab)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .onHover { hovering = $0 }
            .accessibilityLabel(section.title)
            .accessibilityAddTraits(on ? .isSelected : [])
            .animation(Motion.quick, value: hovering)
        }
    }

    private struct RailClose: View {
        let act: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                Symbol("xmark", size: 13)
                    .foregroundStyle(Palette.muted)
                    .frame(width: LibraryMetrics.well, height: LibraryMetrics.well)
                    .background {
                        RoundedRectangle(cornerRadius: Radius.surface, style: .continuous)
                            .fill(hovering ? Palette.ink.opacity(0.09) : .clear)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .onHover { hovering = $0 }
            .keyTip("Close the Library", keys: "esc", side: .above)
            .accessibilityLabel("Close the Library")
            .animation(Motion.quick, value: hovering)
        }
    }
}

/// The rail's Downloads taking a file in the air the way the foot's button
/// took it (LibraryDoor): down a little and back as each one comes down.
private struct RailLanding: ViewModifier {
    /// Heard only when a download starts, lands, fails or ends.
    @ObservedObject var hoard: Hoard

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: CGFloat(0), trigger: hoard.bumps) { tab, dip in
                tab.offset(y: dip)
            } keyframes: { _ in
                CubicKeyframe(2, duration: 0.1)
                SpringKeyframe(0, duration: 0.3, spring: Spring(response: 0.26, dampingRatio: 0.62))
            }
    }
}

/// The space's color as the rail's accent: the color the space wears in a
/// light window, strong enough to tint an icon, a little darker over a
/// light panel so it still reads. A space with no color of its own (the
/// grays, a private window) takes the Mac's accent.
enum LibraryInk {
    @MainActor static func accent(_ prefs: Preferences, dark: Bool, private shy: Bool = false) -> Color {
        guard !shy else { return Color(nsColor: .controlAccentColor) }
        return accent(of: prefs.swatch.color(dark: false, custom: prefs.backdropColor), dark: dark)
    }

    static func accent(of seed: NSColor, dark: Bool) -> Color {
        guard let color = seed.usingColorSpace(.sRGB), color.saturationComponent > 0.12 else {
            return Color(nsColor: .controlAccentColor)
        }
        return Color(nsColor: dark ? color : color.blended(withFraction: 0.35, of: .black) ?? color)
    }

    /// The dot that stands for a space beside its name: its color, read
    /// the same way, or a gray for a space with none.
    static func dot(of seed: NSColor?, dark: Bool) -> Color {
        guard let color = seed?.usingColorSpace(.sRGB), color.saturationComponent > 0.12 else { return Palette.faint }
        return accent(of: color, dark: dark)
    }
}

// MARK: - a section

/// The section open, beside the rail: the Archive (LibraryArchive.swift),
/// History (LibraryHistory.swift), Downloads (LibraryDownloads.swift), and
/// for the sections still to come their title, the line under it, their
/// search where they will have one, and nothing listed.
struct LibrarySectionView: View {
    let browser: Browser
    let state: LibraryState
    let section: LibrarySection

    var body: some View {
        Group {
            switch section {
            case .archive: LibraryArchiveView(browser: browser, state: state)
            case .history: LibraryHistoryView(browser: browser, state: state)
            case .downloads: LibraryDownloadsView(browser: browser, state: state)
            case .spaces: LibrarySpacesView(browser: browser, state: state)
            case .routing: LibraryRoutingView(browser: browser, state: state)
            case .media: LibraryMediaView(browser: browser, state: state)
            default: placeholder
            }
        }
        .padding(.top, LibraryMetrics.top)
        .padding(.horizontal, LibraryMetrics.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Its own state for each section: the Archive's search doesn't
        // follow you into History.
        .id(section)
    }

    private var placeholder: some View {
        let words = Self.empty(section, searching: !state.search(in: section).isEmpty)
        return VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: section.title, subtitle: section.subtitle) {
                if section.searches {
                    LibrarySearch(text: Binding(get: { state.search(in: section) },
                                                set: { state.queries[section] = $0 }),
                                  prompt: "Search " + section.title.lowercased())
                }
            }
            LibraryEmpty(symbol: section.symbol, title: words.title, detail: words.detail)
        }
    }

    /// What a section says with nothing to list, and the line under it;
    /// with a search that found nothing, the same in every section.
    static func empty(_ section: LibrarySection, searching: Bool) -> (title: String, detail: String) {
        if searching { return ("No matches", "Nothing here matches those words.") }
        switch section {
        case .archive: return ("No archived tabs yet", "Tabs you close show up here for 30 days.")
        case .history: return ("No history yet", "Pages you visit are listed here.")
        case .downloads: return ("No downloads yet", "Files you download are kept here.")
        case .media: return ("No media yet", "")
        case .spaces: return ("Your spaces will be here", "")
        case .routing: return ("No rules yet", "")
        case .settings: return ("", "")
        }
    }
}
