## Ticket
<!-- Link the ticket file, e.g. tickets/T03-stickykit-parser-writer.md -->
Ticket:

## What changed
<!-- 2-5 bullets. Keep the PR to one ticket. -->

## Acceptance criteria
<!-- Copy the ticket's criteria and tick each one with evidence. -->
- [ ]

## Test evidence
<!-- Paste the exact commands you ran and the tail of their real output. -->
```
$ swift format lint --strict --recursive Package.swift Sources Tests
$ swift build --build-tests
$ swift test
```

## Out of scope / follow-ups
<!-- Anything noticed but not done. -->

## Checklist
- [ ] Only files in the ticket's scope were changed (or the reason is explained above)
- [ ] No secrets, keys, tokens or personal data in code, tests, fixtures or logs
- [ ] No new paid service or dependency with a paid tier
- [ ] Not merged by the author; Emi approves every merge to main
