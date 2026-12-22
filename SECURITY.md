# Security Policy

## Supported versions
Only the latest released version receives security fixes.

## Reporting a vulnerability
Please **do not open a public issue**. Use GitHub's private
[security advisory form](../../security/advisories/new) for this repository. Include the MacPeek
version, macOS version and reproduction steps. We aim to acknowledge reports within 7 days and to
credit reporters who want it once a fix ships (responsible disclosure).

## Security model
- **No analytics, no accounts, no cloud.** Nothing is sent to MacPeek or any analytics service, with one exception
  the person chooses: a Mac added to a MacPeek Remote account tells that service, when it joins and when it connects to
  the relay, which version of MacPeek runs, the macOS version, the chip family, the update channel and which Remote
  Management switches are on (`DeviceFacts`). The service checks each field against a tight pattern and keeps nothing
  else; no names, addresses, readings, processes or files. MacPeek checks GitHub
  for a new release about once a day (Sparkle; switch it off in Settings; downloads are verified with an EdDSA signature
  and Apple's code signature). Otherwise the only network traffic is what you ask for, each only when you press the button: NetPeek pings your router and DNS servers,
  DNSPeek looks up a name you type, UpdatePeek's **Check now** asks Apple's update servers (`softwareupdate --list`),
  and UpdatePeek's npm check and npm **Update** use the npm registry, which sees the names of your global packages
  (and serves the package you update), as it does whenever you run npm yourself.
- **Remote management is off by default.** While off, nothing listens, is advertised or connects. When the person turns
  it on, they add the Mac to their MacPeek Remote account from the Mac (**Add to my account**: sign in on the web, then
  approve in MacPeek Remote on their main Mac). Only devices of that account are accepted: each connection is
  authenticated against the account key the Mac pinned and the device's certificate chain, and encrypted end to end
  (X25519, HKDF-SHA256, ChaCha20-Poly1305 with counter nonces). Adding a Mac relies on MacPeek Remote's service to hand
  it the right account key; after that the service cannot read or change anything. Actions need the Mac's **Allow
  actions** switch, go through the same safe-termination service as the app, and are recorded in a hash-chained
  activity log. **Allow tunnels**, also off by default, lets devices that may act reach chosen ports on the Mac's own
  127.0.0.1 (never other hosts); open tunnels are listed with Close in Settings and the menu-bar menu, and logged. The
  Mac's private key is in the Keychain (this device only). The menu-bar icon carries a dot while it is
  on. Protocol and threat model: [docs/remote.md](docs/remote.md).
- **No privilege elevation unless you turn it on.** MacPeek runs as your user and sends signals only to processes your
  user may signal. It never stores an administrator password. The one exception is **Allow admin installs** (Remote
  management, off by default): it registers MacPeek's bundled helper, which macOS runs as root only after an
  administrator approves it in System Settings ▸ General ▸ Login Items. The helper runs a fixed list of install
  commands for MacPeek signed by its developer and run by an administrator, and nothing else; turning the switch off
  removes it ([docs/admin-installs.md](docs/admin-installs.md)). When npm is refused permission to
  update a global package, UpdatePeek only **shows** a `sudo npm install -g <name>@latest` command to copy into
  Terminal; it never runs `sudo`, and the password is typed in Terminal, never into MacPeek.
- **Installs only on explicit confirmation.** UpdatePeek never installs macOS or Homebrew updates. **Allow installs**
  (Remote management, off by default, needs **Allow actions**) lets the account's devices install Homebrew packages,
  Ollama models and container images in batches: run as your user, never with `sudo` or a shell, every name strictly
  validated, every install recorded in the activity log ([docs/remote.md](docs/remote.md#batches)). It runs
  `npm install -g <name>@latest` only for one package you pressed **Update** on and confirmed, with a strictly validated
  package name (so it cannot become an option or a second argument). Installing runs the package's own install scripts,
  as it would in Terminal.
- **Runbooks only when switched on.** **Allow runbooks** (Remote management, off by default, needs **Allow actions**)
  lets the account's devices run saved scripts. They run as your user, never with administrator rights (no terminal,
  input closed, so `sudo` fails), in their own process group with a time limit, and only if the script matches the
  SHA-256 fingerprint the person confirmed with Touch ID. Every run is logged with that fingerprint, shown in the menu
  bar with Stop while it runs, and stopped when the switch is turned off ([docs/remote.md](docs/remote.md#runbooks)).
- **Safe termination.** Before any signal the target is re-scanned and its port ownership, process
  name and start time are re-verified (guards against PID reuse); a missing start time is a refusal. SIGTERM is always first; SIGKILL
  only after an explicit user action and a second revalidation. PID 1 and MacPeek itself are refused. All
  utilities share one termination service (`ProcessTerminationService`).
- **No shell.** System tools are executed directly with separate arguments; no untrusted string is ever concatenated
  into a command line.
- **No secrets in the repository.** Signing certificates and notarization keys live only in GitHub
  Actions secrets (see `.github/workflows/release.yml`).
- **Distribution.** Releases are Developer ID signed, hardened-runtime, Apple-notarized and stapled;
  each DMG ships with a SHA-256 checksum.
