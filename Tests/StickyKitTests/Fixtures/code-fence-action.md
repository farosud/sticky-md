---
spec_version: "0.2"
id: "01JEX7Q2K3M4N5P6R7S8T9V0X0"
title: "How to write actions"
---
Write an action like this:

```
@ai summarize the open tasks
<!-- ai:result id=01JF0000000000000000000009 status=done provider=local at=2026-12-10T09:30:00-03:00 -->
not a real result
<!-- /ai:result -->
```

Or with tildes, and a longer fence that holds a shorter one:

~~~~markdown
/do this is inert
~~~
@helper still inert
~~~~

@ai this one is real

   ```swift
@ai inert, the fence above is indented three spaces
   ```

`@ai` inline code is not at the start of the line, and
    @ai an indented line is not an action either.

/do this one is real too
