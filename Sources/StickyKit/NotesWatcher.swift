import CoreServices
import Foundation

/// Something that happened to a note file. Paths are relative to the notes folder; the trash is included.
public enum NoteChange: Sendable, Hashable {
    /// A note file appeared.
    case created(path: String)
    /// The bytes of a note file changed.
    case modified(path: String)
    /// A note file is gone.
    case deleted(path: String)
    /// The same file now has another name or folder. A `modified` for `to` follows if its bytes changed too.
    case renamed(from: String, to: String)
}

/// Watches a notes folder and reports what changed, whoever changed it.
///
/// FSEvents only says "look again": each time it fires, the watcher compares the note files with what it saw last
/// and reports the difference. So a change is reported once, and a save that leaves the bytes alone is not reported.
public final class NotesWatcher: Sendable {
    /// The changes, in the order they were noticed. Ends when the watcher stops.
    public let changes: AsyncStream<NoteChange>
    private let core: Core

    /// Starts watching. Changes made after this returns are reported.
    ///
    /// `latency` is how long FSEvents may batch events that follow the first one. Throws
    /// `NotesFolderError.watchFailed` when the folder cannot be watched.
    public init(folder: NotesFolder, latency: TimeInterval = 0.05) throws {
        let (stream, continuation) = AsyncStream.makeStream(of: NoteChange.self)
        changes = stream
        core = Core(folder: folder, continuation: continuation)
        try core.start(latency: latency)
    }

    /// Stops watching and ends `changes`. Safe to call more than once.
    public func stop() {
        core.stop()
    }

    deinit {
        core.stop()
    }
}

/// The watcher's state. Everything mutable is touched only on `queue`, which is also where FSEvents delivers.
private final class Core: @unchecked Sendable {
    private let folder: NotesFolder
    private let continuation: AsyncStream<NoteChange>.Continuation
    private let queue = DispatchQueue(label: "md.sticky.StickyKit.NotesWatcher")
    private var stream: FSEventStreamRef?
    private var snapshot = FolderSnapshot()

    init(folder: NotesFolder, continuation: AsyncStream<NoteChange>.Continuation) {
        self.folder = folder
        self.continuation = continuation
    }

    func start(latency: TimeInterval) throws {
        try queue.sync {
            guard FileManager.default.fileExists(atPath: folder.root.path) else {
                throw NotesFolderError.watchFailed(folder.root)
            }
            // The stream does not retain `self`: `stop()` invalidates it before the watcher lets go of the core.
            var context = FSEventStreamContext(
                version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
                copyDescription: nil)
            let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
                guard let info else { return }
                Unmanaged<Core>.fromOpaque(info).takeUnretainedValue().folderChanged()
            }
            guard
                let created = FSEventStreamCreate(
                    nil, callback, &context, [folder.root.path] as CFArray,
                    FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                    FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer))
            else { throw NotesFolderError.watchFailed(folder.root) }
            FSEventStreamSetDispatchQueue(created, queue)
            guard FSEventStreamStart(created) else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                throw NotesFolderError.watchFailed(folder.root)
            }
            stream = created
            // Taken after the stream started, so nothing can change unseen between the two.
            snapshot = FolderSnapshot(of: folder, reusing: snapshot)
        }
    }

    func stop() {
        queue.sync {
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            continuation.finish()
        }
    }

    /// Runs on `queue` for every FSEvents batch.
    private func folderChanged() {
        guard stream != nil else { return }
        let current = FolderSnapshot(of: folder, reusing: snapshot)
        for change in snapshot.changes(to: current) { continuation.yield(change) }
        snapshot = current
    }
}

/// The note files of a folder at one moment: enough to tell what changed since.
struct FolderSnapshot {
    struct FileState {
        var inode: UInt64
        var size: Int64
        var modifiedSeconds: Int
        var modifiedNanoseconds: Int
        var hash: ContentHash
    }

    var files: [String: FileState] = [:]

    init() {}

    /// Looks at every note file. A file whose inode, size and modification time are as in `previous` keeps its
    /// hash; any other file is read and hashed.
    init(of folder: NotesFolder, reusing previous: FolderSnapshot) {
        for path in (try? folder.notePaths()) ?? [] {
            guard let url = try? folder.url(for: path) else { continue }
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            var state = FileState(
                inode: UInt64(info.st_ino), size: Int64(info.st_size), modifiedSeconds: info.st_mtimespec.tv_sec,
                modifiedNanoseconds: info.st_mtimespec.tv_nsec, hash: ContentHash(data: Data()))
            if let known = previous.files[path], known.inode == state.inode, known.size == state.size,
                known.modifiedSeconds == state.modifiedSeconds,
                known.modifiedNanoseconds == state.modifiedNanoseconds
            {
                state.hash = known.hash
            } else if let hash = try? NotesFolder.hash(at: url) {
                state.hash = hash
            } else {
                // Gone or unreadable right now: the next event will show how it ended up.
                continue
            }
            files[path] = state
        }
    }

    /// What turns this snapshot into `newer`: deletions, renames, creations, then modifications, each by path.
    func changes(to newer: FolderSnapshot) -> [NoteChange] {
        var removed = Set(files.keys).subtracting(newer.files.keys)
        let removedByInode = Dictionary(removed.map { (files[$0]?.inode ?? 0, $0) }, uniquingKeysWith: min)
        var renamed: [NoteChange] = []
        var created: [NoteChange] = []
        var modified: [NoteChange] = []
        for (path, state) in newer.files.sorted(by: { $0.key < $1.key }) {
            if let old = files[path] {
                if old.hash != state.hash { modified.append(.modified(path: path)) }
            } else if let from = removedByInode[state.inode], removed.remove(from) != nil {
                renamed.append(.renamed(from: from, to: path))
                if files[from]?.hash != state.hash { modified.append(.modified(path: path)) }
            } else {
                created.append(.created(path: path))
            }
        }
        return removed.sorted().map { .deleted(path: $0) } + renamed + created + modified
    }
}
