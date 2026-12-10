# T02: Spec v0.2 + JSON Schemas + YAML fixtures + validator in CI

Repo: `farosud/sticky-md` (public). Branch: `t02-spec-v0-2`.

## Goal
Turn `spec/README.md` (draft 0.1) into spec **v0.2** that fixes the 17 validation findings and adds the agent
features approved for v1, and make the spec machine-checked: JSON Schemas plus valid/invalid YAML fixtures that a
real YAML parser validates in CI. This is documentation + schemas + a small Python validator. No Swift changes.

## Required spec changes (all of them)
Format and YAML safety
1. Every YAML sample must parse and match its schema. Hex colors **must be quoted** (`color: "#FFEB3B"`; unquoted
   is read as a comment and becomes null). `spec_version` must be quoted (`"0.2"`). Timestamps (`created`,
   `updated`, `remind_at`, `trashed_at`) are **quoted strings** in ISO 8601 with `T` and an offset, and writers must
   keep their original text. String fields (`id`, `title`, `color`, `status`, `tags`, `agent`) are always strings;
   recommend quoting tags. Use realistic example model ids (e.g. `openai/gpt-4o-mini`), marked as examples.
2. `position` is optional and only a creation hint; live window geometry is per device and stored by apps outside the
   notes folder (never rewritten on every drag). Use block style if shown.
3. Writers never re-serialize the whole front matter: they patch only the lines they change and keep every other
   byte (unknown fields, comments, quoting, order). Add a conformance rule: load + save unchanged = identical bytes.
4. Versioning (I-1): per-note `spec_version` wins; folder config version is only the default for new notes. A reader
   that does not know a note's major version opens it read-only and keeps every field.
Keys and providers
5. Keys never in files. Providers use `api_key_ref: keychain:<name>` (the app's Keychain item). `api_key_env` stays
   allowed for headless tools only.
6. v1 provider type is `openai-compatible` only (Ollama, LM Studio, OpenRouter, Gemini's compatible endpoint).
   `anthropic` and `apple-on-device` are reserved names.
7. Config file precedence: `sticky.config.yml` wins over `.sticky.yml`.
Actions and agents
8. Action lines: a line starting with `@ai` or `/do` (synonyms) runs the note's/default provider; `@<agent-name>`
   addresses an agent registered in the folder config; unknown names are plain text. Action lines inside fenced
   code blocks or inside result blocks are inert.
9. Result marker grammar: `<!-- ai:result key=value ... -->` ... `<!-- /ai:result -->`, space-separated `key=value`,
   values containing spaces in double quotes. Keys: `id` (stable action id, assigned at dispatch), `status`
   (`pending|done|failed`), `agent` or `provider`, `model?`, `at` (ISO 8601 with offset), `error?`. `-->` inside a
   result must be escaped (define how). Re-running an action replaces its block (matched by `id`).
10. Front matter gains `agent` (string, a registered agent name; the note is an agent note) and optional `type`
    (`plain|checklist|agent`; unknown types render as plain).
11. Folder config gains an `agents:` registry: `name`, `transport` (`webhook|mcp|openai-compatible`), `url?`,
    `secret_ref?` (`keychain:<name>`), `timeout?` (e.g. `15m`). Document the webhook POST payload:
    `{spec_version, note_id, action_id, instruction, note_markdown, callback: {url, token}}` where `token` is a
    one-time per-action token, and the expected callback is the `complete_action` MCP tool.
MCP
12. Add `complete_action(note_id, action_id, status, result?, error?)`: idempotent, valid only while the action is
    `pending`, allowed at `write` level or with that action's one-time token (scoped to that single action).
13. Permissions (I-2, I-3): `restore_note` is in `write`. `run_note_action` additionally needs
    `mcp.allow_ai_actions: true` (default `false`) so no write-level client can spend the user's money by default.
14. Conflicts (I-4): one rule. Compare a content hash; on mismatch always write a sibling
    `<name>.conflict-<time>.md` and return error `conflict` with `conflict_path`. `update_note` takes `if_hash?`.
15. `move_note` (I-5): notes may live in subfolders; ids are unique per notes folder including `.trash`; `move_note`
    with only `position` changes nothing on disk.
16. One resource notation `note://{id}`; `list_notes` gains `trashed?` and `agent?` filters (I-6).
17. Trash (I-7): default `.trash/`; the trashed file gets `trashed_from` (original relative path) and `trashed_at`.
18. Transport: spec is transport-neutral; reference app serves MCP over HTTP on loopback (127.0.0.1) with bearer
    tokens per client, optionally exposed by the user on their own tailnet. `mcp.bind` and `mcp.port` in config.
19. Replace the pseudo-JSON "Returns" column with references to `spec/schema/mcp-tools.schema.json`.
20. Update open questions: remove the answered ones (position, results inline for v1, `@ai` vs `/do`, sync left to
    the user's folder sync). Keep the Interop section. Add a short "Changes since 0.1" list at the end.

## Deliverables
- `spec/README.md` rewritten as v0.2 (same tone, plain English, tables are fine).
- `spec/CHANGELOG.md`: 0.1 → 0.2 changes mapped to finding ids (Y-1..Y-5, S-1, I-1..I-11).
- `spec/schema/note-front-matter.schema.json` (JSON Schema 2020-12; unknown fields allowed).
- `spec/schema/folder-config.schema.json`.
- `spec/schema/mcp-tools.schema.json` (input + output schema for each of the 11 tools, including errors).
- `spec/fixtures/valid/` at least 6 notes (plain, checklist with reminder, agent note with a pending and a done
  result block, note with unknown fields and comments, note with no front matter, trashed note) and 2 configs.
- `spec/fixtures/invalid/` at least 6 cases, each with a one-line comment saying why it is invalid: unquoted hex
  color, unquoted `spec_version`, unquoted timestamp, wrong `status`, key in config (`api_key: sk-test-000`),
  unknown provider `type`.
- `spec/tools/validate.py` + `spec/tools/requirements.txt` (pinned PyYAML + jsonschema). It loads YAML with PyYAML
  `SafeLoader` (so unquoted timestamps become datetimes and unquoted `#hex` becomes null and fail the schema),
  validates front matter/config against the schemas, extracts and validates every YAML block in
  `spec/README.md`, and exits 0 only if every valid fixture passes and every invalid fixture fails.
- `.github/workflows/ci.yml`: add a job named `spec` on `ubuntu-latest` (timeout 5 min) that runs the validator.
  Do not change the existing `swift` job.

## Acceptance criteria
- [ ] All 20 required changes are in `spec/README.md` (CHANGELOG maps each finding id to where it was fixed).
- [ ] Every YAML block in `spec/README.md` validates; the validator proves it.
- [ ] Each invalid fixture fails for the stated reason (validator prints the reason).
- [ ] CI jobs `swift` and `spec` are green on the PR.
- [ ] No Swift files changed.

## Files in scope
`spec/**`, `.github/workflows/ci.yml` (add the `spec` job only), `.gitignore` (only to ignore `.venv`, already there).

## Test command
```
python3 -m venv .venv && .venv/bin/pip install -q -r spec/tools/requirements.txt && .venv/bin/python spec/tools/validate.py
swift build --build-tests && swift test
```

## Process
Follow AGENTS.md. Open a PR against `main` titled `T02: Spec v0.2 + schemas + fixtures`, with test evidence. Do not merge.
