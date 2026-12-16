import XCTest
@testable import Opal

/// Which builds Sparkle updates (SoftwareUpdate.feed) and what Settings ›
/// General's update rows say in each phase: nothing about Sparkle itself,
/// which the loopback run (scripts/opal/sparkle-loopback.sh) shows working.
@MainActor
final class SoftwareUpdateTests: XCTestCase {
    private let github = "https://github.com/opalbrowser/opal/releases/latest/download/appcast.xml"
    private let key = "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ="

    func testABuildUpdatesOnlyWithAFeedAndAKey() {
        XCTAssertEqual(SoftwareUpdate.feed(in: ["SUFeedURL": github, "SUPublicEDKey": key], testing: false),
                       URL(string: github))
        // Opal Dev and every ad hoc build: build.sh writes neither.
        XCTAssertNil(SoftwareUpdate.feed(in: [:], testing: false))
        // A feed with no key to check an update against is no feed.
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUFeedURL": github], testing: false))
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUFeedURL": github, "SUPublicEDKey": "  "], testing: false))
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUPublicEDKey": key], testing: false))
    }

    func testTheBrowserPeopleUseReadsOnlyHTTPS() {
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key], testing: false))
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUFeedURL": "http://127.0.0.1:8123/appcast.xml", "SUPublicEDKey": key], testing: false))
    }

    func testATestWorldReadsOnlyThisMacsFeed() {
        // A test run of the owner's signed build is never updated from GitHub.
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUFeedURL": github, "SUPublicEDKey": key], testing: true))
        for loopback in ["http://127.0.0.1:8123/appcast.xml", "http://localhost:9/appcast.xml", "https://localhost/appcast.xml"] {
            XCTAssertEqual(SoftwareUpdate.feed(in: ["SUFeedURL": loopback, "SUPublicEDKey": key], testing: true),
                           URL(string: loopback), loopback)
        }
        XCTAssertNil(SoftwareUpdate.feed(in: ["SUFeedURL": "http://127.0.0.1.example.com/a.xml", "SUPublicEDKey": key], testing: true))
    }

    func testRestartNeverReopensATestRunOutsideItsWorld() {
        // Sparkle reopens Opal without OPAL_PROBE: a copy named a test world
        // only by it would reopen as the browser somebody uses.
        XCTAssertTrue(SoftwareUpdate.reopensOutsideItsWorld(testing: true, executable: "/tmp/x/Opal.app/Contents/MacOS/opal"))
        // In a build folder it is a test run either way (Store.testing).
        XCTAssertFalse(SoftwareUpdate.reopensOutsideItsWorld(testing: true, executable: "/r/.build/loop/Opal.app/Contents/MacOS/opal"))
        XCTAssertFalse(SoftwareUpdate.reopensOutsideItsWorld(testing: false, executable: "/Applications/Opal.app/Contents/MacOS/opal"))
    }

    func testTheUnitTestHostDoesntUpdate() {
        XCTAssertNil(SoftwareUpdate.feed)
        XCTAssertFalse(SoftwareUpdate.live)
    }

    func testTheVersionRowSaysWhatIsTrue() {
        let next = SoftwareUpdate.Release(version: "0.10.0", build: "202612091200")
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func both(_ phase: SoftwareUpdate.Phase, checked: Date? = nil, automatic: Bool = true) -> [String] {
            [SoftwareUpdate.title(phase, version: "0.9.0"),
             SoftwareUpdate.detail(phase, checked: checked, automatic: automatic, now: now)]
        }
        // Not set up: no "Up to date", no "looks every hour".
        XCTAssertEqual(both(.off(nil)), ["Opal 0.9.0", "This build doesn't update itself"])
        XCTAssertEqual(both(.off("The EdDSA key couldn't be read")), ["Opal 0.9.0", "The EdDSA key couldn't be read"])
        // Up to date only once a look has said so.
        XCTAssertEqual(both(.idle), ["Opal 0.9.0", "Not checked yet"])
        XCTAssertEqual(both(.idle, checked: now.addingTimeInterval(-20)), ["Opal 0.9.0", "Up to date. Checked just now"])
        XCTAssertEqual(both(.idle, checked: now.addingTimeInterval(-3600))[1], "Up to date. Checked 1 hour ago")
        XCTAssertEqual(both(.checking), ["Opal 0.9.0", "Checking for a new version…"])
        XCTAssertEqual(both(.available(next)), ["Opal 0.10.0 is available", "Not downloaded yet"])
        XCTAssertEqual(both(.downloading(next, received: 0, expected: 0)), ["Downloading Opal 0.10.0…", "In the background"])
        let sized = both(.downloading(next, received: 12_400_000, expected: 31_800_000))[1]
        XCTAssertTrue(sized.contains(" of "), sized)
        XCTAssertEqual(both(.preparing(next)), ["Opal 0.10.0 is downloaded", "Checking its signature"])
        XCTAssertEqual(both(.ready(next)), ["Opal 0.10.0 is ready", "Installs when you quit Opal or step away"])
        XCTAssertEqual(both(.ready(next), automatic: false), ["Opal 0.10.0 is ready", "Installs when you quit Opal"])
        var critical = next
        critical.critical = true
        XCTAssertEqual(both(.ready(critical), automatic: false)[1], "A fix: Opal restarts for it once you are away")
        XCTAssertEqual(both(.installing(next)), ["Installing Opal 0.10.0…", "Opal opens again in a moment"])
        XCTAssertEqual(both(.failed("The appcast couldn't be read")),
                       ["Opal 0.9.0", "Couldn't check: The appcast couldn't be read"])
    }

    func testAnyUpdateInPlaceWaitsForNobodyToBeAtTheMac() {
        // Sparkle's update restarts by the first updater's rule (Updater.Away), held by
        // anything a restart would cut off.
        typealias Away = Updater.Away
        XCTAssertFalse(Away.restarts(critical: false, automatic: true, idle: 60, behind: 3600, unattended: nil, holding: nil))
        XCTAssertTrue(Away.restarts(critical: false, automatic: true, idle: 31 * 60, behind: nil, unattended: nil, holding: nil))
        XCTAssertFalse(Away.restarts(critical: false, automatic: false, idle: 31 * 60, behind: nil, unattended: nil, holding: nil))
        XCTAssertTrue(Away.restarts(critical: true, automatic: false, idle: 11 * 60, behind: nil, unattended: nil, holding: nil))
        XCTAssertFalse(Away.restarts(critical: true, automatic: true, idle: 31 * 60, behind: nil, unattended: nil, holding: "call"))
    }
}
