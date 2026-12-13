# Admin installs

Some installs need administrator rights: macOS updates, Homebrew casks whose `.pkg` installer runs `sudo`, and global
npm packages when Node's global folder belongs to root (Node from nodejs.org). MacPeek handles them in two places, with
the same code (`PrivilegedOpsKit`):

| Where | Who approves | How |
|---|---|---|
| **MacPeek Remote batches** on a Mac running `macpeek-agent` | the Mac's admin, once: `sudo macpeek-agent set admin-installs on` | a root helper, `macpeek-agent admin-helper` |
| **UpdatePeek** in MacPeek.app | the person at the Mac, each time | macOS's own password dialog (`do shell script … with administrator privileges`) |

MacPeek.app's Remote Management never runs anything as administrator: nobody is at the Mac to approve it.

## What can run

Only these tasks, each a fixed command built from a checked name (`AdminValidation`), run directly (no shell) with its
own environment:

| Task | Command | Runs as |
|---|---|---|
| macOS update | `softwareupdate --install <label> --agree-to-license`, or `--recommended` for every recommended update (item name `*recommended`) | root |
| npm package | `npm install --global <name>@latest` (the npm in `/opt/homebrew/bin` or `/usr/local/bin`) | root |
| Homebrew cask | `brew install\|upgrade --cask <name>` | the agent's user, with `sudo` allowed for this one command (below) |

A batch item goes to the helper only when it needs to: a cask or npm package is first installed as the agent's user,
and goes to the helper only if that fails for lack of rights. A macOS update always goes to the helper.

**Homebrew casks.** Homebrew refuses to run as root, and a cask's installer calls `sudo` itself, through `/usr/bin/env`,
so no narrow sudoers rule covers it. While one cask installs, the helper writes `/etc/sudoers.d/zz-macpeek-agent-admin`
(`<user> ALL=(root) NOPASSWD: SETENV: ALL`, checked with `visudo` first), runs Homebrew as the user, then removes the file
and forgets the user's cached `sudo` timestamp (`sudo -K`), whether the install worked or not. The helper also removes a
leftover file whenever it starts. While the file exists, any program of that user could use `sudo`: the window is as
long as one install, which runs that cask's installer as root anyway.

**macOS updates on Apple silicon.** macOS asks a volume owner's password for macOS updates themselves, even for root;
the helper reports that and the update is installed in System Settings ▸ Software Update instead. Other updates (Safari,
Command Line Tools, security data) install as root.

## The helper (`macpeek-agent`)

- **Off by default, and only switched at the Mac.** `sudo macpeek-agent set admin-installs on` writes
  `/Library/Application Support/MacPeek Agent Admin/policy.json` (owned by root, 0644) and loads the launchd job
  `app.macpeek.agent.admin`. `off` unloads it and removes the job, socket and any sudo window. The helper reads the
  policy file again for every task, and trusts it only if root owns it and nobody else can write it, so a program running
  as the agent's user cannot turn admin installs on by editing `agent.json` (which that user owns).
- **Needs installs and actions too**, and a console that may act. Consoles see `adminInstallsAllowed` in
  `agent.capabilities`; a batch with a macOS update is refused while it is off.
- **Who may ask.** The socket `/var/run/app.macpeek.agent.admin.sock` is 0600 and owned by the agent's user. For each
  connection the helper checks the peer's user (`getpeereid`) and that the connecting process is `/usr/local/bin/macpeek-agent`
  (`LOCAL_PEERPID`, `proc_pidpath`); anything else is refused before the request is read.
- **Tools it runs as root** must be owned by root or the agent's user and not be writable by group or others.
- **One task at a time.** Closing the connection (cancelling the batch) stops the running command. Each task is in the
  agent's log and, with the console that asked, in the Mac's activity log.
- `macpeek-agent update` restarts the helper with the new binary. `uninstall` removes it.

## UpdatePeek

- **Casks**: *Update…* runs `brew upgrade --cask <name>` with the same plan and sudo window, after macOS asks for the
  password. **npm**: when npm refuses for lack of permission, *Update as Administrator…* appears next to the command to
  copy. Formulae never need it.
- MacPeek builds the script from the same plan the helper runs, every argument quoted; the password goes to macOS, never
  to MacPeek, and nothing keeps administrator rights afterwards.
