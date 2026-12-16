import Foundation
import Security

// Who is on the other end of the bench's socket.
//
// Every program the person runs can open the socket: its file mode and the
// caller's user id say only that it is theirs. A shipped Opal answers only
// its own code, the `opal` command and `opal mcp` from inside its bundle,
// whether Opal started it for an agent or Claude Code, Codex, Cursor or Zed
// did. The kernel says who connected (the peer's audit token, which names
// one process for its whole life and never the next one with its pid), and
// Code Signing says whether that process's code is Opal's: it must satisfy
// the designated requirement Opal's own signature carries, Opal's identifier
// signed by its team, any version.
//
// Not a token handed to the agents Opal starts: `opal mcp` started by another
// client could only find one where every other program of the person's
// could too, and Codex passes its servers no variable it wasn't told of.

enum BenchCaller {
    /// The audit token of whoever is connected on `fd`, or nil when there is
    /// nobody, or `fd` isn't a local socket.
    nonisolated static func token(_ fd: Int32) -> Data? {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == socklen_t(MemoryLayout<audit_token_t>.size) else { return nil }
        return withUnsafeBytes(of: &token) { Data($0) }
    }

    /// Whether the running code `token` names satisfies `requirement`, and
    /// is still valid (not changed on disk under it, not lost its signature).
    nonisolated static func satisfies(_ token: Data, _ requirement: SecRequirement) -> Bool {
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit: token] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// What Opal's own signature requires of code that is Opal: nil for a
    /// copy that isn't signed at all, which then trusts nobody.
    nonisolated static let own: SecRequirement? = {
        var me: SecCode?
        var stat: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &stat) == errSecSuccess, let stat,
              SecCodeCopyDesignatedRequirement(stat, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }()

    /// Answers already given, by audit token: every tool call is a connection
    /// of its own, and one `opal mcp` makes hundreds.
    @MainActor private static var known: [Data: Bool] = [:]

    /// Whether the caller on `fd` is Opal's own code.
    @MainActor static func opal(_ fd: Int32) -> Bool {
        guard let requirement = own, let token = token(fd) else { return false }
        if let said = known[token] { return said }
        let said = satisfies(token, requirement)
        if known.count > 512 { known = [:] }
        known[token] = said
        return said
    }

    /// What a caller that isn't Opal is told.
    static let refusal = "Only Opal's own opal command and opal mcp can use Opal's socket."
}
