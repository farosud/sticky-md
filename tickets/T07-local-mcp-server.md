# T07: Local MCP server (11 tools, 3 permission levels)

Repo: `farosud/sticky-md`. Depends on T04.

## Goal
A `sticky-mcp` executable and an embeddable `StickyMCP` module serve a notes folder over MCP (stdio for CLI use; Streamable HTTP on 127.0.0.1 with per-client bearer tokens for the app), with the 10 spec tools + `complete_action`.

## Acceptance criteria
- [ ] Tools and schemas match `spec/schema/mcp-tools.schema.json`; a test validates each tool's output against it.
- [ ] Permissions: a read-only token gets an error on every write tool; delete needs `destructive` and goes to trash; `run_note_action` refused unless `mcp.allow_ai_actions: true`.
- [ ] `complete_action` is idempotent and only works while the action is `pending`; a one-time action token can complete only its own action.
- [ ] HTTP mode binds 127.0.0.1 only by default; tokens compared in constant time; no token in logs.
- [ ] Manual check documented: Claude Code connects to `sticky-mcp` over stdio and lists notes.

## Files in scope
`Sources/StickyMCP/**`, `Sources/sticky-mcp/**`, `Tests/**`, `Package.swift`.

## Test command
`swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test`

## Process
Follow AGENTS.md. Open a PR against `main` with test evidence. Do not merge.
