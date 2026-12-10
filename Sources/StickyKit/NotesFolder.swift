import Foundation

/// A notes folder on disk: notes in the root and in subfolders, plus the trash.
///
/// Paths are relative to the folder and use forward slashes. The folder keeps no cache: every call reads the files.
public struct NotesFolder: Sendable {
    /// The folder the user picked.
    public let root: URL
    /// The trash folder, relative to `root`.
    public let trashPath: String
    let trashComponents: [String]

    /// Opens a notes folder. Throws `NotesFolderError.invalidPath` when `trashPath` does not stay inside the folder.
    public init(root: URL, trashPath: String = ".trash") throws {
        self.root = root.standardizedFileURL
        trashComponents = try Self.components(trashPath)
        self.trashPath = trashComponents.joined(separator: "/")
    }

    /// Reads a note together with the content hash a later `save` checks against.
    public func read(_ path: String) throws -> NoteFile {
        let components = try Self.components(path)
        let url = url(components)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw NoteFileError.readFailed(url, underlying: error)
        }
        guard let contents = String(validating: data, as: UTF8.self) else { throw NoteFileError.notUTF8(url) }
        return NoteFile(
            path: components.joined(separator: "/"), document: NoteDocument(contents: contents),
            hash: ContentHash(data: data))
    }

    /// The content hash of the file at `path` right now, or nil when there is no file.
    public func hash(of path: String) throws -> ContentHash? {
        try Self.hash(at: url(try Self.components(path)))
    }

    /// The absolute location of a relative path. Throws `NotesFolderError.invalidPath`.
    public func url(for path: String) throws -> URL {
        url(try Self.components(path))
    }

    /// True when the path is inside the trash folder.
    public func isTrashed(_ path: String) -> Bool {
        guard let components = try? Self.components(path) else { return false }
        return isInTrash(components)
    }

    func url(_ components: [String]) -> URL {
        components.reduce(root) { $0.appendingPathComponent($1) }
    }

    func isInTrash(_ components: [String]) -> Bool {
        components.count > trashComponents.count && components.starts(with: trashComponents)
    }

    /// Splits a relative path, refusing anything that could leave the folder.
    static func components(_ path: String) throws -> [String] {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let isSafe = components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }
        guard !path.isEmpty, isSafe else { throw NotesFolderError.invalidPath(path) }
        return components
    }

    static func hash(at url: URL) throws -> ContentHash? {
        do {
            return ContentHash(data: try Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw NoteFileError.readFailed(url, underlying: error)
        }
    }

    /// True for `<name>.conflict-<YYYYMMDDTHHMMSSZ>.md`, also with the `-2`, `-3`... of a name collision.
    static func isConflictCopy(_ fileName: String) -> Bool {
        fileName.wholeMatch(of: #/.+\.conflict-[0-9]{8}T[0-9]{6}Z(-[0-9]+)?\.md/#) != nil
    }
}

/// A note as read from the folder, with what a writer needs to save it back safely.
public struct NoteFile: Sendable {
    /// The path relative to the notes folder.
    public let path: String
    /// The parsed note; change it with the line-patch mutations and hand it to `NotesFolder.save`.
    public var document: NoteDocument
    /// The hash of the bytes that were read.
    public let hash: ContentHash
}

/// A failure of a notes folder operation. File read and write failures stay `NoteFileError`.
public enum NotesFolderError: Error, Sendable {
    /// A path that is empty, absolute, or has an empty, `.` or `..` component.
    case invalidPath(String)
    /// The folder could not be listed.
    case scanFailed(URL, underlying: any Error)
    /// No note has this id.
    case noteNotFound(id: String)
    /// Two or more files share this id; the caller must not pick one.
    case duplicateID(String, paths: [String])
    /// `trash` on a path that is already in the trash.
    case alreadyTrashed(String)
    /// `restore` on a path that is not in the trash.
    case notTrashed(String)
    /// A file could not be moved.
    case moveFailed(from: URL, to: URL, underlying: any Error)
    /// A trash or restore failed with `cause` after the file was moved, and moving it back failed too
    /// (`underlying`). The file is at `strandedAt`, not at `origin`.
    case undoFailed(strandedAt: URL, origin: URL, cause: any Error, underlying: any Error)
    /// The folder is missing or FSEvents refused to watch it.
    case watchFailed(URL)
}
