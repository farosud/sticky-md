# T01: Repo scaffold, AGENTS/CLAUDE.md, CI, branch protection

Repo: `farosud/sticky-md` (public) and `farosud/sticky-md-app` (private). Done by the project manager during setup
(the one allowed direct commit to `main`); recorded here so the ticket list is complete.

## Goal
Both repos exist with a compiling Swift package, one passing test, agent instructions, a PR template, CI, and a
protected `main`.

## Acceptance criteria
- [x] `swift build`, `swift test` and `swift format lint --strict` pass locally and in CI on the first commit.
- [x] AGENTS.md (stack, layout, commands, pstack workflow, never-do rules); CLAUDE.md imports it.
- [x] PR template with ticket link, acceptance checklist and test evidence.
- [x] Licenses: MIT (code), CC BY 4.0 (`spec/`), proprietary (app repo).
- [x] `main` protected: PR required, `swift` check required, no force pushes, no deletions, enforced for admins
      (public repo; see STATUS.md for the private repo).

## Test command
`swift format lint --strict --recursive Package.swift Sources Tests && swift build --build-tests && swift test`
