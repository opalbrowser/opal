import Foundation

/// Which folder called Opal is this app's.
///
/// Before this app was Opal, the owner's earlier browser (search-browser)
/// was, under the same bundle id and the same folder name: on a Mac where it
/// ran, ~/Library/Application Support/Opal holds its tabs, not ours. This app
/// writes a marker file into its folder when it makes it or takes the one
/// it had under its former name (Store.folder), and so does the switch
/// script; a production launch that finds the folder without one stops
/// before it reads a file.
public enum Lineage {
    /// The marker's name, in the folder.
    public static let marker = ".opal-lineage"

    /// Whether the browser somebody uses, not a test world or a copy made
    /// for a task, is the one launching. Only it can meet the earlier
    /// Opal's folder: every other run has a folder name of its own.
    public static var production: Bool { Store.name == Brand.dataName }

    /// Whether a launch must stop: a folder by this name stands in
    /// `support` without the marker.
    public static func refuses(support: URL, name: String = Store.name, production: Bool = Lineage.production) -> Bool {
        guard production else { return false }
        let folder = support.appendingPathComponent(name, isDirectory: true)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory) else { return false }
        return !FileManager.default.fileExists(atPath: folder.appendingPathComponent(marker).path)
    }

    /// The refusal for the folder this app would open, under Application
    /// Support.
    public static func refuses() -> Bool {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return refuses(support: support)
    }

    /// Marks `folder` as this app's, making it if it isn't there yet. Kept
    /// when it is already marked.
    public static func mark(_ folder: URL) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent(marker)
        guard !files.fileExists(atPath: file.path) else { return }
        try? Data((Brand.bundleID + "\n").utf8).write(to: file, options: .atomic)
    }

    /// The production folder marked, once it is the one in use. Never a
    /// folder the guard would refuse: that one is left as it was found.
    public static func claim() {
        guard production, Store.folder.lastPathComponent == Store.name else { return }
        mark(Store.folder)
    }

    /// What the person is told before the app quits.
    public static let title = "This Mac still has the earlier Opal's data."
    public static let detail = "Run the switch first."
}
