---
spec_version: "0.2"
id: "01JEX7Q2K3M4N5P6R7S8T9V0WZ"
title: "Research inbox"
type: agent
agent: researcher
created: "2026-12-09T10:15:00-03:00"
updated: "2026-12-10T09:30:00-03:00"
ai:
  provider: "local"
  model: "openai/gpt-4o-mini"
---
# Research inbox

@researcher find three sources on sticky note apps
<!-- ai:result id=01JF0000000000000000000001 status=done agent=researcher model="openai/gpt-4o-mini" at=2026-12-10T09:30:00-03:00 -->
1. First source
2. Second source

@ai this line is part of the result, not an action
<!-- /ai:result -->

@ai summarize the sources above
<!-- ai:result id=01JF0000000000000000000002 status=failed provider=local at=2026-12-10T09:31:00-03:00 error="timed out after 15m: \"no reply\"" -->
<!-- /ai:result -->

/do draft a reply
<!-- ai:result id=01JF0000000000000000000003 status=pending agent=researcher at=2026-12-10T09:32:00-03:00 -->
<!-- /ai:result -->

@researcher no result yet for this one

Mail me at someone@example.com or ping @Emi (neither is an action).
@not_an_agent because of the underscore
@ai
