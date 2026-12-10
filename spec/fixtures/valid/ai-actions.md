---
spec_version: "0.2"
id: "01JEX7Q2K3M4N5P6R7S8T9V0A4"
title: "Groceries"
created: "2026-12-09T12:00:00Z"
updated: "2026-12-09T12:30:00Z"
ai:
  provider: "openrouter"
  model: "openai/gpt-4o-mini"
---

- [ ] Oat milk
- [ ] Coffee
- [x] Bread

@ai summarize the open items
<!-- ai:result id=a1 status=done provider=openrouter model=openai/gpt-4o-mini at=2026-12-09T12:10:00Z -->
Two items are still open: oat milk and coffee.
<!-- /ai:result -->

/do suggest a recipe with these
<!-- ai:result id=a2 status=failed provider=local model=llama3.2 at=2026-12-09T12:30:00Z error="connection refused: is \"ollama serve\" running?" -->
<!-- /ai:result -->

@ai this one has not been run yet

@nobody is not a registered agent, so this line is plain text.
