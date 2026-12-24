import Foundation
import Testing

/// What every file of the app sees without importing it: a module added
/// here can change how code far from it reads, as GRDB changed Boosts'.
struct SharedImportsTests {
    private func exported(_ file: URL) throws -> [String] {
        try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .filter { $0.hasPrefix("@_exported import ") }.map { String($0.dropFirst("@_exported import ".count)) }
    }

    @Test func onlyTheseModulesReachEveryFile() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Opal")
        #expect(try exported(app.appendingPathComponent("SharedImports.swift")).sorted()
                == ["Combine", "CoreGraphics", "OpalCoreClient", "OpalStore", "SwiftUI", "WebKit", "os"])
        var everywhere = Set<String>()
        for case let file as URL in try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        where file.pathExtension == "swift" { everywhere.formUnion(try exported(file)) }
        #expect(everywhere.isDisjoint(with: ["GRDB", "Sparkle", "DiaryStore", "SyncKit"]), "a package's names stay in the files that import it")
    }
}
