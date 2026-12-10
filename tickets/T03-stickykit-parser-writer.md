# T03: StickyKit note parser and line-patch writer

Repo: `farosud/sticky-md` (public). Branch: `t03-parser-writer`.

## Goal
`StickyKit` can load a sticky.md note file, expose its front matter fields and body, detect action lines, and save
changes by patching only the affected lines, so that every byte it did not change stays identical. This is the
data-safety core every other ticket builds on.

## Rules to implement (spec v0.2, in progress in T02; these rules are already decided)
- A note is UTF-8 text. Front matter is present only if the file starts with a line `---` and has a later closing
  `---` line; everything after the closing line is the body. A file with no front matter is a valid plain note.
- Unknown front-matter keys, comments, key order, quoting style, blank lines, line endings (LF or CRLF), and the
  presence/absence of a final newline must survive load+save unchanged.
- Known fields and types: `spec_version` (string), `id` (string, ULID recommended), `title` (string), `color`
  (string: named or quoted `"#RRGGBB"`), `pinned` (bool), `created`/`updated`/`remind_at` (string, ISO 8601 with
  `T` and offset; keep original text), `tags` (list of strings), `status` (`open|done|archived`), `type`
  (`plain|checklist|agent`), `agent` (string), `ai` (map: `provider`, `model`), `position` (map, creation hint only),
  `trashed_from`, `trashed_at`.
- When StickyKit writes a value it uses the safe form: strings that need it are double-quoted (always quote
  timestamps, hex colors and `spec_version`), lists in flow style `["a", "b"]`.
- Action lines: a body line starting with `@ai`, `/do`, or `@<name>` (name = `[a-z0-9][a-z0-9-]*`) is an action line,
  except inside fenced code blocks (``` or ~~~) or inside a result block
  (`<!-- ai:result ... -->` to `<!-- /ai:result -->`). Detect existing result blocks and parse marker attributes
  (`key=value`, values with spaces in double quotes). Read-only in this ticket; writing result blocks is T06/T09.

## API (architect first; adjust names if you have a better shape, explain in the PR)
- `NoteDocument` (value type): `init(contents: String)`, `init(contentsOf: URL)`, `frontMatter` accessors
  (`string(_:)`, `bool(_:)`, `strings(_:)`, typed convenience properties for known fields), `body`, `actions`
  (`[ActionLine]` with line index, kind `.ai`/`.agent(name)`, instruction text, attached `ResultBlock?`).
- Mutations that patch lines: `set(_ key:, to: FrontMatterValue)` (replace that key's line or block, or insert
  before the closing `---`; create the front matter if missing), `remove(_ key:)`, `setBody(_:)`.
- `serialized() -> String` and an atomic `write(to: URL)` (temp file in the same folder + rename).
- Typed errors (`NoteParseError`) for malformed front matter; a note with invalid YAML must still load its body and
  report the error, never crash or drop bytes.
- You may add the `Yams` package (MIT) to read YAML values if it helps, but **never** use it to write: writing is
  line patching only. Explain the choice in the PR.

## Acceptance criteria
- [ ] Round-trip: for every fixture in `Tests/StickyKitTests/Fixtures/` (at least: the spec 0.1 sample note, a note
      with unknown fields + comments, a CRLF note, a note without final newline, a note with no front matter, an
      empty file, an agent note with result blocks, a note with an `@ai` line inside a code fence), load + serialize
      with no changes produces **byte-identical** output (test compares `Data`).
- [ ] `set("color", "#FFEB3B")` writes `color: "#FFEB3B"` and changes only that line (test diffs line by line).
- [ ] `set("updated", ...)` on a note keeps every other line byte-identical; inserting a missing key changes only
      the inserted line.
- [ ] Unquoted `color: #FFEB3B` in an input file is reported as an invalid/empty color, not silently accepted.
- [ ] Action detection ignores lines in code fences and in result blocks; parses result marker attributes incl.
      quoted values.
- [ ] Atomic write test: writes to a temp dir, file content correct, no temp files left behind.
- [ ] `swift format lint --strict`, `swift build --build-tests`, `swift test` all pass; CI `swift` job green.

## Files in scope
`Sources/StickyKit/**`, `Tests/StickyKitTests/**` (incl. `Fixtures/`, declared as test resources),
`Package.swift` (only for test resources and, if justified, Yams), `docs/design/T03-parser-writer.md` (short design).
Do not touch `spec/` (T02 is changing it in parallel).

## Test command
```
swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test
```

## Process
Follow AGENTS.md. Open a PR against `main` titled `T03: StickyKit parser + line-patch writer`, with test
evidence. Do not merge.
