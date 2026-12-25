# MacPeek for Claude

Ask Claude about your Macs: which one needs attention, why one restarted last night, what holds port 3000, or what can be removed to free up space. Claude reads live figures and up to 30 days of history from every Mac you added to MacPeek Remote.

## What you need
- A Mac with [MacPeek Remote](https://remote.macpeekapp.com) 2.7 or later in the Applications folder, on the **Pro** or **Ultra** plan.
- Claude Code, or Cowork in the Claude app running on that Mac. The plugin does not work in Claude on the web or on a phone.

## Set it up
1. Install this plugin. In Claude Code:

   ```
   /plugin install macpeek --marketplace mohitkap12-a11y/MACPeek
   ```
2. In MacPeek Remote, open **Settings ▸ Assistants**, connect **Claude Code** and approve it with Touch ID. Skip the command it shows at the end: the plugin does that part.
3. Start a new Claude session and ask: *Which of my Macs need attention?*

## Commands

| Command | What it does |
|---|---|
| `/macpeek:check-macs` | Checks every Mac and names those that need attention |
| `/macpeek:what-happened` | Explains a restart, a crash or a slow night from what the Mac recorded |
| `/macpeek:free-space` | Shows what can be removed, and cleans what you choose |
| `/macpeek:connect` | Helps when Claude can't reach MacPeek |

You can also just ask. Examples:
- "Why did the studio Mac restart last night?"
- "Which of my Macs are low on disk space?"
- "What is using port 3000 on the build Mac?"

## What it runs, and what it sends
- The plugin is a few text files. It starts one program, `macpeek-remote-mcp`, which is part of the MacPeek Remote app already on your Mac. It downloads nothing and has no hooks.
- That program connects to your own Macs, on your network or, on Ultra, through MacPeek's relay. Both are end-to-end encrypted, so MacPeek's servers can't read what your Macs send.
- It also contacts MacPeek's service at `macpeekapp.com` for your account, the relay and an encrypted log of what the assistant did, which you can read in MacPeek Remote.
- What Claude asks for, such as app names, processes and disk use, is given to Claude and handled under Anthropic's terms.

## What Claude can change
Nothing, unless you allow it. You choose **Read only** or **Read and ask to act** when you connect it. To quit a process, free a port or clean files, the Mac must also have **Allow actions** on. Every action is in the log.

## Help
[Documentation](https://remote.macpeekapp.com/docs/ai-assistants/) · [Privacy](https://www.macpeekapp.com/privacy/) · [Report a problem](https://github.com/mohitkap12-a11y/MACPeek/issues)

MIT license. MacPeek Remote is a separate app with its own terms.
