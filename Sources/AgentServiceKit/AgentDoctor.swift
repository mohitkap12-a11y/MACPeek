import Foundation

/// `macpeek-agent doctor`: checks an installation and says what to fix, one line each. The facts are gathered by the
/// command (files, launchctl, a request to the service); the verdicts are here, pure, so they are tested.
public enum AgentDoctor {
    public struct Facts: Sendable {
        public var binaryInstalled: Bool
        public var jobInstalled: Bool
        public var serviceLoaded: Bool
        public var status: AgentStatus?
        public var jobUser: String?
        public var dataFolderPrivate: Bool
        public var identityExists: Bool
        public var inAccount: Bool
        public var allowFromAnywhere: Bool
        /// Nil when not checked.
        public var serviceReachable: Bool?
        /// MacPeek.app on this Mac also has Remote management on (two agents would show as two Macs).
        public var appAgentAlsoOn: Bool
        public var latestVersion: String?
        public var version: String
        public var now: Date

        public init(binaryInstalled: Bool, jobInstalled: Bool, serviceLoaded: Bool, status: AgentStatus?, jobUser: String?,
                    dataFolderPrivate: Bool, identityExists: Bool, inAccount: Bool, allowFromAnywhere: Bool, serviceReachable: Bool?,
                    appAgentAlsoOn: Bool, latestVersion: String?, version: String, now: Date = Date()) {
            self.binaryInstalled = binaryInstalled
            self.jobInstalled = jobInstalled
            self.serviceLoaded = serviceLoaded
            self.status = status
            self.jobUser = jobUser
            self.dataFolderPrivate = dataFolderPrivate
            self.identityExists = identityExists
            self.inAccount = inAccount
            self.allowFromAnywhere = allowFromAnywhere
            self.serviceReachable = serviceReachable
            self.appAgentAlsoOn = appAgentAlsoOn
            self.latestVersion = latestVersion
            self.version = version
            self.now = now
        }
    }

    public enum Level: String, Codable, Sendable { case ok, warning, problem }

    public struct Check: Equatable, Codable, Sendable {
        public let level: Level
        public let title: String
        public let fix: String?
    }

    public static func checks(_ f: Facts) -> [Check] {
        var out: [Check] = []
        func add(_ level: Level, _ title: String, _ fix: String? = nil) { out.append(Check(level: level, title: title, fix: fix)) }

        f.binaryInstalled ? add(.ok, "Installed at /usr/local/bin/macpeek-agent")
            : add(.problem, "Not installed in /usr/local/bin", "curl -fsSL https://macpeekapp.com/install.sh | sudo sh")
        if !f.jobInstalled {
            add(.problem, "No launchd job: the agent does not start at boot", "sudo macpeek-agent install")
        } else if let user = f.jobUser {
            user == "root" ? add(.warning, "The job runs as root", "Reinstall with sudo macpeek-agent install --user <admin>: actions should run as a normal user")
                : add(.ok, "Starts at boot as \(user)")
        }
        let running = f.serviceLoaded && (f.status?.isFresh(now: f.now) ?? false)
        if f.jobInstalled {
            if running { add(.ok, "Running") }
            else if f.serviceLoaded { add(.problem, "Loaded but not reporting", "macpeek-agent logs, then sudo macpeek-agent restart") }
            else { add(.problem, "Stopped", "sudo macpeek-agent start") }
        }
        f.dataFolderPrivate ? add(.ok, "Data folder is private (0700)")
            : add(.warning, "Data folder is readable by others", "sudo chmod 700 \"/Library/Application Support/MacPeek Agent\"")
        if !f.identityExists { add(.warning, "No identity key yet", "Start the agent once: sudo macpeek-agent start") }
        f.inAccount ? add(.ok, "In a MacPeek Remote account") : add(.problem, "Not in an account", "sudo macpeek-agent login")
        if let status = f.status, running {
            // Out of an account the agent does not listen at all ("Not in an account" above says what to do).
            if status.listener.hasPrefix("idle") {}
            else if status.listener.hasPrefix("listening") { add(.ok, "Listening on the local network") }
            else { add(.problem, "Not listening on the local network: \(status.listener)", "Check the firewall allows incoming connections to macpeek-agent") }
            if f.inAccount && f.allowFromAnywhere {
                status.relay == "connected" ? add(.ok, "Connected to the relay (reachable from anywhere)")
                    : add(.warning, "Relay: \(status.relay)", "Needs MacPeek Remote Ultra and outbound HTTPS to relay.macpeekapp.com")
            }
        }
        switch f.serviceReachable {
        case true?: add(.ok, "Reaches api.macpeekapp.com")
        case false?: add(.problem, "Cannot reach api.macpeekapp.com", "Allow outbound HTTPS (443) to api.macpeekapp.com and relay.macpeekapp.com")
        case nil: break
        }
        if f.appAgentAlsoOn {
            add(.warning, "MacPeek.app's Remote management is also on", "Turn it off in MacPeek ▸ Settings ▸ Remote Management, or this Mac appears twice")
        }
        if let latest = f.latestVersion, VersionOrder.isNewer(latest, than: f.version) {
            add(.warning, "Version \(f.version); \(latest) is available", "sudo macpeek-agent update")
        }
        return out
    }

    public static func text(_ checks: [Check]) -> String {
        checks.map { check in
            let mark: String
            switch check.level {
            case .ok: mark = "✓"
            case .warning: mark = "!"
            case .problem: mark = "✗"
            }
            return "\(mark) \(check.title)" + (check.fix.map { "\n    → \($0)" } ?? "")
        }.joined(separator: "\n")
    }
}

/// Compares dotted versions ("1.4.10" > "1.4.9"); a pre-release suffix sorts before its release.
public enum VersionOrder {
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> ([Int], String?) {
            let trimmed = v.hasPrefix("v") ? String(v.dropFirst()) : v
            let split = trimmed.split(separator: "-", maxSplits: 1).map(String.init)
            return (split[0].split(separator: ".").map { Int($0) ?? 0 }, split.count > 1 ? split[1] : nil)
        }
        let (x, xp) = parts(a), (y, yp) = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        switch (xp, yp) {
        case (nil, _?): return true
        case (_?, nil): return false
        case let (l?, r?): return l.compare(r, options: .numeric) == .orderedDescending
        default: return false
        }
    }
}
