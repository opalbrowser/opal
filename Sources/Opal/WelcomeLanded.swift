import AppKit

// Chapter 1's second beat, what landed: on the path once something was
// brought in this run of the welcome. The peak: the other browsers leave,
// the window-to-be grows in, the browser's icon flies on an arc to where
// the first mark goes, and your favorites and pins pour in, a tap each, the
// last one firm, the folders after them. The counts card glides from Bring
// to the side, and the pen ticks each row as its part of the import comes
// in; extensions still on their way from the Web Store wear an open ring.
// Undo Import is offered for this run's batch only, while it is the
// ledger's newest.

@MainActor
enum WelcomeLanded: WelcomeChapter {
    typealias Row = WelcomeYours.Found.Row

    static func beats(_ stage: WelcomeStage) -> [WelcomeStage.Beat] {
        WelcomeYours.broughtFrom(stage) != nil ? [.landed] : []
    }

    // MARK: - words

    static func words(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeWords {
        guard let from = WelcomeYours.broughtFrom(stage) else { return WelcomeWords() }
        let quiet = undoOffered(stage) ? "Undo Import" : nil
        if from.isArc {
            return WelcomeWords(title: "Everything where Arc had it.",
                                sub: "Your spaces, favorites, pinned tabs and folders, in the same places.", quiet: quiet)
        }
        return WelcomeWords(title: "Everything from \(from.name) is in.",
                            sub: "Your pinned tabs and bookmarks, where you\u{2019}d look for them.", quiet: quiet)
    }

    // MARK: - the rows

    /// The browser's rows as Bring counted them, extensions "on their way",
    /// then one row each for what the run's report says it added of
    /// archived tabs, boosts and link rules.
    static func rows(_ stage: WelcomeStage) -> [Row] {
        guard let from = WelcomeYours.broughtFrom(stage) else { return [] }
        var rows = from.rows.map { row in
            guard row.parts == ["extensions"], let count = row.count else { return row }
            let words = count == 1 ? "1 extension on its way" : "\(count) extensions on their way"
            return Row(mark: row.mark, words: words, parts: row.parts, count: count)
        }
        let added: (ImportReport.Kind) -> Int
        if WelcomeYours.pretending(stage) {
            let sample: [ImportReport.Kind: Int] = from.isArc ? [.archived: 48, .boosts: 2, .rules: 3] : [:]
            added = { sample[$0] ?? 0 }
        } else {
            let report = stage.bringing.report
            added = { report?[$0].added ?? 0 }
        }
        let kinds: [(ImportReport.Kind, WelcomeYours.Found.Mark)] = [
            (.archived, .init(symbol: LibrarySection.archive.symbol, tint: .systemBrown)),
            (.boosts, .init(symbol: "wand.and.stars", tint: .systemPink)),
            (.rules, .init(symbol: LibrarySection.routing.symbol, tint: .systemTeal)),
        ]
        for (kind, mark) in kinds where added(kind) > 0 {
            // In as soon as they are there: nothing left to wait for.
            rows.append(Row(mark: mark, words: kind.words(added(kind)), parts: []))
        }
        return rows
    }

    /// The rows ticked: those whose parts are all in, never the
    /// extensions; pretended, every row but the extensions.
    static func ticked(_ stage: WelcomeStage) -> Set<Int> {
        let rows = rows(stage)
        if WelcomeYours.pretending(stage) { return Set(rows.indices.filter { rows[$0].parts != ["extensions"] }) }
        return ticked(rows, taken: stage.bringing.taken)
    }

    /// The rows whose parts are all in `taken`; the extensions row never,
    /// they install after the welcome.
    static func ticked(_ rows: [Row], taken: Set<String>) -> Set<Int> {
        Set(rows.indices.filter { rows[$0].parts != ["extensions"] && Set(rows[$0].parts).isSubset(of: taken) })
    }

    /// The extensions' row, with its open ring.
    static func waiting(_ stage: WelcomeStage) -> Int? {
        rows(stage).firstIndex { $0.parts == ["extensions"] }
    }

    /// The side card's place: the Look card's origin and width, as tall as
    /// its rows.
    static func cardFrame(rows: Int) -> CGRect {
        CGRect(x: 824, y: 160, width: 300, height: 8 + 38 * CGFloat(rows))
    }

    // MARK: - Undo Import

    /// Undo Import is offered: this run's batch is the stage's ledger's
    /// newest, so the question can only be about what this run added.
    /// Pretended (the bench's `toast`), as it says.
    static func undoOffered(_ stage: WelcomeStage) -> Bool {
        if let done = stage.pretend.importDone { return done }
        guard let batch = stage.bringing.batch else { return false }
        return stage.ledger.undoable?.id == batch
    }

    /// Undo Import asked of this run's batch. On a yes, before anything is
    /// taken back, a window the run's landing took to another space goes
    /// back to the one it came from (WelcomeStage.landingUndone): the
    /// space the run made is then in no window's use, and goes with what
    /// it held, as the undo takes back any space it made.
    static func askUndo(_ batch: UUID, _ stage: WelcomeStage, in browser: Browser, then: @escaping @MainActor (Bool) -> Void) {
        browser.askUndoImport(ledger: stage.ledger, batch: batch, first: { [weak stage] in stage?.landingUndone() }, then: then)
    }

    /// The answer to Undo Import's question. Yes: back to Bring with
    /// nothing brought, so a second Bring lays the tabs again. No: nothing.
    static func undone(_ yes: Bool, _ stage: WelcomeStage) {
        guard yes else { return }
        stage.brought = false
        if stage.pretend.bring != nil { stage.pretend.bring = nil }
        stage.bringing.forget()
        stage.back()
        if stage.beat != .move { stage.go(.move) }
    }

    static func press(_ button: WelcomeButton, _ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeTurn {
        guard button == .quiet else { return .next }
        guard undoOffered(stage) else { return .stay }
        // Pretended, there is no batch of this run's to ask about.
        if stage.pretend.importDone != nil {
            undone(true, stage)
            return .stay
        }
        guard let browser = stage.browser, let batch = stage.bringing.batch else { return .stay }
        // The question is drawn under the welcome: it steps aside for it.
        stage.stepAside(for: .undo, browser)
        askUndo(batch, stage, in: browser) { [weak stage, weak browser] yes in
            guard let stage, let browser else { return }
            stage.comeBack(browser)
            undone(yes, stage)
        }
        return .stay
    }

    // MARK: - playing

    /// From Bring: the icon flies, then your favorites and pins pour in, 30
    /// ms apart, each landing with a tap, the last one firm. Seen again
    /// after Continue on Bring, it is simply there.
    static func play(_ moment: WelcomeMoment, _ player: WelcomePlayer) async {
        let stage = player.stage
        let pours = moment.forward && moment.from == .move && !WelcomeYours.calm && WelcomeYours.broughtFrom(stage) != nil
        WelcomeYours.calm = false
        guard pours else {
            player.show()
            return
        }
        player.show("fly")
        guard await player.wait(0.43) else { return }
        player.show("pour")
        let things = WelcomeYours.poured(stage)
        let marks = things.favorites.count + things.pins.count
        if marks > 0 {
            guard await player.wait(0.22) else { return }
            for index in 0..<marks {
                if index == marks - 1 {
                    if player.alive { Knock.play() }
                } else {
                    player.haptic(.generic)
                    guard await player.wait(0.03) else { return }
                }
            }
        }
        guard await player.wait(0.5) else { return }
        player.show()
    }

    /// A real run has laid its tabs in the window: `landed` draws the
    /// window as it is now (WelcomeWindowNow), as the beats after it do.
    /// Not before then, and never pretended. The stage draws the beat again
    /// as the run takes each part and as the window changes space.
    static func laid(_ stage: WelcomeStage) -> Bool {
        !WelcomeYours.pretending(stage) && stage.pretend.bring == nil && stage.browser != nil
            && stage.bringing.taken.contains("tabs")
    }

    // MARK: - the board

    static func board(_ moment: WelcomeMoment, _ stage: WelcomeStage) -> WelcomeBoard {
        guard let from = WelcomeYours.broughtFrom(stage) else { return WelcomeBoard() }
        let fly = moment.phase == "fly"
        let pour = moment.phase == "pour"
        // What is coming, from the counts, while the icon flies and the
        // pins pour; once the run has laid its tabs, the window itself.
        let things = laid(stage) && !fly && !pour ? WelcomeWindowNow.read(stage).things : WelcomeYours.poured(stage)
        let look = WelcomeYours.windowLook(stage, on: .landed)
        let window = WelcomeYours.window
        var parts = [WelcomeParts.windowToBe("wtb", window, look: look, yours: things, page: .site, empty: fly, pour: pour ? 0 : nil,
                                             samples: true, enter: .grow94)]
        if fly {
            // The browser's icon on its way to where the first mark goes, a
            // favorite when there are any, then gone as they pour in.
            let rest = WelcomeParts.windowToBe("wtb", window, look: look, yours: things, page: .newTab)
            let first = WelcomeYours.frame(of: "y-fav-0", in: rest) ?? WelcomeYours.frame(of: "y-pin-0", in: rest)
            let slot = first.map { CGRect(x: $0.midX - 15, y: $0.midY - 15, width: 30, height: 30) }
                ?? CGRect(x: look.sidebar ? 85 : 136, y: look.sidebar ? 212 : 165, width: 30, height: 30)
            var mark = WelcomeParts.mark("src-" + from.id, slot, from.mark)
            mark.arc = -70
            parts.append(mark)
        }
        // The counts card, on every phase, so it glides from Bring to the
        // side; coming in afresh, after the last mark has poured in.
        let rows = rows(stage)
        let card = WelcomeYours.Found(id: from.id, name: from.name, caption: from.caption, icon: from.icon, rows: rows, colors: [],
                                      places: from.places, placeWord: from.placeWord, sidebar: from.sidebar,
                                      source: from.source, sample: from.sample)
        var part = WelcomeYours.countsCard(card, cardFrame(rows: rows.count), keep: false, ticked: ticked(stage),
                                           waiting: waiting(stage), columns: 1, stage)
        let poured = Double(things.favorites.count + things.pins.count) * 0.03 + 0.1
        if pour { part.delay = poured } else if fly { part.delay = 0.43 + poured }
        parts.append(part)
        return WelcomeBoard(parts, exits: ["src-" + from.id: .fastFade])
    }

    /// Back to the start with the stage.
    static func reset() {}
}
