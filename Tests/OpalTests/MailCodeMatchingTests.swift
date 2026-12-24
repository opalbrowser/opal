import Foundation
import Testing
@testable import Opal

struct MailCodeMatchingTests {
    let now = Date(timeIntervalSince1970: 1000)
    func message(_ code: String, ago: Double, address: String = "security@brex.com", says more: String = "") -> Mailed {
        Mailed(from: "Brex", address: address, subject: "Your sign-in code", text: "Code: " + code + more,
               at: now.addingTimeInterval(-ago))
    }
    func codes(_ mail: [Mailed], since: Date? = nil) -> [SentCode] {
        MailCodeMatching.codes(in: mail, now: now, since: since) { $0.address == "security@brex.com" }
    }

    @Test func futureAndForgedMailCannotReplaceTheCurrentCode() {
        let mail = [message("111111", ago: 30), message("222222", ago: -90),
                    message("444444", ago: 5, address: "forged@other.test")]
        #expect(codes(mail).map(\.code) == ["111111"])
    }
    @Test func resendReplacesOnlyTheSameSenderAndCurrentRequest() {
        let old = message("111111", ago: 60), new = message("222222", ago: 5)
        #expect(codes([old, new]).map(\.code) == ["222222"])
        #expect(codes([old], since: now.addingTimeInterval(-30)).isEmpty)
    }
    @Test func explicitLifetimeAndStableIdentity() {
        // Past the ten minutes a code lives by default.
        #expect(codes([message("111111", ago: 650)]).isEmpty)
        let old = message("111111", ago: 650, says: ". It expires in 15 minutes.")
        let found = codes([old]).first
        #expect(found?.code == "111111")
        #expect(found?.read?.expires == old.at.addingTimeInterval(15 * 60))
        #expect(found?.id == "mail:\(old.at.timeIntervalSince1970):111111")
        #expect(codes([old]).first?.id == found?.id)
    }
}
