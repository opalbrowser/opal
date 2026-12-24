import SwiftUI
import WebKit

/// The Google accounts signed in in Opal's spaces, as Google itself lists
/// them to its own pages (the account menu's list), read with each space's
/// cookies. Only this Mac asks.
@MainActor
final class GoogleAccounts {
    static let shared = GoogleAccounts()

    struct Account: Identifiable, Equatable {
        let email: String
        let name: String
        let photo: URL?
        /// The space it is signed in in: the first one for every space
        /// sharing its sign-ins.
        let space: UUID
        var id: String { email }
    }

    /// A test world's accounts, in place of Google's list.
    static var fake: [Account]?

    private static let list = URL(string: "https://accounts.google.com/ListAccounts?listPages=0&gpsia=1&source=ogb&mo=1&origin=https%3A%2F%2Fmail.google.com")!

    /// All Google sign-ins, each store once, the space on screen first.
    func discover(_ browser: Browser) async -> [Account] {
        if let fake = Self.fake { return fake }
        let here = browser.spaceID
        let spaces = browser.prefs.usesSpaces ? browser.spaces.map(\.id) : [browser.homeSpaceID]
        var seen = Set<ObjectIdentifier>()
        var places: [UUID] = []
        for id in [here] + spaces {
            let store = Spaces.store(for: id)
            if seen.insert(ObjectIdentifier(store)).inserted { places.append(id) }
        }
        var found: [Account] = []
        for space in places {
            let listed = await Self.read(Spaces.store(for: space))
            for account in listed where !found.contains(where: { $0.email == account.email }) {
                found.append(Account(email: account.email, name: account.name, photo: account.photo, space: space))
            }
        }
        return found
    }

    private static func read(_ store: WKWebsiteDataStore) async -> [(email: String, name: String, photo: URL?)] {
        await withCheckedContinuation { done in
            AgentRead.run(list, method: "GET", body: nil, type: nil, keepHTML: true, store: store) { got in
                let text = (got["status"] as? Int) == 200 ? got["text"] as? String ?? "" : ""
                done.resume(returning: parse(text))
            }
        }
    }

    /// Google's answer is a page that posts the list to its opener as a
    /// script string: `["gaia.l.a.r", [["gaia.l.a", 1, name, email, photo,
    /// …, index, …], …]]`, an account signed in having its index (the u/N
    /// of Gmail's addresses) and one signed out none.
    nonisolated static func parse(_ page: String) -> [(email: String, name: String, photo: URL?)] {
        guard let start = page.range(of: "postMessage('"),
              let end = page.range(of: "',", range: start.upperBound..<page.endIndex) else { return [] }
        var json = ""
        var rest = page[start.upperBound..<end.lowerBound]
        while let slash = rest.firstIndex(of: "\\") {
            json += rest[rest.startIndex..<slash]
            let next = rest.index(after: slash)
            guard next < rest.endIndex else { break }
            let char = rest[next]
            if char == "x", let hexEnd = rest.index(next, offsetBy: 3, limitedBy: rest.endIndex),
               let code = UInt8(rest[rest.index(after: next)..<hexEnd], radix: 16) {
                // A quote or a backslash stays escaped for the JSON inside.
                json += code == 0x5c ? "\\\\" : String(UnicodeScalar(code))
                rest = rest[hexEnd...]
            } else if char == "/" || char == "'" {
                json.append(char)
                rest = rest[rest.index(after: next)...]
            } else {
                json += "\\" + String(char)
                rest = rest[rest.index(after: next)...]
            }
        }
        json += rest
        guard let top = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any], top.count > 1,
              let entries = top[1] as? [[Any]] else { return [] }
        return entries.compactMap { entry in
            guard entry.count > 7, let email = entry[3] as? String, email.contains("@"), entry[7] is NSNumber else { return nil }
            if entry.count > 14, (entry[14] as? NSNumber)?.intValue == 1 { return nil }
            let photo = (entry[4] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "/s48-c/", with: "/s96-c/")) }
            return (email.lowercased(), entry[2] as? String ?? "", photo)
        }
    }
}

/// An account's face: its Google photo, or its first letter.
struct AccountFace: View {
    let email: String
    let photo: URL?
    let side: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.14))
            Text(String(email.first.map { $0.uppercased() } ?? "?"))
                .font(.system(size: side > 40 ? (side * 0.4).rounded() : side > 24 ? 12 : 10, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            if let photo {
                AsyncImage(url: photo) { image in
                    image.resizable().interpolation(.high)
                } placeholder: {
                    Color.clear
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
