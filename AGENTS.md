# AGENTS.md: sticky.md (public repo)

Read this before touching anything. `CLAUDE.md` points here.

## What this repo is
sticky.md is an open file format and MCP spec for smart sticky notes, plus the open-source core used by the
sticky.md Mac app. Every note is a plain Markdown file with YAML front matter. The paid Mac app lives in a separate
private repo (`farosud/sticky-md-app`) and depends on the `StickyKit` library from this repo.

## Stack
- Swift 6 (language mode 6), Swift Package Manager, swift-tools-version 6.0. Platform: macOS 15+, Apple silicon first.
- Tests: Swift Testing (`import Testing`, `@Test`, `#expect`). XCTest only if Swift Testing cannot do it.
- Lint/format: `swift format` (bundled with the toolchain), config in `.swift-format`.
- Spec tooling (ticket T02+): Python 3 in a local `.venv` for YAML/JSON-Schema validation of the spec and fixtures.
- Allowed third-party Swift dependency so far: none. Adding one (e.g. Yams for YAML) needs a line in the PR
  explaining why, and it must be free and MIT/Apache/BSD licensed.

## Layout
```
Package.swift            SwiftPM manifest (must stay at the repo root so the app can depend on it by URL)
Sources/StickyKit/       core library: parse, line-patch write, conflicts, trash, actions, MCP core
Sources/sticky-mcp/      (ticket T07) MCP server executable
Tests/StickyKitTests/    tests; fixtures under Tests/StickyKitTests/Fixtures/
spec/                    the spec (README.md), JSON Schemas, YAML fixtures, validator (CC BY 4.0)
landing/                 static landing page (ticket T13; preview only, never deployed by agents)
tickets/                 one markdown file per ticket; the PR for a ticket links its file
docs/                    workflow and design notes
```

## Commands (run all of them before you open a PR; paste the real output in the PR)
```
swift format lint --strict --recursive Package.swift Sources Tests   # lint, must print nothing
swift format --in-place --recursive Package.swift Sources Tests      # auto-fix formatting
swift build --build-tests                                            # build
swift test                                                           # tests
```
CI (`.github/workflows/ci.yml`, job `swift`, macos-15) runs lint, build and tests on every PR and on main.
If you add another CI job, keep it free (public repo runners) and fast.

## Workflow (pstack)
1. **Architect before code.** Before writing implementation, write the types, function signatures and module
   layout you plan to add (in the PR description or a short `docs/design/<ticket>.md` if the ticket asks for one).
   Pick the core data types first; most bugs come from the wrong shape.
2. **Small verifiable units.** One ticket = one branch = one PR. Commit in small steps that each build and pass
   tests. Do not mix refactors with features.
3. **Prove it works.** "Done" means you ran the real thing and saw it work: tests that assert behavior a caller can
   observe, plus the exact commands and output in the PR. Never claim a check passed that you did not run.
4. **Correct and reflect.** When a reviewer catches the same kind of mistake twice, encode the fix in structure
   (a test, a type, a lint rule, or a line in this file) so it cannot happen again. Propose the AGENTS.md edit in the
   same PR when it comes from that PR's review.

## Conventions
- Behavior tests, not implementation tests. Round-trip tests compare bytes.
- Files are the source of truth: never re-serialize a whole YAML document to save a change. Patch only the lines you
  own and keep every other byte identical (including unknown fields, comments, quoting, `T` and offsets in
  timestamps).
- Writes are atomic (write temp file in the same folder, then rename).
- Public API gets a one-line doc comment. No commented-out code. No TODOs without a ticket id.
- Errors are typed (`enum ...Error: Error`), not strings.
- Keep secrets out of the format: config holds a key *name* (Keychain reference), never a key.

## Never do
- Never push to, merge into, force-push or delete `main`. Never run `gh pr merge`. Open a PR and stop; Emi merges.
- Never commit secrets, API keys, tokens, license keys, certificates or personal data (also not in tests, fixtures,
  logs or PR text). Use obviously fake values like `sk-test-000`.
- Never add a paid service, a paid dependency, or anything that needs an account or a credit card.
- Never deploy, publish, release, tag, or touch DNS, domains, Vercel, Cloudflare, Polar or Apple accounts.
- Never change files outside the ticket's "files in scope" unless strictly required; if you must, say why in the PR.
- Never disable or weaken CI, lint rules or tests to get green.
- Never send messages, emails or posts to anyone.
