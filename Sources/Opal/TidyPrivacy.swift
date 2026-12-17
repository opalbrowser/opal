import SwiftUI
import OpalStore

/// How much of each loose tab Tidy may send: Settings › AI › While You
/// Browse, What Tidy sends. Each level adds to the one before it, and the
/// choice is this Mac's alone (it does not sync).
enum TidyPrivacy: Int, CaseIterable, Identifiable, Comparable {
    case sites, addresses, details

    static let key = "tidy.privacy"
    var id: Int { rawValue }
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// Anything not known here is the least.
    static func read(_ saved: Any?) -> Self { (saved as? Int).flatMap(Self.init) ?? .sites }
    static var chosen: Self { read(Store.settings.object(forKey: key)) }

    var name: String {
        switch self {
        case .sites: return "Titles and sites"
        case .addresses: return "Titles and addresses"
        case .details: return "Page details"
        }
    }

    /// What goes for each tab, with a made-up one's as the example.
    var fields: [(name: String, example: String)] {
        var out = [("Title", "Night trains to Vienna"), ("Site", "rail.example")]
        if self >= .addresses { out.append(("Address", "/guides/night-trains")) }
        if self >= .details {
            out.append(("Description", "Sleeper routes for the winter, with prices"))
            out.append(("Headings", "Routes, Cabins, Booking"))
        }
        return out
    }

    var never: String {
        let rest = "Pictures, cookies, passwords and what you typed. Private, pinned and kept tabs."
        switch self {
        case .sites: return "The rest of the address. The page’s text. " + rest
        case .addresses: return "What follows ? or # in the address. The page’s text. " + rest
        case .details: return "What follows ? or # in the address. The rest of the page’s text. " + rest
        }
    }

    var note: String {
        switch self {
        case .sites: return "The default. A title can say what you searched for."
        case .addresses: return "An address can name a document or an account. One that looks like it holds a code is left out."
        case .details: return "Read only from pages already open. A sleeping tab isn’t woken, so it sends its title and address."
        }
    }

    /// Who is asked, in the order Tidy asks them.
    static func destinations(agents: [String], apple: Bool) -> String {
        let names = agents.map { $0 == "claude" ? "Claude" : "Codex" }
        let mac = "Apple Intelligence, which stays on this Mac."
        guard let first = names.first else {
            return apple ? mac : "Nowhere yet. Tidy needs Claude, Codex or Apple Intelligence."
        }
        var after = names.dropFirst().map { $0 }
        if apple { after.append(mac) }
        guard let next = after.first else { return "\(first)." }
        let said = "\(first) first. If its answer can’t be used, the same goes to \(next)"
        if after.count > 1 { return said + ", then to \(after[1])" }
        return said.hasSuffix(".") ? said : said + "."
    }
}

/// What a page says of itself at its top: its description and up to three of
/// the headings on it. Read from pages already open, never by opening one,
/// and kept only for the answer it was read for.
struct TidyPageDetails: Equatable, Sendable {
    var description: String?
    var headings: [String] = []

    init?(_ answer: Any?) {
        guard let answer = answer as? [String: Any] else { return nil }
        description = (answer["description"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(480)) }
        headings = (answer["headings"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }.prefix(3).map { String($0.prefix(200)) }
        if description == nil, headings.isEmpty { return nil }
    }

    /// Main page only. Nothing hidden, nothing in a form or a box being
    /// written in, and no more of the page than the first headings.
    static let script = """
    const said = (words, most) => (words || '').slice(0, 2000).replace(/\\s+/g, ' ').trim().slice(0, most);
    const meta = document.querySelector('meta[name="description" i]') || document.querySelector('meta[property="og:description" i]');
    const headings = [];
    let looked = 0;
    for (const heading of document.querySelectorAll('h1, h2')) {
        if (headings.length === 3 || ++looked > 40) break;
        if (heading.closest('form, dialog, nav, [contenteditable], [aria-hidden="true"], [hidden]')) continue;
        if (!heading.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue;
        const box = heading.getBoundingClientRect();
        if (box.width < 2 || box.height < 2) continue;
        const words = said(heading.innerText, 200);
        if (words && !headings.includes(words)) headings.push(words);
    }
    return { description: said(meta && meta.content, 480), headings };
    """

    /// Each page's, four at a time, none waited for longer than `each` and all
    /// of them no longer than `all`. A page that doesn't answer in time, is
    /// still loading or is asleep is left out.
    @MainActor
    static func read(_ tabs: [Tab], each: Duration = .milliseconds(300), all: Duration = .seconds(2)) async -> [Tab.ID: TidyPageDetails] {
        let clock = ContinuousClock()
        let end = clock.now + all
        var out: [Tab.ID: TidyPageDetails] = [:]
        for start in stride(from: 0, to: tabs.count, by: 4) {
            let left = end - clock.now
            guard left > .zero, !Task.isCancelled else { break }
            let some = tabs[start..<min(start + 4, tabs.count)].map { tab in
                (tab.id, Task { @MainActor in await read(tab, within: min(each, left)) })
            }
            for (id, reading) in some { if let details = await reading.value { out[id] = details } }
        }
        return out
    }

    @MainActor
    private static func read(_ tab: Tab, within: Duration) async -> TidyPageDetails? {
        // `builtPage`, not `page`: asking for a page that isn't there makes one.
        guard !tab.gone, !tab.asleep, !tab.shy, let page = tab.builtPage, page.engine == .webKit, !page.isLoading,
              let address = page.committedURL, ["http", "https"].contains(address.scheme?.lowercased() ?? ""), address == tab.address else { return nil }
        let answer: Any? = await withCheckedContinuation { done in
            var waiting: CheckedContinuation<Any?, Never>? = done
            let finish: @MainActor (Any?) -> Void = { waiting?.resume(returning: $0); waiting = nil }
            page.evaluate(.function(script, arguments: [:]), in: .named("opal-tidy"), frame: nil, gesture: false) { finish(try? $0.get()) }
            Task { @MainActor in
                try? await Task.sleep(for: within)
                finish(nil)
            }
        }
        // The same page, still there: an answer for one gone since is dropped.
        guard !tab.gone, tab.builtPage === page, page.committedURL == address else { return nil }
        return TidyPageDetails(answer)
    }
}

/// The row under Tidy tabs: the level, and an ⓘ that says exactly what it sends.
struct TidySendsRow: View {
    @AppStorage(TidyPrivacy.key, store: Store.settings) private var saved = 0
    @State private var open = false
    @ObservedObject private var setup = AgentSetupModel.shared

    private var level: TidyPrivacy { TidyPrivacy.read(saved) }

    var body: some View {
        SettingsRow("What Tidy sends", detail: "Your choice on this Mac.") {
            HStack(spacing: 8) {
                Picker("What Tidy sends", selection: Binding(get: { level }, set: { saved = $0.rawValue })) {
                    ForEach(TidyPrivacy.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                Button { open.toggle() } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 15))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("What “\(level.name)” sends")
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    TidySendsCard(level: level, destinations: TidyPrivacy.destinations(agents: TidyTabs.agents, apple: FormModel.tidyReady))
                }
            }
        }
    }
}

struct TidySendsCard: View {
    let level: TidyPrivacy
    let destinations: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                head("For each loose tab")
                ForEach(level.fields, id: \.name) { field in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(field.name)
                            .foregroundStyle(.secondary)
                            .frame(width: 80, alignment: .leading)
                        Text(field.example)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            part("For each folder in Today", "Its name, how many tabs it holds, and the title and site of up to three.")
            part("Where it goes", destinations)
            part("Never sent", level.never)
            Divider()
            Text(level.note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(width: 400, alignment: .leading)
    }

    private func head(_ words: String) -> some View {
        Text(words)
            .fontWeight(.semibold)
            .accessibilityAddTraits(.isHeader)
    }

    private func part(_ title: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            head(title)
            Text(words)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
