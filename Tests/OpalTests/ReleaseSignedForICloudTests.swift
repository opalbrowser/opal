import Foundation
import Testing

/// Every release is signed for iCloud (AGENTS.md): `scripts/opal/release.sh`
/// finds the provisioning profile with `scripts/opal/release-profile.sh`,
/// asks `scripts/opal/signed-for-icloud.sh` about the app it built and stops
/// before Apple sees it if the answer is no. The scripts are run here over
/// small bundles signed ad hoc, which codesign allows with any entitlement,
/// and over a throwaway repository with a worktree.
@Suite struct ReleaseSignedForICloudTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let script = root.appendingPathComponent("scripts/opal/signed-for-icloud.sh")

    private static let whole: [String: Any] = [
        "com.apple.application-identifier": "TEAM123456.app.opal.browser",
        "com.apple.developer.team-identifier": "TEAM123456",
        "com.apple.developer.icloud-container-identifiers": ["iCloud.app.opal.browser"],
        "com.apple.developer.icloud-services": ["CloudKit"],
        "com.apple.developer.icloud-container-environment": "Production",
        "com.apple.developer.aps-environment": "production",
    ]

    /// What a profile grants, as Apple writes it for a Developer ID profile.
    private static let granted: [String: Any] = [
        "com.apple.application-identifier": "TEAM123456.app.opal.browser",
        "com.apple.developer.team-identifier": "TEAM123456",
        "com.apple.developer.icloud-container-identifiers": ["iCloud.app.opal.browser"],
        "com.apple.developer.icloud-services": "*",
        "com.apple.developer.icloud-container-environment": ["Development", "Production"],
        "com.apple.developer.aps-environment": "production",
    ]

    /// A profile's bytes: its property list inside a signed envelope.
    private static func profile(_ entitlements: [String: Any] = granted,
                                expires: Date = Date(timeIntervalSinceNow: 86_400 * 365)) throws -> Data {
        let plist: [String: Any] = ["Entitlements": entitlements, "ExpirationDate": expires,
                                    "DeveloperCertificates": [Data("a certificate".utf8)]]
        var data = Data([0x30, 0x82, 0x01, 0x02])
        data.append(try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
        data.append(Data([0xA0, 0x82, 0x03]))
        return data
    }

    private struct Ran { let status: Int32; let said: String }

    private func run(_ tool: String, _ arguments: [String], in folder: URL? = nil,
                     environment: [String: String] = [:]) throws -> Ran {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = folder }
        var all = ProcessInfo.processInfo.environment
        all["OPAL_PROVISION_PROFILE"] = nil
        process.environment = all.merging(environment) { $1 }
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Ran(status: process.terminationStatus, said: String(decoding: data, as: UTF8.self))
    }

    /// A bundle signed ad hoc with `entitlements`, around `profile` if any.
    private func app(_ entitlements: [String: Any]?, profile: Data?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opal-icloud-\(UUID().uuidString)")
        let app = folder.appendingPathComponent("Opal.app"), contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/opal"))
        let info: [String: Any] = ["CFBundleIdentifier": "app.opal.browser", "CFBundleExecutable": "opal",
                                   "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        if let profile { try profile.write(to: contents.appendingPathComponent("embedded.provisionprofile")) }
        var arguments = ["--force", "-s", "-"]
        if let entitlements {
            let file = folder.appendingPathComponent("entitlements.plist")
            try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0).write(to: file)
            arguments += ["--entitlements", file.path]
        }
        let signed = try run("/usr/bin/codesign", arguments + [app.path])
        try #require(signed.status == 0, "codesign: \(signed.said)")
        return app
    }

    private func asked(_ entitlements: [String: Any]?, profile: Data?) throws -> Ran {
        let app = try app(entitlements, profile: profile)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let answer = try run("/bin/bash", [Self.script.path, app.path])
        // Only the names of keys are printed, never the team.
        #expect(!answer.said.contains("TEAM123456"), "\(answer.said)")
        return answer
    }

    private func asked(_ entitlements: [String: Any]?) throws -> Ran {
        try asked(entitlements, profile: try Self.profile())
    }

    @Test func anAppWithEveryKeyAndItsProfilePasses() throws {
        let answer = try asked(Self.whole)
        #expect(answer.status == 0, "\(answer.said)")
        #expect(answer.said.contains("signed for iCloud"))
    }

    @Test func anAppSignedWithoutTheKeysIsRefused() throws {
        let answer = try asked(nil, profile: nil)
        #expect(answer.status != 0)
        #expect(answer.said.contains("not signed for iCloud"))
    }

    @Test func theKeysWithoutTheProfileAreRefused() throws {
        let answer = try asked(Self.whole, profile: nil)
        #expect(answer.status != 0)
        #expect(answer.said.contains("no Contents/embedded.provisionprofile"))
    }

    /// The keys in the signature mean nothing to macOS without a profile
    /// behind them that is still good, made for this app, and grants them:
    /// such an app is notarized and then does not open.
    @Test func aProfileThatCannotBeReadIsRefused() throws {
        let answer = try asked(Self.whole, profile: Data("profile".utf8))
        #expect(answer.status != 0)
        #expect(answer.said.contains("cannot be read"))
    }

    @Test func aProfileThatHasExpiredIsRefused() throws {
        let answer = try asked(Self.whole, profile: try Self.profile(expires: Date(timeIntervalSinceNow: -3600)))
        #expect(answer.status != 0)
        #expect(answer.said.contains("expired"))
    }

    @Test func aProfileMadeForAnotherAppIsRefused() throws {
        var grants = Self.granted
        grants["com.apple.application-identifier"] = "TEAM123456.app.opal.other"
        let answer = try asked(Self.whole, profile: try Self.profile(grants))
        #expect(answer.status != 0)
        #expect(answer.said.contains("made for another app"))
    }

    @Test func aProfileThatDoesNotGrantAKeyIsRefused() throws {
        for key in ["com.apple.developer.icloud-container-identifiers", "com.apple.developer.icloud-services",
                    "com.apple.developer.icloud-container-environment", "com.apple.developer.aps-environment"] {
            var grants = Self.granted
            grants[key] = nil
            let answer = try asked(Self.whole, profile: try Self.profile(grants))
            #expect(answer.status != 0, "without \(key)")
            #expect(answer.said.contains("does not grant \(key)"), "\(answer.said)")
        }
    }

    /// The app reads the container and the services as lists of words
    /// (ICloudProvisioning.current): one word alone is not a list to it.
    @Test func aKeyThatIsNotAListIsRefused() throws {
        var keys = Self.whole
        keys["com.apple.developer.icloud-container-identifiers"] = "iCloud.app.opal.browser"
        let answer = try asked(keys)
        #expect(answer.status != 0)
        #expect(answer.said.contains("com.apple.developer.icloud-container-identifiers"))
    }

    @Test func pushForDevelopmentIsRefused() throws {
        var keys = Self.whole
        keys["com.apple.developer.aps-environment"] = "development"
        let answer = try asked(keys)
        #expect(answer.status != 0)
        #expect(answer.said.contains("com.apple.developer.aps-environment"))
    }

    /// The disk image's layout leaves a Finder attribute on the app's
    /// folder, which the strict check calls detritus though the seal holds
    /// and macOS opens the app: the released app is asked about there too.
    @Test func theAppAsItSitsInTheDiskImagePasses() throws {
        let app = try app(Self.whole, profile: try Self.profile())
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let marked = try run("/usr/bin/xattr", ["-wx", "com.apple.FinderInfo", String(repeating: "00", count: 8) + "0010"
                                                + String(repeating: "00", count: 22), app.path])
        try #require(marked.status == 0, "\(marked.said)")
        let answer = try run("/bin/bash", [Self.script.path, app.path])
        #expect(answer.status == 0, "\(answer.said)")
    }

    @Test func aSealThatIsBrokenIsRefused() throws {
        let app = try app(Self.whole, profile: try Self.profile())
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try Data("changed".utf8).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let answer = try run("/bin/bash", [Self.script.path, app.path])
        #expect(answer.status != 0)
        #expect(answer.said.contains("does not verify"), "\(answer.said)")
    }

    @Test func aBundleThatIsNotSignedIsRefused() throws {
        let app = try app(Self.whole, profile: try Self.profile())
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        #expect(try run("/usr/bin/codesign", ["--remove-signature", app.path]).status == 0)
        let answer = try run("/bin/bash", [Self.script.path, app.path])
        #expect(answer.status != 0)
        #expect(answer.said.contains("not signed for iCloud"))
    }

    /// A release reaches the Production database: one signed for CloudKit's
    /// development environment would sync into the wrong one.
    @Test func theDevelopmentEnvironmentIsRefused() throws {
        var keys = Self.whole
        keys["com.apple.developer.icloud-container-environment"] = "Development"
        let answer = try asked(keys)
        #expect(answer.status != 0)
        #expect(answer.said.contains("Production"))
    }

    @Test func eachMissingKeyIsNamed() throws {
        for key in ["com.apple.developer.icloud-container-identifiers", "com.apple.developer.icloud-services",
                    "com.apple.developer.aps-environment", "com.apple.developer.team-identifier"] {
            var keys = Self.whole
            keys[key] = nil
            let answer = try asked(keys)
            #expect(answer.status != 0, "without \(key)")
            #expect(answer.said.contains(key), "\(answer.said)")
        }
    }

    @Test func anAppMadeForAnotherIdIsRefused() throws {
        var keys = Self.whole
        keys["com.apple.application-identifier"] = "TEAM123456.app.opal.other"
        let answer = try asked(keys)
        #expect(answer.status != 0)
        #expect(answer.said.contains("com.apple.application-identifier"))
    }

    // MARK: - Where the release finds the profile

    private static let finder = root.appendingPathComponent("scripts/opal/release-profile.sh")

    /// A repository with the finder in it and one worktree beside it.
    private func checkouts() throws -> (main: URL, worktree: URL) {
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                 appropriateFor: FileManager.default.temporaryDirectory, create: true)
        let main = folder.appendingPathComponent("main checkout"), worktree = folder.appendingPathComponent("a worktree")
        try FileManager.default.createDirectory(at: main.appendingPathComponent("scripts/opal"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.finder, to: main.appendingPathComponent("scripts/opal/release-profile.sh"))
        try Data("*.provisionprofile\n".utf8).write(to: main.appendingPathComponent(".gitignore"))
        for arguments in [["init", "-q"], ["add", "-A"],
                          ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "one"],
                          ["worktree", "add", "-q", "--detach", worktree.path]] {
            let git = try run("/usr/bin/git", arguments, in: main)
            try #require(git.status == 0, "git \(arguments): \(git.said)")
        }
        return (main.resolvingSymlinksInPath(), worktree.resolvingSymlinksInPath())
    }

    private func found(in checkout: URL, environment: [String: String] = [:]) throws -> Ran {
        try run("/bin/bash", [checkout.appendingPathComponent("scripts/opal/release-profile.sh").path], environment: environment)
    }

    private func path(_ answer: Ran) -> String {
        URL(fileURLWithPath: answer.said.trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath().path
    }

    /// What went wrong from 0.10.2 to 0.19.2: the profile is git-ignored, so
    /// a worktree has none of its own.
    @Test func aWorktreeFindsTheMainCheckoutsProfile() throws {
        let (main, worktree) = try checkouts()
        defer { try? FileManager.default.removeItem(at: main.deletingLastPathComponent()) }
        try Data("p".utf8).write(to: main.appendingPathComponent("opal.provisionprofile"))
        let answer = try found(in: worktree)
        #expect(answer.status == 0, "\(answer.said)")
        #expect(path(answer) == main.appendingPathComponent("opal.provisionprofile").path)
    }

    @Test func aCheckoutsOwnProfileComesFirst() throws {
        let (main, worktree) = try checkouts()
        defer { try? FileManager.default.removeItem(at: main.deletingLastPathComponent()) }
        for checkout in [main, worktree] { try Data("p".utf8).write(to: checkout.appendingPathComponent("opal.provisionprofile")) }
        #expect(path(try found(in: worktree)) == worktree.appendingPathComponent("opal.provisionprofile").path)
        #expect(path(try found(in: main)) == main.appendingPathComponent("opal.provisionprofile").path)
    }

    @Test func withNoProfileAnywhereNothingIsFound() throws {
        let (main, worktree) = try checkouts()
        defer { try? FileManager.default.removeItem(at: main.deletingLastPathComponent()) }
        for checkout in [main, worktree] {
            let answer = try found(in: checkout)
            #expect(answer.status != 0)
            #expect(answer.said.contains("no opal.provisionprofile"), "\(answer.said)")
        }
    }

    @Test func aNamedProfileIsTheOneUsedAndMustExist() throws {
        let (main, worktree) = try checkouts()
        defer { try? FileManager.default.removeItem(at: main.deletingLastPathComponent()) }
        try Data("p".utf8).write(to: main.appendingPathComponent("opal.provisionprofile"))
        let named = main.deletingLastPathComponent().appendingPathComponent("named.provisionprofile")
        let missing = try found(in: worktree, environment: ["OPAL_PROVISION_PROFILE": named.path])
        #expect(missing.status != 0)
        #expect(missing.said.contains("OPAL_PROVISION_PROFILE"), "\(missing.said)")
        try Data("p".utf8).write(to: named)
        #expect(path(try found(in: worktree, environment: ["OPAL_PROVISION_PROFILE": named.path])) == named.resolvingSymlinksInPath().path)
    }

    /// The release builds with the profile the finder names, stops when it
    /// names none, and asks about the app before Apple sees it.
    @Test func theReleaseBuildsWithTheProfileAndAsksBeforeNotarizing() throws {
        let release = try String(contentsOf: Self.root.appendingPathComponent("scripts/opal/release.sh"), encoding: .utf8)
        let finds = try #require(release.range(of: "OPAL_PROVISION_PROFILE=\"$(scripts/opal/release-profile.sh)\" || exit 1\n  export OPAL_PROVISION_PROFILE\n  ./build.sh\n"))
        let asks = try #require(release.range(of: "\nscripts/opal/signed-for-icloud.sh \"$APP\" \\\n  || { echo \"every release is signed for iCloud: nothing was released\" >&2; exit 1; }\n"))
        let notarizes = try #require(release.range(of: "notarize \"$ZIP\""))
        #expect(finds.lowerBound < asks.lowerBound && asks.lowerBound < notarizes.lowerBound,
                "the app is asked about after it is built and before Apple sees it")
        #expect(release.components(separatedBy: "./build.sh\n").count == 2, "one build, the one with the profile")
    }
}
