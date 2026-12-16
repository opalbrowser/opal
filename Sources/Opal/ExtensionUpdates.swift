import Foundation

/// One hourly update clock for the folders shared by every sign-in.
@MainActor
final class ExtensionUpdates {
    static let shared = ExtensionUpdates(settings: Store.settings)
    private let settings: UserDefaults
    private let now: () -> Date
    private(set) var clock: Timer?
    private(set) var round: Task<Void, Never>?
    private var pending: [String: Task<Bool, Never>] = [:]
    private var awaitingConsent: Set<String> = []
    private var deferredFailures: UInt64 = 0

    init(settings: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.now = now
    }

    /// A pending update may be awaiting permission. Share its result rather
    /// than letting another check overwrite its staged package.
    func updating(_ id: String, perform: @escaping @MainActor () async -> Bool) async -> Bool {
        if awaitingConsent.contains(id) { return true }
        if let task = pending[id] { return await task.value }
        let task = Task { await perform() }
        pending[id] = task
        defer { pending[id] = nil }
        return await task.value
    }

    /// A consent question can remain open for days. Hold this ID and its
    /// candidate while letting the hourly round finish for everyone else.
    func deferForConsent(_ id: String, perform: @escaping @MainActor () async -> Void) {
        guard awaitingConsent.insert(id).inserted else { return }
        Task { [self] in
            defer { awaitingConsent.remove(id) }
            await perform()
        }
    }

    func check(perform: @escaping @MainActor () async -> Bool) {
        // Set the clock even when startup's successful check is recent.
        if clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(perform: perform) }
            }
            clock?.tolerance = 300
        }
        let date = now()
        let retry = settings.object(forKey: "extensions.retry") as? Date
        let checked = settings.object(forKey: "extensions.checked") as? Date
        // A round finishes just after its tick. The tolerance keeps a retry
        // a few seconds after the next tick from waiting a second hour.
        let due = retry ?? checked?.addingTimeInterval(3600) ?? .distantPast
        guard round == nil, date >= due.addingTimeInterval(-300) else { return }
        let generation = deferredFailures
        round = Task { [weak self] in
            guard let self else { return }
            let success = await perform()
            // A deferred consent can fail while this round awaits another
            // request. Its recorded backoff must survive that round's result.
            if generation == deferredFailures { record(success: success) }
            round = nil
        }
    }

    func failed() {
        deferredFailures &+= 1
        record(success: false)
    }

    private func record(success: Bool) {
        let finished = now()
        if success {
            settings.set(finished, forKey: "extensions.checked")
            settings.removeObject(forKey: "extensions.retry")
            settings.removeObject(forKey: "extensions.failures")
        } else {
            let failures = min(max(settings.integer(forKey: "extensions.failures"), 0), 5) + 1
            let delay = min(3600 * pow(2, Double(failures - 1)), 20 * 3600)
            settings.set(failures, forKey: "extensions.failures")
            settings.set(finished.addingTimeInterval(delay), forKey: "extensions.retry")
        }
    }

}

/// Read the answer for this extension, never the XML declaration's version
/// or a different app's update in the same response.
final class ExtensionUpdateManifest: NSObject, XMLParserDelegate {
    enum Refused: Error { case reply }
    private let id: String
    private var app: String?
    private var checks: [[String: String]] = []

    private init(id: String) { self.id = id }

    static func version(in data: Data, id: String, current: String) throws -> String? {
        let result = ExtensionUpdateManifest(id: id)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = result
        guard parser.parse(), result.checks.count == 1,
              let check = result.checks.first, let status = check["status"] else { throw Refused.reply }
        if status == "noupdate" || status == "error-unknownApplication" { return nil }
        guard status == "ok", let version = check["version"],
              version.range(of: #"^[0-9]+(?:\.[0-9]+){0,3}$"#, options: .regularExpression) != nil else { throw Refused.reply }
        return version.compare(current, options: .numeric) == .orderedDescending ? version : nil
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        if elementName == "app" { app = attributes["appid"] }
        if elementName == "updatecheck", app == id { checks.append(attributes) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "app" { app = nil }
    }
}
