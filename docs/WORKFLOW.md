# How work flows in sticky.md

1. A ticket file in `tickets/` states the goal, acceptance criteria, files in scope and the test command.
2. The builder (Claude Code, headless, on the maintainer's Mac) works in its own git worktree and branch
   named `tNN-short-name`, following AGENTS.md (architect, small units, prove it works).
3. It opens a PR against `main` with the test evidence filled in, and stops. It never merges.
4. CI (`swift` job) must be green. The project manager reviews the PR against the ticket.
5. Emi approves and merges. `main` is protected: PR required, CI required, no force pushes, no deletions,
   and the rules apply to admins too.
