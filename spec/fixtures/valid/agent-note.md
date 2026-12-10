---
spec_version: "0.2"
id: "01JEX7Q2K3M4N5P6R7S8T9V0A3"
title: "Ask the PM bot"
type: "agent"
agent: "grok-pm"
color: "blue"
created: "2026-12-09T11:00:00-03:00"
updated: "2026-12-09T18:05:12-03:00"
tags: ["agents"]
status: "open"
---

@grok-pm what is blocking the landing page?
<!-- ai:result id=01JEXA0000000000000000DONE status=done agent=grok-pm at=2026-12-09T18:01:40-03:00 -->
Two things: the copy is not approved and the analytics snippet is missing.
In the notes this shows as `todo --&gt; done` once both are closed.
<!-- /ai:result -->

@grok-pm draft the copy for the hero section
<!-- ai:result id=01JEXA0000000000000000PEND status=pending agent=grok-pm at=2026-12-09T18:05:12-03:00 -->
<!-- /ai:result -->

The line in this code block is an example, not an action:

```
@grok-pm this is inert
<!-- ai:result status=whatever -->
```
