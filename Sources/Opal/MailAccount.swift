import OpalStore
import AppKit
import CryptoKit
import Foundation
import Network
import Security

// Signing in to an account for its calendar (OAuth with PKCE): the consent
// page shown, its answer caught on a port of this Mac, the refresh token
// kept in the keychain and nowhere else. An Outlook calendar's sign-in
// (MeetingsOutlook) is the one that uses it.

/// What a sign-in or a token's renewal can fail with.
public enum MailTrouble: Error, Equatable {
    /// The token was refused: the account needs signing in again.
    case signedOut
    case status(Int)
    case unreadable
    case offline(String)
}

/// Where a sign-in goes: its consent page, its token endpoint, and the
/// name the answer comes back to on this Mac. Microsoft's for an Outlook
/// calendar (OutlookClient).
public protocol OAuthDoor: Sendable {
    func consent(redirect: String, challenge: String, state: String, hint: String?) -> URL
    func tokens(_ form: [String: String], session: URLSession) async throws -> [String: Any]
    /// Microsoft's desktop redirect is "localhost".
    var loopback: String { get }
    /// Where the person sees the consent page (OAuthPresenter).
    var presenter: OAuthPresenter { get }
}

/// Where a person's sign-in is shown. Microsoft's takes an Opal tab.
public enum OAuthPresenter: String, Sendable {
    /// An Opal tab.
    case tab
    /// ASWebAuthenticationSession: the system's sign-in sheet.
    case systemSheet
    /// The person's other browser, for a sign-in an agent asked for: an
    /// agent must not drive its own consent page.
    case otherBrowser

    /// The way a sign-in opens: asked for by an agent (`outside`), in
    /// another browser; asked for by the person, the door's own.
    public static func choose(for door: any OAuthDoor, outside: Bool) -> OAuthPresenter {
        outside ? .otherBrowser : door.presenter
    }
}

public enum MailClient {
    /// A PKCE verifier and its challenge (RFC 7636, S256): 32 random bytes
    /// from the system's generator, or from Swift's, which draws on the same,
    /// should it ever refuse; never the zeros it started as.
    static func pkce() -> (verifier: String, challenge: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            bytes = bytes.map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        }
        let verifier = MailClient.url64(Data(bytes))
        return (verifier, challenge(verifier))
    }

    static func challenge(_ verifier: String) -> String {
        url64(Data(SHA256Digest.of(Data(verifier.utf8))))
    }

    static func url64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum SHA256Digest {
    public static func of(_ data: Data) -> [UInt8] { Array(SHA256.hash(data: data)) }
}

// MARK: - the keychain

/// Refresh tokens, one generic item an account: an Outlook calendar's, and
/// until they are taken away, those the mail client left (MailRemoval).
///
/// Kept on this Mac only: `AfterFirstUnlockThisDeviceOnly`, in the data
/// protection keychain, which Migration Assistant and a restored backup
/// don't carry to another Mac. That keychain wants the application
/// identifier entitlement, which only a build signed with Opal's
/// provisioning profile has (build.sh); any other (Opal Dev, a test run)
/// gets errSecMissingEntitlement and keeps the item in the login keychain,
/// the file keychain, which ignores the class (evals/keychain), as before.
public enum MailKeychain {
    public static let service = Store.world.map { "Opal Mail (\($0))" } ?? "Opal Mail"

    /// Which keychain an item is asked in.
    public enum Place: Sendable { case thisDevice, login }

    /// Whether this build may use the data protection keychain: asked once,
    /// by adding an item and deleting it again. A lookup doesn't tell: it
    /// answers errSecItemNotFound to a build without the entitlement too.
    public static let entitled: Bool = {
        let check = identity("entitlement check \(UUID().uuidString)", in: .thisDevice)
        var add = check
        add[kSecValueData as String] = Data()
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = Keychain.add(add as CFDictionary, nil)
        Keychain.delete(check as CFDictionary)
        return status != errSecMissingEntitlement
    }()

    /// Where a new item goes.
    static var home: Place { entitled ? .thisDevice : .login }

    /// The places an item is looked for: this Mac's keychain first, then
    /// the login keychain, where an item not moved yet still is.
    static var places: [Place] { entitled ? [.thisDevice, .login] : [.login] }

    static func identity(_ account: String, in place: Place, service: String = service) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account.lowercased(),
                                    kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
        // Said either way: a query without it reaches both keychains in a
        // build entitled to the data protection one, so dropping the login
        // copy took this Mac's too, the token just saved or moved there
        // (0.32.0-0.33.0, evals/keychain/delete_scope.swift).
        query[kSecUseDataProtectionKeychain as String] = place == .thisDevice
        return query
    }

    @discardableResult
    public static func save(_ token: String, for account: String) -> Bool {
        save(token, for: account, in: home)
    }

    static func save(_ token: String, for account: String, in place: Place, service: String = service) -> Bool {
        Keychain.quietly {
            let data = Data(token.utf8)
            let base = identity(account, in: place, service: service)
            var saved = Keychain.update(base as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
            if !saved {
                var fresh = base
                fresh[kSecValueData as String] = data
                fresh[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                fresh[kSecAttrLabel as String] = service
                let status = Keychain.add(fresh as CFDictionary, nil)
                // Refused for want of the entitlement after all: kept as before.
                if status == errSecMissingEntitlement { return save(token, for: account, in: .login, service: service) }
                saved = status == errSecSuccess
            }
            // A copy left in the login keychain would only go stale there.
            if saved, place == .thisDevice { Keychain.delete(identity(account, in: .login, service: service) as CFDictionary) }
            return saved
        }
    }

    public static func token(for account: String) -> String? {
        for place in places {
            if let token = token(for: account, in: place) { return token }
        }
        return nil
    }

    static func token(for account: String, in place: Place, service: String = service) -> String? {
        var query = identity(account, in: place, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard Keychain.quietly({ Keychain.copyMatching(query as CFDictionary, &out) }) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func forget(_ account: String) {
        for place in places { forget(account, in: place) }
    }

    static func forget(_ account: String, in place: Place, service: String = service) {
        _ = Keychain.quietly { Keychain.delete(identity(account, in: place, service: service) as CFDictionary) }
    }
}

// MARK: - signing in

/// What came at the end of a sign-in: the tokens, and the scopes let
/// through.
public struct MailGrant {
    public let refresh: String
    public let access: String
    public let scopes: String
}

/// A foreign callback must not consume the real sign-in's listener.
public enum MailOAuthCallback {
    public static func read(_ request: String, state: String) -> (code: String?, error: String?)? {
        let words = request.split(separator: " ")
        guard words.count >= 2, words[0] == "GET", let url = URLComponents(string: "http://localhost" + words[1]), url.path == "/oauth" else { return nil }
        let items = url.queryItems ?? []
        func one(_ key: String) -> String? {
            let values = items.filter { $0.name == key }
            return values.count == 1 ? values[0].value : nil
        }
        guard one("state") == state else { return nil }
        let code = one("code"), error = one("error")
        guard items.filter({ $0.name == "code" }).count <= 1,
              items.filter({ $0.name == "error" }).count <= 1 else { return nil }
        guard (code != nil) != (error != nil), code == nil || code?.isEmpty == false else { return nil }
        return (code, error)
    }
}

/// One sign-in: a port on this Mac waiting for the answer, the
/// consent page shown (OAuthPresenter), the code traded for tokens.
@MainActor
public final class MailSignIn {
    private var listener: NWListener?
    private let client: any OAuthDoor
    private let pkce = MailClient.pkce()
    private let state = UUID().uuidString
    private var done: ((Result<MailGrant, Error>) -> Void)?
    private var exchanging = false
    /// The answer has come on the port: the code is being traded.
    public var answered: Bool { exchanging }
    public private(set) var redirect = ""

    /// The session a sign-in and the calendar's asks go over: nothing they
    /// answer in a cache on disk, no cookie kept or sent, no credential
    /// kept, TLS 1.2 at least.
    public nonisolated static let uncached: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }()

    public init(client: any OAuthDoor) { self.client = client }

    /// Starts listening and hands back the consent page to open. `hint`:
    /// the address to connect.
    public func start(hint: String? = nil, done: @escaping (Result<MailGrant, Error>) -> Void) throws -> URL {
        self.done = done
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.answer(connection) }
        }
        listener.start(queue: .global(qos: .userInitiated))
        _ = ready.wait(timeout: .now() + 2)
        guard let port = listener.port?.rawValue else { throw MailTrouble.offline("no port for the sign-in's answer") }
        redirect = "http://\(client.loopback):\(port)/oauth"
        return client.consent(redirect: redirect, challenge: pkce.challenge, state: state, hint: hint)
    }

    public func cancel() {
        listener?.cancel()
        listener = nil
        done = nil
    }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let line = request.split(separator: "\r\n").first.map(String.init) ?? ""
            let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let page = """
            <!doctype html><meta charset="utf-8"><meta name="color-scheme" content="light dark"><title>opal</title>
            <body style="font:15px -apple-system;display:grid;place-items:center;height:90vh">
            <p>Return to Opal to see the result of this sign-in. You can close this tab.</p>
            """
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: \(page.utf8.count)\r\n\r\n" + page
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            guard path.split(separator: "?", maxSplits: 1).first == "/oauth" else { return }
            Task { @MainActor in
                guard let self, self.done != nil, !self.exchanging,
                      let callback = MailOAuthCallback.read(line, state: self.state) else { return }
                self.exchanging = true
                self.listener?.cancel()
                self.listener = nil
                guard let code = callback.code else {
                    self.finish(.failure(MailTrouble.status(callback.error == "access_denied" ? 403 : 400)))
                    return
                }
                do {
                    let got = try await self.client.tokens(["grant_type": "authorization_code", "code": code,
                                                            "redirect_uri": self.redirect, "code_verifier": self.pkce.verifier],
                                                           session: MailSignIn.uncached)
                    guard let refresh = got["refresh_token"] as? String, let access = got["access_token"] as? String else {
                        throw MailTrouble.unreadable
                    }
                    self.finish(.success(MailGrant(refresh: refresh, access: access, scopes: got["scope"] as? String ?? "")))
                } catch {
                    self.finish(.failure(error))
                }
            }
        }
    }

    private func finish(_ result: Result<MailGrant, Error>) {
        let done = self.done
        self.done = nil
        done?(result)
    }
}
