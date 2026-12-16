import Foundation
import WebKit

/// Cookie conflict policy adapted from Search's SessionCookies.swift.
/// Copyright (c) 2026 Office Commun. MIT License, see THIRD_PARTY_NOTICES.md.
@MainActor
enum SessionCookieRestore {
    typealias Read = (@escaping @MainActor ([HTTPCookie]) -> Void) -> Void
    typealias SetCookie = (HTTPCookie, @escaping @MainActor () -> Void) -> Void

    /// Read before setting anything back: a cookie already in the store is
    /// newer than the backup. Every issued setter replies before `done`.
    static func restore(_ back: [HTTPCookie], in jar: WKHTTPCookieStore,
                        isPreparing: @escaping @MainActor () -> Bool = { true },
                        done: @escaping @MainActor () -> Void) {
        restore(back, read: { reply in
            jar.getAllCookies { cookies in MainActor.assumeIsolated { reply(cookies) } }
        }, set: { cookie, reply in
            jar.setCookie(cookie) { MainActor.assumeIsolated { reply() } }
        }, isPreparing: isPreparing, done: done)
    }

    /// The same operation with controlled replies for timeout and completion
    /// tests. Once the launch deadline lets pages load, no late read may put
    /// an old cookie over one those pages just set.
    static func restore(_ back: [HTTPCookie], read: Read, set: @escaping SetCookie,
                        isPreparing: @escaping @MainActor () -> Bool,
                        done: @escaping @MainActor () -> Void) {
        guard !back.isEmpty, isPreparing() else { done(); return }
        read { present in
            guard isPreparing() else { done(); return }
            let missing = missing(back, from: present)
            var pending = missing.count
            guard pending > 0 else { done(); return }
            // Sent together, without yielding to a page between cookies.
            for cookie in missing {
                set(cookie) {
                    pending -= 1
                    if pending == 0 { done() }
                }
            }
        }
    }

    /// Only restore cookies that could not compete with one already there.
    /// Cookie names stay case-sensitive; domain and path overlap is deliberately
    /// conservative, since omitting a backup is safer than a stale sign-in.
    nonisolated static func missing(_ back: [HTTPCookie], from present: [HTTPCookie]) -> [HTTPCookie] {
        let there = Dictionary(grouping: present, by: \.name)
        return back.filter { cookie in
            !(there[cookie.name] ?? []).contains { sentTogether($0, cookie) }
        }
    }

    nonisolated static func sentTogether(_ a: HTTPCookie, _ b: HTTPCookie) -> Bool {
        func host(_ cookie: HTTPCookie) -> String {
            let domain = cookie.domain.lowercased()
            return domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        }
        func folder(_ cookie: HTTPCookie) -> String { cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/" }
        let (aHost, bHost) = (host(a), host(b))
        let domains = aHost == bHost || aHost.hasSuffix("." + bHost) || bHost.hasSuffix("." + aHost)
        let (aPath, bPath) = (folder(a), folder(b))
        return domains && (aPath.hasPrefix(bPath) || bPath.hasPrefix(aPath))
    }
}
