---
name: what-happened
description: Find out why a Mac restarted, crashed, froze, ran out of memory or was slow, from what MacPeek recorded. Use for "why did my Mac restart?" or "what happened on the studio Mac last night?".
---
# What happened on a Mac

1. Find the Mac with `list_macs`. If the user did not name one and there are several, ask which.
2. Call `what_happened` for the time they mean, with `from` and `to` in ISO 8601 with a time zone, or `hours`. If they gave no time, use the last 24 hours.
3. For the incident that fits, call `incident_get` with its id to see the busiest apps before, at the worst and after.
4. For a crash or a restart, call `crash_reports` for the reason macOS gave. Read a full report (with `id`) only when the reason is unclear: it can hold file paths with a user name.

Answer in this order: what happened and when, the most likely cause, the figures behind it, and what to do. Separate what the records show from what you conclude. If nothing was recorded, say so and do not guess.

Incidents need MacPeek 2.7 or later on that Mac, and start from that update.

If the MacPeek tools are missing or say they are not connected, use the `connect` skill.
