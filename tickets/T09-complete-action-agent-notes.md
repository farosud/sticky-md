# T09: complete_action, action state machine, agent notes UI

Repo: `farosud/sticky-md (state machine, PR 1) + farosud/sticky-md-app (agent note UI, PR 2)`. Depends on T07, T08 go.

## Goal
Agent notes work for Grok Bot (webhook + tailnet callback) and for any MCP agent (Hermes, OpenClaw, Claude Code) through the same action state machine.

## Acceptance criteria
- [ ] StickyKit: action states `pending -> done | failed` (timeout = failed) stored in the result marker; survives app restart; transitions tested.
- [ ] App: agent registry UI (name, transport, URL, key in Keychain); `@grok-pm ...` line dispatches the webhook and shows waiting...; timeout shows Open in Grok Bot.
- [ ] Agent notes list only their `agent` notes to that agent's MCP token.
- [ ] Documented end-to-end runs: Grok Bot, Hermes Agent 1.0 (webhook headers `X-Webhook-Signature-V2` + `X-Webhook-Timestamp`), OpenClaw.

## Files in scope
StickyKit: `Sources/StickyKit/**`, tests. App: agent UI files, tests.

## Test command
`swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test`

## Process
Follow AGENTS.md. Open a PR against `main` with test evidence. Do not merge.
