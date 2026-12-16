import Foundation
import Network

// A device on the network that answers only https: a phone's own page, a
// router's, a printer's, a NAS's. An address typed without a scheme goes to
// http when it is local (Address.url), since a server on this Mac or the
// network almost never has a certificate; a device listening only on 443
// then refused, and the tab said "The site won't accept connections" where
// Arc, remembering the https address, opened it (feedback #82).
//
// So a local http address that can't be connected to gets one quiet look at
// https on the same host, and the tab goes there if something answers. The
// look asks only whether TLS is spoken there: no page is fetched and no
// certificate trusted, so a device's self-signed one still meets the tab's
// own Untrusted page with its way through. Nothing answering, the tab keeps
// the http address and its failure, and Try Again tries http.
enum LocalHTTPS {
    /// The failures that mean nothing took http there: refused, or a port
    /// that hung up on plain http or answered it in TLS's bytes. A timeout
    /// or an unknown name says nothing about https.
    private static let refusals: Set<Int> = [
        NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
        NSURLErrorCannotParseResponse, NSURLErrorBadServerResponse,
    ]

    /// The https address to look at after `url` failed with `code`, if any:
    /// the same host, port and path. An explicit :80 is http's own port, so
    /// https is looked for on its own, 443.
    static func candidate(for url: URL, code: Int) -> URL? {
        guard refusals.contains(code), url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased(), !host.isEmpty,
              Address.isLocal(host.contains(":") ? "[\(host)]" : host),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "https"
        if parts.port == 80 { parts.port = nil }
        return parts.url
    }

    /// Whether `url`'s host and port speak TLS, within `seconds`: true as
    /// soon as the server shows a certificate, trusted or not.
    static func answers(_ url: URL, within seconds: TimeInterval = 3) async -> Bool {
        await look(url, within: seconds) == .tls
    }

    /// What a look found: a certificate shown, a plain no (refused, or
    /// something there that is not TLS), or nothing either way in the time.
    enum Look {
        case tls, refused, silent
    }

    /// The no's that are an answer. A look that ran out of time, a name
    /// nobody knows and a Mac that is offline have learned nothing of the
    /// site.
    private static let nos: Set<Int> = [
        NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed, NSURLErrorNetworkConnectionLost,
    ]

    static func look(_ url: URL, within seconds: TimeInterval = 3) async -> Look {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: seconds)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let handshake = Handshake()
        var code: Int?
        do {
            _ = try await session.data(for: request, delegate: handshake)
        } catch {
            code = (error as NSError).code
        }
        if handshake.met { return .tls }
        return code.map(nos.contains) == true ? .refused : .silent
    }

    /// Whether anything takes a connection on `host`'s `port`, within
    /// `seconds`: one knock, nothing sent, off the main thread.
    static func listens(_ host: String, port: Int, within seconds: TimeInterval = 2) async -> Bool {
        guard let port = UInt16(exactly: port).flatMap(NWEndpoint.Port.init(rawValue:)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let knock = Knock()
        let queue = DispatchQueue(label: "opal.local-https.knock")
        return await withCheckedContinuation { (answer: CheckedContinuation<Bool, Never>) in
            let end: @Sendable (Bool) -> Void = { open in
                guard knock.first() else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                answer.resume(returning: open)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: end(true)
                // Refused is `waiting` here: Network would try again when
                // the network changes, and this asks once.
                case .waiting, .failed, .cancelled: end(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + seconds) { end(false) }
        }
    }

    /// The knock's one answer, whichever comes first.
    private final class Knock: @unchecked Sendable {
        private let lock = NSLock()
        private var answered = false
        func first() -> Bool {
            lock.withLock {
                guard !answered else { return false }
                answered = true
                return true
            }
        }
    }

    /// The server's certificate arriving is the answer; the request goes no
    /// further.
    private final class Handshake: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var shown = false
        var met: Bool { lock.withLock { shown } }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
                return (.performDefaultHandling, nil)
            }
            lock.withLock { shown = true }
            return (.cancelAuthenticationChallenge, nil)
        }
    }
}
