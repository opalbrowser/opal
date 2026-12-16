import AppKit
import SwiftUI

// Chapter 2, Arc's keys: on the path when Arc was brought from, in this run
// or an earlier one. `arcKeys` offers Arc's keys in one press (Use Arc
// Keys applies KeyPreset.arc); macOS's App Shortcuts holding one of them
// refuses it, and nothing changes. `arcKeysTry`, after Use Arc Keys on a
// window of two spaces or more, asks for Next Space on the person's own
// spaces: the key monitor already lets it through while the welcome is up
// (App.swift), and the stage watches the window's space on every beat
// (WelcomeStage.watchSpace), drawing the window-to-be again on each change.

@MainActor
enum WelcomeKeys: WelcomeChapter {
    static let title = "The keys you know."

    /// A key of the preset's: one of the browser's actions, or a command.
    enum Slot: Equatable {
        case action(Shortcut.Action)
        case command(Command)
    }

    /// The card's rows, in the spec's order. A test holds it to the
    /// preset: every key the preset gives is here, and nothing else.
    static let order: [Slot] = [
        .action(.nextSpace), .action(.previousSpace), .action(.nextTab), .action(.previousTab),
        .action(.pasteAndGo), .command(.clearToday), .action(.blankWindow),
    ]

    /// What each row is called on the card: the welcome's own words, as
    /// the approved picture has them. Which rows show, and their keys, are
    /// the preset's.
    static func name(_ slot: Slot) -> String {
        switch slot {
        case .action(.nextSpace): "Next space"
        case .action(.previousSpace): "Previous space"
        case .action(.nextTab): "Next tab"
        case .action(.previousTab): "Previous tab"
        case .action(.pasteAndGo): "Paste and go"
        case .command(.clearToday): "Clear Today"
        case .action(.blankWindow): "New blank window"
        case .action(let action): Shortcut.byAction[action]?.does ?? action.rawValue
        case .command(let command): command.shortcutTitle
        }
    }

    /// A row of the card: what the key does and the preset's key.
    struct Row: Equatable {
        let name: String
        let caps: [String]
        let lit: Bool
    }

    /// Use Arc Keys was refused: macOS's App Shortcuts holds one of them.
    private static var refused = false

    // MARK: - the path

    static func beats(_ stage: WelcomeStage) -> [WelcomeStage.Beat] {
        guard WelcomeYours.fromArc(stage) else { return [] }
        var beats: [WelcomeStage.Beat] = [.arcKeys]
        if stage.usedArcKeys, WelcomeWindowNow.read(stage).spaces >= 2 { beats.append(.arcKeysTry) }
        return beats
    }

    // MARK: - the keys

    /// The preset's keys in the card's order: one row a slot the preset
    /// holds, its caps the preset's; `lit`, the one asked for.
    static func rows(_ preset: KeyPreset = .arc, lit: Slot? = nil) -> [Row] {
        order.compactMap { slot in
            let key: Hotkey?
            switch slot {
            case .action(let action):
                guard let held = preset.actions[action] else { return nil }
                key = held
            case .command(let command):
                guard let held = preset.commands[command] else { return nil }
                key = held
            }
            return Row(name: name(slot), caps: key?.caps ?? [], lit: slot == lit)
        }
    }

    /// Arc's keys are the keymap's: pretended so, or as it holds them.
    static func on(_ stage: WelcomeStage) -> Bool {
        if let pretended = stage.pretend.arcKeys { return pretended == .on }
        return !pretended(stage) && Keymap.shared.holds(.arc)
    }

    /// The bench's stage, its keys, its browsers, what was brought or an
    /// earlier Arc pretended (any of them puts this chapter on the path):
    /// nothing it presses reaches the keymap, and the keymap's state is
    /// not read.
    private static func pretended(_ stage: WelcomeStage) -> Bool { stage.pretended }

    /// Use Arc Keys refused, by the Mac or pretended so.
    private static func isRefused(_ stage: WelcomeStage) -> Bool {
        refused || stage.pretend.arcKeys == .refused
    }

    /// Use Arc Keys: the preset applied, on to trying them; refused,
    /// nothing changed, and the beat says why.
    static func use(_ stage: WelcomeStage, apply: @MainActor (KeyPreset) -> Bool = { Keymap.shared.apply(preset: $0) }) -> WelcomeTurn {
        guard apply(.arc) else {
            refused = true
            return .stay
        }
        refused = false
        stage.usedArcKeys = true
        return .next
    }

    /// The keys Next Space answers to now, so a person who changed them
    /// reads their own; pretended, the preset's.
    static func nextSpace(_ stage: WelcomeStage) -> [String] {
        let preset = KeyPreset.arc.actions[.nextSpace] ?? nil
        if pretended(stage) { return preset?.caps ?? [] }
        return (Keymap.shared.keys(.nextSpace) ?? preset)?.caps ?? []
    }

    /// The card's head on the try beat: the space on screen now.
    static func head(_ stage: WelcomeStage) -> String? {
        let space = WelcomeWindowNow.read(stage).space
        return space.isEmpty ? nil : "Now in \(space)"
    }

    // MARK: - words

    static func words(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeWords {
        if moment.beat == .arcKeysTry {
            let keys = nextSpace(stage).joined(separator: " ")
            return WelcomeWords(title: title, sub: "Press \(keys) to go to your next space.")
        }
        let offer = "Arc\u{2019}s keys for spaces and tabs, in one press."
        if on(stage) { return WelcomeWords(title: title, sub: "Arc Keys are on.") }
        if isRefused(stage) {
            return WelcomeWords(title: title, sub: offer, failure: "macOS already uses one of these keys")
        }
        return WelcomeWords(title: title, sub: offer, primary: "Use Arc Keys", quiet: "Keep Opal\u{2019}s Keys")
    }

    static func press(_ button: WelcomeButton, _ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeTurn {
        press(button, moment, stage) { Keymap.shared.apply(preset: $0) }
    }

    /// A press, with the keymap's apply handed in: a test's own, never the
    /// live keymap's.
    static func press(_ button: WelcomeButton, _ moment: WelcomeMoment, _ stage: WelcomeStage,
                      apply: @MainActor (KeyPreset) -> Bool) -> WelcomeTurn {
        guard moment.beat == .arcKeys else { return .next }
        // Keep Opal's Keys: nothing applied, on to chapter 3.
        if button == .quiet { return .chapter(3) }
        if on(stage) { return .next }
        if isRefused(stage) { return .chapter(3) }
        // Pretended (the bench's `keys` or its browsers): the keymap is
        // never touched.
        if pretended(stage) {
            stage.pretend.arcKeys = .on
            return use(stage) { _ in true }
        }
        return use(stage, apply: apply)
    }

    // MARK: - the board

    /// The card's head on the try beat: the three keys large, and the
    /// space on screen.
    static let headHeight: CGFloat = 112

    /// The side card: Landed's place and width, as tall as its rows, the
    /// head grown on top of them on the try beat.
    static func cardFrame(trying: Bool) -> CGRect {
        CGRect(x: 824, y: 160, width: 300, height: 8 + 38 * CGFloat(order.count) + (trying ? headHeight : 0))
    }

    static func board(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        let trying = moment.beat == .arcKeysTry
        let now = WelcomeWindowNow.read(stage)
        let window = WelcomeParts.windowToBe("wtb", WelcomeYours.window, look: WelcomeYours.windowLook(stage, on: moment.beat),
                                             yours: now.things, page: .site, samples: true,
                                             enter: .grow94)
        let rows = rows(lit: trying ? .action(.nextSpace) : nil)
        let keys = trying ? nextSpace(stage) : []
        let head = trying ? head(stage) : nil
        // Keyed the same on both beats, so it glides as the head grows in.
        var card = StagePart.view("keys-card", cardFrame(trying: trying), enter: .rise, delay: 0.06) {
            WelcomeKeysCard(rows: rows, keys: keys, head: head, trying: trying)
        }
        card.resize = .pin
        card.version = [rows.map { "\($0.name) \($0.caps.joined()) \($0.lit)" }.joined(separator: "|"),
                        keys.joined(), head ?? "", "\(trying)"].joined(separator: "·")
        return WelcomeBoard([following(window, space: offStart(stage)), card])
    }

    /// The space the window's own rows are keyed by: the one on screen,
    /// only when it is not the one the rows began on (the one the welcome
    /// began on, or the one a real run's landing took the window to:
    /// WelcomeStage.startSpace). There (and pretended) nil, and the rows
    /// keep their keys from `landed` and glide on through chapters 2 and 3.
    static func offStart(_ stage: WelcomeStage) -> UUID? {
        WelcomeYours.pretending(stage) ? nil : stage.browser.flatMap { $0.spaceID == stage.startSpace ? nil : $0.spaceID }
    }

    /// The parts of the window-to-be that are the space's own.
    private static let spaceRows = ["y-pin-", "y-k-", "y-f-", "y-t-"]

    /// The space's own rows keyed by the space they are of, when it is not
    /// the one the welcome began on: going to another, its rows leave and
    /// the new space's come in, 30 ms apart. Untagged, they keep their keys.
    static func following(_ part: StagePart, space: UUID?) -> StagePart {
        var index = 0
        func tagged(_ part: StagePart) -> StagePart {
            var part = part
            if let space { part.key += "~" + space.uuidString }
            part.children = part.children.map(tagged)
            return part
        }
        func walk(_ part: StagePart) -> StagePart {
            guard spaceRows.contains(where: part.key.hasPrefix) else {
                var part = part
                part.children = part.children.map(walk)
                return part
            }
            var row = tagged(part)
            if row.enter == nil { row.enter = .fade }
            row.delay = Double(index) * 0.03
            index += 1
            return row
        }
        return walk(part)
    }

    /// Back to the start with the stage.
    static func reset() {
        refused = false
    }
}

/// Arc's keys, a row each, what it does and its key; on the try beat a
/// head over them, the three keys large and the space on screen, and Next
/// Space's row lit.
private struct WelcomeKeysCard: View {
    let rows: [WelcomeKeys.Row]
    let keys: [String]
    let head: String?
    let trying: Bool

    var body: some View {
        VStack(spacing: 0) {
            if trying {
                VStack(spacing: 12) {
                    HotkeyCaps(symbols: keys, fontSize: 22)
                    if let head {
                        Text(head)
                            .font(.system(size: CardFrame.words))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: WelcomeKeys.headHeight)
            }
            ForEach(rows.indices, id: \.self) { index in
                let ruled = index > 0 || trying
                if ruled {
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                }
                line(rows[index])
                    .frame(height: 38 - (ruled ? 1 : 0))
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, -8) // design: the rows 4 from the card's edge, as the counts card's
        .cardFrame()
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func line(_ row: WelcomeKeys.Row) -> some View {
        HStack(spacing: 10) {
            Text(row.name)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            HotkeyCaps(symbols: row.caps, snug: true)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(row.lit ? Palette.wash : Color.clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
