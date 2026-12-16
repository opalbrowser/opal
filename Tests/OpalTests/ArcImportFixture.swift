import Foundation
@testable import Opal

// A made-up Arc folder for the import's tests: two spaces of the Default
// profile, favorites, pinned tabs, a folder, three Air Traffic Control
// rules (one that Opal cannot say) and a dozen archived tabs, some of them
// older than the Archive keeps. Nothing here was read from a real Arc.
//
// The shapes, and where each was taken from:
// - StorableSidebar.json: ArcSidebarTests' (this repo), which Opal's
//   importer already reads.
// - StorableLinkRouting.json: Cra's made-up profile,
//   Tests/Fixtures/Arc/StorableLinkRouting.json, and the reader it is for,
//   Sources/Cra/Services/Import/Importers.swift lines 424-451
//   (`linkRoute`, `linkDestination`).
// - StorableArchiveItems.json: Cra's Tests/Fixtures/Arc/StorableArchiveItems.json
//   and Importers.swift lines 359-385 (the "Archive" part of `plan`).
// Cra is (c) 2026 Victor Kildahl, MIT.
enum ArcImportFixture {
    /// Arc's ids of the two spaces.
    static func alpha(_ tag: String) -> String { "\(tag)-ALPHA" }
    static func beta(_ tag: String) -> String { "\(tag)-BETA" }

    static func sidebar(tag: String) -> Data {
        var items: [[String: Any]] = []
        func add(_ id: String, parent: String?, children: [String] = [], tab: String? = nil, title: String? = nil, kind: String = "itemContainer") {
            items.append(ArcSidebarTests.item(id, parent: parent, children: children, tab: tab, title: title, saved: tab.map { "Saved \($0)" }, kind: kind))
        }
        // The Default profile's favorites: the first space's pins.
        add("fav", parent: nil, children: ["fav-1", "fav-2"])
        add("fav-1", parent: "fav", tab: "https://\(tag)-mail.test/inbox")
        add("fav-2", parent: "fav", tab: "https://\(tag)-cal.test/week", title: "Calendar")
        // Alpha: two tabs that stay and a folder of two.
        add("a-pinned", parent: nil, children: ["a-1", "a-2", "a-folder"])
        add("a-1", parent: "a-pinned", tab: "https://\(tag)-alpha.test/one")
        add("a-2", parent: "a-pinned", tab: "https://\(tag)-alpha.test/two", title: "Second")
        add("a-folder", parent: "a-pinned", children: ["a-3", "a-4"], title: "Reading", kind: "list")
        add("a-3", parent: "a-folder", tab: "https://\(tag)-alpha.test/three")
        add("a-4", parent: "a-folder", tab: "https://\(tag)-alpha.test/four")
        add("a-unpinned", parent: nil)
        // Beta: two tabs that stay.
        add("b-pinned", parent: nil, children: ["b-1", "b-2"])
        add("b-1", parent: "b-pinned", tab: "https://\(tag)-beta.test/one")
        add("b-2", parent: "b-pinned", tab: "https://\(tag)-beta.test/two")
        add("b-unpinned", parent: nil)

        var list: [Any] = []
        for item in items { list += [item["id"]!, item] }
        let profile: [String: Any] = ["default": [String: Any]()]
        func space(_ id: String, _ title: String, _ half: String) -> [String: Any] {
            ["id": id, "title": title, "profile": profile, "containerIDs": ["pinned", "\(half)-pinned", "unpinned", "\(half)-unpinned"]]
        }
        let spaces = [space(alpha(tag), "Alpha \(tag)", "a"), space(beta(tag), "Beta \(tag)", "b")]
        var spaceList: [Any] = []
        for one in spaces { spaceList += [one["id"]!, one] }
        let json: [String: Any] = ["version": 1, "sidebar": ["containers": [
            ["global": [String: Any]()],
            ["items": list, "spaces": spaceList, "topAppsContainerIDs": [profile, "fav"]],
        ]]]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    /// One rule as Arc writes it. `style`: "contains" or "matches".
    static func rule(_ id: String, _ style: String, _ text: String, to destination: [String: Any]) -> [String: Any] {
        ["id": id,
         "sourceComponents": [["id": "src-\(id)", "componentType": ["urlMatch": ["_0": [style: [String: Any]()], "_1": text]]]],
         "destination": destination]
    }

    static func toSpace(_ id: String) -> [String: Any] { ["space": ["_0": ["space": ["_0": id]]]] }
    static let toRecent: [String: Any] = ["space": ["_0": ["mostRecent": [String: Any]()]]]
    static let toLittleArc: [String: Any] = ["littleArc": ["_0": ["mostRecent": [String: Any]()]]]

    static func rulesFile(_ rules: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["rules": rules, "defaultDestination": toLittleArc, "version": 1])
    }

    /// Three rules: "Contains" to Alpha, "Is equal to" to the space used
    /// last, and one that opens Little Arc, which no rule here can say.
    static func routing(tag: String) -> Data {
        rulesFile([
            rule("meet", "contains", "meet.\(tag).test", to: toSpace(alpha(tag))),
            rule("standup", "matches", "https://www.\(tag).test/standup/", to: toRecent),
            rule("peek", "contains", "peek.\(tag).test", to: toLittleArc),
        ])
    }

    static func archived(_ id: String, _ address: String, title: String, at: Date, reason: String = "auto", space: String?) -> [String: Any] {
        var entry: [String: Any] = [
            "sidebarItem": ["id": id, "title": NSNull(), "childrenIds": [String](), "createdAt": at.timeIntervalSinceReferenceDate - 3600,
                            "data": ["tab": ["savedURL": address, "savedTitle": title]]] as [String: Any],
            "reason": reason,
            "archivedAt": at.timeIntervalSinceReferenceDate,
        ]
        if let space { entry["source"] = ["space": ["_0": space]] }
        return entry
    }

    /// Twelve archived tabs: eight of the last month, three older, and one
    /// that is no web page.
    static func archive(tag: String, now: Date) -> Data {
        var items: [[String: Any]] = []
        for n in 1...8 {
            items.append(archived("\(tag)-arc-\(n)", "https://\(tag)-old.test/recent/\(n)", title: "Recent \(n)",
                                  at: now.addingTimeInterval(-Double(n) * 86_400), reason: n % 3 == 0 ? "manual" : "auto",
                                  space: n % 2 == 0 ? beta(tag) : alpha(tag)))
        }
        for n in 1...3 {
            items.append(archived("\(tag)-arc-old-\(n)", "https://\(tag)-old.test/gone/\(n)", title: "Gone \(n)",
                                  at: now.addingTimeInterval(-Double(30 + n * 10) * 86_400), space: alpha(tag)))
        }
        items.append(archived("\(tag)-arc-blank", "about:blank", title: "Blank", at: now.addingTimeInterval(-3600), reason: "manual", space: alpha(tag)))
        return try! JSONSerialization.data(withJSONObject: ["items": items, "version": 1])
    }

    /// The folder written out as Arc's is, and the source that reads it:
    /// `<folder>/Arc/User Data` its data, the three files beside it.
    static func write(tag: String, now: Date = Date()) throws -> (source: Chromium.Source, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-arc-fixture-\(tag)", isDirectory: true)
        let arc = folder.appendingPathComponent("Arc", isDirectory: true)
        let data = arc.appendingPathComponent("User Data", isDirectory: true)
        try FileManager.default.createDirectory(at: data.appendingPathComponent("Default", isDirectory: true), withIntermediateDirectories: true)
        try sidebar(tag: tag).write(to: arc.appendingPathComponent("StorableSidebar.json"))
        try routing(tag: tag).write(to: arc.appendingPathComponent(ArcLinkRules.fileName))
        try archive(tag: tag, now: now).write(to: arc.appendingPathComponent(ArcArchive.fileName))
        var source = Chromium.Source(name: "Arc", folder: "Opal missing import fixture", service: "", account: "", bundle: TabImport.arc)
        source.dataRoot = data
        return (source.authorizingImport(), folder)
    }
}
