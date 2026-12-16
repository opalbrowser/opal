import SwiftUI
import AppKit

// The last of it. Links from other apps, unless Opal already is where
// links go: the Mac's own Mail, Messages and Slack beside the
// window-to-be, a link lifts out of the last of them, travels on an arc and
// lands as the tab at the row's end; Make Default asks macOS. Then Finish:
// every held pref written first, the frame leaves, and the window-to-be
// grows into the real window's rect, its corner relaxing to the window's
// own, and the overlay is gone; after a first run through the Library, its
// button says what waits there (WelcomeLibraryTip).

@MainActor
enum WelcomeEnd: WelcomeChapter {
    static let linksTitle = "Links from other apps."

    // MARK: - the path

    static func beats(_ stage: WelcomeStage) -> [WelcomeStage.Beat] {
        // The facts these chapters ask about, read as the welcome begins.
        if stage.beat == .welcome { look() }
        var beats: [WelcomeStage.Beat] = []
        if !alreadyDefault(stage) { beats.append(.links) }
        beats.append(.finish)
        return beats
    }

    /// Opal was already where links go when the welcome began: read once,
    /// so saying yes in chapter 6 doesn't take the chapter off the path.
    static func alreadyDefault(_ stage: WelcomeStage) -> Bool {
        if let pretended = stage.pretend.defaultBrowser { return pretended == .already }
        if defaultAtStart == nil { defaultAtStart = Links.isDefault }
        return defaultAtStart ?? false
    }

    /// Slack is on this Mac: named and drawn only then.
    static func slack(_ stage: WelcomeStage) -> Bool {
        if slackInstalled == nil { slackInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: slackApp) != nil }
        return slackInstalled ?? false
    }

    static let mailApp = "com.apple.mail"
    static let messagesApp = "com.apple.MobileSMS"
    static let slackApp = "com.tinyspeck.slackmacgap"

    // MARK: - what this Mac says, read once a welcome

    private static var defaultAtStart: Bool?
    private static var slackInstalled: Bool?
    private static var lookedAt: Date?

    /// Once as a welcome begins (a replay later reads again): the default
    /// browser and Slack, each a moment's question to Launch Services.
    private static func look() {
        if let lookedAt, Date().timeIntervalSince(lookedAt) < 30 { return }
        lookedAt = Date()
        defaultAtStart = Links.isDefault
        slackInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: slackApp) != nil
    }

    // MARK: - the words

    static func words(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeWords {
        switch moment.beat {
        case .links:
            let sub = slack(stage) ? "Make Opal your default browser, and links from Mail, Messages and Slack open here."
                : "Make Opal your default browser, and links from Mail and Messages open here."
            if stage.askedDefault { return WelcomeWords(title: linksTitle, sub: sub, primary: "Waiting for macOS", busy: true, quiet: "Not Now") }
            return WelcomeWords(title: linksTitle, sub: sub, primary: "Make Default", quiet: "Not Now")
        default:
            return WelcomeWords(frame: .finish, primary: nil)
        }
    }

    // MARK: - arriving and pressing

    static func arrive(_ moment: WelcomeMoment, _ stage: WelcomeStage) {
        switch moment.beat {
        case .finish:
            // Moved here, not a still frame of the bench: every held pref
            // first, so the real window lays itself out under the overlay
            // before anything moves.
            guard moment.from != nil else { return }
            stage.writeHeld()
            // Reduce Motion: one crossfade, the overlay's own, to the real window.
            if stage.reduceMotion {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    guard stage.beat == .finish else { return }
                    handOver(stage)
                }
            }
        default:
            break
        }
    }

    static func press(_ button: WelcomeButton, _ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeTurn {
        switch moment.beat {
        case .links:
            if button == .quiet { return .finish }
            makeDefault(stage)
            return .stay
        default:
            return .stay
        }
    }

    /// Make Default: macOS's own dialog; the button waits on it. Yes goes
    /// on to Finish, no leaves Make Default as it was. The bench's macOS
    /// answers after a moment, as it said it would.
    private static func makeDefault(_ stage: WelcomeStage) {
        stage.askedDefault = true
        stage.defaultRefused = false
        let answered: (Bool) -> Void = { yes in
            guard stage.askedDefault else { return }
            stage.askedDefault = false
            guard stage.beat == .links else { return }
            if yes {
                stage.go(.finish)
            } else {
                stage.defaultRefused = true
                stage.refresh()
            }
        }
        if let pretended = stage.pretend.defaultBrowser {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3 * WelcomeMotion.pace) { answered(pretended != .no) }
        } else {
            Links.becomeDefault(answered)
        }
    }

    // MARK: - playing

    static func play(_ moment: WelcomeMoment, _ player: WelcomePlayer) async {
        switch moment.beat {
        case .links: await playLinks(moment, player)
        case .finish: await playFinish(moment, player)
        default: player.show()
        }
    }

    /// The link leaves the last app: it comes in beside it, lifts (1.04),
    /// travels on an arc to where its tab will be, and becomes the tab as
    /// the page turns to it.
    private static func playLinks(_ moment: WelcomeMoment, _ player: WelcomePlayer) async {
        player.show("arrive")
        guard await player.wait(0.52) else { return }
        if let layer = player.layer(for: "chip"), let from = player.frame(of: "chip"),
           let to = landing(player.stage) {
            let dx = to.minX - from.minX, dy = to.midY - from.midY
            let values = [CATransform3DIdentity, about(layer, scale: 1.04), about(layer, scale: 1.04, dx: dx / 2, dy: dy / 2 - 70),
                          about(layer, scale: 0.96, dx: dx, dy: dy)]
            let travel = WelcomeMotion.keyframes("transform", values: values.map { NSValue(caTransform3D: $0) }, times: [0, 0.15, 0.55, 1],
                                                 duration: 0.56, curve: .linear, on: layer, fill: .forwards)
            travel.timingFunction = WelcomeCurve.travel.function
            layer.add(travel, forKey: "travel")
            guard await player.wait(0.56) else { return }
        }
        player.show()
    }

    /// Where the link's tab will be once it has landed, in stage points.
    private static func landing(_ stage: WelcomeStage) -> CGRect? {
        let landed = windowToBe(stage, page: .launchNotes(landed: true))
        return ["y-launch", "y-plus"].lazy.compactMap { frame(of: $0, in: landed) }.first
    }

    /// Peak 3. On the Start Browsing path the window-to-be comes in first;
    /// then it grows into the real window's rect, the gaps closing and its
    /// corner relaxing to the window's 18, and lands with one firm haptic.
    private static func playFinish(_ moment: WelcomeMoment, _ player: WelcomePlayer) async {
        if player.frame(of: "wtb") == nil {
            player.show("enter")
            guard await player.wait(0.30) else { return }
        }
        player.show()
        relax(player)
        guard await player.wait(0.42) else { return }
        player.haptic(.levelChange)
        handOver(player.stage)
    }

    /// The window handed over, and the Library's hint offered as it is.
    private static func handOver(_ stage: WelcomeStage) {
        if let browser = stage.browser { WelcomeLibraryTip.offer(stage, in: browser) }
        stage.close()
    }

    /// The window-to-be's corner from its own 18 to the window's 18 on
    /// screen, on the same glide as its bounds, rather than at once.
    private static func relax(_ player: WelcomePlayer) {
        let target = Radius.window / player.moment.scale
        guard abs(target - Radius.window) > 0.5, let part = player.layer(for: "wtb"),
              let plate = part.sublayers?.first(where: { $0.backgroundColor != nil && abs($0.cornerRadius - target) < 0.01 }) else { return }
        plate.add(WelcomeMotion.animation("cornerRadius", from: Radius.window, to: target, curve: .glide, duration: 0.34, on: plate), forKey: "relax")
    }

    /// A scale about a layer's middle and a move, as its transform.
    private static func about(_ layer: CALayer, scale: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> CATransform3D {
        let size = layer.bounds.size
        let middle = CGPoint(x: size.width * (0.5 - layer.anchorPoint.x), y: size.height * (0.5 - layer.anchorPoint.y))
        var transform = CATransform3DMakeTranslation(-middle.x, -middle.y, 0)
        transform = CATransform3DConcat(transform, CATransform3DMakeScale(scale, scale, 1))
        return CATransform3DConcat(transform, CATransform3DMakeTranslation(middle.x + dx, middle.y + dy, 0))
    }

    // MARK: - the boards

    static func board(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        switch moment.beat {
        case .links: return links(moment, stage)
        default: return finish(moment, stage)
        }
    }

    private static func width(_ text: String, _ size: CGFloat) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
    }

    // MARK: chapter 6

    /// Where the window-to-be stands in chapter 6.
    private static let linksFrame = CGRect(x: 278, y: 160, width: 752, height: 526)

    private static func links(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        var apps: [(key: String, bundle: String)] = [(key: "mail", bundle: mailApp), (key: "messages", bundle: messagesApp)]
        if slack(stage) { apps.append((key: "slack", bundle: slackApp)) }
        // A column of the Mac's own icons, centered on the window-to-be.
        let top = linksFrame.midY - (CGFloat(apps.count) * 96 - 32) / 2
        var parts: [StagePart] = apps.enumerated().map { index, app in
            WelcomeParts.mark("app-" + app.key, CGRect(x: 150, y: top + CGFloat(index) * 96, width: 64, height: 64), .app(app.bundle),
                              enter: .drop, delay: Double(index) * 0.04)
        }
        let arriving = moment.phase == "arrive"
        parts.append(windowToBe(stage, page: .launchNotes(landed: !arriving)))
        if arriving {
            // The link, out of the last app, level with its middle.
            let y = top + CGFloat(apps.count - 1) * 96 + 18
            let chip = ceil(2 * ButtonSize.regular.padding + 12 + 6 + width(LinksChip.words, CardFrame.words))
            parts.append(.view("chip", CGRect(x: 196, y: y, width: chip, height: ButtonSize.regular.height), enter: .fade, delay: 0.22, exit: .fastFade) {
                LinksChip()
            })
        }
        return WelcomeBoard(parts, exits: ["chip": .fastFade])
    }

    /// The window-to-be in your look, as chapter 6 has it.
    private static func windowToBe(_ stage: WelcomeStage, page: WelcomeWindowPage) -> StagePart {
        WelcomeParts.windowToBe("wtb", linksFrame, look: WelcomeYours.windowLook(stage), yours: WelcomeYours.yours(stage), page: page, enter: .grow94)
    }

    /// A key's rect in stage points, inside a part not yet on the stage.
    private static func frame(of key: String, in part: StagePart, origin: CGPoint = .zero) -> CGRect? {
        let here = part.frame.offsetBy(dx: origin.x, dy: origin.y)
        if part.key == key { return here }
        for child in part.children {
            if let found = frame(of: key, in: child, origin: here.origin) { return found }
        }
        return nil
    }

    // MARK: Finish

    private static func finish(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        // Reduce Motion: nothing grows; the overlay's crossfade is the move.
        guard !stage.reduceMotion else { return WelcomeBoard() }
        let look = WelcomeYours.windowLook(stage), yours = WelcomeYours.yours(stage)
        let page: WelcomeWindowPage = stage.path.contains(.links) ? .launchNotes(landed: true) : .newTab
        if moment.phase == "enter" {
            // The Start Browsing path: in first, in the middle, then it grows.
            let rect = CGRect(x: (StageSpace.size.width - linksFrame.width) / 2, y: linksFrame.minY, width: linksFrame.width, height: linksFrame.height)
            return WelcomeBoard([WelcomeParts.windowToBe("wtb", rect, look: look, yours: yours, page: page, enter: .grow94)])
        }
        // The real window's own rect, in stage points, its corner 18 on screen.
        let window = moment.window
        let rect = StageSpace.toStage(CGRect(origin: .zero, size: window), in: window)
        return WelcomeBoard([
            WelcomeParts.windowToBe("wtb", rect, look: look, yours: yours, page: page, corner: Radius.window / moment.scale, flat: true, enter: .grow94),
        ])
    }
}

/// Google's own marks as of 2026, shipped in Resources/Google: Gmail, and
/// Calendar's, one a day of the month, today's shown as Google's own.
enum GoogleMarks {
    static let gmail = load("gmail", in: "Google")
    static var calendar: NSImage? { load(String(Calendar.current.component(.day, from: Date())), in: "Google/calendar") }

    private static func load(_ name: String, in folder: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: folder).flatMap(NSImage.init(contentsOf:))
    }
}

/// The link on its way from another app: the glass chip, `link` and the
/// page's name. A picture of a link, not a button: nothing presses it.
private struct LinksChip: View {
    static let words = "Launch notes"

    var body: some View {
        Button {} label: {
            HStack(spacing: 6) {
                Symbol("link", size: 12 / Glyphs.scale).foregroundStyle(Palette.muted)
                Text(Self.words)
            }
        }
        .buttonStyle(.opal(.glass, .regular))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
