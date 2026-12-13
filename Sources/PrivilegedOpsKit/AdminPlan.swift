import Foundation

/// One program run for an `AdminTask`: a fixed executable and argument list, never a shell.
public struct AdminStep: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
    /// The whole environment: nothing is inherited from whoever asked.
    public let environment: [String: String]
    public let timeout: TimeInterval
    /// What a progress line says while it runs ("Installing with Homebrew").
    public let summary: String

    public init(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval, summary: String) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.timeout = timeout
        self.summary = summary
    }
}

/// The steps for one task, and what must happen around them.
public struct AdminPlan: Equatable, Sendable {
    public let steps: [AdminStep]
    /// Set for a Homebrew cask: this user may use `sudo` without a password while the steps run (`SudoWindow`), and
    /// never after. Homebrew refuses to run as root, and a cask's installer asks for `sudo` itself.
    public let sudoWindowUser: String?
    /// Runs after the steps, whether they worked or not (forgets the user's cached `sudo` timestamp).
    public let cleanup: [AdminStep]
}

/// Where the tools are, as the helper found them (and checked who owns them: `ExecutableSafety`).
public struct AdminTools: Equatable, Sendable {
    public var brew: String?
    public var npm: String?

    public init(brew: String? = nil, npm: String? = nil) {
        self.brew = brew
        self.npm = npm
    }

    public static let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    public static let npmCandidates = ["/opt/homebrew/bin/npm", "/usr/local/bin/npm"]
}

public struct AdminRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Turns a checked task into steps. Pure, so every command that can ever run with administrator rights is tested.
public enum AdminPlanner {
    static let systemPath = "/usr/bin:/bin:/usr/sbin:/sbin"
    static let brewEnvironment = ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1",
                                  "HOMEBREW_NO_INSTALL_CLEANUP=1"]

    public static func plan(_ task: AdminTask, user: String, tools: AdminTools) -> Result<AdminPlan, AdminRefusal> {
        if let problem = AdminValidation.problem(with: task) { return .failure(AdminRefusal(problem)) }
        guard AdminValidation.isUserName(user) else { return .failure(AdminRefusal("The agent has no valid user to run as.")) }
        switch task.kind {
        case .macOSUpdate:
            let which = task.name == AdminTask.allRecommended ? ["--recommended"] : [task.name]
            let step = AdminStep(executable: "/usr/sbin/softwareupdate", arguments: ["--install"] + which + ["--agree-to-license"],
                                 environment: ["PATH": systemPath, "HOME": "/var/root"], timeout: 4 * 3600,
                                 summary: "Installing with Software Update")
            return .success(AdminPlan(steps: [step], sudoWindowUser: nil, cleanup: []))
        case .npmGlobal:
            guard let npm = tools.npm else { return .failure(AdminRefusal("npm isn't installed in /opt/homebrew/bin or /usr/local/bin.")) }
            // npm starts with `#!/usr/bin/env node`: node sits next to it.
            let folder = (npm as NSString).deletingLastPathComponent
            let step = AdminStep(executable: npm, arguments: ["install", "--global", "\(task.name)@latest"],
                                 environment: ["PATH": "\(folder):\(systemPath)", "HOME": "/var/root", "npm_config_update_notifier": "false",
                                               "npm_config_fund": "false", "npm_config_audit": "false"],
                                 timeout: 3600, summary: "Installing with npm")
            return .success(AdminPlan(steps: [step], sudoWindowUser: nil, cleanup: []))
        case .brewCask:
            guard let brew = tools.brew else { return .failure(AdminRefusal("Homebrew isn't installed on this Mac.")) }
            let folder = (brew as NSString).deletingLastPathComponent
            let verb = task.upgrade ? "upgrade" : "install"
            let step = AdminStep(executable: "/usr/bin/sudo",
                                 arguments: ["-u", user, "-H", "--", "/usr/bin/env"] + brewEnvironment
                                    + ["PATH=\(folder):\(systemPath)", brew, verb, "--cask", task.name],
                                 environment: ["PATH": systemPath], timeout: 4 * 3600,
                                 summary: task.upgrade ? "Upgrading with Homebrew" : "Installing with Homebrew")
            let forget = AdminStep(executable: "/usr/bin/sudo", arguments: ["-u", user, "--", "/usr/bin/sudo", "-K"],
                                   environment: ["PATH": systemPath], timeout: 30, summary: "Closing sudo")
            return .success(AdminPlan(steps: [step], sudoWindowUser: user, cleanup: [forget]))
        }
    }
}

/// The sudoers file that lets the agent's user run `sudo` without a password, written only while one Homebrew cask
/// installs and removed right after (and whenever the helper starts, in case it stopped halfway).
///
/// Homebrew refuses to run as root, and a cask's `.pkg` installer runs `sudo` itself, through `/usr/bin/env`, so no
/// narrower rule covers it. While the file exists, any program of that user may use `sudo`: the window is as short as
/// one install, which runs that cask's installer as root anyway.
public enum SudoWindow {
    /// No dot in the name: sudo skips files in sudoers.d whose name contains one.
    public static let path = "/etc/sudoers.d/zz-macpeek-agent-admin"

    public static func contents(user: String) -> String? {
        guard AdminValidation.isUserName(user) else { return nil }
        return "# Written by macpeek-agent for one Homebrew cask install; removed when it ends.\n\(user) ALL=(root) NOPASSWD: SETENV: ALL\n"
    }
}

/// Who may own a program run with administrator rights, and how it may be writable.
public enum ExecutableSafety {
    /// Owned by root or the agent's own user, and not writable by its group or anyone else.
    public static func isSafe(ownerUID: UInt32, mode: UInt16, allowedOwners: Set<UInt32>) -> Bool {
        allowedOwners.contains(ownerUID) && mode & 0o022 == 0
    }
}
