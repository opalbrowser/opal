import Foundation
import OpalStore

// The bench's way to an Arc import: `import arc PATH`, `import undo` and
// `import report`, in a test world only.
//
// `import arc` never reads the Arc on this Mac. It takes a folder laid out
// as Arc's own (StorableSidebar.json, StorableLinkRouting.json,
// StorableArchiveItems.json, boosts/ and User Data/ in it), and only one
// holding a file named `opal-fixture`, which no real Arc folder has: a path
// given by mistake, the real folder's or a backup's, is refused before
// anything in it is opened. The import itself is Settings' Bring In
// (TabBringer.run), with every place taken.

extension Bench {
    /// The file a fixture folder says it is one by.
    static let arcFixtureMark = "opal-fixture"

    /// Why a folder may not be imported from, nil when it may.
    static func arcFixtureTrouble(_ folder: URL) -> String? {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            return "no such folder"
        }
        guard files.fileExists(atPath: folder.appendingPathComponent(arcFixtureMark).path) else {
            return "not a fixture: the folder holds no file named \(arcFixtureMark)"
        }
        // Belt and braces: never under Application Support, whatever it holds.
        let real = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath().path
        if folder.resolvingSymlinksInPath().path.hasPrefix(real + "/") { return "a folder under Application Support is never a fixture" }
        return nil
    }

    func arcImportCommand(_ what: String, _ request: [String: Any], browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { answer(["error": "import is for --test runs"]); return }
        let ledger = ImportLedger.shared
        func state() -> [String: Any] {
            var out: [String: Any] = [
                "undoable": ledger.undoable != nil,
                "batches": ledger.batches.count,
                "spaces": browser.spaces.map { ["name": $0.name, "origin": $0.origin ?? "", "pages": browser.pages(in: $0.id).count] as [String: Any] },
                "routes": LinkRoutes.shared.routes.map { route -> [String: Any] in
                    ["site": route.site, "main": route.opensInMain == true,
                     "space": route.space == LinkRoutes.recentSpaceID ? "Recent space" : browser.spaces.first { $0.id == route.space }?.name ?? "?"]
                },
                "archive": TabArchive.shared.entries.count,
            ]
            if let last = ledger.last {
                out["report"] = last.report.plain
                out["summary"] = last.report.summary
                out["added"] = ["spaces": last.spaces.count, "tabs": last.tabs.count, "routes": last.routes.count,
                                "archived": last.archived.count, "boosts": last.boosts.count]
            }
            if let undone = ledger.undone { out["undone"] = undone }
            return out
        }
        switch what {
        case "report":
            answer(state())
        case "undo":
            guard let batch = ledger.undoable else { answer(["error": "no import to undo"]); return }
            let done = Browser.importHome(of: batch, or: browser).undoImport(batch)
            ledger.took(back: batch, said: done.words)
            var out = state()
            out["removed"] = ["spaces": done.spaces, "tabs": done.tabs, "rules": done.rules, "archived": done.archived, "boosts": done.boosts]
            out["kept"] = ["spaces": done.spacesKept, "tabs": done.tabsKept, "rules": done.rulesKept] as [String: Any]
            answer(out)
        default:
            guard let path = request["path"] as? String else {
                answer(["error": "import arc needs a fixture folder: it never reads the Arc on this Mac"])
                return
            }
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            if let trouble = Self.arcFixtureTrouble(folder) {
                answer(["error": "import arc \(path): \(trouble)"])
                return
            }
            guard var source = Chromium.known.first(where: { $0.bundle == TabImport.arc }) else {
                answer(["error": "Arc is not a browser Opal knows"])
                return
            }
            source.dataRoot = folder.appendingPathComponent("User Data", isDirectory: true)
            source = source.authorizingImport()
            let arc = source
            TabImport.load(arc) { outcome in
                let places = (try? outcome.get()) ?? []
                TabBringer.run(places, withOpen: request["open"] as? Bool ?? false, asSpaces: true, from: arc, into: browser)
                var out = state()
                if case .failure(let error) = outcome { out["trouble"] = TabImport.explain(error, from: arc) }
                answer(out)
            }
        }
    }
}
