import Foundation
import Security
import Testing
import OpalStore
@testable import Opal

// Tokens on this Mac only (docs/casa.md, open item 3): the data
// protection keychain where the build is entitled to it, the login
// keychain otherwise. Each test keeps its items under a service of its own.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["OPAL_LOGIN_KEYCHAIN"] != nil))
struct MailKeychainTests {
    let service = "Opal Mail (keychain test \(UUID().uuidString.prefix(8)))"

    func clean(_ accounts: [String]) {
        for account in accounts {
            MailKeychain.forget(account, in: .login, service: service)
            MailKeychain.forget(account, in: .thisDevice, service: service)
        }
    }

    /// Each place is named in the query: one without the flag reaches both
    /// keychains in an entitled build, and the delete of the login copy
    /// after a save or a move took the new token too (0.32.0-0.33.0).
    @Test func eachPlaceIsAskedAlone() {
        let flag = kSecUseDataProtectionKeychain as String
        #expect(MailKeychain.identity("a@example.com", in: .login, service: service)[flag] as? Bool == false)
        #expect(MailKeychain.identity("a@example.com", in: .thisDevice, service: service)[flag] as? Bool == true)
    }

    @Test func savesReadsAndForgetsWhereTheBuildMay() {
        let account = "Keychain.Test@example.com"
        defer { clean([account]) }
        let home = MailKeychain.home
        #expect(home == (MailKeychain.entitled ? .thisDevice : .login))
        #expect(MailKeychain.save("first", for: account, in: home, service: service))
        #expect(MailKeychain.token(for: account, in: home, service: service) == "first")
        #expect(MailKeychain.save("second", for: account, in: home, service: service))
        #expect(MailKeychain.token(for: account.lowercased(), in: home, service: service) == "second")
        if MailKeychain.entitled {
            // This Mac only, and nothing left behind in the login keychain.
            var ask = MailKeychain.identity(account, in: .thisDevice, service: service)
            ask[kSecReturnAttributes as String] = true
            ask[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            #expect(SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess)
            let accessible = (out as? [String: Any])?[kSecAttrAccessible as String] as? String
            #expect(accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
            #expect(MailKeychain.token(for: account, in: .login, service: service) == nil)
        }
        MailKeychain.forget(account, in: home, service: service)
        #expect(MailKeychain.token(for: account, in: home, service: service) == nil)
    }
}
