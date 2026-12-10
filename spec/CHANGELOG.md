# sticky.md spec changelog

## 0.2 (2026-12-10)

Version 0.2 fixes the 17 findings from the validation of draft 0.1 and adds the agent features approved for v1.
It also makes the spec machine-checked: JSON Schemas, fixtures and a validator that runs in CI.

### Findings fixed

Finding ids come from the validation report for draft 0.1: `Y` = YAML traps (the samples parse, but values can
change type or be lost), `S` = a syntax issue in the MCP table, `I` = spec inconsistencies.

| Finding | What was wrong in 0.1 | Fix in 0.2 | Where |
|---|---|---|---|
| Y-1 | An unquoted `#RRGGBB` color is read by YAML as a comment, so the color is null; no sample showed a hex color | Hex colors must be quoted; the sample note uses a quoted hex color; the validator rejects a null color | README 2.1, 2.2, 2.3; front matter schema `color`; fixture `invalid/unquoted-hex-color.md` |
| Y-2 | Unquoted timestamps change type and format depending on the parser (a date object in some, a string in others; the `T` can become a space on write), which breaks byte diffs and hash checks | Timestamps are quoted strings in ISO 8601 with `T` and an offset; writers keep the original text and patch lines instead of re-serializing; conformance rule "load + save unchanged = identical bytes" | README 2.2, 2.5; schema `$defs/timestamp`; fixtures `invalid/unquoted-timestamp.md`, `invalid/timestamp-without-offset.md` |
| Y-3 | Unquoted `spec_version` becomes a number, and `0.10` becomes `0.1`; the rule was only implied by the samples | "Always quoted" is in the field table and the safety rules | README 2.1, 2.2; both schemas `spec_version`; fixture `invalid/unquoted-spec-version.md` |
| Y-4 | YAML 1.1 reads `yes`, `no`, `on`, `off` as booleans in free-text fields; the flow-style `position` map gets its `y` key re-quoted by some writers | String fields (`id`, `title`, `color`, `status`, `type`, `agent`, tags) are always strings; quoting tags is recommended; `position` uses block style | README 2.2, 2.4; fixtures `invalid/unquoted-tags.md`, `valid/unknown-fields-and-comments.md` |
| Y-5 | Placeholder `<model-id>` values are not valid model ids | Realistic model ids (`openai/gpt-4o-mini`, `llama3.2`, `gemini-2.0-flash`), each marked as an example | README 2.3, 4; fixtures `valid/config-*.yml` |
| S-1 | The "Returns" column was pseudo-JSON; the `list_notes` cell is neither valid JSON nor valid YAML | The column is replaced by references to real JSON Schemas for the arguments, results and errors of every tool | README 7.3, 7.6; `schema/mcp-tools.schema.json`; fixtures `valid/mcp-examples.json`, `invalid/mcp-examples.json` |
| I-1 | `spec_version` is in every note and in the config, with no rule for which wins or for a note with a higher major version | The note's version wins; the config version is only the default for new notes; unknown major version = read-only, keep every field | README 2.6; error `read_only_note` |
| I-2 | `restore_note` was in no permission list | `restore_note` is in the `write` list; the table gives the totals (read-only 3, write 10, destructive 11, counting the new `complete_action`) | README 7.2 |
| I-3 | `run_note_action` was plain `write`, so any write-level client could trigger paid AI calls | `run_note_action` also needs `mcp.allow_ai_actions: true` (default `false`) | README 4.4, 7.2; config schema `mcp.allow_ai_actions`; error `ai_actions_disabled` |
| I-4 | Conflict handling differed between the `update_note` row (error only) and the conflicts paragraph (sibling file) | One rule: compare a content hash; on mismatch always write `<name>.conflict-<time>.md` and return `conflict` with `conflict_path`; `update_note` takes `if_hash` (was `if_updated`) | README 5, 7.3; tools schema `update_note_input`, `error_result` |
| I-5 | `move_note` took `folder?` but subfolders and id scope were undefined, and it mixed a file move with a screen move | Notes may live in subfolders; ids are unique per notes folder including `.trash`; `move_note` with only `position` changes nothing on disk | README 1, 7.3; tools schema `move_note_input` |
| I-6 | Resources were written two ways (`note://<id>` and `note://{id}`); no way to list the trash, so `restore_note` needed an id the agent could not find | One notation `note://{id}`; `list_notes` gains `trashed?` (and `agent?`), available at `read-only` | README 7.5, 7.3; tools schema `list_notes_input` |
| I-7 | Trash was `.trash/` in one place and configurable in another; where the original path is stored was not said | Default `.trash/` (`trash.path` changes it); the trashed file gets `trashed_from` and `trashed_at` in its front matter | README 6, 4.4; front matter schema; fixture `valid/trashed-note.md` |
| I-8 | The goals and config listed native Anthropic and Gemini providers, which do not share one request format | v1 provider type is `openai-compatible` only (Ollama, LM Studio, OpenRouter, Gemini's compatible endpoint); `anthropic` and `apple-on-device` are reserved; the goals list was corrected | README goals, 4.2; config schema `provider.type`; fixtures `invalid/config-unknown-provider-type.yml`, `invalid/config-reserved-provider-type.yml` |
| I-9 | The result marker had no grammar, nothing said what happens when a result contains `-->`, or whether `@ai` in a code fence counts | Marker grammar (space-separated `key=value`, double quotes for values with spaces, defined keys); `-->` in a result is written as `--&gt;`; action lines in fenced code blocks and in result blocks are inert | README 3.1, 3.2; fixtures `valid/agent-note.md`, `valid/ai-actions.md`, `invalid/result-*.md` |
| I-10 | Two config file names with no precedence; `mcp.bind` had no port and no transport | `sticky.config.yml` wins over `.sticky.yml`; the spec is transport-neutral (stdio needs no address); `mcp.bind` and `mcp.port` apply to the HTTP transport, which the reference app serves on loopback with a bearer token per client | README 4, 4.4, 7.1; config schema `mcp` |
| I-11 | One `position` per note makes two computers on a synced folder fight over it | `position` is an optional creation hint; live window geometry is per device and stored outside the notes folder | README 2.4; open question removed |

The report suggested stdio as the default transport for I-10. The decision for v1 (ticket T02, change 18) is a
transport-neutral spec with the reference app on loopback HTTP, so that is what 0.2 says.

### Changed (decided for v1, not from a finding)

- Keys never live in files: providers use `api_key_ref: keychain:<name>`; `api_key_env` stays for headless tools
  only; the config schema refuses secret-like field names. README 4.1; fixture `invalid/config-key-in-file.yml`.
- Writers never re-serialize the front matter; they patch only the lines they change. README 2.5.

### Added (agent features approved for v1)

- Front matter: `agent` (a registered agent name; the note is an agent note) and `type`
  (`plain`, `checklist`, `agent`; unknown types render as plain). README 2.1, 3.3, 3.4.
- Folder config: `agents:` registry with `name`, `transport` (`webhook`, `mcp`, `openai-compatible`), `url`,
  `secret_ref`, `timeout`. README 4.3.
- Webhook POST payload `{spec_version, note_id, action_id, instruction, note_markdown, callback: {url, token}}`
  with a one-time token per action. README 4.3; tools schema `$defs/webhook_payload`.
- MCP tool `complete_action(note_id, action_id, status, result?, error?)`: idempotent, valid only while the action
  is `pending`, allowed at `write` level or with that action's one-time token. README 7.4.
- Folder config: `mcp.allow_ai_actions`, `mcp.port`.

### Other changes

- Open questions: removed the answered ones (position, inline results for v1, `@ai` vs `/do`, sync). Two new
  ones were added (webhook signatures; ids for notes that have none). README 10.
- The Interop section is kept (README 8). Conflict and versioning rules moved out of it into their own sections.

### Details the ticket left open, decided here

These are small choices needed to make the rules checkable. Each is easy to change before 1.0.

- Content hash format: `sha256:<64 hex>` over the file's bytes. Conflict file time: UTC `YYYYMMDDTHHMMSSZ`.
- `-->` in a result is written as `--&gt;`.
- `mcp.permission` defaults to `read-only`. Agent `timeout` defaults to `15m`.
- Agents may have a `model` (needed by the `openai-compatible` transport).
- `run_note_action` gains `action_id?` to re-run one action; with no arguments it runs only the action lines that
  have no result yet (so a retry cannot spend money twice).
- `read_note`, `create_note`, `update_note`, `set_reminder` and `run_note_action` return the new `hash`.
- Error codes are a fixed list (README 7.6).
- `<name>.conflict-<time>.md` files are not notes, so their id is not a duplicate.
- Without adapters, a webhook `secret_ref` is sent as `Authorization: Bearer <secret>`.

### Clarified after the merge (2026-12-10, no format change)

- Restore removes an emptied front matter: after `trashed_from` and `trashed_at` are removed, if nothing is left
  between the `---` lines, the `---`/`---` pair is removed too. A note with no front matter round-trips byte for
  byte; a note that was literally `---`, `---`, body is restored as body alone. README 6; fixture
  `valid/empty-front-matter.md`.

## 0.1 (2026-12-09)

First draft: file format, folder config, MCP tool list, interop notes and open questions.
