import Foundation

/// Everything `macpeek-agent` does, parsed from its arguments. Pure, so the whole command line is tested on Linux.
public enum AgentCommand: Equatable, Sendable {
    /// The daemon itself, in the foreground (launchd runs this).
    case run
    /// Add this Mac to a MacPeek Remote account: prints a link, waits for the approval.
    case login(name: String?)
    /// Leave the account. `forget` also drops the identity key, so the Mac starts afresh (`reset`).
    case logout(forget: Bool)
    case status(json: Bool)
    case config(json: Bool)
    case set(key: AgentConfig.Key, value: String)
    /// `set channel preview|stable`: hidden developer opt-in to beta builds. Not in `AgentConfig.Key`, so `help` never lists it.
    case setChannel(UpdateChannel)
    case start, stop, restart
    /// Register the launchd job for `user` (default: the admin who ran sudo).
    case install(user: String?)
    /// Remove the launchd job; `purge` also removes the binary, data and logs.
    case uninstall(purge: Bool)
    case logs(follow: Bool, lines: Int)
    case doctor(json: Bool)
    /// `auto`: the daily root job; installs only when auto-update is on.
    case update(checkOnly: Bool, auto: Bool)
    /// The root helper for admin installs, as launchd runs it while they are on. Not for people to run.
    case adminHelper
    case version
    case help(topic: String?)

    public struct UsageError: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public static func parse(_ arguments: [String]) throws -> AgentCommand {
        var args = arguments
        guard !args.isEmpty else { return .help(topic: nil) }
        let verb = args.removeFirst()
        var flags = Set<String>()
        var options: [String: String] = [:]
        var positional: [String] = []
        let valued: Set<String> = ["--name", "--user", "-n", "--lines"]
        while !args.isEmpty {
            let arg = args.removeFirst()
            if let eq = arg.firstIndex(of: "="), arg.hasPrefix("--") {
                options[String(arg[..<eq])] = String(arg[arg.index(after: eq)...])
            } else if valued.contains(arg) {
                guard !args.isEmpty else { throw UsageError("\(arg) needs a value.") }
                options[arg] = args.removeFirst()
            } else if arg.hasPrefix("-") && arg.count > 1 && Int(arg) == nil {
                flags.insert(arg)
            } else {
                positional.append(arg)
            }
        }
        func noExtras(_ allowedFlags: Set<String> = [], _ allowedOptions: Set<String> = [], positional max: Int = 0) throws {
            if let flag = flags.subtracting(allowedFlags.union(["-h", "--help"])).first { throw UsageError("\(verb) does not take \(flag).") }
            if let option = Set(options.keys).subtracting(allowedOptions).first { throw UsageError("\(verb) does not take \(option).") }
            if positional.count > max { throw UsageError("Unexpected \"\(positional[max])\". See macpeek-agent help \(verb).") }
        }
        if flags.contains("-h") || flags.contains("--help") { return .help(topic: verb) }

        switch verb {
        case "run", "daemon":
            try noExtras()
            return .run
        case "login", "join", "add":
            try noExtras([], ["--name"])
            return .login(name: options["--name"])
        case "logout", "leave":
            try noExtras()
            return .logout(forget: false)
        case "reset", "deregister":
            try noExtras(["--yes", "-y"])
            return .logout(forget: true)
        case "status":
            try noExtras(["--json"])
            return .status(json: flags.contains("--json"))
        case "config", "settings":
            try noExtras(["--json"])
            return .config(json: flags.contains("--json"))
        case "set":
            try noExtras(positional: 2)
            guard positional.count == 2 else { throw UsageError("Usage: macpeek-agent set KEY VALUE. See macpeek-agent help set.") }
            if positional[0].lowercased() == "channel" {
                guard let channel = UpdateChannel.parse(positional[1]) else { throw UsageError("channel is stable or preview.") }
                return .setChannel(channel)
            }
            guard let key = AgentConfig.Key(rawValue: positional[0].lowercased()) else {
                throw UsageError("Unknown setting \"\(positional[0])\". Settings: \(AgentConfig.Key.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            return .set(key: key, value: positional[1])
        case "enable-actions": try noExtras(); return .set(key: .actions, value: "on")
        case "disable-actions": try noExtras(); return .set(key: .actions, value: "off")
        case "start": try noExtras(); return .start
        case "stop": try noExtras(); return .stop
        case "restart": try noExtras(); return .restart
        case "install":
            try noExtras([], ["--user"])
            return .install(user: options["--user"])
        case "uninstall", "remove":
            try noExtras(["--purge"])
            return .uninstall(purge: flags.contains("--purge"))
        case "logs", "log":
            try noExtras(["-f", "--follow"], ["-n", "--lines"])
            let text = options["-n"] ?? options["--lines"] ?? "100"
            guard let lines = Int(text), lines > 0 else { throw UsageError("-n takes a number of lines.") }
            return .logs(follow: flags.contains("-f") || flags.contains("--follow"), lines: lines)
        case "doctor":
            try noExtras(["--json"])
            return .doctor(json: flags.contains("--json"))
        case "update", "upgrade":
            try noExtras(["--check", "--auto"])
            return .update(checkOnly: flags.contains("--check"), auto: flags.contains("--auto"))
        case "admin-helper":
            try noExtras()
            return .adminHelper
        case "version", "--version", "-v":
            try noExtras()
            return .version
        case "help", "-h", "--help":
            return .help(topic: positional.first)
        default:
            throw UsageError("Unknown command \"\(verb)\". Run macpeek-agent help.")
        }
    }

    /// Whether the command changes the service or files owned by the agent's user, and so needs `sudo`.
    public var needsRoot: Bool {
        switch self {
        case .run, .status, .config, .logs, .doctor, .version, .help: return false
        case .update(let checkOnly, _): return !checkOnly
        case .login, .logout, .set, .setChannel, .start, .stop, .restart, .install, .uninstall, .adminHelper: return true
        }
    }

    public static func helpText(_ topic: String?, version: String) -> String {
        switch topic {
        case "login", "join", "add":
            return """
            Usage: sudo macpeek-agent login [--name NAME]

            Adds this Mac to a MacPeek Remote account. Prints a link: open it on any device, sign in and choose Add, then
            approve the Mac in MacPeek Remote on a Mac signed in to the account. The Mac joins as soon as you approve.
            Requests last 30 minutes; Ctrl-C cancels. The agent pauses while you log in and starts again afterwards.
            """
        case "set":
            let rows = AgentConfig.Key.allCases.map { "  \($0.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)) \($0.help)" }
            return "Usage: sudo macpeek-agent set KEY VALUE\n\n" + rows.joined(separator: "\n")
                + "\n\nExamples:\n  sudo macpeek-agent set actions on\n  sudo macpeek-agent set tunnels 22,3000\n  sudo macpeek-agent set name \"Lab 3 · Bench 12\""
                + "\n\nadmin-installs starts a small root helper that runs only macOS updates, Homebrew casks and global npm"
                + "\npackages for batches, and nothing else. Off stops and removes it. https://macpeekapp.com/docs/remote-agent/#admin-installs"
        case "uninstall", "remove":
            return """
            Usage: sudo macpeek-agent uninstall [--purge]

            Stops the agent and removes its launchd job. --purge also removes the binary, the identity key, settings,
            history and logs. Leave the account first (sudo macpeek-agent logout) so consoles stop listing this Mac.
            """
        default:
            return """
            macpeek-agent \(version): MacPeek Remote's agent, as a background service for labs and fleets.

            Usage: macpeek-agent <command> [options]

            Account
              login [--name NAME]   Add this Mac to your MacPeek Remote account (prints a link to approve)
              logout                Leave the account; consoles can no longer reach this Mac
              reset                 Leave the account and make a new identity key

            Service
              status [--json]       Account, service, network and relay state
              start | stop | restart
              logs [-f] [-n N]      The daemon's log
              doctor [--json]       Check the installation and say what to fix
              update [--check]      Install the latest version
              install [--user U]    Register the launchd job (the installer does this)
              uninstall [--purge]   Remove the job (--purge: and the binary, data and logs)

            Settings
              config [--json]       Show settings
              set KEY VALUE         Change a setting (macpeek-agent help set)

              version | help [COMMAND]

            Commands that change something need sudo. Docs: https://remote.macpeekapp.com/agent/
            """
        }
    }
}
