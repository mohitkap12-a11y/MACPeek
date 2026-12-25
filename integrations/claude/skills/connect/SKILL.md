---
name: connect
description: Set up or fix the connection between Claude and MacPeek Remote. Use when the MacPeek tools are missing, failed to start, or say the assistant is not connected, assistants are paused, or Pro or Ultra is needed.
---
# Connect Claude to MacPeek

Tell the user the one step that applies. Everything here is done by the user in MacPeek Remote; do not install the app or edit its files.

| What you see | What to tell the user |
|---|---|
| No MacPeek tools, or the server failed to start | MacPeek Remote is not in the Applications folder of this Mac. Get it from https://remote.macpeekapp.com, move it to Applications, open it and sign in. |
| "Open MacPeek Remote and finish setting up your account first" | Open MacPeek Remote on this Mac and sign in. |
| "This assistant is not connected" | In MacPeek Remote, open Settings ▸ Assistants, connect **Claude Code** and approve it with Touch ID. Choose Read only, or Read and ask to act. The command shown at the end is not needed: this plugin does that part. |
| "AI assistants need MacPeek Remote Pro or Ultra" | AI assistants are part of MacPeek Remote Pro and Ultra: https://remote.macpeekapp.com/pricing/ |
| "AI assistants are paused" | Assistants are paused in MacPeek Remote ▸ Settings ▸ Assistants. Resume them there. |

A failed start (for example `ENOENT` or "no such file") means the app is not at `/Applications/MacPeek Remote.app`. It is not a fault in this plugin: do not look for one or edit the plugin's files.

Then start a new Claude session and ask "Which of my Macs need attention?".

This plugin runs on the user's own Mac. It does not work in Claude on the web or in the phone app.
