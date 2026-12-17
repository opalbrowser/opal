// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Opal",
    platforms: [.macOS("15.4")],
    dependencies: [
        // History's database (Diary): migrations, observation. MIT.
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
        // Opal updating itself (SoftwareUpdate.swift): an EdDSA-signed
        // appcast, checked, downloaded and installed on quit. MIT. Not the
        // 2.11 beta.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(name: "OpalCoreClient", path: "OpalCore/Client/Sources/OpalCoreClient",
                swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]),
        // What syncs between your Macs and iPhone, and how two copies of it
        // become one (PLAN-sync.md). No AppKit, no UIKit: the iPhone app
        // takes the same module.
        .target(
            name: "SyncKit",
            path: "Sources/SyncKit",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        // The design system: colors, corners, motion, icons, the one
        // button and the keys drawn on it. Nothing in it knows the app;
        // Opal re-exports it (Design.swift), so every file sees it.
        .target(
            name: "OpalDesign",
            path: "Sources/OpalDesign",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        // Where the app keeps its things (Store: the folder, the settings, a
        // test run's own of both), one SQLite connection type and the
        // keychain asked without its window. The app and the mail engine
        // both use it.
        .target(
            name: "OpalStore",
            path: "Sources/OpalStore",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        // The mail engine without a window: Gmail, the store on this Mac,
        // sync, search, the splits, sense, memory, invitations, files. Opal
        // re-exports it (MailCoreEdges.swift), so every file sees it.
        .target(
            name: "MailCore",
            dependencies: ["OpalStore"],
            path: "Sources/MailCore",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        // What an update is and how it is put in place, without a window:
        // the feed, when a copy takes a release, the swap of the bundle. The
        // app and the agent that updates it while it is closed share it.
        .target(
            name: "OpalUpdate",
            dependencies: ["OpalStore"],
            path: "Sources/OpalUpdate",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        // That agent: started by launchd from the app's bundle at login and
        // every four hours, it updates an Opal that isn't open, then quits.
        .executableTarget(
            name: "OpalUpdater",
            dependencies: ["OpalStore", "OpalUpdate"],
            path: "Sources/OpalUpdater",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        .target(
            name: "NativeTextInput",
            path: "Sources/NativeTextInput",
            publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        // History's database through GRDB, kept in a module of its own so
        // GRDB's names stay out of the browser's code, its extension members
        // too since Opal builds with MemberImportVisibility: GRDB's
        // joined(separator:) on SQL once took over BoostScript's (c426a7c).
        .target(
            name: "DiaryStore",
            dependencies: ["OpalStore", .product(name: "GRDB", package: "GRDB.swift")],
            path: "Sources/DiaryStore",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        .executableTarget(
            name: "Opal",
            dependencies: ["SyncKit", "OpalDesign", "OpalStore", "MailCore", "OpalUpdate", "OpalCoreClient", "NativeTextInput",
                           "DiaryStore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Opal",
            // Same reasoning as the canvas app next door: the whole interface is
            // main-thread by nature, and Swift 6's strict isolation buys nothing
            // here but ceremony. MemberImportVisibility is on, as for every
            // Swift module but OpalTests, which ships in nothing: a package
            // one module imports can't change how the app's own code reads.
            // The modules nearly every file uses are imported once, in
            // SharedImports.swift.
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")],
            // SwiftPM stamps the binary as built against the deployment
            // target's SDK, and AppKit takes that at its word: every control
            // is drawn the way macOS 15 drew it. Stamped with the SDK it is
            // actually built with, the settings window, menus and alerts get
            // the current look.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-platform_version", "-Xlinker", "macos", "-Xlinker", "15.4", "-Xlinker", "26.0"])]
        ),
        // What ./bench can't see: the pure parts, parsers and rules, held to
        // fixed inputs. `swift test`. One folder, a file per area.
        .testTarget(
            name: "OpalTests",
            dependencies: ["Opal", "SyncKit", "OpalDesign", "OpalStore", "MailCore", "MailCoreFakes", "OpalUpdate", "DiaryStore", "TestClipboard"],
            path: "Tests/OpalTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // A clipboard of the tests' own, so a run never takes the Mac's.
        .target(
            name: "TestClipboard",
            path: "Tests/TestClipboard",
            publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        // Gmail kept in memory and old mail stores, for both test targets.
        .target(
            name: "MailCoreFakes",
            dependencies: ["MailCore"],
            path: "Tests/MailCoreFakes",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
        // The mail engine's own tests: they build MailCore alone, not the app.
        .testTarget(
            name: "MailCoreTests",
            dependencies: ["MailCore", "OpalStore", "MailCoreFakes"],
            path: "Tests/MailCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("MemberImportVisibility")]
        ),
    ]
)
