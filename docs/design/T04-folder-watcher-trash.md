# T04 design: folder index, conflicts, trash and watcher

Ticket: `tickets/T04-watcher-conflicts-trash.md`. Written before the implementation (AGENTS.md, "architect before
code"). Builds on T03: every read goes through `NoteDocument`, every front matter change through its line-patch
mutations, every content write through `NoteDocument.write(to:)` (temp file + rename).

## Core data shape
```
NotesFolder { root: URL, trashPath: String }      a value, no cache: the files are the source of truth
ContentHash  "sha256:<64 hex>"                    SHA-256 of the file's bytes (spec section 5)
NoteSummary  { id?, title?, color?, pinned, status?, tags, updated?, path, isTrashed, hash }
NotesIndex   { notes: [NoteSummary], duplicates: [DuplicateID], unreadable: [UnreadableNote] }
NoteFile     { path, document: NoteDocument, hash }     what a writer reads and later saves against
SaveOutcome  .saved(ContentHash) | .conflict(path: String)
NoteChange   .created(path) | .modified(path) | .deleted(path) | .renamed(from:, to:)
```
Paths in the API are **relative to the notes folder with forward slashes**, as in the spec. A path that is empty,
absolute, or has a `.` / `..` / empty component is rejected with `NotesFolderError.invalidPath`, so nothing can
reach outside the folder through a path argument or through a `trashed_from` value read from a file.

`NotesFolder` keeps no state. `scan()` reads the folder every time; the app keeps the last `NotesIndex` and
refreshes it when the watcher reports a change. A cache inside StickyKit would be a second source of truth.

## Which files are notes (spec section 1)
- Regular files whose name ends in `.md`, in the root and in subfolders.
- Folders whose name starts with a dot are skipped, except the trash folder (`trashPath`, default `.trash`).
- Conflict copies (`<name>.conflict-<YYYYMMDDTHHMMSSZ>.md`, also with the `-2` suffix below) are not notes.
- Not in the spec, chosen here: files whose name starts with a dot are skipped (AppleDouble `._x.md`, editor swap
  files), and symbolic links are not followed (no loops, no leaving the folder).
- A note with no `id` (or no front matter) is listed with `id == nil`. A file that cannot be read or is not UTF-8
  is listed in `NotesIndex.unreadable`, and the rest of the scan goes on.

## Duplicate ids
`NotesIndex.duplicates` lists every id that two or more files share, **counting the trash**, with all their paths.
Each file still appears in `notes` (nothing is merged or hidden). `NotesIndex.note(id:)` throws
`NotesFolderError.duplicateID(id, paths)` instead of picking one, which is what the MCP `duplicate_id` error needs.

## Save and conflicts (spec section 5)
```swift
func save(_ document: NoteDocument, to path: String, ifHash expected: ContentHash?, now: Date = Date())
    throws -> SaveOutcome
```
1. Hash the file on disk now (`nil` when there is no file). `expected == nil` means "I am creating this file".
2. Equal: if the bytes to write are the bytes on disk, do nothing; else `document.write(to:)`. Return
   `.saved(newHash)`.
3. Different: do not touch the file. Write the caller's version to `<name>.conflict-<time>.md` in the same folder
   and return `.conflict(path:)`. If that name is taken (two conflicts in one second), `-2`, `-3`... goes after the
   time, and the name is still recognized as a conflict copy.

`save` writes the document as given. Setting `updated` when content changes (spec 2.5.4) stays with the caller that
knows what it changed (T07 tools, the app); `save` cannot tell a content edit from a move. There is a short window
between the hash check and the rename; the spec accepts it ("just before replacing the file").

## Trash (spec section 6)
```swift
func trash(_ path: String, now: Date = Date(), timeZone: TimeZone = .current) throws -> String   // new path
func restore(_ path: String) throws -> String                                                    // new path
```
Both **move first, then patch**. The move is one exclusive rename (`renamex_np` with `RENAME_EXCL`), so it never
overwrites a file and never loses an edit made a moment before. If the name is taken the writer retries with
`name-2.md`, `name-3.md`, ... The patch is a T03 line patch written atomically, so every byte other than the two
`trashed_*` lines is kept; a note with no front matter gets one, as T03's `set` already does.

- `trash`: checks the file reads as UTF-8 (so the patch cannot fail later), moves it to `<trashPath>/<file name>`,
  sets `trashed_from` (original relative path) and `trashed_at` (`YYYY-MM-DDThh:mm:ss±hh:mm` in `timeZone`).
  `updated` is not touched. A path already in the trash throws `alreadyTrashed`.
- `restore`: moves the file to `trashed_from`, creating folders, then removes both fields. A path outside the
  trash throws `notTrashed`. If `trashed_from` is missing or is not a path that `scan()` would list as a live note
  (escapes the folder, points into the trash or a dot folder, not `.md`), the note is restored to the root under its
  own file name instead: a restore must always produce a visible note inside the folder.
- If the patch step fails after the move, the move is undone and the error is thrown.
- A note with **no front matter** gets one when it is trashed (two fields between two `---` lines). Restoring
  removes the fields and then drops the front matter if nothing is left between the `---` lines, so the note is
  the same bytes as before. Known edge: a note that was literally `---`, `---`, body (an empty front matter) loses
  those two lines on a trash + restore. Without a marker in the file the two cases cannot be told apart, and plain
  Markdown files are by far the common one.
- Values are written by T03's safe-form encoder, so `trashed_at` is always quoted and `trashed_from` is quoted
  only when the path needs it (`trashed_from: projects/site/old-idea.md` is a plain YAML string).

A crash between move and patch leaves a trashed file without `trashed_*` (restore falls back to the root) or a
restored file that still has them (harmless extra fields). No bytes are lost in either case.

## Watcher
```swift
public final class NotesWatcher: Sendable {
    public init(folder: NotesFolder, latency: TimeInterval = 0.05) throws
    public let changes: AsyncStream<NoteChange>
    public func stop()
}
```
FSEvents flags are coalesced and cannot be trusted to say what happened (one event may carry created + renamed +
modified for a single atomic save). So FSEvents is only the **trigger**. The watcher holds a snapshot of the note
files (`path -> inode, size, mtime, content hash`), and on every FSEvents batch it walks the folder again and
reports the difference:

| Snapshot before | After | Change |
|---|---|---|
| no path | path | `.created(path)` |
| path | no path | `.deleted(path)` |
| path A, inode i | path B, inode i, A is gone | `.renamed(from: A, to: B)` |
| path, hash h | same path, other hash | `.modified(path)` (also for temp-file + rename saves) |
| path, hash h | same path, same hash (e.g. `touch`) | nothing |

The walk only `lstat`s; a file is re-hashed only when its inode, size or mtime changed. Only note files (same rule
as `scan()`, trash included) produce changes, so temp files and conflict copies are silent. A move that also
rewrites the file (trash, restore) changes the inode and shows up as `.deleted` + `.created`.

All state lives on one serial dispatch queue; the FSEvents stream delivers on that queue. `stop()` (also run by
`deinit`) invalidates the stream and finishes `changes`. The stream is created with `NoDefer`, so the first event
after a quiet period is delivered at once and `latency` only batches the ones that follow. The first snapshot is
taken after the stream starts, so no change can fall between the two. `init` throws
`NotesFolderError.watchFailed` when the folder is missing or the stream cannot start.

Cost: one `lstat` per note file per FSEvents batch. That is fine for a notes folder (hundreds to a few thousand
files); narrowing the walk to the event paths is a later optimization if a profile asks for it.

## Tests (all in temp folders)
- Index: fields, subfolders, trash on request, dot folders and conflict copies skipped, duplicates across the trash,
  unreadable files reported.
- Save: stale hash writes the conflict copy and leaves the original bytes alone; fresh hash writes; unchanged save
  does not rewrite; create with `nil`; name collision.
- Trash: for **every fixture note**, trash then restore gives back the original bytes, and the trashed file differs
  from the original only by the two inserted lines. Name collisions on both sides, restore into a missing subfolder,
  unsafe `trashed_from`.
- Watcher: create, modify (in place and atomic), delete and rename each arrive within the ticket's 1 s budget. The
  tests wait up to 10 s so a slow machine fails on the budget assertion with the measured time, not on a hang.
