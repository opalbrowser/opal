import Testing
@testable import OpalStore

/// A test world must never use the WebKit stores of the copy its owner
/// browses with. Every Opal build has the one bundle id, so a test world
/// under it takes stores made by identifier (Store.probeStore); so does a
/// copy built from an older tree, under the ids this app had before.
@Suite struct StoreContainerTests {
    @Test func theOwnersBundleIsNotATestCopysOwnContainer() {
        #expect(Brand.bundleID == "app.opal.browser")
        #expect(!Store.ownContainer(bundle: Brand.bundleID))
        for former in Store.formerBundleIDs {
            #expect(!Store.ownContainer(bundle: former))
        }
        #expect(Store.formerBundleIDs.count == 2)
    }

    @Test func aCopyUnderAnIdOfItsOwnHasItsOwnContainer() {
        #expect(Store.ownContainer(bundle: "app.opal.browser.launcharrival.dev"))
        #expect(Store.ownContainer(bundle: ""))
    }
}
