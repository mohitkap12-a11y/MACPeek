# Changelog

All notable changes are documented here. Format based on [Keep a Changelog](https://keepachangelog.com/).

## [Unreleased]

## [2.7.0] - 2026-12-25
Incidents, runbooks from MacPeek Remote, and a CleanPeek that says what it can't remove.

### Added
- **Incidents** (shown in MacPeek Remote Pro and Ultra): what was running when something went wrong. Every 20 seconds
  MacPeek notes the busiest apps with their CPU and memory; when memory or swap runs out, the CPU is flat out, the Mac
  runs hot or draws far more power than usual, an app crashes, or the Mac restarts by itself, it keeps the 10 minutes
  before and 5 minutes after. A restart gets the reason from macOS's panic report, or is listed as "Stopped without
  shutting down". Recorded while Remote management is on and by `macpeek-agent`, kept on this Mac for 30 days (at most
  200). Settings ▸ History ▸ Incidents, `macpeek-agent set incidents` and `set crash-reports`. New reads
  `incidents.list`, `incidents.get` and `incidents.report` ([docs/incidents.md](docs/incidents.md)).
- **Runbooks** (MacPeek Remote Ultra): **Allow runbooks**, in Settings ▸ Remote Management ▸ Permissions and
  `sudo macpeek-agent set runbooks on`, lets your MacPeek Remote account run saved scripts on this Mac, on the local
  network or from anywhere. Off by default and needs Allow actions. Scripts run as you (for `macpeek-agent`, its user),
  never with administrator rights, with a time limit of up to 15 minutes, and only when they match the fingerprint
  confirmed in the console. While one runs, the menu-bar menu names it with **Stop Runbook**. Every run is in the
  activity log ([docs/remote.md](docs/remote.md#runbooks)).
- **CleanPeek finds what it can't remove while it scans.** Folders another account owns (an npm cache after a `sudo npm`),
  locked files and folders macOS won't open are listed apart, under **Can't be cleaned from here**, with the reason and a
  command to copy that changes it. They are not ticked and not counted as space you get back. **Check Again** scans
  again. CleanPeek still never uses administrator rights. `clean.report` items carry this as `blocked`.

### Changed
- **CleanPeek cleans what it can of a partly blocked folder.** It used to stop at the first file in a subfolder it could
  not remove; now everything else in it goes. Your own read-only folders, as in Go's module cache, are cleaned too.
- The label "Deleted" on an item is now **Deletes for good**: it says what a clean will do, not what has happened.

### Fixed
- **CleanPeek no longer says an item was deleted when most of it stayed.** An item that only partly went is now
  `partial` ("1 only partly removed"), counts only the space it freed, and stays in the list so the rest can be
  cleaned later. MacPeek Remote consoles from before this version show it as not removed.
- **Why files stayed, instead of "Quit the app and clean again".** When files belong to another user account (often
  left by a command run with sudo, as in an npm cache), CleanPeek says so and gives the `chown` command that makes them
  yours again; it never uses administrator rights itself. Files macOS won't let anyone remove are named as locked or
  protected. Only other errors suggest quitting an app.

## [2.6.1] - 2026-12-20
CleanPeek finishes every scan, even with nobody at the Mac; a Permissions list in Settings.

### Added
- **Settings ▸ General ▸ Permissions**: the macOS permissions MacPeek uses (Notifications, Full Disk Access and the
  admin installs helper), why each is needed, whether it is given (**Ready**), and a button to give it. It updates when
  you come back from System Settings. MacPeek uses no Accessibility, Screen Recording, Location, Microphone or Camera.

### Fixed
- **CleanPeek no longer gets stuck on a Mac running `macpeek-agent`.** A scan opened folders macOS guards with a
  permission prompt (Apple Music's cache, Downloads…); with nobody at the Mac to answer, the scan waited for ever and
  MacPeek Remote showed it scanning. Now:
  - Without Full Disk Access, CleanPeek never opens Downloads, Desktop, Documents, other apps' data, Mail or iPhone
    backups, so it never sets off a prompt. The report says so, with how to give Full Disk Access
    ([docs/agent.md](docs/agent.md#full-disk-access)).
  - Caches of Apple apps that hold personal data (Music, TV, Photos, Mail, Messages, Safari, Contacts, Calendar,
    Notes…) are never opened.
  - A folder that reads nothing for 90 seconds is skipped and listed as "did not answer"; the scan goes on. Big folders
    that keep reading are never cut off.
  - The home walk no longer crosses into other disks or network volumes, or opens cloud folders whose files are not
    downloaded.
- **Free space under `macpeek-agent`.** macOS doesn't tell a background service how much space it can free by itself,
  and answers 0. MacPeek took that as the real figure, so on an agent Mac:
  - the low-disk alert could say the disk was full;
  - a MacPeek Remote batch could decide nothing fits on the disk;
  - MacPeek Remote showed "Purgeable 0 B".

  A 0, or any figure below the space free right now, now counts as not reported: free space is used instead, and
  purgeable space is unknown rather than 0.
- **CleanPeek empties a ticked Trash last.** It used to empty the Trash in list order, before old installers, unused
  apps and your own files were moved there, so they stayed in the Trash and CleanPeek asked you to empty it. With the
  Trash ticked, everything the clean moves there is now deleted with it, the space shows as freed, and the confirmation
  says the Trash is emptied last. Without the Trash ticked, items still wait in the Trash as before.

### Changed
- **CleanPeek reads Downloads, Desktop and Documents only with Full Disk Access.** In 2.6.0 the app read them after
  macOS asked; now it leaves them alone without Full Disk Access, so no prompt ever appears (in the app or the agent).

## [2.6.0] - 2026-12-20
CleanPeek, a low-disk alert, admin installs for MacPeek Remote batches and a sleep notice for its offline watch.

### Added
- **CleanPeek: what can I delete safely to free up space?** A new Peek (next to DiskPeek) scans caches and logs,
  developer files (Xcode, simulators and runtimes, package-manager caches, stale `node_modules`/`.build`/`target`),
  installers, unused apps and the files apps left behind, iPhone backups and Mail attachments, large and old files and
  duplicates, and lists Docker and local models with a link to ContainerPeek and ModelPeek. Each item says what it is
  and why it is safe; safe items are ticked, your own files never are. It shows free space now and after cleaning.
  Caches and build files are deleted, everything else goes to the Trash, every path is checked again before removal,
  and every clean is logged. Optional weekly or monthly clean of safe items (off by default). Full Disk Access is
  optional. `CleanPeekKit`; see [docs/utilities/cleanpeek.md](docs/utilities/cleanpeek.md).
- **Low-disk alert**: the startup disk is almost full (below 10 GB by default), with how much CleanPeek can remove
  safely; the alert and its notification open CleanPeek. DiskPeek has a **Free up space…** button.
- **Remote: `clean.report`, `clean.history` (reads) and `clean.run` (action)**, so MacPeek Remote and Claude can see
  what can go on a Mac and clean chosen items. `clean.run` needs **Allow actions**, takes item ids from a recent scan
  and is recorded in the activity log. Older consoles do not receive the new alert kind (`AlertsRequest.generation`).
- **Version report for MacPeek Remote accounts.** A Mac you added to a MacPeek Remote account now tells the service,
  with its join request and each time it connects to the relay, which version of MacPeek (or `macpeek-agent`) runs,
  the macOS version, the chip family, the update channel and which Remote Management switches are on. General facts
  only, nothing that names the Mac or its person (`DeviceFacts`). Macs in no account send nothing. README and
  SECURITY.md say so.
- **Admin installs in MacPeek.app**, like `macpeek-agent`. MacPeek Remote batches can now install macOS updates, and
  Homebrew casks and global npm packages that need administrator rights, on a Mac running MacPeek. Nobody is at the Mac
  to type a password during a batch, so these used to fail. **Off by default**: Settings ▸ Remote Management ▸ Allow
  admin installs (needs Allow installs) registers a small helper bundled in MacPeek, which runs only after an
  administrator approves it in System Settings ▸ General ▸ Login Items. It runs a fixed list of commands, only for
  MacPeek signed by its developer and run by an administrator. Turning it off removes the helper. See
  [docs/admin-installs.md](docs/admin-installs.md).
- **Sleep notice for MacPeek Remote's offline watch.** With **Allow from anywhere** on, MacPeek and `macpeek-agent`
  tell the relay just before the Mac sleeps (`{"type":"sleep"}`), so an offline watch in MacPeek Remote (Ultra) stays
  quiet while a Mac is only asleep, unless the watch includes sleep. macOS is held for at most a second while it is
  sent. Older relays ignore it. `RelayClient.willSleep()`, `RelaySession.sendSleep()` and `SystemSleepWatcher` in
  `RemoteAgent`.

- **DiskPeek: Free up space…** on the startup-disk card opens CleanPeek. Settings ▸ Alerts has a switch and threshold
  (5, 10, 20 or 50 GB) for the low-disk alert.

### Changed
- The alerts screen names the Peek an alert opens from the catalog, so every Peek gets its own **Open …** button.
- `docs/architecture.md`: the non-goals now say MacPeek is not a "one-click optimizer" cleaner, rather than not a
  cleaner at all.

### Fixed
- **Allow admin installs** no longer says "macOS did not register MacPeek's admin helper: Operation not permitted" the
  first time. macOS answers that way when the helper is registered but still waits for an administrator's approval;
  MacPeek now opens System Settings ▸ General ▸ Login Items and shows *Waiting for an administrator*.

## [2.5.0] - 2026-12-16
### Changed
- Liquid Glass and Aurora now start at 25% transparency (they were 60% and 45%). Bento and Graphite stay solid. A
  transparency already set in Settings ▸ Appearance is kept.
- The MacPeek Remote row is gone from the bottom of the launcher. The introduction to Remote is still in
  Settings ▸ Remote Management.

## [2.4.0] - 2026-12-14
### Fixed
- **High CPU from the menu-bar item.** With a readout in the menu bar, MacPeek could sit near 95% of a core. macOS
  redrew the status item over and over, and each redraw measured and shaped all its text again. The item is now drawn once
  into an image, and MacPeek skips an update when nothing in the readout changed. Setting the appearance also no longer
  runs when it is already set.

## [2.3.0] - 2026-12-13
### Added
- **UpdatePeek installs updates.** **Check All** asks Software Update, Homebrew and npm at once; **Update** and **Update
  All** upgrade Homebrew formulae and apps and global npm packages as you; **Install…** and **Install All Recommended…**
  install macOS updates. Updates that need administrator rights (macOS updates, casks whose installer asks for a password,
  npm packages in a root-owned folder) use macOS's own password dialog, while Settings ▸ Updates ▸ **Install updates that
  need your password** is on (it is by default).
- `updates.snapshot`: what is out of date on a Mac, for MacPeek Remote's UpdatePeek and its fleet Updates page. Answers at
  once from the last check (at most an hour old) and checks in the background; a console may ask for a fresh check at most
  once a minute. Both MacPeek.app and `macpeek-agent` answer it. Older consoles don't ask.
- `softwareupdate --list` results carry each update's install label (`MacOSUpdate.label`).

## [2.2.0] - 2026-12-13
### Added
- **Admin installs** ([docs/admin-installs.md](docs/admin-installs.md)). `sudo macpeek-agent set admin-installs on` starts
  a small root helper, so MacPeek Remote batches can also install **macOS updates**, and **Homebrew casks** and **global npm
  packages** that need administrator rights. It runs only a fixed list of commands, for the installed `macpeek-agent`
  running as the agent's user, and reads its on/off switch from a file only root can write. Off by default; needs
  installs and actions on. `agent.capabilities` reports `adminInstallsAllowed`; older consoles ignore it.
- Batches have two new item kinds, `macOSUpdate` and `npmGlobal`, and Homebrew items can **upgrade** what is already
  installed (`upgrade`). Consoles send them only to Macs that report this version.
- **UpdatePeek**: *Update…* for Homebrew casks, and *Update as Administrator…* for npm packages npm couldn't update as you,
  with macOS's own password dialog.
- `PrivilegedOpsKit`: the tasks, their checks and exact commands, shared by the helper and UpdatePeek.

### Changed
- A cask that asks for `sudo` in a batch now says how to turn on admin installs instead of "Batches never use one".

## [2.1.0] - 2026-12-13
### Added
- **Version 2 device certificates** for MacPeek Remote's AI assistants ([docs/remote.md](docs/remote.md#certificates)):
  a device can carry its own access cap (read only, or view and act) and the Macs it may reach, both checked on this Mac
  for every request, in the MacPeek app and in `macpeek-agent`. `agent.capabilities` lists `device.v2` in a new
  `features` field. Version 1 certificates and older consoles are unchanged.
- `agent.capabilities` has a `services` field: whether the Mac runs MacPeek.app or `macpeek-agent`, its own Allow
  actions, installs, from anywhere and tunnels switches, macOS Remote Login, and history and alerts. MacPeek Remote shows
  them in a Mac's Services list. Older consoles ignore it.
- Bonjour adverts carry the Mac's key fingerprint (TXT `fp`), so MacPeek Remote finds a Mac by its key, not its name.

### Changed
- `macpeek-agent update` checks the version at `macpeekapp.com/agent/latest.json` instead of GitHub's rate-limited API,
  and the daily updater runs at a random minute.

### Fixed
- An update Sparkle had downloaded to install on quit no longer waits for weeks: MacPeek runs in the menu bar and is
  rarely quit, and Sparkle installs a waiting update before newer ones, so a Mac on 0.5.0 went to 0.6.0 before 2.0.0.
  MacPeek now installs it once the Mac is idle for 15 minutes (with no tunnel open), or right away from Check for
  Updates, then checks again for anything newer.
- `macpeek-agent` no longer listens on the local network while it is not in an account. Before, a logged-out agent kept
  the Mac's Bonjour name, so after moving the Mac back to MacPeek.app's Remote Management consoles reached the agent and
  could not connect until it was uninstalled.

## [2.0.0] - 2026-12-12
### Added
- **`macpeek-agent`, the headless agent for labs and fleets** ([docs/agent.md](docs/agent.md)). Install with
  `curl -fsSL https://macpeekapp.com/install.sh | sudo sh`, add the Mac with `sudo macpeek-agent login`. It runs the same
  agent core as Remote Management, from boot and with nobody logged in, as the installing admin (never root), with its own
  24-hour history and alerts. Commands: `login`, `logout`, `reset`, `status`, `config`, `set`, `start`, `stop`,
  `restart`, `logs`, `doctor`, `update`, `install`, `uninstall`. Releases now include `macpeek-agent-macos.tar.gz`,
  signed and notarized.

## [1.0.0] - 2026-12-12
### Added
- **Themes** (Settings ▸ Appearance): **Liquid Glass** (the default: light and translucent), **Bento** (warm paper, tile
  colours), **Aurora** (dark glass with gradient accents) and **Graphite** (solid, dense, dark). Each has its own accent
  set (Liquid Glass: Blue, Indigo, Teal, Green, Orange, Pink, Multicolour; Bento: Sky, Peach, Mint, Butter, Rose, Sage,
  Ink; Aurora: Pink→Cyan, Violet→Blue, Sunrise, Lagoon, Ember, Ice; Graphite: Teal, Amber, Lime, Sky, Coral, Mono) and a
  **Custom…** colour. Also: Mode (Auto, Light, Dark), what Liquid Glass and Bento use in Dark mode (their dark variant,
  Aurora or Graphite), Transparency from solid to clear, Density (compact, regular, roomy) and colour-blind-safe status
  colours (Okabe–Ito). Changes apply live to the popover, the Settings window and the menu bar.
- **Menu-bar looks**: Native, Accent, Capsule, Glow, Terminal, Traffic and Quiet, chosen in Settings ▸ Appearance or
  Menu Bar, with a **CPU trend line** after the CPU reading and **Menu bar follows app accent**.
- **A Settings window.** Settings now open in a window of their own (the launcher's gear, ⌘, or the icon's right-click
  menu), with a sidebar of panes like System Settings: General, Menu Bar, Utilities, Alerts, History, Processes, Remote
  Management, Updates and Privacy, and a search field that finds a pane by any setting in it. It follows MacPeek's theme
  in light and dark, remembers its size and place, and every setting that was in the popover is there, Remote
  Management's included. The popover no longer has a Settings screen; Alert settings and similar links open the window
  on the right pane.
- **Menu-bar customization** (Settings ▸ Menu Bar): presets, layout (label and value, value only, stacked), bar or ring
  meters, separators and spacing, text size, typeface and weight, colour (monochrome, warnings only, by load, or a custom
  colour), a choice of icons or none, and the readings in any order, with a live preview on a light and a dark menu bar.
  The right-click menu has **Customize Menu Bar…**. The previous "Show MacPeek's icon too" switch carries over.
- `docs/release-notes/v1.0.0.md`: the notes shown in the update window for 1.0.0 and its previews.
- CI: a **UI snapshots** workflow draws every Settings pane in light and dark, and the menu-bar styles, to PNGs with a
  debug build (`MacPeek --settings-snapshots <folder>`), for checking layout changes by eye.

### Changed
- Settings ▸ General's Theme picker moved to **Settings ▸ Appearance**; "System" is now "Auto".
- The menu-bar readout is drawn as one image in the chosen style, still sized for the widest value so it never moves.
- Settings ▸ Behavior is now **Settings ▸ Processes**.
- The README says MacPeek is tested on Apple silicon.
- GitHub releases open with the version's release notes, above the generated list of pull requests.
### Removed
- BatteryPeek from the utility catalog (it was listed as coming soon).
- The popover's Settings and Remote management screens (replaced by the Settings window).

## [0.6.0] - 2026-12-01
### Added
- **ModelPeek manages downloaded models.** It lists the models Ollama and LM Studio have on disk (size, parameters,
  quantization, whether loaded) and can **unload** a loaded model or **delete** one after a confirmation. Ollama is asked
  through its own API (`keep_alive: 0` to unload, `DELETE /api/delete`); LM Studio unloads through its server or `lms`,
  and a deleted LM Studio model's files are moved to the Trash, only from inside its models folder. A loaded model must
  be unloaded before it can be deleted, and each action re-reads the runner and refuses if the model changed.
- Remote: `models.library` (read) and `models.action` (action, needs **Allow actions**) do the same from MacPeek Remote.
- Batches report when each item started and finished, and for a failed item the last lines Homebrew or the container
  engine printed, so MacPeek Remote can show why it failed.
- **Batches from MacPeek Remote** (`BatchKit`, `batch.*` operations): with the new **Allow installs** switch on (off by
  default, needs Allow actions), devices of the Mac's account can install Homebrew formulae and casks, Ollama models and
  container images in one batch, on the local network or through the relay. Each item is checked first (tool missing,
  already installed, not enough memory or disk), runs as you without an administrator password, reports progress
  (Ollama downloads in percent), and is recorded in the activity log.

## [0.5.0] - 2026-11-28
### Changed
- **Visual refresh across every screen.** One accent colour everywhere (toggles, sliders, buttons and links no longer
  take the system accent), neutral utility icons, borderless header buttons, one card style, plain sentence-case
  section labels, tabular digits for live values, and readable secondary text (nothing below 11 pt). Empty states have
  one clear next action. Utilities is one grouped list, and Settings groups its sections with navigation rows
  (Theme moved into General, privacy detail folded away). Settings and Remote management now look the same with Dark as
  with System. The launcher's theme toggle is gone; Settings has the Theme picker.
- Deleting history asks for confirmation.
- - CI runs once per pull request, when it is marked **Ready for review** (and on later pushes), not on drafts.

### Added
- **Alerts**, on by default: a process stuck at high CPU (≥ 90 % of a core for 5 min), a process whose memory keeps
  growing (≥ 2 GB in 15 min without giving any back), memory pressure (critical at once, raised for 10 min), swap growing
  ≥ 2 GB in 30 min, network traffic ≥ 5 MB/s for 5 min, and a serious or critical thermal state. Each has its own switch
  and threshold (Settings ▸ Alerts); one alert per episode, not repeated within an hour. Alerts appear in Notification
  Center, with **Don't Alert About This App** for process alerts, and under a new bell in the launcher (the last 50 are
  kept). See docs/alerts-and-history.md.
- **Menu-bar readout**, off by default (Settings ▸ Menu bar): CPU, memory, network ↓↑, GPU and temperature next to the icon
  or instead of it, in a readable 12 pt monospaced-digit font, orange and red when they need attention.
- **24-hour history**, on by default: CPU, memory (with pressure), swap, network, GPU, temperature and power, averaged into
  10-second points for the last hour and one-minute points for the day, kept in
  `~/Library/Application Support/MacPeek/vitals-history.json`. A chart button in the launcher opens 1, 6 and 24-hour charts.
- **Temperatures, fans and power** in CPUPeek (hottest and average per part of the chip, every sensor on request, fan speed
  in its range, whole-Mac power) and GPUPeek (GPU and Neural Engine). Apple silicon temperatures come from the HID event
  system, fans and power from the SMC (read-only), Intel temperatures from the SMC; all undocumented interfaces loaded at
  run time.
- **App helpers grouped** in CPUPeek and ProcessPeek (Settings ▸ Behavior ▸ Group app helper processes, on by default):
  Chrome, Brave, Edge, Chromium, Vivaldi, Opera, Arc, Firefox, WebKit's helpers and any "<App> Helper" process listed under
  their app, with where the browser shows which tab is busy.
- **Hidden icon**: the first launch opens MacPeek; when macOS hides its icon (a full menu bar, the notch) a window says so,
  how to make room (including Ice) and opens MacPeek, at most once a week. Launching MacPeek again opens it under its icon,
  or in a window when the icon is hidden.
- **Remote management**: `sensors.snapshot`, `vitals.history` (the Mac's own 24-hour history) and `alerts.recent` (the
  alerts the Mac raised) for MacPeek Remote. All three are reads; history and alerts are unavailable while the person has
  them off.

### Fixed
- The launcher's CPU, Memory and GPU rings now show the same reading as the menu-bar readout while it shows that
  metric. They used to take their own reading a moment apart, so the two could differ by a point or two (CPU 11 % in the
  menu bar, 12 % in the ring).
- **Remote management: a Mac set up from another Mac gets its own identity.** Migration Assistant and Time Machine
  restores copied the old Mac's Remote management key, so MacPeek Remote saw both Macs as one and adding the new one
  only refreshed the old one's entry. The key is now tied to the Mac's hardware: a copied key is replaced at launch,
  the copied account membership is dropped, and a notification asks to add this Mac to the account again. Existing
  Macs keep their key.

## [0.4.1] - 2026-11-21
### Added
- **Remote management: tunnels.** A new **Allow tunnels** switch, off by default (Off, SSH only, SSH and chosen
  ports, any port), lets devices of the Mac's MacPeek Remote account with View and act reach a port on this Mac's own
  127.0.0.1, such as its SSH server or a dev server, end-to-end encrypted, on the local network or (with MacPeek Remote
  Pro) through the relay. Open tunnels are listed in Settings and the menu-bar icon's right-click menu with Close, and
  each one is recorded in the activity log with its bytes and duration.
- **Remote management: the user name for SSH.** `device.info` also reports the short name of the person MacPeek runs
  as (for example `asha`), only to the consoles of the Mac's account, so MacPeek Remote can open `ssh asha@…` to this
  Mac. Older consoles ignore it.

### Changed
- **Tunnels close when access drops.** Lowering the account's access to View only, or narrowing Allow tunnels, closes
  the tunnels already open. After connecting to the port, the Mac checks Allow tunnels and the device's role again.

### Fixed
- **Tunnels through the relay.** A console connected through the relay was told the Mac allows no tunnels, so MacPeek
  Remote said tunnels were off. What Allow tunnels allows is now reported on every route.
  
## [0.4.0] - 2026-11-17
### Added
- **Preview builds.** A Mac opted in with `defaults write app.macpeek.MacPeek receivePreviewBuilds -bool YES` reads a
  preview update feed and is offered `vX.Y.Z-beta.N` releases before everyone else; Settings ▸ Updates then shows
  **Preview builds** with **Back to stable**. Everyone else sees no change. See docs/release.md, "Preview builds".

### Changed
- The bundle's build number (`CFBundleVersion`) is now hyphen-free (`0.4.0-beta.1` → `0.4.0b1`), so Sparkle orders
  previews before their release.

## [0.3.3] - 2026-11-15
### Added
- **An introduction to MacPeek Remote.** A row at the bottom of the launcher opens a window with four pictures of the
  console and a **Get MacPeek Remote** button that opens remote.macpeekapp.com. The window also opens by itself once
  after this update; **Remind Me Later** (or closing it) brings it back in a week, and **Never show this again** or
  following the link stops that. The pictures are in the app: nothing is fetched or sent.
- **Remote management: container images.** The remote agent lists the Docker engine's images (`containers.images`, a
  read, with which containers use each) and, when **Allow actions** is on, deletes an image or one of its tags
  (`images.remove`) and starts a container from an image (`containers.run`). Deleting is `docker image rm` (never
  forced; Docker refuses an image a container uses). Running is `docker run --detach --pull never` with only an optional
  name and published ports, bound to `127.0.0.1` unless the person chose to expose them to the network: no volumes,
  environment, privileges or command override. Pulling and loading images are not offered.
- **Remote management: Add to my account.** The only way to add a Mac to MacPeek Remote: sign in to your account in the
  browser from MacPeek, approve the Mac in MacPeek Remote on your main Mac, and it joins with View and act and **Allow
  from anywhere** on (and says so). Actions still need **Allow actions**.
- **Remote management: Allow from anywhere.** The account's devices reach the Mac from any network through MacPeek's
  end-to-end encrypted relay, without opening a port.
- **Remote agent**: a new read, `disk.io`, returns how many bytes the drive behind each volume has read and written
  (from its block-storage driver's statistics in the I/O Registry). MacPeek Remote uses it to show an external
  drive's own read and write speed instead of the total for every disk.

### Fixed
- **USBPeek and the remote agent**: Bluetooth devices whose battery level system_profiler leaves out (macOS's Bluetooth
  menu still shows one) now get it from the I/O registry (`ioreg -k BatteryPercent`), by product name. Battery keys
  other than `device_batteryLevelMain`/`Left`/`Right`/`Case` are read too.

### Removed
- **Remote management: pairing with a code.** The one-time code, the four words, consoles paired one by one, "Move this
  Mac to your account" and "Undo move" are gone: a Mac is reachable only by the devices of the account it was added to.

### Changed
- **Remote agent**: GPUPeek replies now carry Metal's facts about the GPU (family, memory the GPU may use), so the
  console can show GPU memory as a share of what the GPU may use.

## [0.3.2] - 2026-11-09
### Added
- **GPUPeek on the launcher**: a GPU ring tile between CPU and Memory (GPU busy, with GPU memory in use). With four
  rings the launcher shows compact tiles in one row. The GPUPeek screen now follows CPUPeek's layout: rings for GPU
  memory, GPU busy and the Neural Engine, a chart since opened, details including Metal's GPU family and the memory the
  GPU may use, power bars and the processes using the GPU.
- **ContainerPeek**: answers "Which containers and VMs are running, and what are they costing me?" Docker and Podman
  containers (with the Docker context: Docker Desktop, OrbStack, Colima, Rancher Desktop) with published ports, Compose
  project, CPU and memory; Start, Stop, Restart, Pause, Resume and Remove after re-checking the container (Remove never
  deletes volumes or images); the last 200 log lines on request; Lima, Colima, Tart and Parallels VMs; and the hypervisor
  processes on the Mac with their CPU and memory. See [docs/utilities/containerpeek.md](docs/utilities/containerpeek.md).
- **GPUPeek**: GPU load, renderer/tiler use and GPU memory as the driver reports them, processes using the GPU with their
  share of GPU time, and on Apple silicon the CPU, GPU and Neural Engine power from macOS's energy counters (IOReport,
  loaded only if present). macOS reports no Neural Engine utilization without administrator rights, so its power is shown
  and labelled as such. See [docs/utilities/gpupeek.md](docs/utilities/gpupeek.md).
- **ModelPeek**: Ollama, LM Studio, MLX, llama.cpp and llamafile runners, the models they have loaded (from Ollama's and
  LM Studio's APIs on 127.0.0.1, or the runner's model argument), and the memory, CPU and GPU each runner uses. Command
  lines are never kept beyond the model argument. See [docs/utilities/modelpeek.md](docs/utilities/modelpeek.md).
- **NetPeek**: system proxy settings, VPN services and their status, Tailscale state (exit node, peers, health) and
  remembered Wi-Fi networks, with plain-language notes on how each can change what works.
- **DNSPeek**: `/etc/hosts` entries and `/etc/resolver/*` files, and a note next to a lookup when one of them applies to
  the name.
- **USBPeek**: Bluetooth devices with their battery levels (left, right and case for AirPods), low batteries highlighted.
- **ProcessPeek**: the full parent chain, the launchd job or app that started a process (and whether launchd keeps it
  alive), its open files on request, and a "Safe to end?" assessment with reasons.
- **Remote management**: `network.extras`, `dns.overrides`, `bluetooth.devices`, `processes.origin`,
  `processes.openFiles`, `containers.snapshot`, `gpu.snapshot`, `models.snapshot` and the `containers.action` action
  (gated like the other actions). See [docs/remote.md](docs/remote.md).
- **Remote management: accounts (protocol version 2).** A MacPeek Remote console signed in to an account can pair this
  Mac into the account, so every device of that account can connect, with the access chosen at the Mac (the code and
  four words are unchanged, and the Mac says the pairing adds it to an account). Consoles paired before keep working and
  can offer "Move this Mac to your account", which the Mac announces and lets you undo. Devices removed from the
  account are refused as soon as one of its consoles hands the Mac the account's signed revocation list. Settings shows
  the account, its devices, **Undo move** and **Remove from account**. MacPeek itself still needs no account.
- **Remote management**: `dns.configuration` (the resolvers macOS is using) and `dns.probe` (ask one DNS server for a
  name) for MacPeek Remote's DNSPeek view. The Mac only asks servers in its own configuration, and only for a valid host
  name, so a console cannot use it to send queries anywhere else.
- Shared `LooseJSON`, `ExecutableLocator` and `ByteSizeText` (MacPeekCore) for reading other tools' JSON and sizes.
### Changed
- `docs/remote.md` documents protocol version 2: workspace keys and certificate chains, signed revocation lists, the
  Mac's claim and the workspace roles (`owner`, `admin`, `operator`, `viewer`).
- CI and the release workflow run on macOS 15 runners (GitHub retired the macOS 14 image on November 2, 2026).
- `Package.resolved` is no longer tracked.
### Fixed
- **Remote management: pairing and connections hardened.** Every connection now shares one attempt limit against the
  code on screen, so connections opened before a code was withdrawn can no longer keep guessing. A cancelled pairing is
  never confirmed, a pairing finishes exactly once when the console's confirmation and the decision on the Mac arrive
  together, a connection closed while a request ran (revoked, turned off) is not reopened and gets no answer, and
  switching Remote management off right after on no longer leaves a listener running.
### Upgrading
- No new permissions or entitlements. Remote management stays off unless you turn it on, and consoles paired with 0.3.0
  or 0.3.1 keep working.

## [0.3.1] - 2026-10-27
Built from the same commit as 0.3.0; no code changes.

## [0.3.0] - 2026-10-27
### Added
- **MemoryPeek**: answers "Is my Mac actually running out of memory?" It leads with memory pressure (Normal, Warning,
  Critical) and a plain-language reading, then shows how memory is split (app memory, wired, compressed, cached files, free),
  how much has been moved to disk (swap), and the 15 processes with the largest memory footprint (the figure Activity Monitor
  shows). Reads only while its screen is open; the launcher shows the current pressure. It never "frees" memory.
- **CPUPeek**: answers "What is making my Mac slow or hot right now?" Overall and per-core CPU use, the chip and its
  performance/efficiency cores, load average, macOS's thermal state, and the 20 busiest processes over the last interval
  (100 % = one core, as in Activity Monitor). Sampled only while its screen is open, and labelled as sampled; the launcher
  shows the load average, or "Running hot".
- **DiskPeek: Storage.** DiskPeek now also shows each local drive's capacity and available space, including how much of it is
  space macOS frees by itself, with a "Low space" badge under 10 %. Network drives are skipped. It never scans your folders.
- Shared `SystemProcessUsageReader`, `ProcessCounterSampler`, `CancellationFlag` and `ByteCountText` (MacPeekCore): one
  libproc scan (CPU time, memory footprint, disk I/O, with process names cached), one set of sampling rules and one byte
  formatter for DiskPeek, MemoryPeek, CPUPeek and ProcessPeek. No new permissions or entitlements.
- The data models in MacPeekCore and every `<Name>Kit` (snapshots, rows, reports and their enums, plus process-termination
  targets and results) are now `Codable`, so they can be saved or sent as JSON. Readers, services, parsers and formatters
  are unchanged, and nothing is encoded or sent anywhere by MacPeek itself.
- `DeviceInfo` and `SystemDeviceInfoReader` (MacPeekCore): computer name, Bonjour name, model identifier, macOS version
  and boot time (uptime), with `UptimeText` for labels like "6d 4h". Read-only, no permission.
- Network throughput (NetPeekKit): `SystemInterfaceCountersReader` reads per-interface byte counters with `getifaddrs` and
  `TrafficSampler` turns consecutive readings into download and upload rates. Totals leave out loopback, VPN tunnels and
  Apple's peer-to-peer interfaces, and a 32-bit counter wrap is handled. Not yet shown in the app.
- `MemoryStats.swapTotalBytes`: the swap space macOS has set aside, next to the amount used.
- **Remote management** (Settings → Remote management), **off by default**, for the upcoming MacPeek Remote console.
  When turned on, MacPeek listens on the local network and advertises itself over Bonjour; while off, nothing listens or
  connects. Consoles must be paired on the Mac with a one-time code and four words compared on both screens, every
  connection is end-to-end encrypted and checked against the paired key, actions need a separate **Allow actions**
  switch and a "View and act" pairing, and every action and pairing change is recorded in an activity log. A dot on the
  menu-bar icon shows while it is on. New UI-free targets `RemoteCrypto`, `RemoteProtocol` and `RemoteAgent`, tested on
  Linux; the protocol is documented in `docs/remote.md`. The app asks for local network access the first time it is
  turned on (`NSLocalNetworkUsageDescription`).
- Dependabot for SwiftPM and GitHub Actions.
### Changed
- **New launcher and look.** CPU, Memory and Disk rings across the top (CPU in use and load, memory in use, startup disk
  used and free), then every other enabled utility as a row with its summary (and the search field). New dark and light colours, a sun/moon
  button in the launcher to switch between them, and a taller popover (380 x 640). The rings update live at the refresh
  interval while the launcher is on screen (CPU from consecutive readings) and stop when you open a utility or close the
  menu; the last readings stay on screen until new ones arrive.
- CPUPeek, MemoryPeek and DiskPeek follow the refresh interval in Settings, down to 1 second, and show values almost at
  once: the second sample follows the first after 0.4 s instead of a full interval.
- **CPUPeek, MemoryPeek and DiskPeek redesigned**: rings and gauges, a "since opened" history chart, per-core bars, a
  memory pressure gauge and colour bar, and a startup-disk card with live read/write rates and capacity.
- DiskPeek and ProcessPeek format sizes with the shared formatter (one decimal below 100, e.g. ProcessPeek now shows "23.4 MB"
  where it showed "23 MB").
- CI actions updated: `actions/checkout` 4 to 7, `softprops/action-gh-release` 2 to 3.
### Fixed
- DiskPeek no longer reports a long-running process that could not be read in the previous sample as if its whole lifetime
  of disk I/O happened in one interval; it starts a new baseline instead.

## [0.2.2] - 2026-10-17
### Added
- **Support MacPeek.** A new Support screen (heart button in the launcher footer, and a link in About) with the GitHub Sponsors
  and PayPal links from the website. Optional; links only open in your browser when you click them.
### Changed
- Softer popover background in light mode.
- Release docs and workflow messages: the website deploy hook is now a Cloudflare Workers Builds hook.

## [0.2.1] - 2026-10-13
### Fixed
- **ProcessPeek now updates live.** The process list, search results and the opened process (including its listening ports)
  were read only when the screen opened or on manual refresh, so they went stale. They now refresh every
  **Settings → Refresh every** seconds while ProcessPeek is on screen, without a loading flash, and stop when you leave it.

## [0.2.0] - 2026-10-13
### Added
- **In-app updates.** MacPeek can now update itself (using [Sparkle](https://sparkle-project.org)). About once a day it asks
  GitHub whether a newer release exists, and **Settings → Updates → Check for Updates…** checks on demand. Automatic
  checks are on by default and can be switched off in Settings. Updates are verified with an EdDSA signature and Apple's
  code signature before they are installed; nothing about you or your Mac is sent beyond an ordinary web request.
  Sparkle is MacPeek's only third-party dependency. Builds without an update key (`swift run`, local builds) run with
  updates switched off.
- The release workflow signs each DMG with the update key and publishes an `appcast.xml` feed next to the DMG.
### Changed
- README, SECURITY, About and Settings now describe the daily update check alongside the checks you start yourself.
- `docs/release.md` is now a full release runbook: one-time signing and notarization setup, Sparkle keys, every-release
  steps and troubleshooting.
### Upgrading
- 0.1.0 has no updater, so install 0.2.0 by downloading it once; from then on MacPeek can offer later releases itself.

## [0.1.0] - 2026-10-13
First public release: a signed, notarized menu-bar app with PortPeek, FileLockPeek, ProcessPeek, DiskPeek, EnvPeek, NetPeek,
DNSPeek, DisplayPeek, USBPeek, SleepPeek, SoundPeek and UpdatePeek. The detailed entries below were collected before release.

### Added
- **SoundPeek**: audio input/output devices with the current defaults, connection type, sample rate, channels and the volume
  and mute state each device exposes (anything else reads "Not reported"). Updates when devices are plugged in or out while
  open. Set a default device; on the default output device, move a volume slider and mute it where the device allows it. Shows a message only when a change fails. Never
  opens an audio stream, so no Microphone prompt.
- **UpdatePeek**: macOS version and build; the macOS updates macOS itself lists (read from its own Software Update record, shown
  on the launcher too) or, when you press Check now, that `softwareupdate --list` reports (asks Apple's update servers); a
  prominent button to open Software Update; and, on request, the packages Homebrew reports as outdated (read-only, no
  `brew update`) and the global npm packages `npm outdated -g` reports (asks the npm registry). Each Homebrew and npm package has
  a copyable upgrade command, and npm packages have an **Update** button that asks you to confirm and then runs
  `npm install -g <name>@latest` (never elevated, never cancelled halfway; when npm lacks permission, the row offers the same command with `sudo` to copy into Terminal). Never installs macOS or Homebrew updates.
- Shared `SystemSettingsPane` (MacPeekCore): System Settings deep links with ordered fallbacks.
- **NetPeek**: active interface, IPv4/IPv6 addresses, router and DNS servers, Wi-Fi signal/noise/channel/standard/link rate
  (macOS hides the network name without Location access, and NetPeek says so), and, only when you press Run checks, pings
  to your router and DNS servers. Measured facts are labelled apart from inference.
- **DNSPeek**: the DNS servers macOS uses (from `scutil --dns`), search domains, per-domain, multicast and scoped resolvers,
  and, only when you press Run lookup, a lookup through macOS plus a direct query to each server. Read-only.
- **ProcessPeek: Kill Process** with the same safe flow as PortPeek and FileLockPeek: confirm, re-check name and kernel start
  time (a reused PID is never signalled), SIGTERM, verify exit, then an explicit Force Kill. Ending `loginwindow` or the user
  `launchd` always asks first. Protected processes cannot be killed.
- **ProcessPeek**: a searchable process list; open a process for its path, parent, user, start time, CPU and memory,
  command line, listening ports and children (jump between them). Read-only; the command line is read only on request.
- **DiskPeek**: per-process disk read/write rates and totals, sampled with `proc_pid_rusage` only while its screen is
  open and always labelled as sampled. Other users' processes are counted but not shown.
- **EnvPeek**: search environment variables, inspect PATH entry by entry, copy `NAME=value`. Sources are always
  labelled (MacPeek's own environment, or one process by PID via `sysctl KERN_PROCARGS2`). Credential-looking values
  are hidden until revealed; nothing is logged or stored.
- **DisplayPeek**: each connected display's panel resolution, "looks like" resolution, refresh rate, scaling and the
  other details macOS reports, with one-click copy (serial numbers excluded). Reads only while its screen is open.
- **USBPeek**: connected USB devices as a tree by bus (vendor, vendor:product ID, negotiated link speed, declared USB
  version, class) plus Thunderbolt / USB4 port status. Read from `ioreg` because `system_profiler SPUSBDataType` returned
  nothing on a Mac with devices attached. Serial numbers are never read.
- **SleepPeek**: what is keeping the Mac awake (assertions and the processes behind them), macOS's own "prevented by"
  summary, and, on request, recent sleep/wake events. Read-only; every statement is labelled verified or inference.
- `scripts/capture-fixtures.sh`: no longer hangs on the streaming `pmset -g assertionslog`; every capture has a time limit.
- **FileLockPeek**: choose (or drop, or paste) a file or folder and see which of your processes have it open, locked,
  as their working directory, as their executable or memory-mapped; copy PID/path, reveal in Finder, and optionally end a
  holder through the shared safe-termination service. Scans only on request; folder scans are recursive.
### Changed
- Shared `Banner`, `KillConfirmationView` and `LsofEscape` moved out of PortPeek so utilities reuse them.

### Changed
- **Rebrand: PortPeek is now a utility inside MacPeek** — a menu-bar app hosting a family of small utilities.
  Bundle ID `app.macpeek.MacPeek`, `MacPeek-x.y.z.dmg`, `SHA256SUMS`.
- Shared `ProcessTerminationService` (MacPeekCore) replaces PortPeek-specific kill logic; PortPeek uses it through a
  `TerminationResource`. Behavior and safety guarantees unchanged.
### Added
- MacPeek shell: launcher with search, utility router, **Manage utilities** screen (description, what each utility reads,
  permissions, on/off switch; disabled utilities do no work), settings, about, shared native UI components.
- `UtilityCatalog` listing all planned utilities (Display, USB, Net, Battery, Sleep, FileLock, Process, Disk, Env, DNS
  shown as "Coming soon").
- `scripts/capture-fixtures.sh` to capture real, masked macOS command output for parser fixtures.
- Docs: architecture, development, release, per-utility pages; new-utility issue template.

### Added (earlier, PortPeek)
- Menu-bar app with searchable list of listening TCP/UDP ports (IPv4 + IPv6).
- Safe termination: re-scan, identity revalidation (PID-reuse guard), SIGTERM, exit + port-release
  verification, explicit force-kill step.
- Settings: launch at login, refresh interval, confirm-before-kill, notifications, appearance.
- Unit and integration tests with deterministic lsof fixtures.
- Packaging scripts and CI/release workflows (sign, notarize, DMG, checksum).
