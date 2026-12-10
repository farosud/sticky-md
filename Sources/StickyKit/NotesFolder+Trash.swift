import Foundation

extension NotesFolder {
    /// Moves a note into the trash and sets `trashed_from` and `trashed_at`. Returns the note's new path.
    ///
    /// The file keeps its name, or gets a `-2`, `-3`... suffix when the trash already has that name. Nothing is
    /// ever overwritten, and `updated` is not touched. `trashed_at` is `now` written with the offset of `timeZone`.
    public func trash(_ path: String, now: Date = Date(), timeZone: TimeZone = .current) throws -> String {
        let components = try Self.components(path)
        guard !isInTrash(components), components != trashComponents else {
            throw NotesFolderError.alreadyTrashed(path)
        }
        let source = url(components)
        // Reading first proves the file is there and is UTF-8, so the patch after the move cannot fail on content.
        _ = try NoteDocument(contentsOf: source)

        let trash = url(trashComponents)
        try Self.createFolder(trash, for: trash)
        let destination = try Self.moveWithoutOverwriting(source, into: trash, name: components[components.count - 1])
        try Self.patch(destination, undoingMoveTo: source) { document in
            document.set("trashed_from", to: .string(components.joined(separator: "/")))
            document.set("trashed_at", to: .string(Self.timestamp(now, in: timeZone)))
        }
        return (trashComponents + [destination.lastPathComponent]).joined(separator: "/")
    }

    /// Moves a trashed note back to its `trashed_from` path and removes both trash fields. Returns the new path.
    ///
    /// Missing folders are created; a taken name gets a `-2`, `-3`... suffix. When `trashed_from` is missing or is
    /// not the path of a listable note inside the folder, the note goes to the root under its own file name.
    public func restore(_ path: String) throws -> String {
        let components = try Self.components(path)
        guard isInTrash(components) else { throw NotesFolderError.notTrashed(path) }
        let source = url(components)
        let trashedFrom = try NoteDocument(contentsOf: source).frontMatter.trashedFrom
        let target = restoreTarget(trashedFrom) ?? [components[components.count - 1]]

        let folder = url(Array(target.dropLast()))
        try Self.createFolder(folder, for: folder)
        let destination = try Self.moveWithoutOverwriting(source, into: folder, name: target[target.count - 1])
        try Self.patch(destination, undoingMoveTo: source) { document in
            let hadFields = document.frontMatter.keys.contains { $0 == "trashed_from" || $0 == "trashed_at" }
            document.remove("trashed_from")
            document.remove("trashed_at")
            if hadFields { document.dropEmptyFrontMatter() }
        }
        return (target.dropLast() + [destination.lastPathComponent]).joined(separator: "/")
    }

    /// The components of `trashedFrom` when it is a path `scan()` would list outside the trash; else nil.
    private func restoreTarget(_ trashedFrom: String?) -> [String]? {
        guard let trashedFrom, let components = try? Self.components(trashedFrom), let name = components.last else {
            return nil
        }
        let folders = components.dropLast()
        let entersTrash = isInTrash(components) || trashComponents.starts(with: components)
        guard Self.isNoteFileName(name), !entersTrash, !folders.contains(where: { $0.hasPrefix(".") }) else {
            return nil
        }
        return components
    }

    /// Rewrites the moved file with a line patch. If that fails, puts the file back where it was and rethrows.
    private static func patch(
        _ url: URL, undoingMoveTo origin: URL, _ change: (inout NoteDocument) -> Void
    ) throws {
        do {
            var document = try NoteDocument(contentsOf: url)
            change(&document)
            try document.write(to: url)
        } catch {
            _ = renamex_np(url.path, origin.path, UInt32(RENAME_EXCL))
            throw error
        }
    }

    /// Renames `source` into `folder` as `name`, or as `name-2`, `name-3`... when that name is taken.
    ///
    /// The rename is exclusive, so a file that appears at the destination in the meantime is never replaced.
    static func moveWithoutOverwriting(_ source: URL, into folder: URL, name: String) throws -> URL {
        let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 } ?? name.endIndex
        var attempt = 1
        while true {
            let candidate = attempt == 1 ? name : "\(name[..<dot])-\(attempt)\(name[dot...])"
            let destination = folder.appendingPathComponent(candidate)
            if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 { return destination }
            var code = errno
            if code == ENOTSUP, !FileManager.default.fileExists(atPath: destination.path) {
                // A volume without exclusive rename: the check above is the best that can be done there.
                if rename(source.path, destination.path) == 0 { return destination }
                code = errno
            }
            guard code == EEXIST || code == ENOTSUP, attempt < 10_000 else {
                let error = POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
                throw NotesFolderError.moveFailed(from: source, to: destination, underlying: error)
            }
            attempt += 1
        }
    }

    /// `date` as `YYYY-MM-DDThh:mm:ss` with the offset of `timeZone` (`Z` for UTC).
    static func timestamp(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

extension NoteDocument {
    /// Removes a front matter that has nothing between its `---` lines, so the file is the body alone.
    ///
    /// Trashing a note with no front matter has to create one; this is how restoring gives the original bytes back.
    mutating func dropEmptyFrontMatter() {
        guard let lines = header, lines.count == 2 else { return }
        header = nil
        refreshFrontMatter()
    }
}
