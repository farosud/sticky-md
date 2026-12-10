# T04b: Document the empty-front-matter restore exception; bump StickyKit.specVersion to 0.2

Repo: `farosud/sticky-md` (public). Follow-up to T04 (PR #3, merged as 2ff533e). Decided by Emi: keep the current
restore behavior.

## Goal
Make the spec say what the code does when restoring a trashed note leaves an empty front matter, pin that behavior
with a fixture and a test, and make `StickyKit.specVersion` report the spec version that is merged (0.2).

## Background
Trashing a note with no front matter has to create one to store `trashed_from`/`trashed_at`. Restore removes both
fields and then drops the front matter if nothing is left between the `---` lines (`dropEmptyFrontMatter()`), so
plain Markdown notes round-trip byte for byte. The price: a note that was literally `---`, `---`, body (an empty
front matter) cannot be told apart from a created one, and loses those two lines on trash + restore.

## Acceptance criteria
- [ ] `dropEmptyFrontMatter()` stays as it is; restore behavior does not change.
- [ ] `spec/README.md` section 6 gets an explicit exception after "Restoring ... removes both fields": after removing
      `trashed_from`/`trashed_at`, if nothing is left between the `---` lines, the empty `---`/`---` pair is removed
      too; so a note that was literally `---`, `---`, body is restored as body. Keep it short and in the spec's style.
- [ ] `spec/CHANGELOG.md` gets an entry for this clarification under 0.2 (or a new dated line if 0.2 is closed).
- [ ] A spec fixture (e.g. `spec/fixtures/valid/empty-front-matter.md` containing `---\n---\nbody\n`) and a
      StickyKit test that trashes and restores it and asserts the result is `body\n`, plus the existing plain-note
      case (no front matter) still round-trips byte for byte.
- [ ] `StickyKit.specVersion` is `"0.2"`; tests that assert `"0.1"` are updated.
- [ ] `spec/tools/validate.py` passes, and the Swift test command below passes.

## Files in scope
`spec/README.md`, `spec/CHANGELOG.md`, `spec/fixtures/**`, `Sources/StickyKit/StickyKit.swift`,
`Tests/StickyKitTests/**`, and this ticket file `tickets/T04b-empty-front-matter-spec-version.md`.

## Test command
```
swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test
python3 spec/tools/validate.py   # after: pip install -r spec/tools/requirements.txt (venv)
```

## Process
Follow AGENTS.md. Open a PR against `main` titled `T04b: empty front matter restore exception + specVersion 0.2`,
with test evidence. Do not merge.
