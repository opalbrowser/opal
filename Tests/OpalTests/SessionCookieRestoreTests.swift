import Foundation
import Testing
import WebKit
@testable import Opal

@MainActor @Suite(.serialized)
struct SessionCookieRestoreTests {
    private func cookie(_ name: String, _ value: String, domain: String = ".restore.test", path: String = "/",
                        expires: Date? = nil) -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
        if let expires { properties[.expires] = expires }
        return HTTPCookie(properties: properties)!
    }

    @Test func theRealJarKeepsItsNewerCookieAndRestoresOnlyMissingCookies() async {
        let store = WKWebsiteDataStore.nonPersistent()
        let jar = store.httpCookieStore
        let current = [cookie("sid", "new", expires: Date().addingTimeInterval(3600)),
                       cookie("scope", "new", domain: "www.restore.test", path: "/app"),
                       cookie("path", "current", path: "/app"), cookie("Session", "upper"),
                       cookie("other", "unrelated", domain: ".unrelated.test")]
        let saved = [cookie("sid", "old"), cookie("scope", "old"), cookie("path", "saved", path: "/apple"),
                     cookie("session", "lower"), cookie("missing", "restored"), cookie("other", "restored")]
        for cookie in current { await jar.setCookie(cookie) }
        await withCheckedContinuation { done in
            SessionCookieRestore.restore(saved, in: jar) { done.resume() }
        }
        let all = await jar.allCookies()
        #expect(all.contains { $0.name == "sid" && $0.value == "new" })
        #expect(!all.contains { $0.name == "sid" && $0.value == "old" })
        #expect(!all.contains { $0.name == "scope" && $0.value == "old" })
        #expect(all.contains { $0.name == "path" && $0.path == "/apple" && $0.value == "saved" })
        #expect(all.contains { $0.name == "Session" && $0.value == "upper" })
        #expect(all.contains { $0.name == "session" && $0.value == "lower" })
        #expect(all.contains { $0.name == "missing" && $0.value == "restored" })
        #expect(all.filter { $0.name == "other" }.count == 2)
    }

    @Test func domainAndPathComparisonsUseBoundaries() {
        let present = [cookie("sid", "new", domain: "WWW.Restore.Test", path: "/app")]
        let back = [cookie("sid", "parent", domain: ".restore.test"),
                    cookie("sid", "sibling", domain: "sibling.restore.test"),
                    cookie("sid", "different", domain: "notrestore.test"),
                    cookie("sid", "other-path", domain: "www.restore.test", path: "/apple"),
                    cookie("sid", "child-path", domain: "www.restore.test", path: "/app/page")]
        #expect(SessionCookieRestore.missing(back, from: present).map(\.value) == ["sibling", "different", "other-path"])
    }

    @Test func emptySnapshotsCompleteWithoutReadingOrWriting() {
        var completed = 0
        SessionCookieRestore.restore([], read: { _ in Issue.record("An empty backup read the jar") },
                                     set: { _, _ in Issue.record("An empty backup wrote a cookie") },
                                     isPreparing: { true }) { completed += 1 }
        #expect(completed == 1)
    }

    @Test func completionWaitsForEveryIssuedSetReply() {
        var replies: [@MainActor () -> Void] = []
        var completed = 0
        SessionCookieRestore.restore([cookie("a", "1"), cookie("b", "2")], read: { $0([]) },
                                     set: { _, done in replies.append(done) }, isPreparing: { true }) { completed += 1 }
        #expect(replies.count == 2)
        #expect(completed == 0)
        replies[1]()
        #expect(completed == 0)
        replies[0]()
        #expect(completed == 1)
    }

    @Test func aReadThatRepliesAfterTheLaunchDeadlineCannotRestoreOldCookies() async throws {
        let gate = SignInReadiness(deadline: 0)
        var reply: (@MainActor ([HTTPCookie]) -> Void)?
        var written = 0
        var released = 0
        gate.whenReady(prepare: { ready in
            SessionCookieRestore.restore([cookie("sid", "old")], read: { reply = $0 },
                                         set: { _, done in written += 1; done() },
                                         isPreparing: { gate.isPreparing }, done: ready)
        }, done: { released += 1 })
        #expect(gate.isPreparing)
        let deadline = Date().addingTimeInterval(2)
        while released == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(released == 1)
        #expect(!gate.isPreparing)
        reply?([])
        #expect(written == 0)
        #expect(released == 1)
    }
}
