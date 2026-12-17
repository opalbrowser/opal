import Foundation
import Testing
@testable import Opal

/// Opera and Opera GX, read from folders made here in both of the shapes
/// Opera has kept. Never a real profile.
struct OperaImportTests {
    static func known(_ name: String) throws -> Chromium.Source {
        try #require(Chromium.known.first { $0.name == name })
    }

    @Test func operaAndOperaGXAreKnown() throws {
        for (name, folder) in [("Opera", "com.operasoftware.Opera"), ("Opera GX", "com.operasoftware.OperaGX")] {
            let source = try Self.known(name)
            #expect(source.folder == folder)
            #expect(source.bundle == folder)
        }
    }

    /// People who read Opera GX's passwords disagree on what its key is
    /// called: its own name is asked for first, then Opera's.
    @Test func operaGXAsksForItsOwnKeyThenOperas() throws {
        #expect(try Self.known("Opera").keys.map(\.service) == ["Opera Safe Storage"])
        let gx = try Self.known("Opera GX").keys
        #expect(gx.map(\.service) == ["Opera GX Safe Storage", "Opera Safe Storage"])
        #expect(gx.map(\.account) == ["Opera GX", "Opera"])
        #expect(try Self.known("Chrome").keys.map(\.service) == ["Chrome Safe Storage"])
    }

    /// Opera kept its first profile in the data folder itself: still the
    /// first one, sharing Opal's first sign-ins, and its side profiles come too.
    @Test func aProfileInTheDataFolderItselfIsTheFirst() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try fixture.write("Preferences", Data("{}".utf8))
        try fixture.write("Sessions/Session_1", ChromiumSessionTests.session)
        try fixture.write("_side_profiles/73_1/Sessions/Session_1", ChromiumSessionTests.session)
        let places = try TabImport.places(in: fixture.source(Self.known("Opera")))
        #expect(places.map(\.id) == ["Opera:Default", "Opera:73_1"])
        #expect(places.map(\.shared) == [true, false])
        #expect(places.first?.pinned.count == 1)
    }

    /// Newer Opera keeps it in Default, as every other Chromium browser
    /// does, whatever it left behind in the folder above.
    @Test func aDefaultFolderWinsOverWhatIsLeftBesideIt() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try fixture.write("Preferences", Data("{}".utf8))
        try fixture.write("Default/Sessions/Session_1", ChromiumSessionTests.session)
        let places = try TabImport.places(in: fixture.source(Self.known("Opera GX")))
        #expect(places.map(\.id) == ["Opera GX:Default"])
    }

    /// Password managers leave a folder for browsers that aren't here, with
    /// nothing in it but how to reach them.
    @Test func aFolderWithOnlyAPasswordManagersHelperIsNoBrowser() throws {
        let fixture = ImportFixture()
        defer { fixture.remove() }
        try fixture.write("bare/NativeMessagingHosts/one.json", Data("{}".utf8))
        for name in ["Local State", "Default/Preferences", "First Run"] { try fixture.write("used/" + name, Data("{}".utf8)) }
        #expect(!Chromium.Source.inhabited(fixture.root.appendingPathComponent("bare")))
        #expect(Chromium.Source.inhabited(fixture.root.appendingPathComponent("used")))
        #expect(!Chromium.Source.inhabited(fixture.root.appendingPathComponent("missing")))
    }

    /// No browser's own folder is ever uploaded from.
    @Test func everyKnownBrowsersFolderIsBarredFromUploads() {
        let barred = AgentFiles.browserFolders
        for folder in Chromium.known.map(\.folder) + Firefox.known.map(\.folder) {
            #expect(barred.contains { folder == $0 || folder.hasPrefix($0 + "/") }, "\(folder)")
        }
    }
}
