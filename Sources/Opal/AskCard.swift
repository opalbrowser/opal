import AppKit
import Combine
import SwiftUI
import SyncKit

// The card an agent's question stands in (docs/chat-asks.md, "The card"),
// the iPhone tray's anatomy at the Mac's sizes (picked 2026-10-22,
// claude.ai/artifact/AR1ksAvCJAozRoQo5rgoLh):
//
// - The head says who or what it is about: the person, the site, your
//   Mac, with the agent's face on the corner of its mark.
// - The body is the thing itself, from the same detail the iPhone reads
//   (ApprovalDetailBuilder): files, a message's bubble, the accounts of a
//   sign-in.
// - The foot is Not Now and the yes in the act's own words, with their
//   keys. Its buttons never move while the card is up: every face of a
//   button keeps the widest face's width, and the card grows upward from
//   them.

/// What a question shows, shaped once from its permit and its detail.
struct AskContent: Equatable {
    enum Mark: Equatable {
        case person(String)
        case site(String)
        case messages
        case mac
        case folder(file: Bool)
        case skill
        case tabs
        case key
    }

    enum Body: Equatable {
        case bubble(String)
        case files([URL])
        case accounts([String])
        case press(String)
        case lines([String])
        case folder
    }

    var mark: Mark
    var name: String
    var sub: String
    var question: String?
    var body: Body
    /// A quiet line under the body: how far a yes reaches.
    var terms: String?

    /// Whose question, in words: the plan and the chat's name.
    @MainActor static func who(_ permit: AgentPermit) -> String {
        let agents = Agents.shared
        guard let asker = agents.session(permit.session) else { return "" }
        let root = agents.session(agents.root(of: asker.id)) ?? asker
        let chat = root.title ?? root.name
        return [root.planName, chat == root.planName ? "" : chat].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    @MainActor static func make(_ permit: AgentPermit, tab: Tab?) -> AskContent {
        let who = who(permit)
        let host = tab.map { ChatComposer.host($0) } ?? ""
        let site = host.isEmpty ? "This page" : host
        func lines(_ more: String...) -> Body {
            let said = more.filter { !$0.isEmpty }
            return said.isEmpty ? .lines([permit.detail].filter { !$0.isEmpty }) : .lines(said)
        }
        switch permit.kind {
        case .sendMessage(let to):
            return AskContent(mark: .person(to), name: to, sub: ["iMessage", who].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                              question: nil, body: .bubble(permit.draft))
        case .messages:
            return AskContent(mark: .messages, name: "Messages", sub: who, question: permit.question, body: lines())
        case .press(let label, _):
            return AskContent(mark: .site(host), name: site, sub: who, question: permit.question,
                              body: permit.draft.isEmpty ? .press(label) : .lines([permit.draft]), terms: permit.draft.isEmpty ? nil : permit.detail)
        case .upload(let files, _):
            return AskContent(mark: .site(host), name: site, sub: who, question: permit.question, body: .files(files))
        case .signIn(let host, let users):
            return AskContent(mark: .site(host), name: host, sub: ["Saved in Opal", who].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                              question: permit.question, body: .accounts(Array(users.prefix(3))))
        case .unlockManager(let provider):
            return AskContent(mark: .key, name: PasswordManagers.name(provider), sub: who, question: permit.question, body: lines())
        case .address(let host):
            return AskContent(mark: .site(host), name: host, sub: who, question: permit.question, body: lines())
        case .use:
            return AskContent(mark: .site(host), name: site, sub: who, question: permit.question, body: lines())
        case .computer:
            return AskContent(mark: .mac, name: "Your Mac", sub: who, question: permit.question, body: lines())
        case .folder(let ask):
            return AskContent(mark: .folder(file: ask.file), name: ask.question, sub: who, question: nil, body: .folder)
        case .native:
            return AskContent(mark: .tabs, name: "Opal", sub: who, question: permit.question, body: lines(permit.draft.isEmpty ? permit.detail : permit.draft))
        case .saveSkill(let name, _):
            return AskContent(mark: .skill, name: name, sub: who, question: permit.question, body: lines(String(permit.draft.prefix(400))))
        }
    }

}

// MARK: - the mark

/// What a question is about, with the agent's face on its corner: a disc
/// that is the face itself, two upright eyes (AgentFace at rest), cut out
/// of the mark by a ring of the card.
struct AskMark: View {
    let mark: AskContent.Mark
    var size: CGFloat = 32
    var face = true

    /// A person's own color, the same for the same name every time (the
    /// iPhone tray's).
    static func tint(_ name: String) -> Color {
        let colors: [Color] = [
            Color(red: 0.48, green: 0.35, blue: 0.97), Color(red: 0.94, green: 0.42, blue: 0.0),
            Color(red: 0.0, green: 0.54, blue: 0.48), Color(red: 0.08, green: 0.4, blue: 0.75),
            Color(red: 0.85, green: 0.11, blue: 0.38), Color(red: 0.43, green: 0.3, blue: 0.25),
        ]
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return colors[abs(sum) % colors.count]
    }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "\u{00B7}" || $0 == "@" || $0 == "." }).prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            picture
                .frame(width: size, height: size)
            if face {
                AskFaceBadge()
                    .offset(x: 4, y: 4)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        switch mark {
        case .person(let name):
            Text(Self.initials(name))
                .font(.system(size: size >= 32 ? 12.5 : 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Self.tint(name), in: Circle())
        case .site(let host):
            SiteMark(host: host, size: size)
        case .messages:
            tile("message.fill", Color(red: 0.2, green: 0.78, blue: 0.35))
        case .mac:
            tile("laptopcomputer", Color(white: 0.36))
        case .folder(let file):
            tile(file ? "doc.fill" : "folder.fill", Color(red: 0.23, green: 0.56, blue: 0.9))
        case .skill:
            tile("doc.text", Color(white: 0.28))
        case .tabs:
            tile("square.on.square", Color(white: 0.28))
        case .key:
            tile("key.fill", Color(red: 0.1, green: 0.45, blue: 0.91))
        }
    }

    private func tile(_ symbol: String, _ ground: Color) -> some View {
        Symbol(symbol, size: size * 0.5)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(ground, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}

/// The agent's face on a mark's corner: 17 pt, the disc itself the face.
struct AskFaceBadge: View {
    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 16
            var eyes = Path()
            eyes.move(to: CGPoint(x: 6 * k, y: 6.4 * k)); eyes.addLine(to: CGPoint(x: 6 * k, y: 9 * k))
            eyes.move(to: CGPoint(x: 10 * k, y: 6.4 * k)); eyes.addLine(to: CGPoint(x: 10 * k, y: 9 * k))
            context.stroke(eyes, with: .color(Palette.ground), style: StrokeStyle(lineWidth: 1.9 * k, lineCap: .round))
        }
        .frame(width: 17, height: 17)
        .background(Palette.ink, in: Circle())
        // The cut: a ring of the card round the disc.
        .background(Circle().fill(Palette.ground).padding(-2)) // design: the badge's cut out of its mark, a ring of the card's ground, not a card
    }
}

// MARK: - the card

/// Where a question stands in its life, for the card's foot.
enum AskPhase: Equatable {
    case ready
    /// The yes was taken: the ring draws, then the -ing words while it runs.
    case going(since: Date)
    /// It didn't go: the reason in red over the buttons; the yes tries again.
    case failed(String)
    /// Answered elsewhere, or the chat stopped: what happened, in place of
    /// the buttons, for a moment before the card goes.
    case said(String, good: Bool)

    var acceptsAnswer: Bool {
        switch self { case .ready, .failed: return true; case .going, .said: return false }
    }
}

/// What a card's buttons do, given by whoever holds the question.
struct AskActions {
    var no: () -> Void
    var yes: (_ user: String?) -> Void
    var always: (() -> Void)?
    var never: (() -> Void)?
    var stop: (() -> Void)?
}

struct AgentAskCard: View {
    let content: AskContent
    let permit: AgentPermit
    var phase: AskPhase = .ready
    /// "1 of 2" while more wait under it.
    var count: String?
    var width: CGFloat = AgentAskCard.width
    var keysReach = true
    var actions: AskActions
    /// The stand's: the mark keeps its place from one card to the next.
    var fold: Namespace.ID?
    /// Some hosts draw their own surface.
    var surface = true

    static let width: CGFloat = 360

    @ObservedObject private var confirmation = Keymap.shared.slot(.confirmDanger)
    @State private var option = false
    @State private var watching: Any?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ordinaryCard
        .animation(still ? nil : AskMotion.height, value: phase)
        .onAppear {
            watching = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                option = event.modifierFlags.contains(.option)
                return event
            }
        }
        .onDisappear {
            if let watching { NSEvent.removeMonitor(watching) }
            watching = nil
        }
    }

    private var ordinaryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            foot.padding(.top, 12)
        }
        .frame(width: width - 2 * CardFrame.inset, alignment: .leading)
        .agentCardFrame(surface: surface)
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            VStack(alignment: .leading, spacing: 8) {
                if let question = content.question {
                    MorphWords(question)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(swap)
                }
                bodyView
                    .transition(swap)
                if let terms = content.terms {
                    Text(terms)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 10)
            if case .failed(let why) = phase {
                Text(why)
                    .font(.system(size: 12))
                    .foregroundStyle(ButtonCSS.danger)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .transition(.opacity)
            }
        }
    }

    /// One body for another: the old one gone in 80 ms, the new one in
    /// after it, so the two are never read on top of each other.
    private var swap: AnyTransition {
        still ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 6)).animation(.easeOut(duration: 0.16).delay(0.06)),
            removal: .opacity.animation(.easeOut(duration: 0.08)))
    }

    // MARK: the head

    private var head: some View {
        HStack(spacing: 10) {
            Group {
                if let fold {
                    AskMark(mark: content.mark)
                        .matchedGeometryEffect(id: "mark." + permit.key, in: fold)
                } else {
                    AskMark(mark: content.mark)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                MorphWords(content.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                MorphWords(content.sub)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let count {
                Text(count)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .monospacedDigit()
            }
        }
    }

    // MARK: the body

    @ViewBuilder private var bodyView: some View {
        switch content.body {
        case .bubble(let text):
            HStack {
                Spacer(minLength: 32)
                Text(text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor,
                                in: UnevenRoundedRectangle(topLeadingRadius: Radius.floating, bottomLeadingRadius: Radius.floating,
                                                         bottomTrailingRadius: Radius.small, topTrailingRadius: Radius.floating,
                                                         style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        case .files(let urls):
            HStack(spacing: 8) {
                ForEach(Array(urls.prefix(3).enumerated()), id: \.offset) { _, url in
                    VStack(spacing: 4) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable()
                            .frame(width: 40, height: 40)
                        Text(url.lastPathComponent)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(ByteCountFormatter.string(fromByteCount: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0), countStyle: .file))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                }
            }
            if urls.count > 3 {
                Text("and \(urls.count - 3) more")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.muted)
            }
        case .accounts(let users):
            VStack(spacing: 0) {
                ForEach(Array(users.enumerated()), id: \.offset) { index, user in
                    Button { actions.yes(user) } label: {
                        HStack(spacing: 10) {
                            AskMark(mark: .person(user), size: 28, face: false)
                            Text(user)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if index == 0, keysReach {
                                KeyGlyphs(keys: "\u{23CE}", size: 12.5, tint: nil, rest: 0.6)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AskRowPress())
                }
            }
            .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        case .press(let label):
            VStack(alignment: .leading, spacing: 4) {
                Text("\u{201C}\(label)\u{201D}")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Palette.ink)
                if !permit.detail.isEmpty {
                    Text(permit.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        case .lines(let lines):
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(8)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            }
        case .folder:
            if case .folder(let ask) = permit.kind {
                FolderAskAbove(ask: ask)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: the foot

    @ViewBuilder private var foot: some View {
        if case .said(let words, let good) = phase {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Symbol("checkmark", size: 12, weight: .bold)
                Text(words).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(good ? Palette.success : Palette.muted)
            .frame(height: ButtonSize.regular.height)
            .transition(.opacity)
        } else if case .accounts = content.body {
            HStack(spacing: 6) {
                Text("Click an account to sign in")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                noButton
            }
        } else {
            HStack(spacing: 6) {
                if permit.ruleLabel != nil {
                    Button(option ? "Never Here" : "Always Here") { if option { actions.never?() } else { actions.always?() } }
                        .buttonStyle(.opal(.quiet, .regular))
                        .disabled(going)
                        .opacity(going ? 0.5 : 1)
                        .keyTip("\(permit.ruleLabel ?? "") from now on, without asking")
                }
                Spacer(minLength: 0)
                if permit.isFolder {
                    if permit.answers.isEmpty {
                        Button { actions.stop?() } label: { labeled("Stop", key: "esc") }
                            .buttonStyle(.opal(.secondary, .regular))
                    }
                } else {
                    noButton
                }
                ForEach(permit.answers, id: \.self) { yes in
                    if yes == permit.answers.last {
                        yesButton(yes)
                    } else {
                        Button { actions.yes(yes.user) } label: { Text(yes.title) }
                            .buttonStyle(.opal(.secondary, .regular))
                            .disabled(going)
                    }
                }
            }
        }
    }

    private var going: Bool { if case .going = phase { return true } else { return false } }

    /// Not Now, as wide in every state: dimmed, never shortened, while a
    /// yes runs; Never Here under ⌥ in the same width.
    private var noButton: some View {
        let never = permit.ruleLabel != nil && option && !going
        return Button { if never { actions.never?() } else { actions.no() } } label: {
            ZStack {
                labeled("Not Now", key: "esc").opacity(never ? 0 : 1)
                labeled("Never Here", key: "esc").opacity(never ? 1 : 0)
            }
        }
        .buttonStyle(.opal(.secondary, .regular))
        .disabled(going)
    }

    /// The yes: its words and keys, the ring drawing round as it is taken,
    /// the -ing words while it runs, its verb again after a failure. Every
    /// face is laid out under the others, so it never changes width.
    private func yesButton(_ yes: AgentPermit.Answer) -> some View {
        let keys = permit.weighty ? confirmation.keys?.text : "\u{23CE}"
        let goingWords = AgentPermit.going(yes.title)
        return Button { if !going { actions.yes(yes.user) } } label: {
            ZStack {
                labeled(yes.title, key: keys).opacity(going ? 0 : 1)
                HStack(spacing: 6) {
                    SendingArc()
                    Text(goingWords)
                }
                .opacity(0)
                if case .going(let since) = phase {
                    AskYesRing(since: since, words: goingWords)
                }
            }
        }
        .buttonStyle(.opal(.primary, .regular, glass: true))
        .allowsHitTesting(!going)
    }

    private func labeled(_ title: String, key: String?) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if let key, keysReach {
                KeyGlyphs(keys: key, size: ButtonSize.regular.wordSize, tint: nil, rest: 0.6)
                    .transaction { $0.animation = nil }
            }
        }
    }
}

/// A yes being taken: a ring drawn round in 0.6 s (the iPhone tray's
/// approvalRing), then the -ing words with their arc while it runs.
private struct AskYesRing: View {
    let since: Date
    let words: String
    @State private var drawn: CGFloat = 0
    @State private var running = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if running {
                HStack(spacing: 6) {
                    SendingArc()
                    Text(words)
                }
                .transition(.opacity)
            } else {
                Circle()
                    .trim(from: 0, to: drawn)
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 14, height: 14)
            }
        }
        .onAppear {
            let left = max(0, 0.6 - Date().timeIntervalSince(since))
            guard left > 0 else { running = true; return }
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: left)) { drawn = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + left) {
                withAnimation(still ? nil : Motion.quick) { running = true }
            }
        }
    }
}

/// A row in a card that is a button: lit under the press, as a list's.
struct AskRowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Palette.ink.opacity(configuration.isPressed ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}

/// The question card's movements, the iPhone tray's springs.
enum AskMotion {
    /// In from nowhere it came from: approvalIn.
    static let arrive = Animation.spring(response: 0.34, dampingFraction: 0.88)
    /// Away, quicker than it came: approvalOut.
    static let leave = Animation.spring(response: 0.22, dampingFraction: 1)
    /// The height with it: approvalHeight.
    static let height = Animation.spring(response: 0.3, dampingFraction: 0.88)
    /// The next card coming forward.
    static let forward = Animation.spring(response: 0.38, dampingFraction: 0.86)
}
