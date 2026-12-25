# macpeek-agent: the headless agent for labs and fleets

MacPeek Remote reaches a Mac through an **agent**. There are two ways to run it:

| | MacPeek app (Remote Management) | `macpeek-agent` (service) |
|---|---|---|
| Install | Download MacPeek, Settings ▸ Remote Management | `curl -fsSL https://macpeekapp.com/install.sh \| sudo sh` |
| Add to an account | **Add to my account…** in Settings | `sudo macpeek-agent login` (prints a link) |
| Runs | while someone is logged in and MacPeek is open | from boot, at the login window, with nobody logged in |
| Runs as | the logged-in user | the admin who installed it (a LaunchDaemon with `UserName`), never root |
| Identity key | login Keychain | `/Library/Application Support/MacPeek Agent/identity.json` (0600) |
| Menu bar, Peeks UI | yes | none |
| Admin installs (off by default) | **Allow admin installs** in Settings, approved by an administrator in System Settings | `sudo macpeek-agent set admin-installs on` |
| Best for | your own Macs | labs, build farms, shared and headless Macs, scripted rollouts |

Both run the same agent core (`RemoteAgent`), speak the same protocol ([remote.md](remote.md)) and join an account the
same way: the Mac asks, its person signs in on the web and chooses **Add**, and a console holding the account's keys
approves. Nothing about the trust model changes. Use one or the other on a Mac, not both (it would show up twice;
`macpeek-agent doctor` warns).

## Install

```sh
curl -fsSL https://macpeekapp.com/install.sh | sudo sh
sudo macpeek-agent login
```

The installer downloads `macpeek-agent-macos.tar.gz` from the latest GitHub release, checks its SHA-256 and its
Developer ID signature (team `8FD8P82XPG`), installs `/usr/local/bin/macpeek-agent`, and registers the launchd job for
the admin who ran `sudo`. Options (after `sh -s --`): `--user NAME`, `--name "Lab 3 · Bench 12"`, `--version 1.2.0`,
`--no-start`, `--update`, `--uninstall`, `--purge`.

`login` prints a link. Open it on any device, sign in and choose **Add**, then approve the Mac in MacPeek Remote; the
console lists agent Macs under **Waiting to join** with **Approve all** for a lab's worth at once. The request lasts 30
minutes.

## Commands

| Command | What it does |
|---|---|
| `sudo macpeek-agent login [--name NAME]` | Add this Mac to an account |
| `sudo macpeek-agent logout` | Leave the account |
| `sudo macpeek-agent reset` | Leave and make a new identity key |
| `macpeek-agent status [--json]` | Service, account, network and relay |
| `macpeek-agent config [--json]` | Settings |
| `sudo macpeek-agent set KEY VALUE` | Change a setting (below) |
| `sudo macpeek-agent start` / `stop` / `restart` | The launchd job (`stop` lasts across reboots until `start`) |
| `macpeek-agent logs [-f] [-n N]` | `/Library/Logs/MacPeek Agent/agent.log` |
| `macpeek-agent doctor [--json]` | Checks the installation and says what to fix |
| `sudo macpeek-agent update [--check]` | Install the latest release |
| `sudo macpeek-agent install [--user U]` | Register the job (the installer does this) |
| `sudo macpeek-agent uninstall [--purge]` | Remove the job (`--purge`: binary, key, settings, history and logs) |

Exit codes: 0 ok, 1 failed, 3 `status` when not running, 64 usage, 77 needs sudo, 130 cancelled.

## Settings

Same switches as the app's Remote Management, same defaults: everything that changes the Mac is off.

| Key | Values | Default |
|---|---|---|
| `name` | up to 64 characters | the Mac's name |
| `actions` | on / off | off |
| `installs` | on / off (needs `actions`) | off |
| `runbooks` | on / off (needs `actions`): saved scripts from the account's devices, run as the agent's user ([remote.md](remote.md#runbooks)) | off |
| `admin-installs` | on / off (needs `installs`): macOS updates, and casks and npm packages that need admin rights ([admin-installs.md](admin-installs.md)) | off |
| `anywhere` | on / off: the relay, Ultra | on |
| `tunnels` | off / ssh / any / `22,3000,…` | off |
| `role` | view / act: the most the account's devices may do | act |
| `history` | on / off: 24 h of vitals for the History tab | on |
| `alerts` | on / off: default alert rules | on |
| `incidents` | on / off: what was running when memory ran out, an app crashed or the Mac restarted by itself ([incidents.md](incidents.md)) | on |
| `crash-reports` | on / off (needs `incidents`): the reason from macOS's crash and panic reports | on |
| `auto-update` | on / off: daily, from a root job `app.macpeek.agent.updater` | on |

Settings are in `agent.json` and apply within five seconds; `name` and `role` restart the agent.

## Full Disk Access

The agent runs with nobody at the Mac, so it must never set off one of macOS's permission prompts: a prompt nobody
answers holds the read open for ever. Without Full Disk Access, CleanPeek in the agent leaves the folders macOS guards
(Downloads, Desktop, Documents, other apps' data, Mail, iPhone backups) alone, and its report says so. To have CleanPeek
look there too, give the agent Full Disk Access once on that Mac:

1. System Settings ▸ Privacy & Security ▸ Full Disk Access ▸ **+**.
2. Press ⌘⇧G, enter `/usr/local/bin/macpeek-agent`, and add it.
3. Restart the agent: `sudo macpeek-agent restart`.

Macs managed with MDM can get it from a Privacy Preferences Policy Control profile (`SystemPolicyAllFiles` for
`/usr/local/bin/macpeek-agent`) instead, with nobody at the Mac. macOS does not let a program grant it to itself.

## Files

| Path | What |
|---|---|
| `/usr/local/bin/macpeek-agent` | the command and the daemon |
| `/Library/LaunchDaemons/app.macpeek.agent.plist` | runs `macpeek-agent run` at boot as the installing admin |
| `/Library/LaunchDaemons/app.macpeek.agent.updater.plist` | daily `macpeek-agent update --auto` (only while auto-update is on) |
| `/Library/Application Support/MacPeek Agent/` | `identity.json`, `agent.json`, `workspace.json`, `activity-log.json`, `history.json`, `alerts.json`, `incidents/`, `status.json` (0700, owned by the agent's user) |
| `/Library/Logs/MacPeek Agent/agent.log` | the log |
| `/Library/LaunchDaemons/app.macpeek.agent.admin.plist` | the root helper `macpeek-agent admin-helper` (only while admin installs are on) |
| `/Library/Application Support/MacPeek Agent Admin/policy.json` | admin installs on/off and the agent's user (0644, owned by root) |
| `/var/run/app.macpeek.agent.admin.sock` | the root helper's socket (0600, the agent's user) |

`MACPEEK_AGENT_HOME` moves the data and log folders (development). `MACPEEK_API_URL` points it at another service.

## Security notes

- **No root at run time.** The daemon runs as the admin who installed it, so actions, installs and tunnels have that
  user's rights, the same as MacPeek's own Remote Management. Root is used only by the CLI to manage the launchd job,
  by the daily updater and, only while `admin-installs` is on, by the admin helper, which runs a fixed list of tasks and
  nothing else ([admin-installs.md](admin-installs.md)).
- **Cloned images.** The key is bound to the hardware UUID. A master image deployed to many Macs gives each Mac its own
  key on first start and drops the copied account: run `login` on each (or after imaging).
- **Updates**: the version check reads `https://macpeekapp.com/agent/latest.json` (Cloudflare, rebuilt on each stable
  release), not GitHub's rate-limited API; the download itself is this repository's release. Updates come only from this repository's releases and must carry the team's Developer ID signature.
- **Local network.** The agent listens only while the Mac is in an account (`status` shows `idle: not in an account`
  otherwise), so a logged-out agent never takes the Mac's name from MacPeek.app. Daemons are not asked for Local Network permission. Allow incoming connections to
  `macpeek-agent` if the application firewall is on.

## Developing

```sh
swift build --product macpeek-agent
MACPEEK_AGENT_HOME=/tmp/agent .build/debug/macpeek-agent run      # the daemon, in the foreground
scripts/build-agent.sh 1.2.0                                       # release build into dist/
```

The logic is in `Sources/AgentServiceKit` (tested on Linux: `swift test --filter AgentServiceKitTests`), the macOS
parts in `Sources/MacPeekAgent`.
