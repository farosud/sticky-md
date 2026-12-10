# T04c: Close the save race and the conflict-copy name race (StickyKit)

Repo: `farosud/sticky-md` (public). Follow-up to T04 (PR #3, merged as 2ff533e).

## Goal
Make `NotesFolder.save` honor spec section 5 exactly: the hash is checked right before the file is replaced, and no
outside edit can slip in between the check and the replacement. Also make the conflict-copy name reservation and the
trash undo rename safe.

## Background (review of PR #3)
- `save` hashes the file on disk, then calls `document.write(to:)`, which renames a temp file over the target. An
  outside edit that lands between the hash and the rename is overwritten and no conflict copy is written.
- The conflict-copy name is chosen with `fileExists` and then written with a replacing rename, so two writers in the
  same second can pick the same name and one copy is lost.
- In `NotesFolder+Trash.swift`, `patch(_:undoingMoveTo:)` ignores the result of the undo `renamex_np`.

## Acceptance criteria
- [ ] `save` writes the new content to a temp file in the same folder first, re-checks the on-disk hash right before
      swapping, and replaces the target with an atomic swap (`renamex_np` with `RENAME_SWAP`; fall back to a
      documented best effort only on volumes without swap support).
- [ ] If the hash changed before the swap, the target is left untouched (swap back if a swap already happened) and the
      caller's version becomes a conflict copy; `.conflict(path)` is returned.
- [ ] If the target disappeared before the swap, that is a conflict too (same as today).
- [ ] No temp files or swapped-out files are left behind in success, conflict or error paths; permissions of the
      original file are kept.
- [ ] Conflict-copy names are reserved with an exclusive create (`O_CREAT|O_EXCL` or `RENAME_EXCL`), so two writers
      in the same second get different names and neither overwrites the other.
- [ ] The undo `renamex_np` in the trash patch path is checked; if the undo fails, the error reports where the file
      ended up.
- [ ] Behavior tests: a deterministic test that changes the file on disk between the check and the swap (use an
      internal test hook / injected closure, not timing), a test for a concurrent conflict-copy name collision, a
      test that no temp files remain, and the existing save/conflict/trash tests still pass.
- [ ] Byte-identical round trip preserved for files that are written unchanged.

## Files in scope
`Sources/StickyKit/**`, `Tests/StickyKitTests/**`, and this ticket file `tickets/T04c-save-race.md`.
Do not change `spec/` (T04b is editing it in parallel).

## Test command
```
swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test
```

## Process
Follow AGENTS.md. Open a PR against `main` titled `T04c: close the save race and conflict-copy name race`, with test
evidence. Do not merge.
