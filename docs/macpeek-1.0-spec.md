# MacPeek 1.0 — decided spec

Decisions agreed before implementation. Canvas with the final designs: Final page of the "MacPeek 1.0 redesign — mocks" artifact.

## Look
- Four themes: **Liquid Glass** (default), **Bento** (alternative layout), **Aurora**, **Graphite**. Accent sets, menu-bar looks
  (Native, Accent, Capsule, Glow, Terminal, Traffic, Quiet) and colour-blind-safe status colours as on the canvas palette sheet.
- Header: title, search (⌘K), alerts bell with unseen count, settings.
- Minimum macOS stays 13: native glass on macOS 26, blur-material fallback on 13–15.
- Settings move to their own window (Appearance, Menu bar, Home, Peeks, Alerts, History, Shortcuts, AI & MCP, Remote, Privacy, About).

## Home
- One Home screen. 4-column snap grid; widget sizes S (1×1), M (2×1), L (2×2), XL (4×1 / 4×2).
- Edit in the popover (Edit Home: drag to move, × to remove, + opens the widget gallery, resize handle) and in Settings → Home.
- Every peek, built-in or third-party, can declare one or more widgets with the sizes it supports.
- Only widgets on screen are sampled.

## Peeks are plugins
- Name stays **Peeks** in UI, CLI and site ("a peek is a plugin").
- Third-party peeks run as a **separate process**: an executable speaking JSON over stdio. UI is **declarative cards**
  (stat, gauge, list, table, chart, key-value, actions) rendered natively in every theme.
- The 17 built-ins stay Swift in the app but are described by the **same manifest** (widgets, actions, MCP tools) and can be
  disabled or uninstalled.
- Permissions are **declared in the manifest and approved on install** (commands, network hosts, files, actions); a grown
  manifest asks again; destructive actions always confirm.
- One template: **Swift** package using a shared `MacPeekPluginKit`.
- Sources: local folder and the hosted gallery. Gallery packages are **hash-pinned** (SHA-256) with a **Verified** badge;
  local and agent-built peeks show **Unverified**. All free for now.

## Build a peek with your coding agent
- Settings → Peeks → Build with AI: one copyable prompt/command per agent (Claude Code, Codex, Cursor, any MCP client).
- The agent uses MacPeek's MCP tools (`peek_scaffold`, `peek_validate`, `peek_preview`, `peek_install`) and the CLI
  (`macpeek peek new|validate|install`). No API keys in MacPeek.
- After install MacPeek shows "New peek ready · Review permissions · Enable" — live in 1–2 clicks.

## MCP + CLI
- `macpeek` CLI (SwiftPM target `MacPeekCLI`, product `macpeek-cli`, shipped as `Contents/Helpers/macpeek` and linked to
  `~/.local/bin/macpeek` from Settings → AI & MCP) and `macpeek mcp` (stdio) talk to the running app over a local unix socket; nothing listens on the network.
- Tools cover every peek's reads and actions plus settings, looks and Home layout.
- Defaults: reads allowed; kill/quit/container/peek install ask each time in MacPeek; settings changes allowed. Editable per
  group in Settings → AI & MCP, with an activity log.

## Website (MACPeek-Web)
- Homepage redesign (Glass theme, themes, customizable Home, peeks, MCP).
- `/plugins` gallery, `/docs/plugins` (manifest, cards, permissions, agent prompt), `/docs/mcp` (setup per agent, tool reference).
- Submissions via GitHub: "Submit a peek" opens a prefilled issue form in the `macpeek-plugins` catalog repo; approval
  merges the peek, the publish workflow packages it (zip + SHA-256) and opens a PR on MACPeek-Web that updates
  `public/plugins/catalog.json`; the site builds the gallery from it. The repo is private for now, so public submissions
  need it made public (or another intake).

## Delivery
- Branch `claude/vigilant-rubin-kee6ws` in each repo; one PR per repo at the end. MacPeek Remote is out of scope.
