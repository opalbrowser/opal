import Foundation

/// The folder Opal's source is in, for test runs, which have no app around
/// them to read pictures and lists from. A release has no such folder: its
/// path would put the name of the Mac that built it in every copy, and a file
/// missing from the app would go unnoticed on that Mac alone. build.sh sets
/// OPAL_APP: it compiles the app with the debug plan, where DEBUG is set too.
enum SourceTree {
    nonisolated static func file(_ path: String) -> URL? {
        #if DEBUG && !OPAL_APP
        guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path)
        #else
        return nil
        #endif
    }
}
