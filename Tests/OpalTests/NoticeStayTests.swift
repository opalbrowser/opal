import Foundation
import Testing
@testable import Opal

/// How long a notice stays in the corner (NoticeStay): "Briefly" is the
/// timing there always was; a longer choice is a floor under the short
/// ones, never a cut to one that stays longer or a time a caller asked for.
@MainActor
struct NoticeStayTests {
    private func stay(_ chosen: NoticeStay, asked: TimeInterval? = nil, offered: Bool = false, undoable: Bool = false,
                      copied: Bool = false) -> TimeInterval {
        Toaster.stay(asked: asked, offered: offered, undoable: undoable, copied: copied, chosen: chosen)
    }

    @Test func brieflyIsTodaysTiming() {
        #expect(stay(.brief) == 1.6)
        #expect(stay(.brief, copied: true) == 1.2)
        #expect(stay(.brief, undoable: true) == 4)
        #expect(stay(.brief, offered: true) == 7)
        // As pop chose before: a thing to do outlasts an Undo, an Undo a copy.
        #expect(stay(.brief, offered: true, undoable: true, copied: true) == 7)
        #expect(stay(.brief, undoable: true, copied: true) == 4)
        // The numbers are the Toaster's own, not a second copy of them.
        let usual: TimeInterval = Toaster.stay, copy: TimeInterval = Toaster.brief
        #expect(stay(.brief) == usual)
        #expect(stay(.brief, copied: true) == copy)
        #expect(stay(.brief, undoable: true) == Toaster.undoable)
        #expect(stay(.brief, offered: true) == Toaster.offered)
        #expect(NoticeStay.brief.rawValue == usual)
    }

    @Test func aLongerChoiceLengthensTheShortOnes() {
        #expect(stay(.five) == 5)
        #expect(stay(.five, copied: true) == 5)
        #expect(stay(.five, undoable: true) == 5)
        #expect(stay(.five, offered: true) == 7, "never shorter than it was")
        #expect(stay(.three) == 3 && stay(.three, copied: true) == 3)
        #expect(stay(.three, undoable: true) == 4 && stay(.three, offered: true) == 7)
        #expect(stay(.eight) == 8 && stay(.eight, undoable: true) == 8 && stay(.eight, offered: true) == 8)
    }

    @Test func aTimeTheCallerAskedForStands() {
        for chosen in NoticeStay.allCases {
            #expect(stay(chosen, asked: 10) == 10)
            #expect(stay(chosen, asked: 0.5) == 0.5, "a short one asked for is not lengthened")
            #expect(stay(chosen, asked: 2, offered: true, undoable: true, copied: true) == 2)
        }
    }

    @Test func theChoicesAreFourAndSayWhatTheyAre() {
        #expect(NoticeStay.allCases == [.brief, .three, .five, .eight])
        #expect(NoticeStay.allCases.map(\.title) == ["Briefly", "3 seconds", "5 seconds", "8 seconds"])
        #expect(NoticeStay.allCases.map(\.rawValue) == [1.6, 3, 5, 8])
    }

    @Test func theSavedChoiceIsBrieflyUnlessOneOfTheFour() {
        let suite = "app.opal.browser.test.stay-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(NoticeStay.saved(in: defaults) == .brief, "unset")
        defaults.set(NoticeStay.five.rawValue, forKey: NoticeStay.key)
        #expect(NoticeStay.saved(in: defaults) == .five)
        // A whole number, as another Mac or a script might have written it.
        defaults.set(8, forKey: NoticeStay.key)
        #expect(NoticeStay.saved(in: defaults) == .eight)
        defaults.set(4.5, forKey: NoticeStay.key)
        #expect(NoticeStay.saved(in: defaults) == .brief, "not one of the four")
        defaults.set("long", forKey: NoticeStay.key)
        #expect(NoticeStay.saved(in: defaults) == .brief)
    }

    @Test func theChoiceFollowsBetweenMacs() {
        #expect(NoticeStay.key == "notices.stay")
        #expect(SyncShapes.syncs(NoticeStay.key))
        let kept = Store.settings.object(forKey: NoticeStay.key)
        defer { Store.settings.set(kept, forKey: NoticeStay.key) }
        Store.settings.removeObject(forKey: NoticeStay.key)
        let here = Preferences()
        #expect(here.noticeStay == .brief)
        // Sync writes the store, then hands the live preferences a fresh read.
        Store.settings.set(NoticeStay.five.rawValue, forKey: NoticeStay.key)
        here.adopt(Preferences())
        #expect(here.noticeStay == .five)
        here.noticeStay = .three
        #expect(Store.settings.double(forKey: NoticeStay.key) == 3)
        let saved: NoticeStay = NoticeStay.saved
        #expect(saved == .three)
    }

    @Test func noticeTimeIsInSettingsSearch() throws {
        let item = try #require(SettingsItem.all.first { $0.id == "notice-stay" })
        #expect(item.page == .general)
        #expect(item.title == "Keep notices on screen")
        #expect(item.score("notices") != nil)
        #expect(item.score("toast") != nil)
        #expect(item.score("seconds") != nil)
        #expect(NativeActions.classification(item) == "read_write")
    }

    @Test func anAgentPicksOneOfTheFour() throws {
        let kept = Store.settings.object(forKey: NoticeStay.key)
        defer { Store.settings.set(kept, forKey: NoticeStay.key) }
        Store.settings.removeObject(forKey: NoticeStay.key)
        let setting = try #require(NativeSetting.all.first { $0.id == "notice-stay" })
        let prefs = Preferences()
        #expect(setting.read(prefs) == .number(1.6))
        try setting.write(prefs, .number(5))
        #expect(prefs.noticeStay == .five)
        #expect(setting.read(prefs) == .number(5))
        #expect(setting.saved == .number(5))
        try setting.write(prefs, .number(1.6))
        #expect(prefs.noticeStay == .brief)
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .number(4)) }
        #expect(throws: NativeFailure.self) { try setting.write(prefs, .string("5 seconds")) }
        #expect(prefs.noticeStay == .brief, "a time refused changes nothing")
    }

    @Test func popTimesANoticeByTheChoice() {
        let kept = Store.settings.object(forKey: NoticeStay.key)
        defer { Store.settings.set(kept, forKey: NoticeStay.key) }
        let toaster = Toaster()
        defer { toaster.dismiss() }
        Store.settings.removeObject(forKey: NoticeStay.key)
        toaster.pop("Bookmarked")
        #expect(toaster.stays == 1.6)
        toaster.pop()
        #expect(toaster.stays == 1.2, "Link copied")
        toaster.pop("Password copied", keys: ["⌘", "V"])
        #expect(toaster.stays == 1.6, "a copy that teaches its keys is read, not glanced at")
        toaster.pop("Moved to Work", undo: {})
        #expect(toaster.stays == 4)
        toaster.pop("Two pages side by side", act: "Split View")
        #expect(toaster.stays == 7)

        Store.settings.set(NoticeStay.five.rawValue, forKey: NoticeStay.key)
        toaster.pop("Bookmarked")
        #expect(toaster.stays == 5)
        toaster.pop()
        #expect(toaster.stays == 5)
        toaster.pop("Moved to Work", undo: {})
        #expect(toaster.stays == 5)
        toaster.pop("Two pages side by side", act: "Split View")
        #expect(toaster.stays == 7)
        toaster.pop("Again to remove it", stay: 2)
        #expect(toaster.stays == 2)
        #expect(toaster.shown)
    }
}
