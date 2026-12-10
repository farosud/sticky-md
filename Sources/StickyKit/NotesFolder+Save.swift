import Foundation

/// What `NotesFolder.save` did.
public enum SaveOutcome: Sendable, Equatable {
    /// The note was written (or already had these bytes); the hash is the file's new content hash.
    case saved(ContentHash)
    /// The file changed since it was read. It was left alone and the caller's version is at `path`.
    case conflict(path: String)
}

extension NotesFolder {
    /// Saves a note if the file still has the content the caller read; otherwise writes a conflict copy.
    ///
    /// `expected` is the hash from `read` (or `scan`); nil means the caller is creating the file. On a mismatch the
    /// file is not touched and the document goes to `<name>.conflict-<time>.md` next to it, `<time>` being `now`
    /// in UTC. The document is written as given: setting `updated` is up to the caller.
    public func save(
        _ document: NoteDocument, to path: String, ifHash expected: ContentHash?, now: Date = Date()
    ) throws -> SaveOutcome {
        let components = try Self.components(path)
        let target = url(components)
        let folder = target.deletingLastPathComponent()
        let data = Data(document.serialized().utf8)
        let newHash = ContentHash(data: data)

        let current = try Self.hash(at: target)
        if current == expected {
            if current != newHash {
                try Self.createFolder(folder, for: target)
                try document.write(to: target)
            }
            return .saved(newHash)
        }

        try Self.createFolder(folder, for: target)
        let name = components[components.count - 1]
        let stem = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        let base = "\(stem).conflict-\(Self.conflictTime(now))"
        var conflictName = "\(base).md"
        var attempt = 1
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(conflictName).path) {
            attempt += 1
            conflictName = "\(base)-\(attempt).md"
        }
        try document.write(to: folder.appendingPathComponent(conflictName))
        return .conflict(path: (components.dropLast() + [conflictName]).joined(separator: "/"))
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
