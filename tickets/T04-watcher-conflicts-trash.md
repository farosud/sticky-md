# T04: Folder index, file watcher, conflicts and trash (StickyKit)

Repo: `farosud/sticky-md` (public). Depends on T02, T03.

## Goal
StickyKit manages a notes folder: indexes notes by `id` (including subfolders and `.trash`), notices outside edits,
saves with content-hash conflict detection, and moves deletes to the trash with `trashed_from`/`trashed_at`.

## Acceptance criteria
- [ ] `NotesFolder` lists notes (id, title, color, pinned, status, tags, updated, path), skipping `.trash` unless asked.
- [ ] Duplicate ids are reported, not silently merged.
- [ ] Save with a stale content hash writes `<name>.conflict-<time>.md` next to the note and returns `.conflict(path)`; the original file is untouched.
- [ ] Delete moves the file into `.trash/` with `trashed_from` + `trashed_at` set; restore puts it back (new name if taken).
- [ ] Watcher (FSEvents/DispatchSource) emits change events for create/modify/delete/rename within 1 s in a test using a temp folder.
- [ ] Byte-identical round-trip preserved for all files touched.

## Files in scope
`Sources/StickyKit/**`, `Tests/StickyKitTests/**`.

## Test command
`swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test`

## Process
Follow AGENTS.md. Open a PR against `main`, with test evidence. Do not merge.
