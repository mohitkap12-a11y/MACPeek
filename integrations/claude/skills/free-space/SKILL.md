---
name: free-space
description: Find what can be removed to free up disk space on a Mac with MacPeek's CleanPeek, and clean what the user chooses. Use for "my Mac is full" or "free up space on the build Mac".
---
# Free up space on a Mac

1. Find the Mac with `list_macs`. If the user did not name one and there are several, ask which.
2. Call `clean_report`. If a scan is still running, say so and call it again after a moment.
3. Show the free space now, then the items grouped by safety with their sizes: safe, to review, personal. Say what is deleted for good and what goes to the Trash. List what can't be cleaned, with its reason.
4. Ask which items to remove. Suggest the recommended ones, and never include personal files unless the user names them.
5. Only after they choose, call `clean_run` with the `scan_id` and those `item_ids`.
6. Report what was removed, the space freed, and anything skipped with the reason.

If `clean_run` is refused, the assistant is read only or the Mac has Allow actions off. Say what the message says to change; do not try to delete the files another way.

If the MacPeek tools are missing or say they are not connected, use the `connect` skill.
