import Foundation

/// What a list of notes shows about one note.
public struct NoteSummary: Sendable, Equatable {
    /// The note's `id`; nil when the file has none.
    public let id: String?
    /// The `title` field.
    public let title: String?
    /// The `color` field, when it is a valid color.
    public let color: NoteColor?
    /// The `pinned` field; false when missing.
    public let pinned: Bool
    /// The `status` field, when it is a known status.
    public let status: NoteStatus?
    /// The `tags` field; empty when missing.
    public let tags: [String]
    /// The `updated` timestamp, exactly as written in the file.
    public let updated: String?
    /// The path relative to the notes folder, with forward slashes.
    public let path: String
    /// True when the file is in the trash folder.
    public let isTrashed: Bool
    /// The hash of the file's bytes when it was scanned.
    public let hash: ContentHash
}

/// An id that two or more files share, with every path that has it (the trash counts).
public struct DuplicateID: Sendable, Equatable {
    /// The shared id.
    public let id: String
    /// Every file that has it, sorted.
    public let paths: [String]
}

/// A note file that could not be read during a scan.
public struct UnreadableNote: Sendable {
    /// The path relative to the notes folder.
    public let path: String
    /// Why it could not be read.
    public let error: NoteFileError
}

/// Everything one scan of a notes folder found.
public struct NotesIndex: Sendable {
    /// Every note file, trash included, sorted by path. Files that share an id are all here.
    public let notes: [NoteSummary]
    /// The ids that more than one file has, sorted by id.
    public let duplicates: [DuplicateID]
    /// The `.md` files that could not be read or are not UTF-8.
    public let unreadable: [UnreadableNote]

    init(notes: [NoteSummary], unreadable: [UnreadableNote]) {
        self.notes = notes
        self.unreadable = unreadable
        let pathsByID = Dictionary(grouping: notes.filter { $0.id != nil }, by: { $0.id ?? "" })
        duplicates = pathsByID.filter { $0.value.count > 1 }
            .map { DuplicateID(id: $0.key, paths: $0.value.map(\.path)) }
            .sorted { $0.id < $1.id }
    }

    /// The notes outside the trash, or with `trashed: true` the notes in the trash instead.
    public func list(trashed: Bool = false) -> [NoteSummary] {
        notes.filter { $0.isTrashed == trashed }
    }

    /// The one note with this id, in the trash or not. Throws `duplicateID` when files share it, else `noteNotFound`.
    public func note(id: String) throws -> NoteSummary {
        let matches = notes.filter { $0.id == id }
        guard let match = matches.first else { throw NotesFolderError.noteNotFound(id: id) }
        guard matches.count == 1 else { throw NotesFolderError.duplicateID(id, paths: matches.map(\.path)) }
        return match
    }
}

extension NotesFolder {
    /// Reads every note file in the folder, subfolders and trash included.
    public func scan() throws -> NotesIndex {
        var notes: [NoteSummary] = []
        var unreadable: [UnreadableNote] = []
        for path in try notePaths() {
            do {
                let file = try read(path)
                let fields = file.document.frontMatter
                notes.append(
                    NoteSummary(
                        id: fields.id, title: fields.title, color: fields.color, pinned: fields.pinned ?? false,
                        status: fields.status, tags: fields.tags ?? [], updated: fields.updated, path: path,
                        isTrashed: isTrashed(path), hash: file.hash))
            } catch let error as NoteFileError {
                unreadable.append(UnreadableNote(path: path, error: error))
            }
        }
        return NotesIndex(notes: notes, unreadable: unreadable)
    }

    /// Lists the notes outside the trash, or with `trashed: true` the notes in the trash instead.
    public func list(trashed: Bool = false) throws -> [NoteSummary] {
        try scan().list(trashed: trashed)
    }

    /// The relative paths of every note file, sorted.
    ///
    /// A note file is a regular `.md` file that is not a conflict copy and not a dot file. Folders whose name starts
    /// with a dot are skipped, except the trash. Symbolic links are not followed.
    func notePaths() throws -> [String] {
        var paths: [String] = []
        try collectNotePaths(in: [], listingFiles: true, into: &paths)
        return paths.sorted()
    }

    /// Walks one folder. `listingFiles` is false inside a dot folder that is only walked because the trash is
    /// somewhere below it (trash path `.app/trash`): nothing else in there is a note.
    private func collectNotePaths(in folder: [String], listingFiles: Bool, into paths: inout [String]) throws {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: url(folder), includingPropertiesForKeys: keys)
        } catch {
            // A subfolder that vanished or cannot be opened holds no notes we can list; only the root must exist.
            guard folder.isEmpty else { return }
            throw NotesFolderError.scanFailed(root, underlying: error)
        }
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else {
                continue
            }
            let name = entry.lastPathComponent
            let path = folder + [name]
            if values.isDirectory == true {
                if path == trashComponents {
                    try collectNotePaths(in: path, listingFiles: true, into: &paths)
                } else if trashComponents.starts(with: path) {
                    let listing = listingFiles && !name.hasPrefix(".")
                    try collectNotePaths(in: path, listingFiles: listing, into: &paths)
                } else if listingFiles, !name.hasPrefix(".") {
                    try collectNotePaths(in: path, listingFiles: true, into: &paths)
                }
            } else if values.isRegularFile == true, listingFiles, Self.isNoteFileName(name) {
                paths.append(path.joined(separator: "/"))
            }
        }
    }

    static func isNoteFileName(_ name: String) -> Bool {
        name.hasSuffix(".md") && !name.hasPrefix(".") && !isConflictCopy(name)
    }
}
