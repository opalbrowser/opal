import SwiftUI

/// Settings › Privacy, HTTPS only: the switch, and under it, once there
/// are any, the sites opened anyway: a site to a line with the profile it
/// was opened in, forgotten one at a time or all at once (HTTPSOnly). The
/// list follows Site permissions' (SiteAnswerSettings).
struct HTTPSOnlySettings: View {
    let browser: Browser
    @ObservedObject private var prefs: Preferences
    @State private var sites: [Row] = []
    @State private var shows = false

    init(browser: Browser) {
        self.browser = browser
        prefs = browser.prefs
    }

    /// A site opened anyway, as its line says it.
    struct Row: Identifiable, Equatable {
        let profile: UUID
        let host: String
        /// The profile it was opened in, by name ("Personal", "Work").
        let line: String
        var id: String { profile.uuidString + " " + host }
    }

    /// Each site once for each profile it was opened in, by name and then
    /// by profile, the profile said as Settings' Profiles page says it.
    static func rows(among spaces: [Space], saved: [BrowsingProfile]) -> [Row] {
        HTTPSOnly.sites()
            .map { Row(profile: $0.profile, host: $0.host, line: Profiles.name(of: $0.profile, among: spaces, saved: saved)) }
            .sorted { ($0.host, $0.line.lowercased(), $0.id) < ($1.host, $1.line.lowercased(), $1.id) }
    }

    /// The bench opening or closing the list, as Show and Hide do (a test
    /// world's only: HTTPSOnly.bench).
    static let benchShows = Notification.Name("HTTPSOnlySettings.benchShows")

    /// Forget All…: asked first, and every site asked about again on a yes.
    static func askForgetAll(then done: @escaping () -> Void = {}) {
        Task {
            guard await Questions.shared.ask(Question(
                title: "Forget these sites?", detail: "Opal asks again the next time you open one.",
                glyph: "lock.open", yes: "Forget", danger: true, place: .settings
            )) else { return }
            HTTPSOnly.forgetAll()
            done()
        }
    }

    static func count(_ sites: Int) -> String {
        sites == 1 ? "Saved for 1 site" : "Saved for \(sites) sites"
    }

    var body: some View {
        SettingsRow("HTTPS only", detail: "Open sites over a secure connection, and ask before one that has none.") {
            Toggle(SettingsWords.text("HTTPS only"), isOn: $prefs.httpsOnly)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .settingsAnchor("https-only")
        .onAppear(perform: read)
        // Open Anyway on a cover, or Forget This Site, while this is open.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: Store.settings)
            .receive(on: RunLoop.main)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: Self.benchShows)) { shows = $0.object as? Bool ?? true }
        if !sites.isEmpty {
            SettingsRow("Sites you opened anyway", detail: Self.count(sites.count)) {
                Button(SettingsWords.text(shows ? "Hide" : "Show")) { shows.toggle() }.settingsButton()
            }
            .settingsAnchor("https-only-sites")
            if shows {
                ForEach(sites) { site in
                    SettingsRow(verbatim: site.host, detail: site.line) {
                        Button(SettingsWords.text("Forget")) {
                            HTTPSOnly.forget(site.host, in: site.profile)
                            read()
                        }
                        .settingsButton()
                    }
                }
                SettingsRow(verbatim: "") {
                    Button(SettingsWords.text("Forget All…")) { Self.askForgetAll { read() } }
                        .settingsButton()
                }
            }
        }
    }

    /// Read again only into what changed: the settings say "changed" for
    /// every key anyone writes.
    private func read() {
        let saved = Self.rows(among: browser.spaces, saved: Profiles.saved())
        if saved != sites { sites = saved }
        if saved.isEmpty { shows = false }
    }
}
