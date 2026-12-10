import Foundation

/// The file system steps behind a safe save: stage a temp file, then swap or exclusively rename it into place.
///
/// The rename calls return 0 or the `errno` of the failure, so callers can tell "name taken" from a real error.
enum AtomicFile {
    /// Writes `data` to a new hidden temp file next to `target` and syncs it to disk. Returns the temp file.
    ///
    /// The temp file gets the permissions of `target` when that file exists. Throws `NoteFileError.writeFailed`
    /// and leaves nothing behind when the write fails.
    static func stage(_ data: Data, for target: URL) throws -> URL {
        let fileManager = FileManager.default
        let staged = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: staged, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: staged)
            try handle.synchronize()
            try handle.close()
            if let permissions = try? fileManager.attributesOfItem(atPath: target.path)[.posixPermissions] {
                try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: staged.path)
            }
        } catch {
            try? fileManager.removeItem(at: staged)
            throw NoteFileError.writeFailed(target, underlying: error)
        }
        return staged
    }

    /// Atomically exchanges two files (`RENAME_SWAP`). `ENOTSUP` means the volume cannot swap.
    static func swap(_ first: URL, _ second: URL) -> Int32 {
        renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
    }

    /// Renames `source` to `destination` only when nothing is there (`RENAME_EXCL`); `EEXIST` when it is taken.
    ///
    /// On a volume without exclusive rename this is a best effort: an existence check followed by a plain rename,
    /// so a file created between the two can still be replaced there.
    static func renameExclusive(_ source: URL, to destination: URL) -> Int32 {
        if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let code = errno
        guard code == ENOTSUP else { return code }
        if FileManager.default.fileExists(atPath: destination.path) { return EEXIST }
        return rename(source.path, destination.path) == 0 ? 0 : errno
    }

    /// Runs `body` while holding an exclusive advisory lock (`flock`) on `folder`, so cooperating writers in any
    /// thread or process take turns. Nothing is created on disk. Where the folder cannot be locked (some network
    /// volumes), `body` runs without the lock.
    static func withLock<T>(on folder: URL, _ body: () throws -> T) rethrows -> T {
        let descriptor = open(folder.path, O_RDONLY | O_CLOEXEC)
        if descriptor >= 0 {
            while flock(descriptor, LOCK_EX) != 0, errno == EINTR {}
        }
        // Closing the descriptor releases the lock.
        defer { if descriptor >= 0 { close(descriptor) } }
        return try body()
    }

    /// The typed error for a failed rename call.
    static func error(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
