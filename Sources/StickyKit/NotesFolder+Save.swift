import Foundation

/// What `NotesFolder.save` did.
public enum SaveOutcome: Sendable, Equatable {
    /// The note was written (or already had these bytes); the hash is the file's new content hash.
    case saved(ContentHash)
    /// The file changed since it was read. It was left alone and the caller's version is at `path`.
    case conflict(path: String)
}

/// Test seams for `NotesFolder.save`: each closure runs at one exact point of the save, so tests can change the
/// folder there instead of racing against it.
struct SaveHooks {
    /// Runs after the new content is staged, before the on-disk hash is checked again.
    var beforeRecheck: (() throws -> Void)?
    /// Runs after the hash was checked again, right before the file is swapped in.
    var beforeSwap: (() throws -> Void)?
    /// Runs before each attempt to claim a conflict-copy name, with the file that name would be.
    var beforeConflictName: ((URL) throws -> Void)?
    /// Makes the save behave as on a volume without `RENAME_SWAP`.
    var swapUnsupported = false
}

extension NotesFolder {
    /// Saves a note if the file still has the content the caller read; otherwise writes a conflict copy.
    ///
    /// `expected` is the hash from `read` (or `scan`); nil means the caller is creating the file. On a mismatch the
    /// file is not touched and the document goes to `<name>.conflict-<time>.md` next to it, `<time>` being `now`
    /// in UTC. The document is written as given: setting `updated` is up to the caller.
    ///
    /// The new content is staged in a temp file, the hash is checked again, and the temp file is swapped with the
    /// target in one atomic step. The swapped-out file is then hashed: if it is not what the caller read, the swap
    /// is undone and the save is a conflict, so an edit that lands at any moment before the swap is never lost.
    /// A new file is created with an exclusive rename, so it never replaces a file that appeared meanwhile.
    /// On a volume without atomic swap the save falls back to the re-check followed by a plain rename, which leaves
    /// a very short window between the two.
    ///
    /// StickyKit writers also take an advisory lock on the note's folder for the check and the swap, so two of
    /// them (threads or processes) never interleave. Other apps do not take it; the swap check covers those.
    /// One gap cannot be closed from here: an app that keeps the file open and writes to it in place after the
    /// swap was verified writes to the replaced file, and that write is lost.
    public func save(
        _ document: NoteDocument, to path: String, ifHash expected: ContentHash?, now: Date = Date()
    ) throws -> SaveOutcome {
        try save(document, to: path, ifHash: expected, now: now, hooks: SaveHooks())
    }

    /// `save` with test seams.
    func save(
        _ document: NoteDocument, to path: String, ifHash expected: ContentHash?, now: Date, hooks: SaveHooks
    ) throws -> SaveOutcome {
        let components = try Self.components(path)
        let target = url(components)
        let data = Data(document.serialized().utf8)
        let newHash = ContentHash(data: data)

        let current = try Self.hash(at: target)
        if current == expected, current == newHash { return .saved(newHash) }

        try Self.createFolder(target.deletingLastPathComponent(), for: target)
        let staged = try AtomicFile.stage(data, for: target)
        defer { try? FileManager.default.removeItem(at: staged) }

        if current == expected {
            let installed = try AtomicFile.withLock(on: target.deletingLastPathComponent()) {
                try Self.install(staged, at: target, ifHash: expected, hooks: hooks)
            }
            if installed { return .saved(newHash) }
        }
        let name = try Self.conflictCopy(
            of: data, staged: staged, for: target, time: Self.conflictTime(now), hooks: hooks)
        return .conflict(path: (components.dropLast() + [name]).joined(separator: "/"))
    }

    /// Puts the staged file at `target` if the file there still hashes to `expected`. False means it does not.
    ///
    /// True: `target` has the new content and `staged` holds the replaced file (or is gone). False: `target` is
    /// what the other writer left, and `staged` still holds the new content unless something else wrote to
    /// `target` while the swap was being undone.
    private static func install(
        _ staged: URL, at target: URL, ifHash expected: ContentHash?, hooks: SaveHooks
    ) throws -> Bool {
        try hooks.beforeRecheck?()
        guard try hash(at: target) == expected else { return false }
        try hooks.beforeSwap?()

        guard expected != nil else {
            let code = AtomicFile.renameExclusive(staged, to: target)
            if code == EEXIST { return false }
            guard code == 0 else { throw NoteFileError.writeFailed(target, underlying: AtomicFile.error(code)) }
            return true
        }

        let code = hooks.swapUnsupported ? ENOTSUP : AtomicFile.swap(staged, target)
        if code == ENOENT { return false }
        if code == ENOTSUP {
            // No atomic swap on this volume: the check above followed by a replacing rename is the best effort.
            guard rename(staged.path, target.path) == 0 else {
                throw NoteFileError.writeFailed(target, underlying: AtomicFile.error(errno))
            }
            return true
        }
        guard code == 0 else { throw NoteFileError.writeFailed(target, underlying: AtomicFile.error(code)) }

        // `staged` now holds exactly the file that was replaced. Hashing it is the check that cannot be raced.
        // A file that cannot be read back counts as changed, so it is put back instead of being deleted.
        if (try? hash(at: staged)) == expected { return true }
        undoSwap(staged, target)
        return false
    }

    /// Puts the swapped-out file back at `target`. If `target` vanished meanwhile, moves it there instead.
    ///
    /// When neither works the file stays at `staged`; `conflictCopy` then keeps it under a conflict-copy name.
    private static func undoSwap(_ staged: URL, _ target: URL) {
        if AtomicFile.swap(staged, target) != 0 { _ = AtomicFile.renameExclusive(staged, to: target) }
    }

    /// Stores the caller's version next to `target` under a free conflict-copy name and returns that name.
    ///
    /// `staged` is reused when it still holds the caller's bytes. If it holds anything else (bytes written to the
    /// target while a swap was being undone), that file is kept under its own conflict-copy name, never deleted.
    private static func conflictCopy(
        of data: Data, staged: URL, for target: URL, time: String, hooks: SaveHooks
    ) throws -> String {
        let name = target.lastPathComponent
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        let base = "\(stem).conflict-\(time)"
        let folder = target.deletingLastPathComponent()

        if (try? hash(at: staged)) == ContentHash(data: data) {
            return try claimConflictName(for: staged, in: folder, base: base, hooks: hooks)
        }
        if FileManager.default.fileExists(atPath: staged.path) {
            _ = try claimConflictName(for: staged, in: folder, base: base, hooks: hooks)
        }
        let fresh = try AtomicFile.stage(data, for: target)
        defer { try? FileManager.default.removeItem(at: fresh) }
        return try claimConflictName(for: fresh, in: folder, base: base, hooks: hooks)
    }

    /// Renames `file` to `<base>.md`, or `<base>-2.md`, `<base>-3.md`... when that name is taken.
    ///
    /// Each attempt is an exclusive rename: two writers can never get the same name, and no file is replaced.
    private static func claimConflictName(
        for file: URL, in folder: URL, base: String, hooks: SaveHooks
    ) throws -> String {
        var attempt = 1
        while true {
            let name = attempt == 1 ? "\(base).md" : "\(base)-\(attempt).md"
            let destination = folder.appendingPathComponent(name)
            try hooks.beforeConflictName?(destination)
            let code = AtomicFile.renameExclusive(file, to: destination)
            if code == 0 { return name }
            guard code == EEXIST, attempt < 10_000 else {
                throw NoteFileError.writeFailed(destination, underlying: AtomicFile.error(code))
            }
            attempt += 1
        }
    }

    /// `now` in UTC as `YYYYMMDDTHHMMSSZ`.
    static func conflictTime(_ now: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        return formatter.string(from: now)
    }

    static func createFolder(_ folder: URL, for target: URL) throws {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw NoteFileError.writeFailed(target, underlying: error)
        }
    }
}
