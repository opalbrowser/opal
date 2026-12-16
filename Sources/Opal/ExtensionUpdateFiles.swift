import Foundation
import Darwin

// Adapted from Search's ExtensionFiles.swift, MIT, Copyright (c) 2026 Office Commun.

/// Swap a prepared package without first removing the installed version.
enum ExtensionUpdateFiles {
    /// An existing target ends up at staged. The caller releases its loaded
    /// consumers before removing that old folder.
    static func replace(_ staged: URL, at target: URL) throws {
        if let code = renameError(staged, target, flags: RENAME_EXCL) {
            guard code == EEXIST else { throw error(code, staged: staged, target: target) }
            if let code = renameError(staged, target, flags: RENAME_SWAP) {
                throw error(code, staged: staged, target: target)
            }
        }
    }

    private static func renameError(_ staged: URL, _ target: URL, flags: Int32) -> Int32? {
        staged.withUnsafeFileSystemRepresentation { source in
            target.withUnsafeFileSystemRepresentation { destination in
                guard let source, let destination else { return EINVAL }
                guard renamex_np(source, destination, UInt32(flags)) != 0 else { return nil }
                return errno
            }
        }
    }

    private static func error(_ code: Int32, staged: URL, target: URL) -> NSError {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "Couldn't replace extension at \(target.path): \(posix.localizedDescription)",
            NSFilePathErrorKey: target.path,
            "ExtensionStagedPath": staged.path,
        ])
    }
}
