# sticky.md: an open format and MCP spec for smart sticky notes (v0.2)

**Pitch:** Smart sticky notes that live in plain Markdown files. Any app can show them, any AI provider can power
them, and any agent can read and write them.

**Goals**
- Cross-platform: Windows, macOS, Linux, and later mobile widgets and browser extensions.
- Open: the format and the MCP spec are public. No vendor lock-in.
- Provider-neutral: Ollama, LM Studio, OpenRouter, Gemini or any other OpenAI-compatible endpoint, chosen per
  folder or per note.
- Agent-friendly: an agent reads and writes notes through the filesystem or through MCP, with the same result.
- Durable: the notes are plain files. If every app disappears, the notes stay readable in any text editor.

**Status:** version 0.2. It replaces draft 0.1; the list of changes is at the end and in
[CHANGELOG.md](CHANGELOG.md). The spec is machine-checked: JSON Schemas in [`schema/`](schema), fixtures in
[`fixtures/`](fixtures), and a validator in [`tools/validate.py`](tools/validate.py) that runs in CI
(see [section 9](#9-schemas-fixtures-and-the-validator)).

**Words:** "must" is a rule every conforming app, tool or server follows. "should" is a strong recommendation.
A *reader* is anything that loads notes, a *writer* is anything that saves them, an *app* shows notes to a person,
and a *server* exposes them over MCP.

## 1. The notes folder

A notes folder is any folder the user picks, for example `~/Stickies/` or a hidden `.sticky/` inside a project.

```text
Stickies/
  sticky.config.yml              folder config (section 4), optional
  groceries.md                   one note = one .md file
  projects/site/launch.md        notes may live in subfolders
  launch.conflict-20261209T212000Z.md    a conflict copy (section 5), not a note
  .trash/old-idea.md             the trash (section 6)
```

- One note is one `.md` file. The file name is free; the `id` in the front matter is the stable identifier.
- Notes may live in subfolders. Paths in this spec are relative to the notes folder and use forward slashes.
- Folders whose name starts with a dot are not scanned for notes, except the trash folder.
- An `id` must be unique in the whole notes folder, **including the trash**. If two files share an id, apps and
  servers must report it and must not pick one silently (MCP tools answer `duplicate_id`).
- Files named `<name>.conflict-<time>.md` are conflict copies. They are not notes: they are not indexed or listed,
  and the id inside them does not count as a duplicate.
- Sync is out of scope. The folder is plain files, so the user's own folder sync (iCloud, Dropbox, Syncthing, Git)
  does the job; the conflict rule in section 5 keeps two writers from losing each other's work.

## 2. The note file

A note is UTF-8 text. It has optional YAML front matter and a Markdown body.

- Front matter is present only if the **first line** of the file is exactly `---` and a later line is exactly
  `---`. Everything after that closing line is the body.
- A file with no front matter is a valid plain note. Every front matter field is optional.
- A note without an `id` can be shown and edited by apps, but cannot be addressed through MCP. The first writer
  that needs to store a field adds `id` and `spec_version` (creating the front matter if needed).
- Front matter must be a YAML mapping with no duplicate keys.

### 2.1 Fields

| Field | Type | Notes |
|---|---|---|
| `spec_version` | string | Spec version this note follows. Always quoted: `"0.2"` |
| `id` | string | Stable unique id (ULID recommended). Letters, digits, `.`, `_`, `-`. Never changes, also not on rename or move |
| `title` | string | Optional; if missing, apps may use the first heading |
| `type` | string | Optional: `plain` (default), `checklist` or `agent`. An unknown type renders as `plain` |
| `color` | string | A named color (`yellow`, `pink`, `blue`, `green`, `purple`, `gray`) or a **quoted** `"#RRGGBB"` |
| `pinned` | bool | Keep on top / keep visible |
| `position` | map | Optional creation hint only, see 2.4 |
| `created`, `updated` | string | Quoted timestamp, see 2.2 |
| `remind_at` | string | Optional reminder time, quoted timestamp |
| `tags` | list of strings | Optional. Quote each tag |
| `status` | string | `open`, `done` or `archived` |
| `agent` | string | Name of an agent registered in the folder config. Makes the note an agent note (3.4) |
| `ai` | map | Optional per-note override for `@ai` lines: `provider` (a name from the folder config), `model` |
| `trashed_from`, `trashed_at` | string | Only on notes in the trash (section 6) |

Unknown fields are allowed and must be kept by every app, so round-trips do not lose data.
The schema is [`schema/note-front-matter.schema.json`](schema/note-front-matter.schema.json).

### 2.2 YAML safety rules

YAML guesses types, and its guesses break notes. These rules remove the guessing.

| Rule | Right | Wrong, and what YAML does with it |
|---|---|---|
| Hex colors must be quoted | `color: "#FFEB3B"` | `color: #FFEB3B` is read as a comment; the color becomes null |
| `spec_version` must be quoted | `spec_version: "0.2"` | `spec_version: 0.2` becomes a number (and `0.10` would become `0.1`) |
| Timestamps must be quoted | `created: "2026-12-09T10:15:00-03:00"` | Unquoted, it becomes a date object and the original text is lost |
| String fields are strings | `tags: ["2026", "yes"]` | `tags: [2026, yes]` becomes a number and `true` |

- **Timestamps** (`created`, `updated`, `remind_at`, `trashed_at`) are quoted strings in ISO 8601 with a `T` and an
  offset: `YYYY-MM-DDThh:mm:ss`, optional fraction, then `Z` or `+hh:mm` / `-hh:mm`. Writers must keep the original
  text of a timestamp they did not change: no converting to UTC, no dropping the `T`, no reformatting the offset.
- **String fields** (`id`, `title`, `color`, `status`, `type`, `agent`, each tag) are always strings. Quoting them
  is always safe and is recommended for tags, where values like `2026`, `yes`, `no`, `on`, `off` and `null` are
  otherwise read as numbers, booleans or null.
- When a writer writes a value, it should use the safe form: double quotes for every timestamp, hex color,
  `spec_version` and any string that YAML could misread; lists in flow style with quoted items
  (`["launch", "website"]`).
- A reader that finds a field with the wrong type (for example a null color) must treat that field as missing,
  should tell the user, and must still keep the line as it is when saving.

### 2.3 Sample note

<!-- validate: note -->
```markdown
---
spec_version: "0.2"
id: "01JEX7Q2K3M4N5P6R7S8T9V0WX"
title: "Launch checklist"
type: "checklist"
color: "#FFEB3B"
pinned: true
created: "2026-12-09T10:15:00-03:00"
updated: "2026-12-09T17:42:00-03:00"
remind_at: "2026-12-10T09:00:00-03:00"
tags: ["launch", "website"]
status: "open"
ai:
  provider: "openrouter"
  model: "openai/gpt-4o-mini"   # example model id
---

## Launch checklist

- [x] Buy domain
- [ ] Write landing copy
- [ ] Set up analytics

@ai turn the open tasks into a schedule for tomorrow
```

Model ids in this spec (`openai/gpt-4o-mini`, `llama3.2`) are examples. Use whatever your provider offers.

### 2.4 Position

`position` is optional and is only a **creation hint**: where a new note may first appear. If shown, use block
style:

<!-- validate: note-front-matter -->
```yaml
position:
  x: 120
  y: 80
  w: 280
  h: 320
```

`x`, `y`, `w`, `h` are logical pixels; an optional `display` names a screen. Live window geometry is per device:
apps store it outside the notes folder (app preferences, keyed by note id) and must not rewrite the note when a
window is dragged or resized. A synced folder opened on two computers therefore never fights over positions.

### 2.5 Writing rules

Files are the source of truth, and people edit them by hand. So:

1. **Patch, never re-serialize.** A writer must not parse the front matter and write the whole thing back. It
   patches only the lines it changes (replace that key's line or block, insert a new key before the closing
   `---`, or remove a key's lines) and keeps every other byte: unknown fields, comments, quoting style, key order,
   blank lines, line endings (LF or CRLF) and the presence or absence of a final newline.
2. **Conformance rule: load + save unchanged = identical bytes.** Loading any note, including one with invalid
   YAML, and saving it without changes must produce a byte-identical file. Implementations should test this
   against every file in [`fixtures/`](fixtures).
3. **Atomic writes.** Write a temp file in the same folder, then rename it over the note.
4. **`updated`.** A write that changes a note's content sets `updated`. A save that changes nothing does not
   touch it. Moving a note, trashing it or restoring it does not change `updated`.
5. **Conflicts.** Every write follows the rule in section 5.

### 2.6 Versioning

- Each note carries its own `spec_version`, and **the note's version wins**. The `spec_version` in the folder
  config is only the default that writers put in new notes.
- A note with no `spec_version` is read as the reader's own version.
- Versions are `major.minor`. A minor bump only adds things; a major bump may break things.
- A reader that does not know a note's **major** version must open it **read-only** and must keep every field
  (MCP write tools answer `read_only_note`). It must never "fix" or downgrade the note.
- A reader that knows the major version but meets a newer minor version reads what it understands, ignores the
  rest, and keeps everything when writing.

## 3. The body

The body is Markdown. Task lines use `- [ ]` and `- [x]`.

### 3.1 Action lines

An action line is an instruction written in the note. A line is an action line when it starts at the first
column with one of these, followed by a space or tab and a non-empty instruction:

| Line starts with | Who runs it |
|---|---|
| `@ai` or `/do` | Synonyms. The note's provider (`ai.provider`), or else the folder's `default_provider` |
| `@<agent-name>` | The agent with that `name` in the folder config's `agents:` registry (section 4.3) |

- Agent names match `[a-z0-9][a-z0-9-]*`. `ai` is reserved and cannot be an agent name.
- `@<name>` with a name that is not registered is plain text, not an error.
- Action lines are **inert** (plain text, never run) inside fenced code blocks (` ``` ` or `~~~`) and inside
  result blocks.
- An action runs only when the user asks for it in an app, or when a client calls `run_note_action`. Apps must not
  run an action line just because it appeared in a file (it may have come from sync or from another program).

### 3.2 Result blocks

The result of an action is written right below its line, between two HTML comments, so the instruction stays
visible and the note stays readable in any Markdown viewer:

<!-- validate: note-body -->
```markdown
@ai summarize the open tasks
<!-- ai:result id=01JEXA7M2Q status=done provider=openrouter model=openai/gpt-4o-mini at=2026-12-09T18:00:00-03:00 -->
Two tasks are still open: the dentist and the domain renewal.
<!-- /ai:result -->

@grok-pm draft the copy for the hero section
<!-- ai:result id=01JEXA9T4R status=pending agent=grok-pm at=2026-12-09T18:05:12-03:00 -->
<!-- /ai:result -->

/do translate the title to Spanish
<!-- ai:result id=01JEXAB6ZK status=failed provider=local model=llama3.2 at=2026-12-09T18:06:00-03:00 error="connection refused" -->
<!-- /ai:result -->
```

Marker grammar:

- The opening marker is one whole line: `<!-- ai:result key=value ... -->`. The closing marker is the whole line
  `<!-- /ai:result -->`. The opening marker is the line directly below its action line.
- Attributes are `key=value` pairs separated by spaces. Keys match `[a-z][a-z0-9_]*`. A value with no spaces is
  written bare; a value that contains spaces is written in double quotes, with `\"` for a quote and `\\` for a
  backslash. No key appears twice. A value must not contain `-->` or a line break.
- Unknown keys must be kept.
- An opening marker with no closing marker is not a result block; it is plain text.
- Result blocks do not nest.

| Key | Required | Meaning |
|---|---|---|
| `id` | yes | Stable action id, assigned when the action is dispatched. `[A-Za-z0-9_-]`, 1 to 64 characters, unique in the note |
| `status` | yes | `pending`, `done` or `failed` |
| `agent` or `provider` | yes, exactly one | The agent name, or the provider name, that ran it |
| `model` | no | Model id, when known |
| `at` | yes | Time of the last status change, ISO 8601 with offset |
| `error` | no | Short reason. Only with `status=failed` |

Lifecycle:

1. **Dispatch.** The writer assigns an `id`, writes the block with `status=pending` (empty content), then calls the
   provider or agent.
2. **Finish.** The block becomes `status=done` with the result as its content, or `status=failed` with `error`.
   Only the block's lines change. `pending` is the only state that can change; an action that passes its timeout
   becomes `failed` with `error=timeout`.
3. **Re-run.** Running an action again **replaces its block**, found by `id`, and keeps the `id`. Results never
   stack up.

Escaping: result content must not contain the characters `-->`. A writer replaces every `-->` in a result with
`--&gt;` before writing it, so nothing inside a result can look like a marker. An app that shows a result should
display `--&gt;` as `-->`.

### 3.3 Checklists

A note with `type: checklist` is shown as a list of its task lines. Nothing else changes: it is still Markdown.

### 3.4 Agent notes

A note with an `agent` field is an agent note: it belongs to a conversation with that agent.

- `agent` is the `name` of an agent in the folder config. Such a note should also have `type: agent`.
- `list_notes` can filter by `agent`, and a server may limit an agent's own token to its notes.
- Action lines work as everywhere else: `@<agent-name>` lines go to that agent, `@ai` lines to the provider.
- If the name is not registered, the note is still valid and is shown as a plain note.

## 4. Folder config

The config is a YAML file at the root of the notes folder, named `sticky.config.yml` or `.sticky.yml`.
**`sticky.config.yml` wins:** if both exist, `.sticky.yml` is ignored (the two are never merged).
The config is optional; an app with no AI support still reads and writes the notes.
The schema is [`schema/folder-config.schema.json`](schema/folder-config.schema.json). The YAML safety rules of
2.2 and the writing rules of 2.5 apply to the config too.

<!-- validate: folder-config -->
```yaml
spec_version: "0.2"                 # default for new notes; a note's own spec_version wins
default_provider: "local"
providers:
  - name: "local"
    type: "openai-compatible"
    base_url: "http://localhost:11434/v1"      # Ollama; LM Studio uses its own port
    model: "llama3.2"                          # example model id
  - name: "openrouter"
    type: "openai-compatible"
    base_url: "https://openrouter.ai/api/v1"
    api_key_ref: "keychain:openrouter"         # the name of a Keychain item, not a key
    model: "openai/gpt-4o-mini"                # example model id
  - name: "gemini"
    type: "openai-compatible"
    base_url: "https://generativelanguage.googleapis.com/v1beta/openai/"
    api_key_env: "GEMINI_API_KEY"              # headless tools only
    model: "gemini-2.0-flash"                  # example model id
agents:
  - name: "grok-pm"
    transport: "webhook"
    url: "https://agents.example.com/hooks/sticky"
    secret_ref: "keychain:grok-pm-webhook"
    timeout: "15m"
  - name: "hermes"
    transport: "mcp"
mcp:
  permission: "write"               # read-only | write | destructive
  allow_ai_actions: false           # true lets write-level clients call run_note_action
  bind: "127.0.0.1"                 # loopback only
  port: 8765
trash:
  path: ".trash"
  keep_days: 30
```

### 4.1 Keys never live in files

No API key, token, password or webhook secret is ever written in a note or in the config. The config holds only
a **reference**:

- `api_key_ref: "keychain:<name>"` names an item in the app's Keychain (or the platform's secret store). This is
  the normal way.
- `api_key_env: "<ENV_VAR>"` names an environment variable. It stays allowed for **headless tools only** (CLIs,
  servers started from a shell); apps should use `api_key_ref`.
- The schema refuses field names that would hold a secret (`api_key`, `key`, `secret`, `token`, `password` and
  similar). Validators should report the field name and never print its value.

### 4.2 Providers

A provider is an endpoint that answers `@ai` and `/do` lines.

| Field | Required | Notes |
|---|---|---|
| `name` | yes | `[a-z0-9][a-z0-9-]*`, unique in the config; not `ai` |
| `type` | yes | `openai-compatible` |
| `base_url` | yes | The endpoint's base URL (`http://` or `https://`) |
| `model` | no | Default model id for this provider |
| `api_key_ref` | no | `keychain:<name>` |
| `api_key_env` | no | Environment variable name; headless tools only |

In v1 the only provider `type` is **`openai-compatible`**. It covers Ollama, LM Studio, OpenRouter, Gemini's
OpenAI-compatible endpoint and any other server that speaks the OpenAI chat completions API. The names
`anthropic` and `apple-on-device` are **reserved** for later versions and are not valid yet. An app that meets a
provider with a type it does not know must skip that provider (not fail the whole config) and keep its lines.

The provider for an action is: the `provider` argument of `run_note_action` if given, else the note's
`ai.provider`, else `default_provider`. The model is resolved the same way, ending at the provider's `model`.

### 4.3 Agents

The `agents:` list registers the agents that `@<agent-name>` lines can address.

| Field | Required | Notes |
|---|---|---|
| `name` | yes | `[a-z0-9][a-z0-9-]*`, unique in the config; not `ai` |
| `transport` | yes | `webhook`, `mcp` or `openai-compatible` |
| `url` | for `webhook` and `openai-compatible` | Where to send the action |
| `secret_ref` | no | `keychain:<name>`: the secret used to authenticate to the agent |
| `timeout` | no | How long an action may stay `pending`: a whole number and `s`, `m` or `h`. Default `15m` |
| `model` | no | Model id, used only by `openai-compatible` |

Transports:

- **`webhook`**: the app POSTs the action to `url` (payload below) and the agent answers later by calling
  `complete_action`.
- **`mcp`**: nothing is sent. The agent is an MCP client of the note server with its own token. It finds its
  work by reading its notes (`list_notes` with `agent`, then `read_note`) and looking for result blocks with
  `status=pending` and its name, and it answers with `complete_action`.
- **`openai-compatible`**: the app calls `url` as an OpenAI-compatible chat endpoint and writes the answer
  itself, like a provider that is addressed by name.

#### Webhook payload

The app sends `POST <url>` with `Content-Type: application/json` and this body
(schema: `#/$defs/webhook_payload` in [`schema/mcp-tools.schema.json`](schema/mcp-tools.schema.json)):

<!-- validate: webhook-payload -->
```json
{
  "spec_version": "0.2",
  "note_id": "01JEX7Q2K3M4N5P6R7S8T9V0WX",
  "action_id": "01JEXA9T4R",
  "instruction": "draft the copy for the hero section",
  "note_markdown": "---\nspec_version: \"0.2\"\nid: \"01JEX7Q2K3M4N5P6R7S8T9V0WX\"\n---\n\n@grok-pm draft the copy for the hero section\n",
  "callback": {
    "url": "http://100.64.0.10:8765/mcp",
    "token": "one-time-token-example-0000"
  }
}
```

- `instruction` is the text of the action line after `@<agent-name>`. `note_markdown` is the whole note file at
  dispatch time.
- `callback.url` is the note server's MCP endpoint. `callback.token` is a **one-time token made for this one
  action**. The agent sends it as a bearer token and may use it for exactly one thing: calling `complete_action`
  for this `note_id` and `action_id` while the action is `pending`. It opens no other tool and no other note, and
  it stops working when the action is done, failed or timed out.
- The expected callback is the `complete_action` MCP tool (section 7.4).
- Any `2xx` answer means "accepted" and the action stays `pending`. Any other answer or a network error makes the
  action `failed`.
- If `secret_ref` is set, the app authenticates the POST with that secret, by default as
  `Authorization: Bearer <secret>`. Agents that want signed requests are handled by adapters (see open questions).
- `url` should be `https://` unless it points at the same machine or the user's own private network.

### 4.4 MCP and trash settings

| Field | Default | Notes |
|---|---|---|
| `mcp.permission` | `read-only` | The highest level any MCP client can get in this folder (section 7.2) |
| `mcp.allow_ai_actions` | `false` | Must be `true` before any MCP client can call `run_note_action` |
| `mcp.bind` | `127.0.0.1` | Address the HTTP transport listens on (not used over stdio) |
| `mcp.port` | chosen by the app | Port the HTTP transport listens on (not used over stdio) |
| `trash.path` | `.trash` | Trash folder, relative to the notes folder |
| `trash.keep_days` | `30` | Days before the app may purge a trashed note |

## 5. Conflicts

There is one rule, and it is the same for apps, tools and MCP servers:

1. A writer remembers the **content hash** of the file it last read: SHA-256 of the file's bytes, written
   `sha256:<64 hex digits>`.
2. Just before replacing the file, it hashes the file on disk again.
3. If the hashes match, it writes (atomically).
4. If they differ, someone else changed the note. The writer must **not** overwrite it. It **always** saves its
   own version as a sibling file `<name>.conflict-<time>.md` and reports a conflict. `<time>` is UTC in the form
   `YYYYMMDDTHHMMSSZ`, for example `launch.conflict-20261209T212000Z.md`.

Over MCP the error is `conflict` and it carries `conflict_path`, the path of that sibling file. `update_note` takes
an optional `if_hash`: the hash the client got from `read_note`. With `if_hash`, that is the remembered hash;
without it, the server uses the hash it read when it started handling the call.

Timestamps are never used to detect conflicts. A file watcher lets apps and servers notice outside edits early.

## 6. Trash

Deleting a note never erases it. The note file is moved into the trash folder, `.trash/` at the root of the notes
folder by default (`trash.path` changes it). The file keeps its name; if that name is taken in the trash, the
writer adds a suffix.

The trashed file gets two front matter fields, added by line patch like any other change:

<!-- validate: note-front-matter -->
```yaml
trashed_from: "projects/site/old-idea.md"     # original path, relative to the notes folder
trashed_at: "2026-12-09T19:00:00-03:00"
```

- Restoring moves the file back to `trashed_from` (with a suffix if that path is taken, creating folders if
  needed) and removes both fields.
- Exception: if nothing is left between the `---` lines after that, the empty `---`/`---` pair is removed too.
  This is what lets a note with no front matter come back byte for byte. The price: a note that was literally
  `---`, `---`, body is restored as body alone (fixture `valid/empty-front-matter.md`).
- A trashed note keeps its `id`, and ids stay unique across the trash.
- Notes in the trash are not listed or searched unless asked (`list_notes` with `trashed: true`).
- Files older than `keep_days` may be purged by the app. Agents and MCP clients can never purge.

## 7. MCP server

The server exposes one notes folder to MCP clients (Claude, Codex, Cursor and others). Every write follows the
writing rules (2.5) and the conflict rule (5).

### 7.1 Transport

The spec is transport-neutral: the tools behave the same over stdio, HTTP or anything else MCP runs on.

The reference app serves MCP over HTTP on **loopback** (`127.0.0.1`), with one **bearer token per client**. Each
token has its own permission level, never higher than `mcp.permission`. Tokens are secrets: they live in the
Keychain, never in the config, the notes or the logs. The user may choose to expose the server on their own
tailnet (a private network between their devices) so that agents on their other machines can call back.
`mcp.bind` and `mcp.port` set where the HTTP transport listens; they mean nothing to a stdio server, which needs
no address and is local by nature. A server must not listen beyond loopback unless the user asked for it.

### 7.2 Permissions

| Level | Tools | Total |
|---|---|---|
| `read-only` | `list_notes` (including `trashed: true`), `read_note`, `search_notes`, resources | 3 |
| `write` | adds `create_note`, `update_note`, `move_note`, `set_reminder`, `restore_note`, `complete_action`, and `run_note_action` (see below) | 10 |
| `destructive` | adds `delete_note` | 11 |

- `restore_note` is in `write`: it only brings notes back.
- `run_note_action` costs money or agent time, so it needs **two** things: the `write` level **and**
  `mcp.allow_ai_actions: true` in the folder config. The default is `false`, so no write-level client can spend
  the user's money unless the user opted in. Otherwise the tool answers `ai_actions_disabled`.
- `complete_action` is allowed at `write` level, or with the one-time token of that action (which allows nothing
  else).
- A tool called without enough permission answers `permission_denied`.

### 7.3 Tools

There are 11 tools. Their exact arguments, results and errors are defined in
[`schema/mcp-tools.schema.json`](schema/mcp-tools.schema.json): for a tool named `T`, the arguments are
`#/$defs/T_input`, a successful result is `#/$defs/T_result`, and `#/$defs/T_output` is "the result or an error".
Worked examples are in [`fixtures/valid/mcp-examples.json`](fixtures/valid/mcp-examples.json).

| Tool | Arguments | Result schema | What it does |
|---|---|---|---|
| `list_notes` | `folder?`, `tag?`, `status?`, `trashed?`, `agent?`, `limit?`, `cursor?` | `list_notes_result` | Lists notes. `trashed: true` lists the trash instead; `agent` keeps only that agent's notes |
| `read_note` | `id` | `read_note_result` | Returns front matter, body, path and the content `hash` |
| `create_note` | `body`, `title?`, `type?`, `color?`, `tags?`, `pinned?`, `position?`, `remind_at?`, `agent?`, `folder?` | `create_note_result` | Creates a note with a new `id` |
| `update_note` | `id`, `body?`, `append?`, `front_matter?`, `if_hash?` | `update_note_result` | Replaces the body, or appends to it, and/or patches front matter fields (`null` removes a field) |
| `move_note` | `id`, `folder?`, `position?` | `move_note_result` | Moves the file to a subfolder and/or hints a window position |
| `delete_note` | `id` | `delete_note_result` | Moves the note to the trash; never erases |
| `restore_note` | `id` | `restore_note_result` | Brings a trashed note back |
| `search_notes` | `query`, `tag?`, `limit?` | `search_notes_result` | Full-text search over live notes |
| `set_reminder` | `id`, `remind_at` (or `null` to clear), `if_hash?` | `set_reminder_result` | Sets or clears `remind_at` |
| `run_note_action` | `id`, `instruction?`, `action_id?`, `provider?`, `model?` | `run_note_action_result` | Runs action lines of the note |
| `complete_action` | `note_id`, `action_id`, `status`, `result?`, `error?` | `complete_action_result` | Finishes a pending action |

Notes on single tools:

- **`update_note`** cannot change `id`, `trashed_from` or `trashed_at`, and takes `body` or `append`, not both.
  On a hash mismatch it answers `conflict` with `conflict_path` (section 5).
- **`move_note`**: with `folder`, the file moves to that subfolder of the notes folder (`"."` is the root) and
  keeps its name and its bytes. With only `position`, **nothing changes on disk**: the position is passed to the
  app as a window hint for this device. The trash is not a valid target; use `delete_note`.
- **`create_note`** writes `position`, if given, as the creation hint of 2.4.
- **`run_note_action`**: with `instruction`, the server appends `@ai <instruction>` to the body and runs that
  line, so the note stays the record of what was asked. With `action_id`, it re-runs that one action. With
  neither, it runs every action line that has no result block yet. `provider` and `model` apply to `@ai` lines
  only. The result lists each dispatched action with its `status`; actions sent to agents are usually still
  `pending` when the call returns.
- Paths in arguments and results are relative to the notes folder and can never leave it.

### 7.4 `complete_action`

`complete_action(note_id, action_id, status, result?, error?)` is how an agent delivers its answer.

- `status` is `done` or `failed`. `result` is Markdown and becomes the content of the result block (escaped as in
  3.2). `error` is a short one-line reason and is only allowed with `failed`.
- It is valid **only while the action is `pending`**. The server rewrites that action's result block (new
  `status`, new `at`, the content) and nothing else in the note.
- It is **idempotent**: repeating a call with the same `status` for an action that already has that status
  succeeds, returns the stored action, and changes nothing. Agents can safely retry after a network error.
- Any other call on an action that is no longer pending answers `action_not_pending`. This includes answers that
  arrive after the timeout.
- It is allowed at `write` level, or with that action's one-time token. The one-time token is scoped to that
  single action and stops working when the action leaves `pending`.

### 7.5 Resources

There is one resource notation: **`note://{id}`**. It is a resource template; reading `note://<id>` returns the
whole note file (front matter and body) as `text/markdown`. To discover ids, use `list_notes`.

### 7.6 Errors

A failing tool returns `{"error": {"code": ..., "message": ...}}` (schema: `#/$defs/error_result`) and sets
`isError` on the MCP tool result.

| Code | When |
|---|---|
| `invalid_argument` | Arguments do not match the tool's input schema, or a path leaves the notes folder |
| `not_found` | No note, or no action, with that id |
| `duplicate_id` | Two files in the folder share that id |
| `permission_denied` | The client's level does not include the tool, or a one-time token was used for anything but its action |
| `ai_actions_disabled` | `run_note_action` while `mcp.allow_ai_actions` is not `true` |
| `conflict` | The note changed since it was read. Carries `conflict_path` |
| `read_only_note` | The note's major `spec_version` is unknown to the server |
| `not_trashed` | `restore_note` on a note that is not in the trash |
| `action_not_pending` | `complete_action` on an action that is already done, failed or timed out |
| `provider_error` | The provider or agent could not be reached or refused the request |
| `internal` | Anything else |

## 8. Interop with existing apps (from the Dec 9, 2026 research)

- **PinSlip** (open source, cross-platform) already stores every note as an ordinary Markdown file in a folder you
  choose and has a local MCP server that can read, write, tag and move notes. It is the closest starting point.
  Mapping: its note files would need front matter added; its folder stays the notes folder.
- **DeskNote** and **Petal Notes** keep notes as Markdown files, so the same mapping applies. **MOKI Notes**
  describes itself as a local Markdown notes app with desktop sticky cards; whether each note is its own file was
  not checked.
- **Tic** (Mac) and **Noticky** (Mac) expose MCP servers for sticky notes and to-dos. Noticky advertises
  permission-controlled access and recoverable trash, which matches the permission levels and trash above. Whether
  they store notes as Markdown files was not verified.
- **Obsidian plugins** for desktop sticky notes open Markdown files as stickies. Front matter is standard in
  Obsidian, so sticky.md fields would show up as note properties.

Adapters should be separate small tools, so no existing app has to change. Because a file with no front matter is
a valid note, a folder of plain Markdown files is already a notes folder.

## 9. Schemas, fixtures and the validator

| Path | What it is |
|---|---|
| [`schema/note-front-matter.schema.json`](schema/note-front-matter.schema.json) | Front matter of a note (JSON Schema 2020-12; unknown fields allowed) |
| [`schema/folder-config.schema.json`](schema/folder-config.schema.json) | The folder config |
| [`schema/mcp-tools.schema.json`](schema/mcp-tools.schema.json) | Input, result and output of the 11 tools, the error shape and the webhook payload |
| [`fixtures/valid/`](fixtures/valid) | Notes, configs and MCP examples that must pass |
| [`fixtures/invalid/`](fixtures/invalid) | Files that must fail; each starts with a `# invalid (field): reason` comment |
| [`tools/validate.py`](tools/validate.py) | The validator |

Run it from the repo root:

```sh
python3 -m venv .venv && .venv/bin/pip install -q -r spec/tools/requirements.txt && .venv/bin/python spec/tools/validate.py
```

The validator loads YAML with PyYAML's `SafeLoader`, a plain YAML 1.1 parser, on purpose: an unquoted timestamp
becomes a date object, an unquoted `#hex` becomes null and an unquoted `0.2` becomes a number, so each one fails
the schema exactly as it would break an app. It checks that the schemas are valid, that every sample in this
document passes (each one is tagged with a `<!-- validate: ... -->` comment in the source; an untagged YAML block
is an error), that every valid fixture passes, and that every invalid fixture fails at the field its comment
names. It also checks the result markers in note bodies. It exits 0 only if all of that holds.

The schemas describe values *after* YAML parsing. They cannot see quoting, so two rules stay with implementations:
keeping the original text of timestamps, and the byte-identical round trip of 2.5.

## 10. Open questions

1. How should reminders be delivered when no sticky app is running (OS notification, calendar)?
2. Is there a need for attachments and images, and where do they live?
3. Should the spec define one signature scheme for webhook requests (for example an HMAC of the body), instead of
   leaving signed requests to per-agent adapters?
4. Should a server be allowed to give an `id` to a note that has none, so plain Markdown files become addressable
   over MCP without an app touching them first?

Answered since 0.1: `position` is a creation hint and live geometry is per device (2.4); action results stay
inline in the note for v1 (3.2); `@ai` and `/do` are one convention with two spellings (3.1); sync is left to the
user's own folder sync (section 1).

## 11. Changes since 0.1

The full list, mapped to the validation findings, is in [CHANGELOG.md](CHANGELOG.md). In short:

- YAML samples now parse and match their schemas: hex colors, `spec_version` and timestamps are quoted strings,
  tags should be quoted, and example model ids are real ones marked as examples.
- `position` is an optional creation hint; window geometry is stored per device, outside the notes folder.
- Writers patch lines and never re-serialize; load + save unchanged must give identical bytes.
- A note's own `spec_version` wins; an unknown major version means read-only.
- Keys never live in files: `api_key_ref: keychain:<name>`, with `api_key_env` for headless tools only.
- The only v1 provider type is `openai-compatible`; `anthropic` and `apple-on-device` are reserved.
- `sticky.config.yml` wins over `.sticky.yml`.
- Action lines: `@ai` and `/do` are synonyms, `@<agent-name>` addresses a registered agent, and lines in code
  blocks or result blocks are inert.
- Result markers have a grammar with `id`, `status`, `agent`/`provider`, `model`, `at` and `error`; `-->` is
  escaped; a re-run replaces the block with the same `id`.
- New front matter fields `agent` and `type`; new `agents:` registry in the config; documented webhook payload.
- New MCP tool `complete_action`. `restore_note` is in `write`. `run_note_action` needs `mcp.allow_ai_actions`.
- One conflict rule based on a content hash, always with a sibling conflict file; `update_note` takes `if_hash`.
- Notes may live in subfolders; ids are unique per folder including the trash; `move_note` with only `position`
  changes nothing on disk.
- One resource notation, `note://{id}`; `list_notes` gains `trashed` and `agent`.
- Trashed notes carry `trashed_from` and `trashed_at`.
- The spec is transport-neutral; the reference app serves HTTP on loopback with per-client bearer tokens;
  `mcp.bind` and `mcp.port` are in the config.
- The "Returns" column is replaced by references to `schema/mcp-tools.schema.json`.
- Answered open questions were removed.
