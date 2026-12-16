import Foundation

extension Crx {
    // Adapted from Search's Crx.swift, MIT, Copyright (c) 2026 Office Commun.
    // Chrome's update-query form asks for the same release as an on-demand
    // update, with no ping, brand or information about the person's use.
    static func updateCheckRequest(id: String, version: String, base: String = "https://clients2.google.com/service/update2/crx") -> URLRequest? {
        guard var parts = URLComponents(string: base) else { return nil }
        #if arch(arm64)
        let arch = "arm64", nacl = "arm"
        #else
        let arch = "x64", nacl = "x86-64"
        #endif
        let query: [(String, String)] = [
            ("response", "updatecheck"), ("os", "mac"), ("arch", arch),
            ("os_arch", arch == "arm64" ? "arm64" : "x86_64"), ("nacl_arch", nacl),
            ("prod", "chromecrx"), ("prodchannel", ""), ("prodversion", chromeVersion),
            ("acceptformat", "crx3"),
            ("x", "id=\(id)&v=\(version)&installsource=ondemand&installedby=internal&uc"),
        ]
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+")
        parts.percentEncodedQuery = query.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("fg", forHTTPHeaderField: "X-Goog-Update-Interactivity")
        request.setValue(id, forHTTPHeaderField: "X-Goog-Update-AppId")
        request.setValue("chromecrx-\(chromeVersion)", forHTTPHeaderField: "X-Goog-Update-Updater")
        return request
    }

    static func updateVersion(id: String, version: String, session: URLSession) async throws -> String? {
        guard let request = updateCheckRequest(id: id, version: version) else { throw ExtensionUpdateManifest.Refused.reply }
        let (data, response) = try await session.data(for: request)
        try checkUpdateResponse(response)
        return try ExtensionUpdateManifest.version(in: data, id: id, current: version)
    }

    /// The same session carries the check and its package, including proxy
    /// configuration or a synthetic protocol used by an isolated test.
    static func fetch(_ id: String, session: URLSession) async throws -> Data {
        var request = URLRequest(url: downloadURL(for: id))
        request.timeoutInterval = 60
        let (data, response) = try await session.data(for: request)
        try checkUpdateResponse(response)
        guard !data.isEmpty else { throw Refused.empty }
        return data
    }

    private static func checkUpdateResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw ExtensionUpdateManifest.Refused.reply }
        guard (200..<300).contains(http.statusCode) else { throw Refused.download(http.statusCode) }
    }
}
