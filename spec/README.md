# sticky.md: an open format and MCP spec for smart sticky notes (DRAFT 0.1)

**Pitch:** Smart sticky notes that live in plain Markdown files. Any app can show them, any AI provider can power them, and any agent can read and write them.

**Goals**
- Cross-platform: Windows, macOS, Linux, and later mobile widgets and browser extensions.
- Open: the format and the MCP spec are public. No vendor lock-in.
- Provider-neutral: OpenAI, Anthropic, Gemini, OpenRouter, Ollama, LM Studio, or any OpenAI-compatible endpoint, chosen per folder or per note.
- Agent-friendly: an agent reads and writes notes through the filesystem or through MCP, with the same result.
- Durable: the notes are plain files. If every app disappears, the notes stay readable in any text editor.

This is a proposal. No app implements it yet.

## 1. File format

One note is one `.md` file in a notes folder, for example `~/Stickies/` or a hidden `.sticky/` inside a project. The file name is free; the `id` in the front matter is the stable identifier.

Front matter fields (YAML):

| Field | Type | Notes |
|---|---|---|
| `spec_version` | string | Spec version this file follows, e.g. `"0.1"` |
| `id` | string | Stable unique id (ULID recommended); never changes on rename |
| `title` | string | Optional; if missing, apps may use the first heading |
| `color` | string | Named color (`yellow`, `pink`, `blue`, `green`, `purple`, `gray`) or `#RRGGBB` |
| `pinned` | bool | Keep on top / keep visible |
| `position` | map | `x`, `y`, `w`, `h` in logical pixels, plus `display` (screen id) |
| `created`, `updated` | datetime | ISO 8601 with offset |
| `remind_at` | datetime | Optional reminder time |
| `tags` | list | Optional |
| `status` | string | `open`, `done`, `archived` |
| `ai` | map | Optional per-note override: `provider` (a name from the folder config), `model` |

Unknown fields must be preserved by every app, so round-trips do not lose data.

The body is Markdown. Task lines use `- [ ]` and `- [x]`.

Action lines: a line that starts with `@ai` (or `/do`) is an instruction for the AI attached to this note. When it runs, the result is appended under a result block right below the line, wrapped in HTML comments so the source instruction stays visible:

```
@ai summarize the open tasks
<!-- ai:result provider=local model=qwen3.5 at=2026-12-09T18:00:00-03:00 -->
- Two tasks are still open: the dentist and the domain renewal.
<!-- /ai:result -->
```

Running the same action again replaces the previous result block instead of stacking new ones.

### Sample note

```markdown
---
spec_version: "0.1"
id: 01JEX7Q2K3M4N5P6R7S8T9V0WX
title: Launch checklist
color: yellow
pinned: true
position: {x: 120, y: 80, w: 280, h: 320, display: primary}
created: 2026-12-09T10:15:00-03:00
updated: 2026-12-09T17:42:00-03:00
remind_at: 2026-12-10T09:00:00-03:00
tags: [launch, website]
status: open
ai: {provider: local, model: qwen3.5}
---

## Launch checklist

- [x] Buy domain
- [ ] Write landing copy
- [ ] Set up analytics

@ai turn the open tasks into a schedule for tomorrow
```

## 2. Folder-level config

`sticky.config.yml` (or `.sticky.yml`) at the root of the notes folder. API keys are never written here or in notes; the config only names the environment variable that holds the key.

```yaml
spec_version: "0.1"
default_provider: local
providers:
  - name: local
    type: openai-compatible
    base_url: http://localhost:11434/v1      # Ollama; LM Studio uses its own port
    model: qwen3.5
  - name: openrouter
    type: openai-compatible
    base_url: https://openrouter.ai/api/v1
    api_key_env: OPENROUTER_API_KEY
    model: <model-id>
  - name: claude
    type: anthropic
    api_key_env: ANTHROPIC_API_KEY
    model: <model-id>
mcp:
  permission: write            # read-only | write | destructive
  bind: 127.0.0.1              # local connections only
trash:
  path: .trash
  keep_days: 30
```

An app that has no AI support still reads and writes the notes; it just ignores `providers`.

## 3. MCP server spec

The server exposes the notes folder to MCP clients (Claude, Codex, Cursor and others). All writes are atomic (write a temp file, then rename) and update the `updated` field.

| Tool | Arguments | Returns |
|---|---|---|
| `list_notes` | `folder?`, `tag?`, `status?`, `limit?`, `cursor?` | `{notes: [{id, title, color, pinned, status, tags, updated, path}], next_cursor?}` |
| `read_note` | `id` | `{id, front_matter, body, path, updated}` |
| `create_note` | `body`, `title?`, `color?`, `tags?`, `pinned?`, `position?`, `remind_at?` | `{id, path}` |
| `update_note` | `id`, `body?`, `append?`, `front_matter?`, `if_updated?` | `{id, updated}`; error `conflict` if `if_updated` does not match |
| `move_note` | `id`, `folder?`, `position?` | `{id, path, position}` |
| `delete_note` | `id` | `{id, trash_path}` (moves to trash, never erases) |
| `restore_note` | `id` | `{id, path}` |
| `search_notes` | `query`, `tag?`, `limit?` | `{results: [{id, title, snippet}]}` |
| `set_reminder` | `id`, `remind_at` or `null` to clear | `{id, remind_at}` |
| `run_note_action` | `id`, `instruction?`, `provider?`, `model?` | `{id, result, provider, model}`; if `instruction` is missing, runs the note's own `@ai` lines |

Resources: `note://<id>` returns the full note file (front matter and body). A resource template `note://{id}` lets clients discover notes, and `sticky://index` lists them.

Permission levels (set in the folder config or per client):
- `read-only`: `list_notes`, `read_note`, `search_notes`, resources.
- `write`: adds `create_note`, `update_note`, `move_note`, `set_reminder`, `run_note_action`.
- `destructive`: adds `delete_note`. Restore is allowed from `write` up, since it only brings notes back.

Trash: `delete_note` moves the file to `.trash/` with its original path recorded. Files older than `keep_days` may be purged by the app, never by an agent.

## 4. Interop with existing apps (from the Dec 9, 2026 research)

- **PinSlip** (open source, cross-platform) already stores every note as an ordinary Markdown file in a folder you choose and has a local MCP server that can read, write, tag and move notes. It is the closest starting point. Mapping: its note files would need front matter added; its folder stays the notes folder.
- **DeskNote** and **Petal Notes** keep notes as Markdown files, so the same mapping applies. **MOKI Notes** describes itself as a local Markdown notes app with desktop sticky cards; I did not check whether each note is its own file.
- **Tic** (Mac) and **Noticky** (Mac) expose MCP servers for sticky notes and to-dos. Noticky advertises permission-controlled access and recoverable trash, which matches the permission levels and trash above. Whether they store notes as Markdown files was not verified.
- **Obsidian plugins** for desktop sticky notes open Markdown files as stickies. Front matter is standard in Obsidian, so sticky.md fields would show up as note properties.

Adapters should be separate small tools, so no existing app has to change.

Conflicts: each write compares `updated` (or a content hash) with what the writer last read. If the file changed, the writer saves its version as a sibling conflict file (`<name>.conflict-<time>.md`) and reports `conflict` instead of overwriting. A file watcher lets apps and the MCP server notice outside edits.

Versioning: `spec_version` in every note and in the folder config. Readers ignore unknown fields and must not drop them. Breaking changes bump the major version.

## 5. Open questions

1. Should `position` be per display and per device, given a synced folder opened on two computers?
2. Should action results live in the note, or in a sidecar file so the note stays clean?
3. Should `@ai` and `/do` be one convention or two (inline action vs. command)?
4. How should reminders be delivered when no sticky app is running (OS notification, calendar)?
5. Is there a need for attachments and images, and where do they live?
6. Should the spec define a sync story, or leave sync to Git, iCloud, Syncthing and similar?
