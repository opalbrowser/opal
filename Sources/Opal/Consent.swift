import Foundation
import WebKit

// Cookie banners, answered. DuckDuckGo's autoconsent (MPL-2.0), kept as it
// ships in Resources/Autoconsent (scripts/autoconsent-update), finds a
// site's consent platform in each frame and turns down what can be turned
// down; a banner with nothing to refuse is hidden instead.
//
// One script, in every frame from the document's start, in a world of its
// own ("opal-consent"): the page sees neither autoconsent nor its bridge.
// A frame starting asks Opal for its rules ("init"), and Opal answers with
// the rules for that frame's address alone, chosen here (ConsentRules),
// never all 700 KB of them. The few checks autoconsent needs in the page's
// own world ("eval") run by their id, from the snippets that came with this
// version: the code a frame sends along with an id is never run. Paused for
// a site from Site Controls, every frame of its pages is told it is off.
//
// Opal's glue is its own: Kaizu's port (MPL) was read for the idea only.

@MainActor
enum Consent {
    static let world = WKContentWorld.world(name: "opal-consent")

    /// Settings › Privacy, "Answer cookie banners": on until turned off.
    nonisolated static let key = "pages.consent"
    nonisolated static var on: Bool { Store.settings.object(forKey: key) as? Bool ?? true }

    /// The sites it is paused on (Site Controls), named as Curtain names them.
    nonisolated static let pausedKey = "pages.consent.paused"
    nonisolated static func isPaused(on site: String?) -> Bool {
        guard let site else { return false }
        return (Store.settings.stringArray(forKey: pausedKey) ?? []).contains(site)
    }

    static func pause(_ site: String, _ off: Bool) {
        var sites = Set(Store.settings.stringArray(forKey: pausedKey) ?? [])
        if off { sites.insert(site) } else { sites.remove(site) }
        Store.settings.set(sites.sorted(), forKey: pausedKey)
    }

    /// Opal's bridge, then autoconsent's content script as it ships: one
    /// object, made once, the same for every site (PageScripts.fit).
    static let script = WKUserScript(source: bridge + "\n" + text("autoconsent.playwright.js"),
                                     injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    /// What autoconsent sends goes to Opal, and Opal's answer, JSON, comes
    /// back to it. Only what Opal answers or keeps crosses over: not the
    /// state reports every frame makes as it goes.
    static let bridge = """
    (function () {
      var handlers = window.webkit && window.webkit.messageHandlers;
      var opal = handlers && handlers.\(ConsentRelay.name);
      var heard = { init: 1, eval: 1, autoconsentDone: 1 };
      window.autoconsentSendMessage = function (message) {
        if (!opal || !message || !heard[message.type]) return Promise.resolve();
        return opal.postMessage(message).then(function (answer) {
          if (typeof answer === 'string' && window.autoconsentReceiveMessage) {
            return window.autoconsentReceiveMessage(JSON.parse(answer));
          }
        }, function () {});
      };
    })();
    """

    // MARK: the files

    nonisolated static func folder() -> URL? {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = Bundle.main.bundleURL.pathExtension == "app"
        let places = [Bundle.main.resourceURL?.appendingPathComponent("Autoconsent"), app ? nil : repo.appendingPathComponent("Resources/Autoconsent")]
        return places.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("compact-rules.json").path) }
    }

    nonisolated static func data(_ name: String) -> Data? {
        guard let folder = folder(), let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else {
            NSLog("opal: cookie banners: autoconsent's %@ is missing", name)
            return nil
        }
        return data
    }

    nonisolated static func text(_ name: String) -> String {
        data(name).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The checks autoconsent may ask for in the page's world, by id.
    nonisolated static let snippets: [String: String] = {
        guard let data = data("snippets.json"),
              let all = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return all
    }()

    // MARK: answers

    /// Off a frame's own queue: the first answer reads the rules.
    nonisolated static let queue = DispatchQueue(label: "opal.consent", qos: .userInitiated)

    /// OPAL_CONSENT_LOGS=1: autoconsent says what it does in the console.
    nonisolated static let logs = ProcessInfo.processInfo.environment["OPAL_CONSENT_LOGS"] == "1" ? "true" : "false"

    /// Turn down where it can (optOut), and hide what it can only hide;
    /// heuristics off, as autoconsent ships.
    nonisolated static let config = #"{"enabled":true,"autoAction":"optOut","disabledCmps":[],"enablePrehide":true,"#
        + #""enableCosmeticRules":true,"enableGeneratedRules":true,"enableHeuristicDetection":false,"detectRetries":20,"#
        + #""isMainWorld":false,"prehideTimeout":2000,"logs":{"lifecycle":\#(logs),"rulesteps":\#(logs),"detectionsteps":false,"#
        + #""evals":\#(logs),"errors":\#(logs),"messages":\#(logs),"waits":false}}"#

    /// What a frame starting is told: its rules, or that it is off here.
    nonisolated static func started(url: String, isMain: Bool, off: Bool) -> String {
        if off { return #"{"type":"initResp","config":{"enabled":false},"rules":{"autoconsent":[]}}"# }
        let compact = ConsentRules.shared.rules(for: url, isMain: isMain).map { #","compact":"# + $0 } ?? ""
        return #"{"type":"initResp","config":"# + config + #","rules":{"autoconsent":[]"# + compact + "}}"
    }

    nonisolated static func checked(_ id: String, _ result: Bool) -> String {
        let id = (try? JSONSerialization.data(withJSONObject: id, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return #"{"type":"evalResp","id":"# + id + #","result":"# + (result ? "true" : "false") + "}"
    }

    // MARK: what it did

    /// The last banner answered on a tab's page, for Site Controls to say.
    struct Answered {
        let page: URL?
        let cosmetic: Bool
    }

    private static var answered: [UUID: Answered] = [:]

    static func answered(on tab: Tab) -> Answered? {
        guard let last = answered[tab.id], last.page == tab.address else { return nil }
        return last
    }

    static func reset(_ tab: Tab) { answered[tab.id] = nil }

    static func done(_ tab: Tab, cosmetic: Bool) {
        if answered.count >= 256 { answered = [:] }
        answered[tab.id] = Answered(page: tab.address, cosmetic: cosmetic)
    }
}

/// A frame's autoconsent asking, from the opal-consent world.
final class ConsentRelay: NSObject, PageScriptReplying {
    static let name = "opalConsent"
    weak var tab: Tab?

    func receive(_ message: PageScriptMessage, reply: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String, let tab else {
                return reply(nil, "Not a request")
            }
            switch type {
            case "init":
                // The frame's address as WebKit has it, never the body's word;
                // the site it is paused on is the tab's.
                let frame = message.frame, url = frame.url?.absoluteString ?? "", isMain = frame.isMain
                let off = !Consent.on || Consent.isPaused(on: PageScripts.host(of: isMain ? frame.url : tab.address))
                if isMain { Consent.reset(tab) }
                Consent.queue.async {
                    let answer = Consent.started(url: url, isMain: isMain, off: off)
                    DispatchQueue.main.async { MainActor.assumeIsolated { reply(answer, nil) } }
                }
            case "eval":
                let id = body["id"] as? String ?? ""
                guard let name = body["snippetId"] as? String, let snippet = Consent.snippets[name], let page = tab.builtPage else {
                    return reply(Consent.checked(id, false), nil)
                }
                page.call("return !!(await " + snippet + ");", in: .page, frame: message.frame, gesture: false) { result in
                    reply(Consent.checked(id, (try? result.get()) as? Bool ?? false), nil)
                }
            case "autoconsentDone":
                Consent.done(tab, cosmetic: body["isCosmetic"] as? Bool ?? false)
                reply(nil, nil)
            default:
                reply(nil, nil)
            }
        }
    }
}

extension ConsentRelay: WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        receive(PageScriptMessage(message), reply: replyHandler)
    }
}

/// autoconsent's rules, chosen for one frame: what its own
/// filterCompactRules would choose (ConsentTests checks a record of that),
/// done here so a frame is sent only its own. The rules are kept sorted for
/// this: those for any site first, then those that run in frames, then those
/// for some sites, each named in `index`. A frame other than the top one
/// gets the frame rules whose address matches; the top one gets every rule
/// for any site, and those for its own; strings no chosen rule uses are sent
/// empty. Read once, off the main thread.
final class ConsentRules: @unchecked Sendable {
    static let shared = ConsentRules()

    private struct Rule {
        let name: String
        /// autoconsent's urlPattern: "" for every address.
        let pattern: String
        let expression: NSRegularExpression?
        /// Where it runs, as autoconsent packs it: main frame then others,
        /// each 0 no, 1 yes, 2 unsaid (so 1 is frames only).
        let context: Int
        /// The rule as it came, written once as JSON.
        let json: String
        /// The strings its steps and prehide selectors name.
        let strings: [Int]
    }

    private struct Loaded {
        let rules: [Rule]
        /// The strings, each already written as JSON.
        let strings: [String]
        let generic: Range<Int>
        let frames: Range<Int>
        let specific: Range<Int>
        let genericStrings: Int
        let frameStrings: Int
        /// The top frame's rules where no site's own match: the same text every time.
        let genericText: String
    }

    private let lock = NSLock()
    private var tried = false
    private var loaded: Loaded?

    private var ruleset: Loaded? {
        lock.lock(); defer { lock.unlock() }
        if !tried { tried = true; loaded = Self.read(Consent.data("compact-rules.json")) }
        return loaded
    }

    /// How many rules there are; 0 if they couldn't be read.
    var count: Int { ruleset?.rules.count ?? 0 }

    /// The rules whose address pattern Foundation can't read.
    var unreadable: [String] { ruleset?.rules.filter { !$0.pattern.isEmpty && $0.expression == nil }.map(\.name) ?? [] }

    /// The compact ruleset for a frame at `url`, as JSON; nil without rules.
    func rules(for url: String, isMain: Bool) -> String? {
        guard let set = ruleset else { return nil }
        if !isMain {
            return Self.write(set, set.frames.filter { Self.runs(set.rules[$0], top: false, url) }, upTo: set.frameStrings)
        }
        let own = set.specific.filter { Self.runs(set.rules[$0], top: true, url) }
        guard !own.isEmpty else { return set.genericText }
        return Self.write(set, Array(set.generic) + own, upTo: set.strings.count)
    }

    /// Whether autoconsent would run `rule` in this frame at this address.
    private static func runs(_ rule: Rule, top: Bool, _ url: String) -> Bool {
        if top && rule.context == 1 { return false }
        if !top && [20, 22, 10, 12].contains(rule.context) { return false }
        guard !rule.pattern.isEmpty else { return true }
        guard let expression = rule.expression else { return false }
        return expression.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    /// The chosen rules, and the strings up to the last one they use, those
    /// they don't sent empty.
    private static func write(_ set: Loaded, _ chosen: [Int], upTo limit: Int) -> String {
        var used = Set<Int>()
        for index in chosen { used.formUnion(set.rules[index].strings) }
        let end = min(used.max().map { $0 + 1 } ?? 0, limit, set.strings.count)
        let strings = (0..<end).map { used.contains($0) ? set.strings[$0] : "\"\"" }
        return #"{"v":1,"s":["# + strings.joined(separator: ",") + #"],"r":["# + chosen.map { set.rules[$0].json }.joined(separator: ",") + "]}"
    }

    private static func read(_ data: Data?) -> Loaded? {
        guard let data, let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any], top["v"] as? Int == 1,
              let strings = top["s"] as? [String], let raw = top["r"] as? [[Any]], let index = top["index"] as? [String: Any],
              let generic = range(index["genericRuleRange"]), let frames = range(index["frameRuleRange"]),
              let specific = range(index["specificRuleRange"]),
              let genericStrings = index["genericStringEnd"] as? Int, let frameStrings = index["frameStringEnd"] as? Int,
              [generic, frames, specific].allSatisfy({ $0.upperBound <= raw.count }),
              max(genericStrings, frameStrings) <= strings.count else {
            NSLog("opal: cookie banners: autoconsent's rules are not in the form this Opal reads")
            return nil
        }
        var rules: [Rule] = []
        rules.reserveCapacity(raw.count)
        for item in raw {
            guard item.count >= 10, let name = item[1] as? String, let pattern = item[3] as? String, let context = item[4] as? Int,
                  let json = try? JSONSerialization.data(withJSONObject: item, options: .withoutEscapingSlashes) else { return nil }
            var named = Set((item[5] as? [Int]) ?? [])
            for steps in item[6...9] { gather(steps, into: &named) }
            rules.append(Rule(name: name, pattern: pattern, expression: pattern.isEmpty ? nil : try? NSRegularExpression(pattern: pattern),
                              context: context, json: String(decoding: json, as: UTF8.self), strings: named.sorted()))
        }
        let written = strings.map { (try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "\"\"" }
        let genericText = #"{"v":1,"s":["# + written.prefix(genericStrings).joined(separator: ",") + #"],"r":["#
            + rules[generic].map(\.json).joined(separator: ",") + "]}"
        return Loaded(rules: rules, strings: written, generic: generic, frames: frames, specific: specific,
                      genericStrings: genericStrings, frameStrings: frameStrings, genericText: genericText)
    }

    private static func range(_ value: Any?) -> Range<Int>? {
        guard let pair = value as? [Int], pair.count == 2, pair[0] >= 0, pair[0] <= pair[1] else { return nil }
        return pair[0]..<pair[1]
    }

    /// The strings a list of steps names, in it and in the steps it holds.
    private static func gather(_ steps: Any, into named: inout Set<Int>) {
        guard let steps = steps as? [[String: Any]] else { return }
        for step in steps {
            for key in ["e", "v", "c", "k", "w", "wv", "h", "cc"] {
                if let id = step[key] as? Int { named.insert(id) }
            }
            if let condition = step["if"] as? [String: Any] { gather([condition], into: &named) }
            for key in ["then", "else", "any"] { if let more = step[key] { gather(more, into: &named) } }
        }
    }
}
