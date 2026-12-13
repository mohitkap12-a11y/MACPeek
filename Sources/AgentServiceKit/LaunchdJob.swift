import Foundation

/// The launchd job that runs the agent: a LaunchDaemon, so it starts at boot and keeps running at the login window and
/// with nobody logged in, but as the admin who installed it (`UserName`), never as root. Actions on the Mac therefore
/// run with that user's rights, exactly as MacPeek's own Remote management does; nothing gets administrator rights.
public enum LaunchdJob {
    public static func plist(paths: AgentPaths, user: String) -> String {
        func xml(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>\(AgentPaths.label)</string>
          <key>ProgramArguments</key>
          <array>
            <string>\(xml(paths.binary))</string>
            <string>run</string>
          </array>
          <key>UserName</key><string>\(xml(user))</string>
          <key>RunAtLoad</key><true/>
          <key>KeepAlive</key><true/>
          <key>ThrottleInterval</key><integer>10</integer>
          <key>ProcessType</key><string>Background</string>
          <key>LowPriorityIO</key><true/>
          <key>Nice</key><integer>5</integer>
          <key>StandardOutPath</key><string>\(xml(paths.logFile))</string>
          <key>StandardErrorPath</key><string>\(xml(paths.logFile))</string>
          <key>EnvironmentVariables</key>
          <dict>
            <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
          </dict>
        </dict>
        </plist>

        """
    }

    /// The daily update check: a separate root job, because only root may replace `/usr/local/bin/macpeek-agent`. It runs
    /// `macpeek-agent update --auto`, which does nothing unless auto-update is on and a newer, Developer ID-signed build
    /// from the same team is published.
    public static let updaterLabel = "\(AgentPaths.label).updater"

    public static func updaterPlistPath(_ paths: AgentPaths) -> String {
        ((paths.launchDaemonPlist as NSString).deletingLastPathComponent as NSString).appendingPathComponent("\(updaterLabel).plist")
    }

    public static func updaterPlist(paths: AgentPaths, hour: Int, minute: Int = 17) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>\(updaterLabel)</string>
          <key>ProgramArguments</key>
          <array>
            <string>\(paths.binary)</string>
            <string>update</string>
            <string>--auto</string>
          </array>
          <key>StartCalendarInterval</key>
          <dict><key>Hour</key><integer>\(max(0, min(23, hour)))</integer><key>Minute</key><integer>\(max(0, min(59, minute)))</integer></dict>
          <key>ProcessType</key><string>Background</string>
          <key>StandardOutPath</key><string>\(paths.logFile)</string>
          <key>StandardErrorPath</key><string>\(paths.logFile)</string>
        </dict>
        </plist>

        """
    }

    /// The root helper for admin installs (docs/admin-installs.md): `macpeek-agent admin-helper`, as root, loaded only
    /// while admin installs are on. It runs nothing but `PrivilegedOpsKit`'s fixed tasks, asked over a socket only the
    /// agent's user can open.
    public static let adminLabel = "\(AgentPaths.label).admin"

    public static func adminPlistPath(_ paths: AgentPaths) -> String {
        ((paths.launchDaemonPlist as NSString).deletingLastPathComponent as NSString).appendingPathComponent("\(adminLabel).plist")
    }

    public static func adminPlist(paths: AgentPaths) -> String {
        func xml(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>\(adminLabel)</string>
          <key>ProgramArguments</key>
          <array>
            <string>\(xml(paths.binary))</string>
            <string>admin-helper</string>
          </array>
          <key>RunAtLoad</key><true/>
          <key>KeepAlive</key><true/>
          <key>ThrottleInterval</key><integer>10</integer>
          <key>ProcessType</key><string>Background</string>
          <key>StandardOutPath</key><string>\(xml(paths.logFile))</string>
          <key>StandardErrorPath</key><string>\(xml(paths.logFile))</string>
          <key>EnvironmentVariables</key>
          <dict>
            <key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin</string>
          </dict>
        </dict>
        </plist>

        """
    }

    public static let adminDomainTarget = "system/\(adminLabel)"

    /// The `UserName` of an installed job, so later commands know whose files the data folder holds.
    public static func user(inPlist text: String) -> String? {
        guard let range = text.range(of: "<key>UserName</key>") else { return nil }
        let rest = text[range.upperBound...]
        guard let open = rest.range(of: "<string>"), let close = rest.range(of: "</string>"), open.upperBound <= close.lowerBound else { return nil }
        let value = String(rest[open.upperBound..<close.lowerBound])
        return value.isEmpty ? nil : value
    }

    /// A user name launchd and `chown` accept.
    public static func isValidUser(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) } && name.first != "-"
    }

    /// `launchctl` arguments for each step.
    public static let domainTarget = "system/\(AgentPaths.label)"
    public static func bootstrap(_ paths: AgentPaths) -> [String] { ["bootstrap", "system", paths.launchDaemonPlist] }
    public static let bootout = ["bootout", domainTarget]
    public static let kickstart = ["kickstart", "-k", domainTarget]
    public static let print = ["print", domainTarget]
    public static let enable = ["enable", domainTarget]
}
