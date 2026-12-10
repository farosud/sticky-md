# sticky.md spec changelog

## 0.2 (2026-12-10)

Version 0.2 fixes the 17 findings from the validation of draft 0.1 and adds the agent features approved for v1.
It also makes the spec machine-checked: JSON Schemas, fixtures and a validator that runs in CI.

### Findings fixed

Finding ids: `Y` = YAML and format safety, `S` = security, `I` = interop and MCP.

> **About the ids.** The ticket (`tickets/T02-spec-v0.2.md`) names I-1 to I-7 next to the change that fixes
> them. The text of the other findings (Y-1 to Y-5, S-1, I-8 to I-11) is not in this repository, so the rows
> marked with `*` were matched to findings by the order and topic of the ticket's required changes. If the
> original numbering differs, only the id column of those rows needs to change; every required change is covered.

| Finding | What was wrong in 0.1 | Fix in 0.2 | Where |
|---|---|---|---|
| Y-1 `*` | `color: #FFEB3B` is read by YAML as a comment, so the color is null | Hex colors must be quoted | README 2.1, 2.2; front matter schema `color`; fixture `invalid/unquoted-hex-color.md` |
| Y-2 `*` | Unquoted `spec_version` is a number (`0.10` would become `0.1`) | `spec_version` is a quoted string | README 2.1, 2.2; both schemas; fixture `invalid/unquoted-spec-version.md` |
| Y-3 `*` | Unquoted timestamps become date objects; writers lose the original text, the `T` and the offset | Timestamps are quoted ISO 8601 strings with `T` and an offset; writers keep their text | README 2.2; schema `$defs/timestamp`; fixtures `invalid/unquoted-timestamp.md`, `invalid/timestamp-without-offset.md` |
| Y-4 `*` | String fields and tags could turn into numbers or booleans; samples did not all parse; placeholder model ids | String fields are always strings, quoting tags is recommended, every sample is validated, model ids are realistic and marked as examples | README 2.2, 2.3, 4; fixture `invalid/unquoted-tags.md`; validator checks every README block |
| Y-5 `*` | Saving re-serialized the front matter, losing comments, quoting, order and unknown fields; `position` was rewritten on every drag in a flow-style map | Writers patch lines only; conformance rule "load + save unchanged = identical bytes"; `position` is an optional creation hint in block style and live geometry is per device | README 2.4, 2.5; fixture `valid/unknown-fields-and-comments.md` |
| S-1 `*` | Keys were one config field away from being written to a synced file | Keys never in files: `api_key_ref: keychain:<name>`; `api_key_env` for headless tools only; the schema refuses secret-like field names | README 4.1; config schema `not_a_secret_field`; fixture `invalid/config-key-in-file.yml` |
| I-1 | Unclear which `spec_version` counts and what an old reader does with a new note | The note's version wins; the config version is only the default for new notes; unknown major version = read-only, keep every field | README 2.6; error `read_only_note` |
| I-2 | `restore_note` was described outside the permission list | `restore_note` is in `write` | README 7.2 |
| I-3 | Any write-level client could spend the user's money with `run_note_action` | `run_note_action` also needs `mcp.allow_ai_actions: true` (default `false`) | README 4.4, 7.2; config schema `mcp.allow_ai_actions`; error `ai_actions_disabled` |
| I-4 | Two conflict rules (`updated` or a hash; overwrite or sibling file) | One rule: compare a content hash; on mismatch always write `<name>.conflict-<time>.md` and return `conflict` with `conflict_path`; `update_note` takes `if_hash` (was `if_updated`) | README 5, 7.3; tools schema `update_note_input`, `error_result` |
| I-5 | `move_note` mixed folders and window positions; subfolders and id scope were undefined | Notes may live in subfolders; ids are unique per notes folder including `.trash`; `move_note` with only `position` changes nothing on disk | README 1, 7.3; tools schema `move_note_input` |
| I-6 | Two resource notations (`note://<id>`, `note://{id}`, `sticky://index`); no way to list the trash or an agent's notes | One notation `note://{id}`; `list_notes` gains `trashed?` and `agent?` | README 7.5, 7.3; tools schema `list_notes_input` |
| I-7 | Trash location and "original path recorded" were not defined | Default `.trash/`; the trashed file gets `trashed_from` and `trashed_at` | README 6; front matter schema; fixture `valid/trashed-note.md` |
| I-8 `*` | Provider types and config file precedence were open-ended | v1 provider type is `openai-compatible` only, `anthropic` and `apple-on-device` are reserved; `sticky.config.yml` wins over `.sticky.yml` | README 4, 4.2; config schema `provider.type`; fixtures `invalid/config-unknown-provider-type.yml`, `invalid/config-reserved-provider-type.yml` |
| I-9 `*` | Action lines and result markers had no grammar: no action id, no status, no escaping, no rule for code blocks | Action line rules (`@ai` = `/do`, `@<agent-name>`, inert in code and result blocks); result marker grammar with `id`, `status`, `agent`/`provider`, `model`, `at`, `error`; `-->` escaped as `--&gt;`; re-run replaces the block by `id` | README 3.1, 3.2; fixtures `valid/agent-note.md`, `valid/ai-actions.md`, `invalid/result-*.md` |
| I-10 `*` | The transport and who may connect were not specified | Spec is transport-neutral; the reference app serves HTTP on loopback with a bearer token per client, optionally on the user's tailnet; `mcp.bind` and `mcp.port` | README 7.1, 4.4; config schema `mcp` |
| I-11 `*` | The "Returns" column was pseudo-JSON that no tool could check | Arguments, results and errors of all 11 tools are JSON Schemas | README 7.3, 7.6; `schema/mcp-tools.schema.json`; fixtures `valid/mcp-examples.json`, `invalid/mcp-examples.json` |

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

### Changed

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

## 0.1 (2026-12-09)

First draft: file format, folder config, MCP tool list, interop notes and open questions.
