#if os(macOS)
import Foundation
import AgentServiceKit
import RemoteAgent
import RemoteCrypto
import RemoteProtocol
import PrivilegedOpsKit

/// What each `macpeek-agent` command does on the Mac. Root checks happen in main.swift before any of this runs.
struct Commands {
    let paths: AgentPaths

    func run(_ command: AgentCommand) async -> Int32 {
        switch command {
        case .run: return await Daemon(paths: paths).run()
        case .login(let name): return await login(name: name)
        case .logout(let forget): return await logout(forget: forget)
        case .status(let json): return status(json: json)
        case .config(let json): return showConfig(json: json)
        case .set(let key, let value): return await set(key, value)
        case .setChannel(let channel): return await setChannel(channel)
        case .start: return start()
        case .stop: return stop()
        case .restart: return restart()
        case .install(let user): return install(user: user)
        case .uninstall(let purge): return uninstall(purge: purge)
        case .logs(let follow, let lines): return logs(follow: follow, lines: lines)
        case .doctor(let json): return await doctor(json: json)
        case .update(let checkOnly, let auto): return await update(checkOnly: checkOnly, auto: auto)
        case .adminHelper: return AdminHelper.run(paths: paths)
        case .version, .help: return 0
        }
    }

    // MARK: Account

    private func login(name: String?) async -> Int32 {
        guard FileManager.default.fileExists(atPath: paths.launchDaemonPlist) else {
            Shell.stderr("The agent is not installed. Run: curl -fsSL \(AgentBuild.installScript) | sudo sh")
            return 1
        }
        var config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        if let name {
            do { try config.set(.name, to: name) } catch { Shell.stderr("\(error)"); return 64 }
            saveConfig(config)
        }
        let macName = config.name ?? Shell.computerName
        // The daemon pauses: the join writes the same account file it reads.
        let wasRunning = isLoaded
        if wasRunning { _ = Shell.launchctl(LaunchdJob.bootout) }
        defer {
            ownFiles(config)
            if wasRunning || isInstalled { _ = Shell.launchctl(LaunchdJob.bootstrap(paths)) }
        }

        let store = FileAgentStore(directory: paths.data)
        let identity: DeviceIdentity
        do {
            identity = try FileIdentityStore(url: paths.identityFile).loadOrCreate(name: macName) { try store.saveMembership(nil) }.identity
        } catch {
            Shell.stderr("Cannot read or create this Mac's identity key: \(error)")
            return 74
        }
        let state = AgentState(identity: identity, store: store, settings: config.remoteSettings)
        if let current = await state.membership {
            print("This Mac is in \(current.name)'s account. Joining another moves it there (the old account loses it).")
        }

        print("")
        print("  Add this Mac to your MacPeek Remote account")
        print("")
        print("  Mac   \(macName)")
        print("  Key   \(identity.publicIdentity.fingerprint)")

        let printer = PhasePrinter()
        let facts = DeviceFacts(host: MacServices.agent, version: AgentBuild.version, settings: config.remoteSettings)
        let flow = AccountJoinFlow(state: state, identity: identity, name: macName, source: "agent", facts: facts,
                                   http: URLSessionAccountHTTP()) { phase in
            printer.show(phase)
        }
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        signal(SIGINT, SIG_IGN)
        let cancelled = CancelFlag()
        interrupt.setEventHandler { cancelled.set() }
        interrupt.resume()
        defer { interrupt.cancel(); signal(SIGINT, SIG_DFL) }

        await flow.start()
        while true {
            if cancelled.isSet {
                await flow.cancel()
                print("\n  Cancelled. Nothing changed.")
                return 130
            }
            switch await flow.phase {
            case .joined(let account):
                print("")
                print("  ✓ Joined \(account)'s account.")
                print(config.allowFromAnywhere ? "    Reachable on this network, and from anywhere on MacPeek Remote Ultra."
                                               : "    Reachable on this network. For anywhere: sudo macpeek-agent set anywhere on")
                print("    Actions are \(config.allowActions ? "on" : "off") (sudo macpeek-agent set actions on|off).")
                return 0
            case .failed(let message):
                Shell.stderr("\n  ✗ \(message)")
                return 1
            case .idle:
                return 1
            default:
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await flow.poll()
            }
        }
    }

    private func logout(forget: Bool) async -> Int32 {
        let config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        let wasRunning = isLoaded
        if wasRunning { _ = Shell.launchctl(LaunchdJob.bootout) }
        defer {
            ownFiles(config)
            if wasRunning { _ = Shell.launchctl(LaunchdJob.bootstrap(paths)) }
        }
        let store = FileAgentStore(directory: paths.data)
        let identityStore = FileIdentityStore(url: paths.identityFile)
        let name = config.name ?? Shell.computerName
        if let identity = identityStore.existing(name: name) {
            let state = AgentState(identity: identity, store: store, settings: config.remoteSettings)
            if let membership = await state.membership {
                await state.leaveWorkspace()
                print("Left \(membership.name)'s account. Its devices can no longer connect to this Mac.")
                print("Remove it from the list in MacPeek Remote (Macs ▸ \(name) ▸ Remove) if it still shows there.")
            } else if !forget {
                print("This Mac is not in an account.")
            }
        }
        if forget {
            do {
                try identityStore.delete()
                print("Removed this Mac's identity key: it gets a new one when the agent starts. Add it again with sudo macpeek-agent login.")
            } catch {
                Shell.stderr("Cannot remove the identity key: \(error)")
                return 1
            }
        }
        return 0
    }

    // MARK: Status and settings

    private func status(json: Bool) -> Int32 {
        let status = AgentStatus.load(from: paths.statusFile)
        let config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        let membership = try? FileAgentStore(directory: paths.data).loadMembership()
        let name = status?.name ?? config.name ?? Shell.computerName
        if json {
            let running = isLoaded && (status?.isFresh() ?? false)
            let object: [String: Any?] = [
                "installed": isInstalled, "running": running, "name": name, "fingerprint": status?.fingerprint,
                "account": membership?.name ?? status?.account, "workspaceId": membership?.workspaceID ?? status?.workspaceID,
                "listener": status?.listener, "port": status?.port, "relay": status?.relay, "version": AgentBuild.version,
                "connectedDevices": status?.connectedConsoles, "openTunnels": status?.openTunnels,
                "channel": config.channel == .preview ? config.channel.rawValue : nil,
            ]
            let data = try? JSONSerialization.data(withJSONObject: object.compactMapValues { $0 }, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: data ?? Data(), as: UTF8.self))
        } else {
            print(StatusReport.text(.init(installed: isInstalled, serviceLoaded: isLoaded, status: status,
                                          account: membership?.name ?? status?.account, name: name,
                                          fingerprint: status?.fingerprint)))
            if status == nil && geteuid() != 0 && FileManager.default.fileExists(atPath: paths.dataDirectory) {
                print("\n(Run with sudo for the account and network details.)")
            }
        }
        return isLoaded && (status?.isFresh() ?? false) ? 0 : 3
    }

    private func showConfig(json: Bool) -> Int32 {
        let config: AgentConfig
        do { config = try AgentConfig.load(from: paths.configFile) } catch {
            Shell.stderr("Cannot read \(paths.configFile.path) (try sudo): \(error)")
            return 1
        }
        let role = (try? FileAgentStore(directory: paths.data).loadMembership())?.roleCap
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: (try? encoder.encode(config)) ?? Data(), as: UTF8.self))
        } else {
            print(StatusReport.table(config.describe(role: role)))
        }
        return 0
    }

    private func set(_ key: AgentConfig.Key, _ value: String) async -> Int32 {
        var config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        let role: ConsoleRole?
        do { role = try config.set(key, to: value) } catch {
            Shell.stderr("\(error)")
            return 64
        }
        if let role {
            // The role is part of the account membership, which the daemon holds: pause it while it changes.
            let store = FileAgentStore(directory: paths.data)
            guard let identity = FileIdentityStore(url: paths.identityFile).existing(name: config.name ?? Shell.computerName) else {
                Shell.stderr("This Mac is not in an account yet: sudo macpeek-agent login")
                return 1
            }
            let wasRunning = isLoaded
            if wasRunning { _ = Shell.launchctl(LaunchdJob.bootout) }
            let state = AgentState(identity: identity, store: store, settings: config.remoteSettings)
            guard await state.membership != nil else {
                if wasRunning { _ = Shell.launchctl(LaunchdJob.bootstrap(paths)) }
                Shell.stderr("This Mac is not in an account yet: sudo macpeek-agent login")
                return 1
            }
            await state.setWorkspaceRoleCap(role)
            ownFiles(config)
            if wasRunning { _ = Shell.launchctl(LaunchdJob.bootstrap(paths)) }
            print("role = \(role == .viewAndAct ? "act" : "view")")
            return 0
        }
        if key == .adminInstalls { return setAdminInstalls(&config) }
        guard saveConfig(config) else { return 1 }
        if key == .autoUpdate { installUpdater(config.autoUpdate) }
        if key == .name, isLoaded { _ = Shell.launchctl(LaunchdJob.kickstart) }
        let line = config.describe(role: nil).first { $0.0 == key.rawValue }
        print("\(key.rawValue) = \(line?.1 ?? value)" + (isLoaded ? "" : "  (applies when the agent starts)"))
        if key == .installs, config.allowInstalls, !config.allowActions { print("Note: installs also need actions on: sudo macpeek-agent set actions on") }
        if key == .runbooks, config.allowRunbooks {
            print("Runbooks from the account's devices now run here as \(config.user ?? "the agent's user"), without a terminal or admin rights,")
            print("each with a time limit and logged with its fingerprint (macpeek-agent log).")
            if !config.allowActions { print("Note: runbooks also need actions on: sudo macpeek-agent set actions on") }
        }
        return 0
    }

    // MARK: Admin installs

    /// `set admin-installs on|off`: writes the root-only policy the helper trusts, then loads or removes the helper's
    /// launchd job. agent.json keeps a copy for consoles. Off removes everything the helper leaves behind.
    private func setAdminInstalls(_ config: inout AgentConfig) -> Int32 {
        let user = config.user ?? (try? String(contentsOfFile: paths.launchDaemonPlist, encoding: .utf8)).flatMap(LaunchdJob.user(inPlist:))
        if config.allowAdminInstalls {
            guard let user, AdminValidation.isUserName(user), Shell.userExists(user) else {
                Shell.stderr("Install the agent first: sudo macpeek-agent install")
                return 1
            }
            guard writeAdminPolicy(AdminPolicy(enabled: true, user: user)) else { return 1 }
            guard saveConfig(config) else { return 1 }
            let plist = LaunchdJob.adminPlistPath(paths)
            _ = Shell.launchctl(["bootout", LaunchdJob.adminDomainTarget])
            do {
                try LaunchdJob.adminPlist(paths: paths).write(toFile: plist, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o644, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: plist)
            } catch {
                Shell.stderr("Cannot write \(plist): \(error)")
                return 1
            }
            let result = Shell.launchctl(["bootstrap", "system", plist])
            guard result.status == 0 else { Shell.stderr("launchctl bootstrap failed: \(result.output)"); return 1 }
            print("admin-installs = on")
            print("Batches from the account's devices may now install macOS updates, and Homebrew casks and global npm")
            print("packages that need administrator rights, through a root helper that runs nothing else.")
            if !(config.allowInstalls && config.allowActions) {
                print("Note: they also need installs and actions on: sudo macpeek-agent set actions on; sudo macpeek-agent set installs on")
            }
            return 0
        }
        removeAdminHelper()
        guard saveConfig(config) else { return 1 }
        print("admin-installs = off  (the root helper is stopped and removed)")
        return 0
    }

    private func writeAdminPolicy(_ policy: AdminPolicy) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: paths.adminDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try fm.setAttributes([.posixPermissions: 0o755, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: paths.adminDirectory)
            try policy.encoded().write(to: paths.adminPolicyFile, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o644, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: paths.adminPolicyFile.path)
            return true
        } catch {
            Shell.stderr("Cannot write \(paths.adminPolicyFile.path): \(error)")
            return false
        }
    }

    /// Stops the helper and removes its job, socket, policy and any sudo window it left.
    private func removeAdminHelper() {
        _ = Shell.launchctl(["bootout", LaunchdJob.adminDomainTarget])
        try? FileManager.default.removeItem(atPath: LaunchdJob.adminPlistPath(paths))
        if let user = AdminPolicy.load(from: paths.adminPolicyFile)?.user { _ = writeAdminPolicy(AdminPolicy(enabled: false, user: user)) }
        unlink(paths.adminSocket)
        SudoWindowFile.close()
    }

    // MARK: Service

    private var isInstalled: Bool { FileManager.default.fileExists(atPath: paths.launchDaemonPlist) }
    private var isLoaded: Bool { Shell.launchctl(LaunchdJob.print).status == 0 }

    private func start() -> Int32 {
        guard isInstalled else { Shell.stderr("Not installed: sudo macpeek-agent install"); return 1 }
        _ = Shell.launchctl(LaunchdJob.enable)
        if isLoaded { print("Already running."); return 0 }
        let result = Shell.launchctl(LaunchdJob.bootstrap(paths))
        guard result.status == 0 else { Shell.stderr("launchctl: \(result.output)"); return 1 }
        print("Started.")
        return 0
    }

    private func stop() -> Int32 {
        guard isLoaded else { print("Not running."); return 0 }
        // Disabled too, so it stays stopped across restarts until `start`.
        _ = Shell.launchctl(["disable", LaunchdJob.domainTarget])
        let result = Shell.launchctl(LaunchdJob.bootout)
        guard result.status == 0 else { Shell.stderr("launchctl: \(result.output)"); return 1 }
        print("Stopped. It stays stopped after a restart until: sudo macpeek-agent start")
        return 0
    }

    private func restart() -> Int32 {
        guard isLoaded else { return start() }
        let result = Shell.launchctl(LaunchdJob.kickstart)
        guard result.status == 0 else { Shell.stderr("launchctl: \(result.output)"); return 1 }
        print("Restarted.")
        return 0
    }

    private func install(user requested: String?) -> Int32 {
        guard FileManager.default.isExecutableFile(atPath: paths.binary) else {
            Shell.stderr("\(paths.binary) is missing. Install with: curl -fsSL \(AgentBuild.installScript) | sudo sh")
            return 1
        }
        var config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        let sudoUser = ProcessInfo.processInfo.environment["SUDO_USER"].flatMap { $0 == "root" ? nil : $0 }
        guard let user = requested ?? config.user ?? sudoUser else {
            Shell.stderr("Which user should the agent run as? Run: sudo macpeek-agent install --user <admin short name>")
            return 64
        }
        guard LaunchdJob.isValidUser(user), Shell.userExists(user) else { Shell.stderr("No user named \(user) on this Mac."); return 64 }
        config.user = user
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: paths.dataDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.dataDirectory)
            try fm.createDirectory(atPath: paths.logDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            if !fm.fileExists(atPath: paths.logFile) { fm.createFile(atPath: paths.logFile, contents: nil, attributes: [.posixPermissions: 0o644]) }
        } catch {
            Shell.stderr("Cannot create \(paths.dataDirectory): \(error)")
            return 1
        }
        guard saveConfig(config) else { return 1 }
        Shell.chown(paths.logDirectory, to: user)
        if isLoaded { _ = Shell.launchctl(LaunchdJob.bootout) }
        do {
            try LaunchdJob.plist(paths: paths, user: user).write(toFile: paths.launchDaemonPlist, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o644, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: paths.launchDaemonPlist)
        } catch {
            Shell.stderr("Cannot write \(paths.launchDaemonPlist): \(error)")
            return 1
        }
        _ = Shell.launchctl(LaunchdJob.enable)
        let result = Shell.launchctl(LaunchdJob.bootstrap(paths))
        guard result.status == 0 else { Shell.stderr("launchctl bootstrap failed: \(result.output)"); return 1 }
        installUpdater(config.autoUpdate)
        print("Installed: starts at boot and runs as \(user).")
        return 0
    }

    private func installUpdater(_ on: Bool) {
        let path = LaunchdJob.updaterPlistPath(paths)
        _ = Shell.launchctl(["bootout", "system/\(LaunchdJob.updaterLabel)"])
        guard on else {
            try? FileManager.default.removeItem(atPath: path)
            return
        }
        // A random time between 1:00 and 5:59, so a lab's Macs do not all check at once.
        let hour = Int.random(in: 1...5), minute = Int.random(in: 0...59)
        guard (try? LaunchdJob.updaterPlist(paths: paths, hour: hour, minute: minute).write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o644, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: path)
        _ = Shell.launchctl(["bootstrap", "system", path])
    }

    private func uninstall(purge: Bool) -> Int32 {
        if isLoaded { _ = Shell.launchctl(LaunchdJob.bootout) }
        _ = Shell.launchctl(["bootout", "system/\(LaunchdJob.updaterLabel)"])
        removeAdminHelper()
        let fm = FileManager.default
        try? fm.removeItem(atPath: paths.launchDaemonPlist)
        try? fm.removeItem(atPath: LaunchdJob.updaterPlistPath(paths))
        if purge {
            try? fm.removeItem(atPath: paths.dataDirectory)
            try? fm.removeItem(atPath: paths.logDirectory)
            try? fm.removeItem(atPath: paths.adminDirectory)
            try? fm.removeItem(atPath: paths.binary)
            print("Removed the agent, its identity key, settings, history and logs.")
        } else {
            print("Removed the launchd job. Kept \(paths.binary) and \(paths.dataDirectory) (use --purge to remove them).")
        }
        return 0
    }

    private func logs(follow: Bool, lines: Int) -> Int32 {
        guard FileManager.default.fileExists(atPath: paths.logFile) else { Shell.stderr("No log yet at \(paths.logFile)."); return 1 }
        Shell.exec("/usr/bin/tail", (follow ? ["-F"] : []) + ["-n", String(lines), paths.logFile])
    }

    // MARK: Doctor and update

    private func doctor(json: Bool) async -> Int32 {
        let config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        let jobUser = (try? String(contentsOfFile: paths.launchDaemonPlist, encoding: .utf8)).flatMap(LaunchdJob.user(inPlist:))
        let membership = (try? FileAgentStore(directory: paths.data).loadMembership()) ?? nil
        let status = AgentStatus.load(from: paths.statusFile)
        let facts = AgentDoctor.Facts(
            binaryInstalled: FileManager.default.isExecutableFile(atPath: paths.binary), jobInstalled: isInstalled,
            serviceLoaded: isLoaded, status: status, jobUser: jobUser, dataFolderPrivate: Shell.modeIsPrivate(paths.dataDirectory),
            identityExists: FileIdentityStore(url: paths.identityFile).exists || status != nil,
            inAccount: membership != nil || status?.account != nil, allowFromAnywhere: config.allowFromAnywhere,
            serviceReachable: await reachable(AccountService.baseURL().appendingPathComponent("health")),
            appAgentAlsoOn: jobUser.map(appRemoteEnabled(for:)) ?? false, latestVersion: await latestVersion(),
            version: AgentBuild.version)
        let checks = AgentDoctor.checks(facts)
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: (try? encoder.encode(checks)) ?? Data(), as: UTF8.self))
        } else {
            print(AgentDoctor.text(checks))
            if geteuid() != 0 { print("\n(Run with sudo to check everything.)") }
        }
        return checks.contains { $0.level == .problem } ? 1 : 0
    }

    private func update(checkOnly: Bool, auto: Bool) async -> Int32 {
        let config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        if auto { guard config.autoUpdate else { return 0 } }
        let channel = config.channel
        guard let latest = await latestVersion(channel) else {
            Shell.stderr("Cannot check for a new version (no answer from \(channel.feedURL)).")
            return 1
        }
        let label = channel == .preview ? " on the preview channel" : ""
        let target = UpdateChannel.target(current: AgentBuild.version, latest: latest, downgrade: false)
        if checkOnly || target == nil {
            print(target != nil ? "Version \(latest) is available\(label) (this is \(AgentBuild.version)): sudo macpeek-agent update"
                                : "Up to date (\(AgentBuild.version))\(label).")
            return 0
        }
        return install(target!)
    }

    /// `set channel preview|stable` (hidden, for developers). Preview installs the newest beta now if it is newer;
    /// stable goes straight back to the newest stable release, a downgrade from a beta included.
    private func setChannel(_ channel: UpdateChannel) async -> Int32 {
        var config = (try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()
        config.channel = channel
        guard saveConfig(config) else { return 1 }
        print("channel = \(channel.rawValue)" + (channel == .preview ? "  (beta builds; back with: sudo macpeek-agent set channel stable)" : ""))
        guard AgentBuild.version != "development" else {
            print("This is a development build: it does not update itself.")
            return 0
        }
        guard let latest = await latestVersion(channel) else {
            Shell.stderr("Saved, but cannot check for a version now (no answer from \(channel.feedURL)). Run: sudo macpeek-agent update")
            return 1
        }
        guard let target = UpdateChannel.target(current: AgentBuild.version, latest: latest, downgrade: channel == .stable) else {
            print("Up to date (\(AgentBuild.version)).")
            return 0
        }
        return install(target)
    }

    /// Replaces this binary with release `version` through the installer, which downloads it from GitHub, checks its
    /// SHA-256 and its Developer ID signature (team \(AgentBuild.teamID)), replaces the binary and restarts the agent,
    /// keeping its key, account and settings. Does not return.
    private func install(_ version: String) -> Int32 {
        guard version.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
            Shell.stderr("Refusing a version that looks wrong: \(version)")
            return 1
        }
        print("Updating \(AgentBuild.version) → \(version)…")
        Shell.exec("/bin/sh", ["-c", "/usr/bin/curl -fsSL \(AgentBuild.installScript) | /bin/sh -s -- --update --version \(version)"])
    }

    private func latestVersion(_ channel: UpdateChannel? = nil) async -> String? {
        let channel = channel ?? ((try? AgentConfig.load(from: paths.configFile)) ?? AgentConfig()).channel
        var request = URLRequest(url: URL(string: channel.feedURL)!, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("macpeek-agent", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return UpdateChannel.version(fromFeed: data)
    }

    private func reachable(_ url: URL) async -> Bool? {
        let request = URLRequest(url: url, timeoutInterval: 8)
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse).map { $0.statusCode < 500 } ?? false
    }

    /// Whether MacPeek.app's own Remote management is on for `user` (both on: the Mac shows up twice).
    private func appRemoteEnabled(for user: String) -> Bool {
        guard let home = Shell.homeDirectory(of: user) else { return false }
        let path = home + "/Library/Preferences/app.macpeek.MacPeek.plist"
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        return plist["remote.enabled"] as? Bool ?? false
    }

    // MARK: Files

    @discardableResult
    private func saveConfig(_ config: AgentConfig) -> Bool {
        do {
            try config.save(to: paths.configFile)
            ownFiles(config)
            return true
        } catch {
            Shell.stderr("Cannot save \(paths.configFile.path): \(error)")
            return false
        }
    }

    /// Everything in the data folder belongs to the daemon's user, so it can keep writing there after root changed it.
    private func ownFiles(_ config: AgentConfig) {
        let user = config.user ?? (try? String(contentsOfFile: paths.launchDaemonPlist, encoding: .utf8)).flatMap(LaunchdJob.user(inPlist:))
        if let user { Shell.chown(paths.dataDirectory, to: user) }
    }
}

/// Prints each step of the join once.
private final class PhasePrinter: @unchecked Sendable {
    private var last: AccountJoinFlow.Phase?
    private let lock = NSLock()

    func show(_ phase: AccountJoinFlow.Phase) {
        lock.lock(); defer { lock.unlock() }
        guard phase != last else { return }
        last = phase
        switch phase {
        case .signIn(let url):
            print("  Open  \(url.absoluteString)")
            print("")
            print("  1. Open the link on any device and sign in to your MacPeek Remote account.")
            print("  2. Choose Add.")
            print("  3. Approve the Mac in MacPeek Remote on a Mac signed in to the account.")
            print("")
            print("  Waiting… (Ctrl-C cancels; the link works for 30 minutes)")
        case .waitingForApproval(let account):
            print("  ✓ Added to \(account.isEmpty ? "the account" : account) in the browser. Approve it in MacPeek Remote…")
        case .joining:
            print("  ✓ Approved. Joining…")
        default:
            break
        }
    }
}

private final class CancelFlag: @unchecked Sendable {
    private var value = false
    private let lock = NSLock()
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
#endif
