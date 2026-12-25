# Remote management protocol

MacPeek can be managed from MacPeek Remote, a separate console app that needs a MacPeek Remote account. This page
describes what the agent built into MacPeek does, so it can be reviewed. The code is in `Sources/RemoteCrypto`,
`Sources/RemoteProtocol` and `Sources/RemoteAgent`.

## Rules
1. **Off by default.** While Remote management is off, MacPeek creates no identity, opens no socket and advertises
   nothing. Turning it off ends every connection at once.
2. **Only your account.** A Mac is reachable only after its person adds it to their MacPeek Remote account
   ([Adding a Mac](#adding-a-mac)), and then only by devices of that account.
3. **Separate switches.** Reading is allowed to the account's devices. Actions need the Mac's **Allow actions** switch,
   off until turned on, *and* a role that may act. **Allow from anywhere** ([Relay](#relay)) is turned on when the Mac
   joins an account, which the Mac says; it can be turned off at any time and does not turn on actions.
4. **Visible.** The menu-bar icon carries a dot and its tooltip says so while Remote management is on.
5. **No new privileges.** The agent runs inside MacPeek as the person's user. Actions use the same
   `ProcessTerminationService` checks as the app (same process, still holding the port, SIGTERM first, force only when
   asked).
6. **Recorded.** Joining or leaving an account, access changes, revocations and every action (allowed or refused) go to
   a hash-chained activity log shown in Settings.

## Discovery and transport
The Mac listens on a TCP port chosen by the system and advertises `_macpeek._tcp` with its computer name; with **Allow
from anywhere** on it also keeps a connection to the relay. Frames are a 4-byte big-endian length and a JSON
`WireMessage`; frames over 8 MiB end the connection. The transport adds no security of its own: everything below
protects itself.

## Identities
Each side has a long-term Ed25519 key. The Mac's private key is in the login Keychain
(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). Names are for display only; trust is always by key. Fingerprint:
the first 8 bytes of SHA-256 of the public key, shown in four groups.

## Adding a Mac

**Add to my account…** in Settings ▸ Remote Management is the only way to add a Mac, on the same network or not. The
code is `Sources/RemoteCrypto/AccountJoin.swift` and `Sources/RemoteAgent/AccountJoinFlow.swift`; the service side is
MacPeek Remote's `cloud/src/joins.ts`.

1. The Mac asks the service (`POST /mac-joins`), signing `macpeek-join-request-v1`, its key, its name and the time
   (lines joined with `\n`) with its identity key. It gets an id, a secret only it holds and a page on the account
   site, which it opens in the browser.
2. The person signs in there and chooses **Add**: the request goes to their account.
3. MacPeek Remote, signed in to that account on their main Mac, asks to approve it. Approving sends the account's
   *grant*: the workspace id, its Ed25519 workspace public key, a display name and the console's certificate chain.
4. The Mac checks that the grant is consistent (the chain verifies against the key it names), signs its *claim* and
   sends it; once the service has it, the Mac stores `{workspace id, workspace key, access}` in
   `~/Library/Application Support/MacPeek/Remote/workspace.json` (mode 0600). The access is **View and act**; actions
   still need **Allow actions**. It turns on **Allow from anywhere**, and Settings and a notification say so. If the
   claim cannot be sent, nothing changes on the Mac and the person can start again.

**From the headless agent.** `sudo macpeek-agent login` ([agent.md](agent.md)) runs the same steps from a terminal: it
prints the page instead of opening it, and sends `"source": "agent"` with the request (not signed; consoles only use it
to label the request). It stores the same files in `/Library/Application Support/MacPeek Agent/`.

A request lasts 30 minutes, and Remote management must be on. A Mac belongs to one account at a time; adding it to
another one replaces it and ends the old account's sessions.

**What this trusts.** Adding a Mac relies on MacPeek Remote's service to hand the Mac the grant the console sent: whoever
controlled the service while a Mac joins could give that Mac a workspace key of its own. Once joined, the Mac keeps the
key it pinned, and everything after that is end-to-end encrypted and checked against it, whatever the service does.

**Which service.** Production (`api.macpeekapp.com`) by default. A build made with
`MACPEEK_ENV=staging scripts/build-app.sh` uses staging (`api.staging.macpeekapp.com`), as MacPeek Remote's script does;
`MACPEEK_API_URL` in the environment, or `defaults write app.macpeek.MacPeek remote.serviceURL <url>`, overrides either.
The Mac, the console and the account site must all use the same service, or the request is never found.

## Sessions
Every connection runs a SIGMA-I handshake with fresh X25519 keys:

```text
console → Mac   Hello    consoleEphemeral
Mac → console   Reply    macEphemeral, sealed { Mac identity, signature over "macpeek-session-identity-v1 mac" ‖ transcript }
console → Mac   Finish   sealed { console identity and its certificate chain, signature over "… console" ‖ transcript }
```

`transcript = SHA-256("macpeek-session-v1" ‖ consoleEphemeral ‖ macEphemeral)`; keys come from HKDF over the shared
secret with that salt. A Mac in no account refuses the Hello. The Mac accepts the Finish only when the chain verifies
against the pinned workspace key for the very key that signed it and no key in it is on the revocation list; the console
accepts only the Mac key it knows from the account. Fresh keys give forward secrecy. After the handshake every frame is
`sealed(ChaCha20-Poly1305)` with a per-direction key and a nonce of 4 zero bytes and a 64-bit counter, so a changed,
replayed, dropped or reordered frame fails to open and ends the connection.

## Certificates
Every signed message is UTF-8 text, fields joined by `\n` (no field may contain a newline), keys in standard base64,
times in milliseconds:

```text
member  = Sign_issuer("macpeek-member-v1" \n workspace id \n member id \n member key \n role \n issued)
device  = Sign_member("macpeek-device-v1" \n workspace id \n member id \n device id \n device key \n name \n issued)
device2 = Sign_member("macpeek-device-v2" \n workspace id \n member id \n device id \n device key \n name \n kind \n
                      access cap \n Mac scope \n issued)
revoked = Sign_workspace("macpeek-revocations-v1" \n workspace id \n sequence \n sorted keys joined by ",")
claim   = Sign_Mac("macpeek-claim-v1" \n Mac key \n workspace id \n time)
```

A chain is one member certificate signed by the workspace key, or two when a team admin (`owner` or `admin` role)
certified the member with their own key; an admin cannot certify an owner, and nothing longer is accepted. Roles are
`owner`, `admin`, `operator` and `viewer`; a viewer only reads, anyone else gets the access chosen on the Mac.

**Version 2 device certificates** (MacPeek 2.1) add three signed fields. `kind` is `console` or `assistant` (an AI
assistant: a coding agent using MacPeek Remote's MCP server, with its own key on its person's Mac). `access cap` is a
role: the device gets the lower of it and its member's role, so an assistant capped at `viewer` never acts, whoever its
member is; an assistant is never capped above `operator`. `Mac scope` is `*` (every Mac of the account) or the sorted,
comma-joined ids of the Macs it may reach (an id is the hex SHA-256 of a Mac's key, as at the relay); a Mac outside the
scope refuses the device's handshake and every request. The Mac applies, in order: the chain, the access cap, the
scope, the access chosen on the Mac, then **Allow actions**. Version 1 certificates are unchanged. An agent that
understands version 2 lists `device.v2` in `features` of `agent.capabilities`; MacPeek Remote does not let an assistant
reach a Mac without it, because an older Mac would ignore the cap.

## Requests
Inside a sealed frame is an `Envelope` (`version`, `id`, `kind`, `operation`, JSON `payload`). Reads return the Kits'
own models: `agent.capabilities`, `device.info` (names, model, macOS version, boot time and the short name of the
person MacPeek runs as, which a console uses for SSH), `cpu.topology`, `cpu.snapshot`, `memory.stats`, `process.usage`,
`disk.volumes`, `network.counters`, `network.snapshot`, `ports.list`, `processes.list`, `sleep.snapshot`,
`dns.configuration` and `dns.probe` (only to a server in the Mac's own DNS configuration, for a valid host name),
`network.extras` (proxy, VPN, Tailscale, remembered Wi-Fi networks), `dns.overrides` (`/etc/hosts`, `/etc/resolver`),
`bluetooth.devices` (devices and battery levels, never addresses), `processes.origin` and `processes.openFiles` (both carry the
process the console saw and are answered only while that PID still belongs to it, same start time), `containers.snapshot`,
`gpu.snapshot`, `models.snapshot`, `models.library` (the models Ollama and LM Studio have on disk), `sensors.snapshot` (temperatures, fans and whole-Mac power), `vitals.history` (body
`VitalsHistoryRequest { since, maximumCount }`, capped at 1,440 points: the Mac's own 24-hour history, unavailable while the
person has history off) and `alerts.recent` (the alerts the Mac raised itself, newest first, unavailable while alerts are
off; a console sends `AlertsRequest { generation }` and gets only the alert kinds it knows, so an older console never
sees one it cannot decode), `incidents.list`, `incidents.get` and `incidents.report` (what was running when something went
wrong, and the full crash or panic report on request: [incidents.md](incidents.md#protocol)), `clean.report` (body `CleanReportRequest { refresh }`: CleanPeek's latest scan, starting
one when there is none from the last 6 hours; while a scan runs the answer says so and keeps the previous items) and
`clean.history` (the last cleans). Container logs are not offered remotely. Actions are `ports.free`, `processes.quit` and
`containers.action` (start, stop, restart, pause, resume or remove one container; the container ID must be 12–64 hex
characters and the Mac re-lists it and refuses if it is gone, renamed or in the wrong state) and `models.action`
(body `ModelActionRequest { action: unload | delete, model }` for an Ollama or LM Studio model; the Mac lists the runner's
models again and refuses if the model is gone, has another digest, is not loaded (unload) or is loaded (delete)) and
`clean.run` (body `CleanRequest { scanID, itemIDs }`: ids from the Mac's latest CleanPeek scan, refused when the scan
is older than 6 hours or another scan has replaced it; each path is checked again before it is removed, and the answer
`CleanRunResponse { run }` says, per item, deleted, moved to the Trash, skipped or failed); they carry the row the console
saw, which the Mac re-validates before acting, and need a role that may act with "Allow actions" on.
Readings that need two samples (GPU time, power, container-VM and runner CPU) are kept by the agent between requests, so a
rate covers the interval since the previous request from any console. A console checks `agent.capabilities` before using
an operation, so older Macs simply do not show the newer Peeks.
The device's chain is checked again for every request, so a revocation, leaving the account or a changed access level
applies at once.
Errors: `unsupportedVersion`, `unknownOperation`, `invalidPayload`, `notPermitted`, `actionsDisabled`, `unavailable`.

**Account operations.** None is an action, so "Allow actions" does not gate them:

| Operation | Body | What it does |
|---|---|---|
| `workspace.status` | — | Returns the workspace id, the revocation list number and a fresh claim |
| `workspace.revocations` | a revocation list | Stored when signed by the pinned workspace key with a higher number than the one held; open sessions of newly revoked devices end at once. Any console of the account may deliver it |

**On the Mac**, Settings ▸ Remote Management shows the account, the access its devices get, the devices that connected
and **Remove from account**. Every change is in the activity log.

## Tunnels

**Allow tunnels** (Settings ▸ Remote Management ▸ Tunnels) lets devices of the account with View and act reach a TCP
port on the Mac's own `127.0.0.1` as if it were on theirs: SSH, a dev server, a database. It is a fourth switch, off by
default and separate from **Allow actions**: *Off*, *SSH only* (port 22, what turning it on suggests), *SSH and these
ports*, or *Any port*. A tunnel never connects anywhere but `127.0.0.1`, so it cannot reach other computers on the Mac's
network. Tunnels on the local network are part of MacPeek Remote Pro; through the relay, of Ultra (macpeek-remote docs/PLANS.md).

- **Opening:** on an open session, the console sends `tunnel.open` with `{ "port": 22 }`. The Mac checks the device may
  act, the route carries tunnels (the local network does; a relay stream only when the relay opened it as a tunnel
  stream, `{"type":"open","stream":…,"tunnel":true}`, which it does for Pro accounts with tunnel allowance left), and
  that **Allow tunnels** allows the port, then connects to it. Refusals are ordinary error answers (`notPermitted`,
  `unavailable` when nothing listens), and the session stays as it was.
- **Carrying bytes:** after the answer the connection carries only that TCP connection: each frame is one
  `SecureChannel.seal` of up to 32 KiB of the stream, with no JSON around it, in both directions, with the same counters
  as before. A sealed empty piece means that side's TCP connection ended; then the connection closes. A console opens
  one connection per tunnelled TCP connection.
- **Seen and stopped on the Mac:** open tunnels are listed in Settings and in the menu-bar icon's right-click menu, each
  with Close, and the icon's tooltip counts them. Narrowing **Allow tunnels** closes tunnels it no longer allows;
  revoking a device or turning Remote management off ends them like any session.
- **Logged:** opening (and each refusal) and closing, with the port, route, bytes each way and how long it was open.
- `agent.capabilities` lists `tunnel.open`, and `tunnels`: what this console may reach (`off` for a viewer), the same
  on every route. Through the relay each tunnel opens its own tunnel stream; a plain stream's `tunnel.open` is refused.

## Batches

**Allow installs** (Settings ▸ Remote Management ▸ Permissions) lets devices of the account with View and act install
software on the Mac in batches. It is off by default and needs **Allow actions** too. Every tool runs as the person MacPeek
runs as: never `sudo`, never a shell, input closed so nothing can wait for a password. What needs administrator rights
(macOS updates, some casks and npm packages) runs only with **Allow admin installs**, also off by default, through
MacPeek's bundled helper after an administrator approves it ([admin-installs.md](admin-installs.md)).

| Item | What the Mac runs |
|---|---|
| Homebrew formula | `brew install --formula <name>`, then `brew services start <name>` when asked (e.g. Ollama) |
| Homebrew cask | `brew install --cask <name>`; a cask that needs an administrator password fails with an explanation |
| Ollama model | `POST /api/pull` to the Mac's own Ollama on `127.0.0.1:11434`, with progress |
| Container image | `docker pull <reference>` (or Podman) |

Homebrew runs with `HOMEBREW_NO_AUTO_UPDATE`, `HOMEBREW_NO_ANALYTICS`, `HOMEBREW_NO_ENV_HINTS` and
`HOMEBREW_NO_INSTALL_CLEANUP`. Every name is checked before a command is built (`BatchValidation`): it must start with a
letter or digit, so it can never be read as an option. A batch holds at most 20 items.

| Operation | Kind | Body → answer |
|---|---|---|
| `batch.preflight` | read | `BatchPlan` → `[BatchItemCheck]`: ready, already installed, or blocked with the reason (tool missing, Ollama not running, not enough memory, not enough disk with 5 GB kept free). Installs nothing |
| `batch.status` | read | `BatchStatusRequest { id? }` → `[BatchStatus]`: the last 20 batches, or one |
| `batch.start` | action | `BatchPlan` → `BatchStatus`. Answers at once; the console follows it with `batch.status`. Starting the same id again returns the batch already known |
| `batch.cancel` | action | `BatchStatusRequest { id }` → `[BatchStatus]`: stops the item running now and starts no more |

Batches run one at a time, in the order they arrive; each item is checked again just before it runs. Each item in
`BatchStatus` carries when it started and finished, and a failed one carries the last 40 lines (at most 4,000 characters)
the tool printed (`output`), so the console can show why. That text goes only to the account's own devices, inside the
end-to-end encrypted session. The start, and each
item's outcome (done, skipped with the reason, failed, cancelled), are in the activity log, attributed to the device.
`agent.capabilities` lists the operations and `installsAllowed` for this console. A refusal because the switch is off is
`actionsDisabled` with the message "Installs are turned off on this Mac.", so older consoles understand it. Downloads come
from Homebrew, Ollama's registry or the image registry directly, on every route: the relay carries only the requests
and answers.

## Runbooks

**Allow runbooks** (Settings ▸ Remote Management ▸ Permissions, or `sudo macpeek-agent set runbooks on`) lets devices of
the account with View and act run saved scripts on the Mac. It is off by default and needs **Allow actions** too. Runbooks
are a MacPeek Remote **Ultra** feature: the console only offers them on Ultra, on the local network and through the
relay alike.

How a script runs (`RunbookKit`):

- With `/bin/zsh -c` or `/bin/bash -c`, as the person MacPeek runs as (for `macpeek-agent`, the admin who installed it),
  **never with administrator rights**: there is no terminal, standard input is `/dev/null`, so `sudo` cannot ask for a
  password and fails at once.
- In its own process group, from the user's home folder, with `PATH` set to
  `/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin`, `TERM=dumb`,
  `HOMEBREW_NO_AUTO_UPDATE=1`, `NONINTERACTIVE=1` and `MACPEEK_RUNBOOK` (its name). On macOS no other file MacPeek has
  open is passed on (`POSIX_SPAWN_CLOEXEC_DEFAULT`), so a script never reaches the agent's connections.
- With a time limit of 1 second to 15 minutes (60 s by default). At the limit, or on Stop, the whole group gets SIGTERM,
  then SIGKILL 3 seconds later; what the script left running in the background is ended when it exits.
- Standard output and error share one pipe, so lines stay in order. The Mac keeps the first 64 KB and the last
  960 KB (1 MB in all) and says how much was left out.
- One at a time, in the order they arrive, at most 20 waiting. The Mac keeps its last 30 runs.

Before anything runs the Mac checks the request (`RunbookValidation`): a name, a script of at most 64 KB without NUL
characters, a time limit in range, and that the SHA-256 the console sent is the SHA-256 of the script it sent. The
console shows that fingerprint when the person confirms the run with Touch ID, so the Mac runs exactly what they saw.

| Operation | Kind | Body → answer |
|---|---|---|
| `runbook.start` | action | `RunbookRequest { id, runbookID, name, shell, script, sha256, timeout }` → `RunbookStatus`. Answers at once; starting the same id again returns the run already known |
| `runbook.status` | read | `RunbookStatusRequest { id?, includeOutput }` → `[RunbookStatus]`. Without `includeOutput` each run carries only its last 12 lines (`outputTail`), so following a run through the relay sends little |
| `runbook.cancel` | action | `RunbookStatusRequest { id }` → `[RunbookStatus]`. Needs View and act, not the switches, so a run can always be stopped |

Every run is in the activity log, attributed to the device: `Run runbook “Mac summary” (4f1c…9a07)` with how it ended
(`Exit 0 in 2.1 s`, `Timed out after 60 s`, `Stopped: …`), and refusals with their reason. While one runs, MacPeek's
menu-bar menu shows its name and who sent it, with **Stop Runbook**, and Settings shows it with **Stop**. Turning
**Allow runbooks**, **Allow actions** or Remote management off stops it at once. A refusal because the switch is off is
`actionsDisabled` with "Runbooks are turned off on this Mac."; `agent.capabilities` carries `runbooksAllowed` and the
`runbook.v1` feature, and `services.allowRunbooks`.

## Activity log
`~/Library/Application Support/MacPeek/Remote/activity-log.json` (mode 0600), newest 500 entries. Each entry stores the
SHA-256 of its fields and the previous entry's hash, so an edited, removed or reordered entry is shown as tampered. It
detects changes; it cannot stop someone with access to the account from deleting the file.

## Relay

**Allow from anywhere** lets the devices of this Mac's account reach it from any network, without opening a port. It is
turned on when the Mac joins an account, can be turned off in Settings ▸ Remote Management, and needs Remote
management on. The relay accepts only Macs whose claim the service holds, and only consoles that are active devices of
that account, with a trial or subscription in force. The code is `Sources/RemoteAgent/RelayClient.swift` and
`Sources/RemoteCrypto/Relay.swift`; the relay itself is in MacPeek Remote's `cloud/src/relay.ts`.

- **Connection.** While the switch is on, the Mac keeps one outbound WebSocket (TLS) to
  `wss://relay.macpeekapp.com/relay/mac/<mac id>`, where the Mac id is the hex SHA-256 of its public key. The relay
  sends a fresh 32-byte challenge; the Mac signs `macpeek-relay-mac-v1`, its id and the challenge (lines joined with
  `\n`) with its identity key. No account, token or password is stored on the Mac. A ping every 15 seconds keeps the
  connection open, and a relay silent for 40 seconds (no pong) counts as a drop: after Wi-Fi goes off and on, the old
  socket neither works nor fails. After a drop the Mac reconnects after 2 seconds, doubling to at most 5 minutes; when
  the network comes back or changes it reconnects at once. A local network listener that fails is started again. A Mac the relay does
  not know as part of an account asks again every 15 minutes.
- **Streams.** Each console that connects through the relay becomes a numbered stream on that socket and gets its own
  connection in the agent, exactly like a TCP connection on the local network: the same frames, the same handshake
  against the pinned workspace key, the same check of every request, the same **Allow actions** switch.
- **Sleep notice.** Just before the Mac sleeps, it sends `{"type":"sleep"}` on its relay socket (MacPeek 2.6, both
  MacPeek.app and `macpeek-agent`, through IOKit's system power notifications; macOS is held for at most a second).
  MacPeek Remote's **offline watch** (Ultra) uses it to stay quiet while a Mac sleeps, unless the watch includes sleep.
  Older relays ignore the message, and nothing else about the Mac is sent.
- **What the relay sees.** Which Mac and which device connect, IP addresses, times and byte counts. It keeps whether
  the Mac is connected, when it last was, and whether it said it was going to sleep, nothing else. For a Mac with an
  offline watch, the service also keeps the watch's minutes, the name the account chose to show in its alerts, and
  where to send them; it notices a Mac is gone when its socket closes or its pings stop for over a minute.
- **Off.** Turning the switch off, turning Remote management off or leaving the account closes the relay connection
  and every console stream on it at once. Removing the Mac from the account on the service side closes it too.
- **Logged.** Turning the switch on or off is recorded in the activity log.

## Not covered
- A person who controls this Mac's user account (they can read the Keychain item and the files).
- Whoever controls MacPeek Remote's service while a Mac is being added ([Adding a Mac](#adding-a-mac)).
- The workspace private key lives in the account owner's encrypted vault, so each of the owner's devices that can open
  the vault holds it. Revoking a stolen owner device stops that device, but someone who also got its vault open could
  certify a new device; until replacing the workspace key in place is built (with teams), the remedy is **Remove from
  account** on each Mac and adding it again. A revocation reaches a Mac when a console of the account connects to it.
- Denial of service: a peer on the local network can open and hold connections; the relay can drop or delay traffic.
  Neither can read or change anything, or connect a device the Mac does not trust.

## History and alerts

Built (0.5.0): the Mac keeps 24 hours of CPU, memory, network, GPU, temperature and power on its own disk while the person
has History on (Settings ▸ History, on by default), whether or not Remote management is on. `vitals.history` returns it to
the account's devices: 10-second points for the last hour, one-minute points before that, merged evenly to the count asked
for. `alerts.recent` returns the alerts the Mac raised (runaway process, memory growth, memory pressure, swap growth,
sustained network traffic, heat), so a console can show what happened while it was not connected and pass them to its own
alert destinations. Both are reads (a view-only device may ask), neither is sent anywhere unless a device asks, and both
answer `unavailable` while the person has the feature turned off.

Still planned: a 30-day history kept by the Mac while Remote management is on (about 2.6 MB of 30-second points) with a
`history.range` request returning compact binary chunks. Until then MacPeek Remote keeps its own 30-day history.
