# MacPeek

**The tiny utilities macOS should have built in.**

MacPeek is a native, lightweight, open-source collection of focused macOS menu-bar utilities for finding,
inspecting and understanding the things macOS makes unnecessarily difficult to see. One small app, many
**Peeks** — switch on the ones you want, switch off the rest.

[![Sponsor](https://img.shields.io/badge/Sponsor-%E2%9D%A4-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/mohitkap12-a11y)

<p align="center">
  <img src="docs/demo.gif" alt="MacPeek menu-bar launcher: CPUPeek, MemoryPeek, GPUPeek, 24-hour history, Alerts and Manage utilities" width="406">
</p>

## Screenshots

| Launcher | CPUPeek | MemoryPeek |
|---|---|---|
| <img src="docs/screenshots/launcher.png" width="260" alt="Launcher"> | <img src="docs/screenshots/cpupeek.png" width="260" alt="CPUPeek"> | <img src="docs/screenshots/memorypeek.png" width="260" alt="MemoryPeek"> |

| GPUPeek | 24-hour history | Alerts |
|---|---|---|
| <img src="docs/screenshots/gpupeek.png" width="260" alt="GPUPeek"> | <img src="docs/screenshots/history.png" width="260" alt="24-hour history"> | <img src="docs/screenshots/alerts.png" width="260" alt="Alerts"> |

| Manage utilities | Light mode |
|---|---|
| <img src="docs/screenshots/manage-utilities.png" width="260" alt="Manage utilities"> | <img src="docs/screenshots/launcher-light.png" width="260" alt="Launcher in light mode"> |

### Settings window

Settings open in a window of their own (the launcher's gear, ⌘, or **Settings…** in the icon's right-click menu), with a
sidebar like System Settings and a search field that finds a pane by any setting in it: General, Appearance, Menu Bar,
Utilities, Alerts, History, Processes, Remote Management, Updates and Privacy. It follows the theme you choose.

### Themes and accents

Settings ▸ Appearance picks one of four themes, each with its own accents, and every change applies live:

| Theme | Feel | Accents |
|---|---|---|
| **Liquid Glass** (default) | Light and translucent; a dark variant at night | Blue, Indigo, Teal, Green, Orange, Pink, Multicolour |
| **Bento** | Warm paper with two-tone tile colours | Sky, Peach, Mint, Butter, Rose, Sage, Ink |
| **Aurora** | Dark glass with gradient accents | Pink→Cyan, Violet→Blue, Sunrise, Lagoon, Ember, Ice |
| **Graphite** | Solid, dense and dark, for pros | Teal, Amber, Lime, Sky, Coral, Mono |

Any accent can be swapped for your own with **Custom…**. Also on the page: **Mode** (Auto, Light, Dark), **In Dark mode
use** (the theme's own dark variant, Aurora or Graphite), **Transparency** from solid to clear, **Density** (compact,
regular, roomy) and **colour-blind-safe status colours**, which draw calm, busy, critical and info in the Okabe–Ito
palette.

<img src="docs/screenshots/settings-appearance-light.png" width="780" alt="Settings ▸ Appearance in Liquid Glass: four theme cards, accent swatches with Custom…, Mode, In Dark mode use, Transparency, Density, colour-blind-safe status, and the menu-bar look with a live preview">

<img src="docs/screenshots/settings-appearance-aurora.png" width="780" alt="The same page in the Aurora theme: dark glass with a pink-to-cyan accent">

<img src="docs/screenshots/settings-window-dark.png" width="780" alt="MacPeek's Settings window in dark mode, on the Menu Bar pane: a live preview of the menu-bar item on a light and a dark menu bar, presets, and the readings with switches and arrows to reorder them">

### Make the menu bar yours

Settings ▸ Menu Bar puts CPU, memory, network, GPU and temperature next to MacPeek's icon, in the order you choose, and
styles them the way you like, with a live preview on a light and a dark menu bar. Start from a **look**:

| Look | What it does |
|---|---|
| **Native** | Tints with the menu bar, like Apple's own icons (all the options below apply) |
| **Accent** | Numbers in the menu bar's colour; trend line, meters and network in your accent |
| **Capsule** | Each reading in its own soft coloured chip |
| **Glow** | Readings in a glowing gradient of your accent |
| **Terminal** | Monospaced and lowercase (`cpu 24 · mem 63`), in your accent |
| **Traffic** | Green when calm, amber then red when it matters |
| **Quiet** | MacPeek's icon only, with a count when a reading needs you |

**Menu bar follows app accent** keeps it in your theme's accent, and a small **CPU trend line** shows the last minute.
Then fine-tune:

| Option | Choices |
|---|---|
| **Presets** | Classic, Minimal, Meters, Colourful, Stacked: one click each, then change anything |
| **Layout** | Label and value (`CPU 42%`), value only (`42%`), or stacked (a small label above its value) |
| **Meter** | None, a mini bar, or a ring, before CPU, memory, GPU and temperature |
| **Colour** | Monochrome, warnings only (orange and red when high), by load (green, orange, red), or a custom colour from nine |
| **Text** | Size (small, regular, large), typeface (System, Rounded, Monospaced), weight (regular, medium, bold) |
| **Separator and spacing** | Space, line or dot; tight, normal or wide |
| **Icon** | MacPeek's magnifier, a gauge, a pulse, a chip, or none while readings are shown |

The item is sized for the widest value each reading can show, so it never jumps as numbers change, and a monochrome
style stays a template image that macOS tints for any menu bar. Right-click the icon ▸ **Customize Menu Bar…** to get
there directly.

## Utilities

| Utility | Answers | Status |
|---|---|---|
| **PortPeek** | What is using port 3000? Free it safely. | ✅ Available |
| **DisplayPeek** | What display configuration am I actually running? | ✅ Available |
| **USBPeek** | What is connected, and at what speed? | ✅ Available |
| **NetPeek** | Is my network connection actually healthy? | ✅ Available |
| **SleepPeek** | Why isn't my Mac sleeping? | ✅ Available |
| **MemoryPeek** | Is my Mac actually running out of memory? | ✅ Available |
| **CPUPeek** | What is making my Mac slow or hot right now? | ✅ Available |
| **FileLockPeek** | What process is using this file? | ✅ Available |
| **ProcessPeek** | What exactly is this process? | ✅ Available |
| **DiskPeek** | Which app is using my disk right now, and how full is each drive? | ✅ Available |
| **CleanPeek** | What can I delete safely to free up space? | ✅ Available |
| **EnvPeek** | What environment variables does this environment see? | ✅ Available |
| **DNSPeek** | Which DNS servers is my Mac using, and do they respond? | ✅ Available |
| **SoundPeek** | Why is my audio going to the wrong place? | ✅ Available |
| **UpdatePeek** | What updates are available? | ✅ Available |
| **GPUPeek** | How busy are my GPU and Neural Engine, and who is using them? | ✅ Available |
| **ContainerPeek** | Which containers and VMs are running, and what are they costing me? | ✅ Available |
| **ModelPeek** | Which local LLMs are loaded, and how much memory and GPU are they using? | ✅ Available |

Open MacPeek's menu-bar icon to see the launcher. **Manage utilities** (or Settings → Utilities) lists
every utility with a description, what it reads, what access it needs, and an on/off switch. A utility that
is switched off does no work at all: no polling, no scanning, nothing in the launcher.

## Features
- Native Swift/SwiftUI, menu-bar only (no Dock icon), four themes (Liquid Glass, Bento, Aurora, Graphite) with accents, Auto/Light/Dark mode, transparency and density (Settings ▸ Appearance)
- A **Settings window** with a searchable sidebar, and a **customizable menu-bar item**: readings in any order, presets,
  meters, colours, type, separators and icons (see [Make the menu bar yours](#make-the-menu-bar-yours))
- One launcher: CPU, Memory and Disk rings at the top, every other utility listed below with its summary and a search, one consistent compact UI
- **Safe process termination** shared by every utility that can kill something: re-check the target →
  verify the PID still owns the resource and is the same process (PID-reuse guard) → SIGTERM → verify
  exit and release → optional, explicit force kill (SIGKILL) after another re-check
- Utilities refresh only while their screen is open
- **Alerts** (on by default): a process stuck at high CPU, a process whose memory keeps growing, memory pressure, fast swap
  growth, sustained network traffic and heat, in Notification Center and under the launcher's bell, each with its own
  switch and threshold and **Don't Alert About This App**
- **Menu-bar readout** (off by default): CPU, memory, network ↓↑, GPU and temperature next to the icon, in a readable
  monospaced font, orange/red when they need attention
- **24-hour history** (on by default, kept on this Mac): CPU, memory, network, GPU, temperature and power charts for the
  last 1, 6 or 24 hours
- **Temperatures, fans and power** in CPUPeek and GPUPeek, read-only, no administrator rights
- **App helpers grouped**: browser tabs and Electron helpers listed under their app in CPUPeek and ProcessPeek, with where
  the browser shows which tab is busy
- If macOS hides the menu-bar icon (full menu bar, or the notch), MacPeek says so once and opens in a window when launched
  again. Details: [docs/alerts-and-history.md](docs/alerts-and-history.md)
- No account, no analytics, no cloud. One third-party dependency: [Sparkle](https://sparkle-project.org) for in-app updates. The network traffic is a once-a-day check of GitHub for a new MacPeek release (switch it off in Settings) and checks you start yourself (NetPeek pings, DNSPeek lookups, UpdatePeek's macOS and npm checks). ModelPeek asks Ollama's and LM Studio's APIs on 127.0.0.1 while they run, which never leaves your Mac. Remote management, for the separate MacPeek Remote console, is off unless you turn it on

## Install
Download `MacPeek-x.y.z.dmg` from [Releases](../../releases/latest), drag **MacPeek** to **Applications**,
launch it and look for the icon in the menu bar. Releases are Developer ID signed and notarized; verify the
download against the published `SHA256SUMS`.

Requires macOS 13 or later on a Mac with Apple silicon.

## Build from source
Requires macOS 13+ and **full Xcode 15+** (Swift 5.9). The standalone *Command Line Tools* are not enough:
SwiftUI's `@State` macro needs the `SwiftUIMacros` plugin that only Xcode ships. If you see
`plugin for module 'SwiftUIMacros' not found`, run
`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`
(see [Troubleshooting the build](CONTRIBUTING.md#troubleshooting-the-build)).

```bash
swift build
swift test
swift run MacPeek            # runs the menu-bar app
open Package.swift           # or open it in Xcode
scripts/build-app.sh 0.1.0   # build/MacPeek.app (ad-hoc signed unless SIGN_IDENTITY is set)
MACPEEK_ENV=staging scripts/build-app.sh 0.1.0   # the same, with Add to my account and the relay on the staging service
scripts/make-dmg.sh 0.1.0    # dist/MacPeek-0.1.0.dmg + SHA256SUMS
```

## Architecture
```text
MacPeek (menu-bar app)                      Sources/MacPeek
 ├─ Shell: launcher · router · utility manager · settings · about
 ├─ SharedUI: PeekHeader · PeekRow · StatusBadge · EmptyState · CopyButton …
 └─ Utilities/<Name>/  view + module for each utility
MacPeekCore (shared, UI-free)               Sources/MacPeekCore
 └─ ProcessTerminationService · PermissionService · ProcessInspecting · ProcessUsageReader · ShellCommand · UtilityCatalog
<Name>Kit (one per utility, UI-free)        Sources/PortPeekKit, …
 └─ models · parsers · discovery · services — unit-tested with fixtures
```
The shell knows only utility metadata and navigation; each utility owns its models, services, views and tests.
Details: [docs/architecture.md](docs/architecture.md). Adding a utility: [CONTRIBUTING.md](CONTRIBUTING.md#adding-a-utility).

## Security model
MacPeek runs as your user and never elevates privileges. It can only see and terminate what your user can.
Termination never trusts a stale PID. Details: [SECURITY.md](SECURITY.md).

## Privacy
No account, no analytics, no cloud. MacPeek reads local system information to show it to you and never
transmits it. The one exception is a Mac you add to a MacPeek Remote account yourself: it then tells MacPeek Remote's
service, when it joins and each time it connects to the relay, a few general facts and nothing else: that MacPeek runs
and its version, the macOS version, the chip family ("Apple M2", "Intel"), the update channel (stable or beta) and which
Remote Management switches are on. Never the Mac's name, addresses, user names, readings, processes or files
([what the service keeps](https://remote.macpeekapp.com/privacy/)). MacPeek asks GitHub about once a day whether a newer release exists (Settings → Check for updates automatically; update downloads are verified with an EdDSA signature). Otherwise the only network traffic is what you ask for: NetPeek's pings, DNSPeek's lookups and UpdatePeek's macOS and npm
checks (Apple's update servers and the npm registry), each run only when you press the button. Each utility documents exactly what it reads (see Manage utilities).

Alerts, the menu-bar readout and the 24-hour history are worked out on this Mac by one background monitor that runs only
while one of them is on (a few cheap reads every 5 seconds, a process scan every 10); the history file stays in
`~/Library/Application Support/MacPeek`. While Remote management is on it also records [incidents](docs/incidents.md): the
busiest apps' names, CPU and memory around a problem, kept there for 30 days and sent only to a device of your own account
that asks. Temperatures, fans and power are read through interfaces Apple does not document,
read-only.

**Remote management** (Settings → Remote Management) is off by default. While it is off MacPeek does not listen, does not
advertise itself and connects nowhere. To manage this Mac from MacPeek Remote, turn it on and choose **Add to my
account…**: sign in to your MacPeek Remote account in the browser, then approve the Mac in MacPeek Remote on your main
Mac. Only devices of that account can then connect, over end-to-end encrypted connections checked against the account
key the Mac pinned, on the local network or, with **Allow from anywhere** (turned on when the Mac joins, and said so),
from any network through MacPeek's relay, which sees only which Mac and which of your devices connect, addresses, times,
amounts of data, and (so an offline watch can ignore it) that the Mac is about to sleep. Actions (freeing a port, quitting a process) need a separate **Allow actions** switch, use the same
safety checks as on the Mac, and are recorded in an activity log you can read in Settings. A menu-bar dot shows whenever
Remote management is on. The protocol is described in [docs/remote.md](docs/remote.md).

**Labs and headless Macs:** the same agent also runs as a background service, without the app, from boot and with
nobody logged in: `curl -fsSL https://macpeekapp.com/install.sh | sudo sh`, then `sudo macpeek-agent login`. See
[docs/agent.md](docs/agent.md).

## Roadmap
Eighteen utilities are built (PortPeek, FileLockPeek, DisplayPeek, USBPeek, SleepPeek, MemoryPeek, CPUPeek, ProcessPeek, DiskPeek, CleanPeek,
EnvPeek, NetPeek, DNSPeek, SoundPeek, UpdatePeek, GPUPeek, ContainerPeek, ModelPeek); 0.5.0 adds alerts, the menu-bar readout, 24-hour history, sensors and helper grouping. Next are global search, accessibility and localization
polish.

## MacPeek Remote
MacPeek watches one Mac. **MacPeek Remote** is the companion console for all of them: a Mac app that shows every Mac you
look after in one window, with the same Peeks, live. It talks to the agent that is already inside MacPeek (off by
default, see [Privacy](#privacy)), so there is nothing else to install on the managed Macs.

<p align="center">
  <img src="docs/remote/demo.gif" alt="MacPeek Remote: fleet overview, per-Mac history, live GPUPeek and MemoryPeek" width="760">
</p>

- **Fleet overview**: every Mac, its CPU, memory, disk, network and uptime, and whether anything needs attention
- **Live Peeks, per Mac**: CPUPeek, GPUPeek, MemoryPeek, DiskPeek, NetPeek, DNSPeek, PortPeek, ProcessPeek and more, refreshed every second
- **CleanPeek, per Mac**: what can be removed safely on each Mac and how much space it gives back; tick and clean from Remote, or ask Claude
- **History**: reachability and CPU, GPU, memory, disk, network and disk-activity charts, from live to 1 month, with CSV export
- **Alerts**: CPU, temperature, memory pressure, disk full and a Mac going offline, with thresholds you set
- **Actions with the same safety checks as on the Mac**: quit a process or free a port, with confirmation, behind a separate *Allow actions* switch on each Mac
- **SSH and port tunnels** to a Mac, and **Mac groups** to organise a fleet
- **End-to-end encrypted** between your devices and your Macs; Remote keeps an activity log of what you did

| Overview | History | GPUPeek | MemoryPeek |
|---|---|---|---|
| <img src="docs/remote/overview.png" width="200" alt="MacPeek Remote overview"> | <img src="docs/remote/history.png" width="200" alt="Per-Mac history"> | <img src="docs/remote/gpupeek.png" width="200" alt="GPUPeek in Remote"> | <img src="docs/remote/memorypeek.png" width="200" alt="MemoryPeek in Remote"> |

### Plans
Every account starts on **Free**: no card and no end date.

| | **Free** | **Pro** | **Ultra** |
|---|---|---|---|
| Price | $0 | $6/month or $48/year | $12/month or $96/year |
| Macs | 3 | 7 included, then $1/month each | 7 included, then $2/month each |
| Reach | Local network | Local network | Local network and from anywhere (relay) |
| History in the console | Last 24 hours | 30 days | 30 days |
| Alerts | In the app | In the app and notifications | In the app and notifications |
| Alert destinations (email, Slack, Discord, webhook) | | 5 | 20 |
| Trend alerts (disk filling, memory creep, CPU above normal) | | ✓ | ✓ |
| Offline watch (alerts while every console is closed) | | | ✓ |
| SSH and port tunnels | | Local network | Local network and through the relay |

MacPeek itself stays free, open source and account-free; only the Remote console has plans. Prices are those in the
Remote plan as of November 2026 and may change. Details: [docs/remote.md](docs/remote.md) and [macpeekapp.com](https://www.macpeekapp.com).

## Contributing / License
See [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). Licensed under the [MIT License](LICENSE).

<p align="center">
  <a href="https://www.trymacapps.com" target="_blank" rel="noopener">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://www.trymacapps.com/badge-dark.png">
      <img src="https://www.trymacapps.com/badge.png" alt="Featured on TryMacApps" width="174" height="58">
    </picture>
  </a>
</p>
